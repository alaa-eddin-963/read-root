import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/library/data/library_providers.dart';
import 'package:read_root/features/library/domain/document.dart';
import 'package:read_root/features/ocr/data/book_ocr.dart';
import 'package:read_root/features/ocr/data/ocr_engine.dart';
import 'package:read_root/features/ocr/data/ocr_store.dart';
import 'package:read_root/features/ocr/domain/ocr_text.dart';
import 'package:read_root/features/pdf/page_text_cache.dart';
import 'package:read_root/features/reader/presentation/reader_bars.dart';
import 'package:read_root/features/reader/search/text_search.dart';
import 'package:read_root/features/search/data/text_index.dart';
import 'package:read_root/features/search/data/text_indexer.dart';
import 'package:read_root/features/vocabulary/domain/word_finder.dart';

import 'helpers/pdf_fixtures.dart';

/// "Reads" every picture as the same line, or fails.
class FakeOcr implements OcrEngine {
  bool there = true, fails = false;
  int reads = 0;
  Completer<void>? hold;
  ({int width, int height, int dpi})? last;

  @override
  Future<bool> available() async => there;

  @override
  Future<List<OcrWord>> read(
    Uint8List pixels,
    int width,
    int height, {
    required int dpi,
  }) async {
    reads++;
    last = (width: width, height: height, dpi: dpi);
    expect(pixels.length, width * height * 4);
    await hold?.future;
    if (fails) throw StateError('no');
    return line('Scanned knowledge lasts longer');
  }
}

List<OcrWord> line(String text) => [
  for (final (i, w) in text.split(' ').indexed)
    OcrWord(
      w,
      Rect.fromLTWH(0.1 + i * 0.2, 0.1, 0.18, 0.02),
      startsLine: i == 0,
    ),
];

