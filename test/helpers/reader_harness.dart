import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/core/utils/page_transform.dart';
import 'package:read_root/features/annotation/input/pointer_policy.dart';
import 'package:read_root/features/annotation/input/pointer_policy_provider.dart';
import 'package:read_root/features/library/domain/document.dart';
import 'package:read_root/features/pdf/page_render_cache.dart';
import 'package:read_root/features/reader/presentation/continuous_layout.dart';
import 'package:read_root/features/reader/presentation/reader_view.dart';
import 'package:read_root/features/dictionary/data/dictionary.dart';
import 'package:read_root/features/dictionary/data/pronunciation.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/features/vocabulary/data/word_translator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_translator.dart';
import 'pdf_fixtures.dart';

/// Landscape Galaxy Tab S8+-like logical size.
const kScreen = Size(1280, 800);

/// Three pages of different sizes: portrait, landscape, portrait.
const kFixturePages = [
  FixturePage(612, 792, text: 'First page'),
  FixturePage(842, 595, text: 'Landscape page'),
  FixturePage(612, 792, text: 'Third page'),
];

/// Shared PDFium document for widget tests (opened once with real async).
class ReaderFixture {
  late Directory dir;
  late PdfDocument pdf;
  late String path;

  /// The real bundled WordNet dictionary, unpacked once.
  late EnglishDictionary dictionary;

  Future<void> open() async {
    await pdfrxInitialize();
    dir = await Directory.systemTemp.createTemp('reader_test');
    final f = await writePdf(dir, 'doc.pdf', buildPdf(kFixturePages));
    path = f.path;
    pdf = await PdfDocument.openFile(path);
    final gz = File('assets/dictionary/wordnet.sqlite.gz').readAsBytesSync();
    final db = File('${dir.path}/wordnet.sqlite')
      ..writeAsBytesSync(gzip.decode(gz));
    dictionary = EnglishDictionary.open(db.path);
  }

  Future<void> close() async {
    dictionary.close();
    await pdf.dispose();
    await dir.delete(recursive: true);
  }

  double aspect(int i) => pdf.pages[i].width / pdf.pages[i].height;
}

/// Per-test state: database, prefs and the mounted reader.
class ReaderHarness {
  ReaderHarness(this.fixture, this.db, this.prefs);
  final ReaderFixture fixture;
  final AppDatabase db;
  final SharedPreferences prefs;
  late int docId;
  late PageRenderCache cache;
  late ProviderContainer container;
  Size screen = kScreen;

  /// On-device translation used by the reader (tests change its state).
  FakeTranslator translator = FakeTranslator();
  final pronouncer = FakePronouncer();

  /// Creates the library row for the fixture document.
  Future<LibraryDocument> insertDocument({
    ReadingMode mode = ReadingMode.page,
    PageDirection direction = PageDirection.ltr,
    int lastPage = 0,
  }) async {
    docId = await db.insertDocument(
      DocumentsCompanion.insert(
        contentHash: 'fixture-hash',
        title: 'Fixture',
        originalName: 'doc.pdf',
        filePath: 'doc.pdf',
        fileSize: 1,
        pageCount: kFixturePages.length,
        importedAt: DateTime(2026),
        lastPage: Value(lastPage),
        readingMode: Value(mode.index),
        direction: Value(direction.index),
      ),
    );
    return LibraryDocument.fromRow((await db.documentById(docId))!);
  }

