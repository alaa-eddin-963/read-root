import 'dart:io';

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
import 'package:read_root/features/reader/presentation/reader_bars.dart';
import 'package:read_root/features/reader/presentation/reader_view.dart';
import 'package:read_root/features/reader/search/text_search.dart';
import 'package:read_root/features/search/data/text_index.dart';
import 'package:read_root/features/search/data/text_indexer.dart';
import 'package:read_root/features/search/domain/snippet.dart';
import 'package:read_root/features/search/presentation/search_screen.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/features/vocabulary/data/vocabulary_repository.dart';
import 'package:read_root/features/vocabulary/data/word_translator.dart';
import 'package:read_root/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_translator.dart';
import 'helpers/pdf_fixtures.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppStorage storage;
  late AppDatabase db;
  setUpAll(() => pdfrxInitialize());
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('search');
    storage = AppStorage(dir);
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<int> book(
    String name,
    List<String?> pages, {
    String? password,
    bool file = true,
  }) async {
    if (file) {
      await writePdf(
        dir,
        '$name.pdf',
        buildPdf([
          for (final t in pages) FixturePage(612, 792, text: t),
        ], userPassword: password),
      );
    }
    return db.insertDocument(
      DocumentsCompanion.insert(
        contentHash: 'hash-$name',
        title: name,
        originalName: '$name.pdf',
        filePath: '$name.pdf',
        fileSize: 1,
        pageCount: pages.length,
        importedAt: DateTime(2026),
        encrypted: Value(password != null),
      ),
    );
  }

  group('matching', () {
    test('a phrase is found across a line break, in both directions', () {
      const text = 'moves knowledge into long\r\n  term memory';
      final (s, e) = findMatches(text, 'long term').single;
      expect(text.substring(s, e), 'long\r\n  term');
      expect(findMatches('a long term', 'long\nterm'), hasLength(1));
      expect(findMatches('longterm', 'long term'), isEmpty);
    });

    test('a snippet is cut at word edges and marks every match', () {
      final long = '${'before ' * 30}the Needle and a needle ${'after ' * 40}';
      final s = snippetOf(long, 'needle')!;
      expect(s.text, startsWith('…before'));
      expect(s.text, endsWith('after…'));
      expect(
        [for (final (a, b) in s.matches) s.text.substring(a, b)],
        ['Needle', 'needle'],
      );
      expect(snippetOf(long, 'missing'), isNull);

      final ar = snippetOf('قال إن الإِسْلَامَ دينٌ', 'الاسلام')!;
      expect(ar.text, 'قال إن الإِسْلَامَ دينٌ');
      expect(ar.matches, hasLength(1));
    });

    test('a match longer than its surroundings, and one without spaces', () {
      final s = snippetOf('x' * 400, 'xxx')!;
      expect(s.matches.first, isNotNull);
      for (final (a, b) in s.matches) {
        expect(s.text.substring(a, b), 'xxx');
      }
    });
  });

  group('index', () {
    late TextIndex index;
    setUp(() => index = TextIndex(storage.textIndexFile));
    tearDown(() => index.close());

    test('finds pages by folded text, keeps the original wording', () async {
      index.addPages('a', 0, ['First page', '', 'The الإِسْلَام\nand more']);
      index.addPages('b', 0, ['nothing']);
      expect(index.pagesDone('a'), 3);
      final hits = await index.search('الاسلام AND');
      expect(hits.single.contentHash, 'a');
      expect(hits.single.pages.single.page, 2);
      expect(hits.single.pages.single.snippet.text, 'The الإِسْلَام and more');
      // Characters with a meaning in SQL are plain text here.
      expect(await index.search("%_' OR 1=1"), isEmpty);
    });

    test('survives closing; forgets removed books; a broken file starts '
        'over', () async {
      index.addPages('a', 0, ['one word']);
      index.addPages('b', 0, ['one word']);
      index.close();
      index = TextIndex(storage.textIndexFile);
      expect(await index.search('word'), hasLength(2));
      index.keepOnly({'b'});
      expect(index.pagesDone('a'), 0);
      expect((await index.search('word')).single.contentHash, 'b');
      index.remove('b');
      expect(await index.search('word'), isEmpty);
      index.close();

      storage.textIndexFile.writeAsStringSync('not a database ' * 100);
      index = TextIndex(storage.textIndexFile);
      expect(index.pagesDone('b'), 0);
      index.addPages('b', 0, ['again']);
      expect(await index.search('again'), hasLength(1));
    });

    test('counts every page but shows a limited number', () async {
      index.addPages('a', 0, List.filled(kMaxPagesPerBook + 10, 'same text'));
      final hit = (await index.search('same')).single;
      expect(hit.pageCount, kMaxPagesPerBook + 10);
      expect(hit.pages.map((p) => p.page), [0, 1, 2]);
      final more = await index.pagesOf('a', 'SAME');
      expect(more, hasLength(kMaxPagesPerBook));
      expect(more.last.page, kMaxPagesPerBook - 1);
    });
  });

  group('reading the books', () {
    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          appStorageProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<IndexingState> run(ProviderContainer c) async {
      final sub = c.listen(textIndexerProvider, (_, _) {});
      for (var i = 0; i < 500 && sub.read().running; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final state = sub.read();
      sub.close();
      return state;
    }

    test('reads each book once; password-protected text is not stored; '
        'missing files are counted', () async {
      await book('open', ['Alpha text', null, 'Gamma text']);
      await book('locked', ['Secret text'], password: 'pw');
      await book('gone', ['x'], file: false);
      final c = container();
      final state = await run(c);
      expect((state.running, state.locked, state.unreadable), (false, 1, 1));
      expect(state.pagesDone, state.pagesTotal);
      final index = c.read(textIndexProvider);
      expect(index.pagesDone('hash-open'), 3);
      expect(index.pagesDone('hash-locked'), 0);
      expect(await index.search('secret'), isEmpty);
      final hits = (await index.search('text')).single;
      expect(hits.pages.map((p) => p.page), [0, 2]);

      await Future<void>.delayed(Duration.zero); // disposed when unused
      expect((await run(c)).revision, 0, reason: 'nothing left to read');
    });

    test('carries on from where it stopped', () async {
      await book('open', ['Alpha', 'Beta', 'Gamma']);
      final c = container();
      c.read(textIndexProvider).addPages('hash-open', 0, ['kept', 'kept']);
      final state = await run(c);
      expect(state.pagesTotal, 1);
      final index = c.read(textIndexProvider);
      expect((await index.search('kept')).single.pageCount, 2);
      expect((await index.search('gamma')).single.pages.single.page, 2);
    });

    test('deleting a book removes its text', () async {
      final id = await book('open', ['Alpha']);
      final c = container();
      await run(c);
      final doc = LibraryDocument.fromRow((await db.documentById(id))!);
      await c.read(documentRepositoryProvider).delete(doc);
      expect(await c.read(textIndexProvider).search('alpha'), isEmpty);
    });
  });

  testWidgets('one search finds notes, words and book text; a result opens '
      'the page with the text marked', (tester) async {
    SharedPreferences.setMockInitialValues({'language': AppLanguage.en.index});
    late SharedPreferences prefs;
    await tester.runAsync(() async {
      prefs = await SharedPreferences.getInstance();
      final id = await book('Biology', [
        'Plants need light',
        'Nothing here',
        'More light in summer',
        'Light four',
        'Light five',
      ]);
      await db.upsertNote(
        NotesCompanion.insert(
          id: 'n1',
          documentId: id,
          pageIndex: 1,
          anchor: '0.1,0.2,0.5,0.22',
          body: const Value('Ask about light and heat'),
          color: 0xFFF9A825,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
      );
      await VocabularyRepository(
        db,
      ).save(word: 'light', meaning: 'ضوء', today: '2026-10-30');
    });
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<void> settle([int rounds = 8]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> waitFor(Finder f) async {
      for (var i = 0; i < 100 && f.evaluate().isEmpty; i++) {
        await settle(1);
      }
      expect(f, findsOneWidget);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
          appStorageProvider.overrideWithValue(storage),
          wordTranslatorProvider.overrideWithValue(FakeTranslator()),
        ],
        child: const ReadRootApp(home: SearchScreen()),
      ),
    );
    await settle();
    await tester.enterText(find.byType(TextField), 'LIGHT');
    await settle();
    // Appears by itself once the book has been read.
    await waitFor(find.text('Inside books (1)'));
    expect(find.text('Notes (1)'), findsOneWidget);
    expect(find.text('My words (1)'), findsOneWidget);
    expect(find.text('light — ضوء'), findsOneWidget);

    expect(find.textContaining('Light five'), findsNothing);
    await tester.tap(find.text('Show more'));
    await waitFor(find.textContaining('Light five'));
    expect(find.text('Show more'), findsNothing);

    await tester.tap(find.textContaining('More light in summer'));
    await waitFor(find.byType(ReaderView));
    await settle(12);
    final bar = tester.widget<ReaderSearchBar>(find.byType(ReaderSearchBar));
    expect(bar.controller.matches, hasLength(4));
    expect(bar.controller.current!.page, 2, reason: 'the tapped page');
    expect(find.widgetWithText(TextField, 'LIGHT'), findsOneWidget);
    expect(find.text('2 of 4'), findsOneWidget);

    // Closing the search leaves the reader on that page.
    await tester.tap(find.byTooltip('Close search'));
    await settle();
    expect(find.text('3 of 5'), findsOneWidget);

    await tester.pageBack();
    await settle();
    await tester.enterText(find.byType(TextField), 'zzz');
    await settle(12);
    expect(find.text('No results for "zzz"'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await settle();
  });
}