const long = 'This page has a text layer of its own';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppStorage storage;
  late OcrStore store;
  late FakeOcr engine;
  setUpAll(() => pdfrxInitialize());
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ocr');
    storage = AppStorage(dir);
    store = OcrStore(storage.ocrFile);
    engine = FakeOcr();
  });
  tearDown(() async {
    store.close();
    await dir.delete(recursive: true);
  });

  Future<PdfDocument> open(List<String?> pages) async {
    final f = await writePdf(
      dir,
      'book.pdf',
      buildPdf([for (final t in pages) FixturePage(612, 792, text: t)]),
    );
    final pdf = await PdfDocument.openFile(f.path);
    addTearDown(pdf.dispose);
    return pdf;
  }

  BookOcr reader(
    PdfDocument pdf, {
    PageTextCache? texts,
    bool stored = true,
    void Function(int, PageText)? onRead,
  }) {
    final ocr = BookOcr(
      pdf: pdf,
      texts: texts ?? PageTextCache(pdf),
      engine: engine,
      hash: 'h',
      store: stored ? store : null,
      onRead: onRead,
    );
    return ocr;
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  group('text from words', () {
    test('lines, direction marks and boxes from right to left', () {
      final t = pageTextOf(const [
        OcrWord('علم', Rect.fromLTRB(0.6, 0.1, 0.9, 0.2), startsLine: true),
        OcrWord('\u200eMemory\u200f', Rect.fromLTRB(0.2, 0.1, 0.5, 0.2)),
        OcrWord('النفس', Rect.fromLTRB(0.5, 0.3, 0.9, 0.4), startsLine: true),
      ]);
      expect(t.text, 'علم Memory\nالنفس');
      expect(t.charRects, hasLength(t.text.length));
      expect(t.charRects[0].right, closeTo(0.9, 1e-9)); // first letter: right
      expect(t.charRects[2].left, closeTo(0.6, 1e-9));
      expect(t.charRects[3], Rect.zero);
      expect(t.charRects[4].left, closeTo(0.2, 1e-9)); // Latin: left
      expect(
        wordAt(t.text, t.charRects, const Offset(0.3, 0.15))!.word,
        'Memory',
      );
      expect(
        wordAt(t.text, t.charRects, const Offset(0.7, 0.35))!.word,
        'النفس',
      );
    });
  });

  group('store', () {
    test('keeps words with their boxes, by book and page', () {
      expect(store.page('h', 0), isNull);
      expect(storage.ocrFile.existsSync(), isFalse, reason: 'not created yet');
      store.put('h', 0, line('one two'));
      store.put('h', 1, const []);
      final t = store.page('h', 0)!;
      expect(t.text, 'one two');
      expect(t.charRects.first.left, closeTo(0.1, 1e-4));
      expect(store.page('h', 1)!.isEmpty, isTrue, reason: 'read, but blank');
      expect(store.page('other', 0), isNull);
      store.setWhole('h', true);
      expect(store.isWhole('h'), isTrue);
      store.remove('h');
      expect((store.page('h', 0), store.isWhole('h')), (null, false));
    });

    test('a damaged file is started over', () {
      storage.ocrFile.writeAsStringSync('not a database ' * 100);
      store.put('h', 0, line('fine'));
      expect(store.page('h', 0)!.text, 'fine');
    });
  });

  group('reading a book', () {
    test('only the page on screen, until the whole book is asked for; '
        'pages with text are left alone', () async {
      final pdf = await open([null, long, null, null]);
      final texts = PageTextCache(pdf);
      final read = <int>[];
      final ocr = reader(pdf, texts: texts, onRead: (p, _) => read.add(p))
        ..visit(2);
      await until(() => read.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(read, [2]);
      expect((await texts.get(2))!.text, 'Scanned knowledge lasts longer');
      expect(engine.last, (width: 2125, height: 2750, dpi: 250));

      ocr.setWhole(true);
      await until(() => !ocr.whole);
      expect(read, [2, 3, 0], reason: 'onwards from the page on screen');
      expect(ocr.finished, isTrue);
      expect((await texts.get(1))!.text.trim(), long);
      expect(store.page('h', 1), isNull);
      ocr.dispose();
    });

    test('carries on the next time, without reading a page twice', () async {
      final pdf = await open([null, null, null]);
      final first = reader(pdf)..visit(0);
      await until(() => first.pagesDone == 1);
      engine.hold = Completer();
      first.setWhole(true);
      await until(() => engine.reads == 2);
      first.dispose(); // the book is closed in the middle of a page
      engine.hold!.complete();
      engine.hold = null;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(store.page('h', 1), isNull);

      engine.reads = 0;
      final again = reader(pdf);
      expect(again.whole, isTrue);
      await until(() => again.finished);
      expect(engine.reads, 2);
      expect(store.isWhole('h'), isFalse, reason: 'nothing left to do');
      again.dispose();
    });

    test('a tapped page is read at once; several asking share it', () async {
      final pdf = await open([null, null]);
      final ocr = reader(pdf);
      await until(() => ocr.available);
      final both = await Future.wait([ocr.textOf(1), ocr.textOf(1)]);
      expect(both.map((t) => t!.text).toSet(), {
        'Scanned knowledge lasts longer',
      });
      await until(() => ocr.pagesDone == 2);
      expect(engine.reads, 2);
      ocr.dispose();
    });

    test('text of a protected book is not stored', () async {
      final pdf = await open([null]);
      final texts = PageTextCache(pdf);
      final ocr = reader(pdf, texts: texts, stored: false);
      await until(() => ocr.finished);
      expect((await texts.get(0))!.text, contains('knowledge'));
      expect(storage.ocrFile.existsSync(), isFalse);
      ocr.dispose();
    });

    test('a page that fails does not stop the rest and is tried again '
        'next time', () async {
      final pdf = await open([null, null]);
      engine.fails = true;
      final ocr = reader(pdf)..setWhole(true);
      await until(() => ocr.finished);
      expect(engine.reads, 2);
      expect(store.page('h', 0), isNull);
      ocr.dispose();
      engine.fails = false;
      final again = reader(pdf);
      await until(() => again.pagesDone == 1);
      expect(store.page('h', 0), isNotNull);
      again.dispose();
    });

    test(
      'nothing while the app is in the background, or without an engine',
      () async {
        final pdf = await open([null]);
        final ocr = reader(pdf)..setPaused(true);
        await until(() => ocr.available);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(engine.reads, 0);
        ocr.setPaused(false);
        await until(() => engine.reads == 1);
        ocr.dispose();

        engine
          ..there = false
          ..reads = 0;
        final none = reader(pdf, stored: false);
        expect(await none.textOf(0), isNotNull);
        expect((none.available, engine.reads), (false, 0));
        none.dispose();
      },
    );

    test("a scanning app's stamp does not count as the page's text", () async {
      final pdf = await open(['CamScanner']);
      final texts = PageTextCache(pdf);
      final ocr = reader(pdf, texts: texts);
      await until(() => ocr.finished);
      expect((await texts.get(0))!.text, contains('knowledge'));
      ocr.dispose();
    });
  });

  test('searching: a scanned book says so, and hits appear as its pages are '
      'read', () async {
    final pdf = await open([null, null, long]);
    final texts = PageTextCache(pdf);
    final search = PdfSearchController(pdf, texts: texts);
    engine.hold = Completer();
    final ocr = reader(pdf, texts: texts, onRead: search.pageRead);
    await search.search('knowledge');
    expect((search.mostlyUnread, search.matches.length), (true, 0));
    engine.hold!.complete();
    ocr.setWhole(true);
    await until(() => ocr.finished);
    expect(search.matches.map((m) => m.page), [0, 1]);
    expect(search.matches.first.rects.single.left, closeTo(0.3, 1e-3));
    expect(search.mostlyUnread, isFalse);
    ocr.dispose();
    search.dispose();
  });

  group('search over all books', () {
    late AppDatabase db;
    late ProviderContainer c;
    late int id;
    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      id = await db.insertDocument(
        DocumentsCompanion.insert(
          contentHash: 'h',
          title: 'book',
          originalName: 'book.pdf',
          filePath: 'book.pdf',
          fileSize: 1,
          pageCount: 2,
          importedAt: DateTime(2026),
          encrypted: const Value(false),
        ),
      );
      c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          appStorageProvider.overrideWithValue(storage),
        ],
      );
    });
    tearDown(() async {
      c.dispose();
      await db.close();
    });

    test('uses what was read before and what is read later; deleting the '
        'book removes both', () async {
      await open([null, null]);
      c
          .read(ocrStoreProvider)
          .put('h', 1, line('stored knowledge from before'));
      final sub = c.listen(textIndexerProvider, (_, _) {});
      await until(() => !sub.read().running);
      sub.close();
      final index = c.read(textIndexProvider);
      expect((await index.search('knowledge')).single.pages.single.page, 1);
      index.putPage('h', 0, 'more knowledge');
      expect((await index.search('knowledge')).single.pageCount, 2);

      final doc = LibraryDocument.fromRow((await db.documentById(id))!);
      await c.read(documentRepositoryProvider).delete(doc);
      expect(await index.search('knowledge'), isEmpty);
      expect(c.read(ocrStoreProvider).page('h', 1), isNull);
    });
  });

  testWidgets('the search bar offers to read a scanned book and shows how far '
      'it is', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late PdfDocument pdf;
    late PageTextCache texts;
    late PdfSearchController search;
    late BookOcr ocr;
    await tester.runAsync(() async {
      pdf = await open([null, null, null]);
      texts = PageTextCache(pdf);
      search = PdfSearchController(pdf, texts: texts);
      engine.hold = Completer();
      ocr = reader(pdf, texts: texts, onRead: search.pageRead);
      await search.search('knowledge');
      await until(() => ocr.available);
    });
    SearchMatch? first;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        home: Scaffold(
          body: ReaderSearchBar(
            controller: search,
            ocr: ocr,
            onReadScans: () => ocr.setWhole(!ocr.whole),
            onSubmit: (_) {},
            onNext: () {},
            onPrevious: () {},
            onClose: () {},
            onFirstResult: (m) => first = m,
          ),
        ),
      ),
    );
    expect(find.textContaining('has not been read yet'), findsOneWidget);
    await tester.tap(find.text('Read text'));
    await tester.pump();
    expect(find.text('Reading pages: 0 of 3'), findsOneWidget);
    expect(find.text('Read text'), findsNothing);
    await tester.runAsync(() async {
      engine.hold!.complete();
      await until(() => ocr.finished);
    });
    await tester.pump();
    expect(find.text('1 of 3'), findsOneWidget);
    expect(first, isNull, reason: 'nobody pressed search: no jump');
    await tester.pumpWidget(const SizedBox());
    ocr.dispose();
    search.dispose();
  });
}