  Future<void> pump(
    WidgetTester tester,
    LibraryDocument doc, {
    Duration palmGrace = Duration.zero,
    Size? size,
  }) async {
    screen = size ?? kScreen;
    tester.view.physicalSize = screen * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    cache = PageRenderCache(fixture.pdf);
    addTearDown(cache.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
          appStorageProvider.overrideWithValue(AppStorage(fixture.dir)),
          wordTranslatorProvider.overrideWithValue(translator),
          pronouncerProvider.overrideWithValue(pronouncer),
          englishDictionaryProvider.overrideWith(
            (ref) async => fixture.dictionary,
          ),
          pointerPolicyProvider.overrideWith((ref) {
            final policy = PointerPolicy(
              palmGrace: palmGrace,
              // Fake-async time, so tester.pump() advances the palm grace.
              clock: () => tester.binding.clock.now(),
              allowFingerDrawing: ref.read(settingsProvider).allowFingerDrawing,
            );
            ref.listen(settingsProvider, (_, s) {
              policy.allowFingerDrawing = s.allowFingerDrawing;
            });
            return policy;
          }),
        ],
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: ReaderView(
            initialDocument: doc,
            pdf: fixture.pdf,
            cache: cache,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderView)),
    );
  }

  /// Screen rect of page [i] in page mode (fitted and centred, un-zoomed).
  Rect pageRect(int i) {
    final s = fitPageSize(screen, fixture.aspect(i));
    return Rect.fromLTWH(
      (screen.width - s.width) / 2,
      (screen.height - s.height) / 2,
      s.width,
      s.height,
    );
  }

  /// Screen rect of page [i] in continuous mode with the column scrolled to
  /// [scrollTop] (content pixels from the top).
  Rect continuousRect(int i, {double scrollTop = 0}) {
    final layout = ContinuousLayout(
      [for (var p = 0; p < kFixturePages.length; p++) fixture.aspect(p)],
      screen,
      PageFitMode.page,
    );
    return layout.pageRects[i].shift(Offset(0, -scrollTop));
  }

  Offset onPage(int i, double x, double y) {
    final r = pageRect(i);
    return r.topLeft + Offset(x * r.width, y * r.height);
  }
}

Future<void> stylusLine(
  WidgetTester tester,
  Offset from,
  Offset to, {
  PointerDeviceKind kind = PointerDeviceKind.stylus,
  int buttons = kPrimaryButton,
}) async {
  final g = await tester.createGesture(kind: kind, buttons: buttons);
  await g.down(from);
  for (var i = 1; i <= 10; i++) {
    await g.moveTo(Offset.lerp(from, to, i / 10)!);
    await tester.pump(const Duration(milliseconds: 8));
  }
  await g.up();
  await tester.pump();
}

int _gesturePointer = 100;

/// A one-finger drag with real intermediate moves and timestamps (TestGesture
/// defaults every timestamp to zero, which makes the release velocity 0).
Future<void> fingerDrag(
  WidgetTester tester,
  Offset from,
  Offset delta, {
  int steps = 12,
}) async {
  final g = await tester.createGesture(
    kind: PointerDeviceKind.touch,
    pointer: _gesturePointer++,
  );
  var t = const Duration(seconds: 1);
  const step = Duration(milliseconds: 8);
  await g.down(from, timeStamp: t);
  for (var i = 1; i <= steps; i++) {
    t += step;
    await g.moveTo(from + delta * (i / steps), timeStamp: t);
    await tester.pump(step);
  }
  await g.up(timeStamp: t + step);
}

Future<void> pinch(
  WidgetTester tester,
  Offset center,
  double fromHalfSpan,
  double toHalfSpan,
) async {
  final a = await tester.createGesture(
    kind: PointerDeviceKind.touch,
    pointer: 21,
  );
  final b = await tester.createGesture(
    kind: PointerDeviceKind.touch,
    pointer: 22,
  );
  await a.down(center - Offset(fromHalfSpan, 0));
  await b.down(center + Offset(fromHalfSpan, 0));
  await tester.pump();
  for (var i = 1; i <= 10; i++) {
    final h = fromHalfSpan + (toHalfSpan - fromHalfSpan) * i / 10;
    await a.moveTo(center - Offset(h, 0));
    await b.moveTo(center + Offset(h, 0));
    await tester.pump(const Duration(milliseconds: 8));
  }
  await a.up();
  await b.up();
  await tester.pump();
}

Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}
