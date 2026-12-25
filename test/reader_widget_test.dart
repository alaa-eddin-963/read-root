import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/features/annotation/data/annotation_providers.dart';
import 'package:read_root/features/annotation/data/annotation_repository.dart';
import 'package:read_root/features/annotation/input/pointer_policy.dart';
import 'package:read_root/features/annotation/painter/stroke_painter.dart';
import 'package:read_root/features/annotation/presentation/tool_state.dart';
import 'package:read_root/features/dictionary/presentation/word_card.dart';
import 'package:read_root/features/library/domain/document.dart';
import 'package:read_root/features/notes/presentation/notes_layer.dart';
import 'package:read_root/features/pdf/page_text_cache.dart';
import 'package:read_root/features/reading_progress/data/reading_providers.dart';
import 'package:read_root/features/reading_progress/domain/reading_day.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/features/vocabulary/presentation/saved_words_layer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_translator.dart';
import 'helpers/reader_harness.dart';

final fixture = ReaderFixture();
late ReaderHarness h;

PageKey key(int page) => (doc: h.docId, page: page);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUpAll(() => fixture.open());
  tearDownAll(() => fixture.close());

  setUp(() async {
    // Test coordinates assume the whole page is on screen.
    SharedPreferences.setMockInitialValues({'fitMode': PageFitMode.page.index});
    final prefs = await SharedPreferences.getInstance();
    h = ReaderHarness(fixture, AppDatabase(NativeDatabase.memory()), prefs);
  });
  tearDown(() => h.db.close());

  Future<void> pumpReader(
    WidgetTester tester, {
    ReadingMode mode = ReadingMode.page,
    PageDirection direction = PageDirection.ltr,
    int page = 0,
    Duration palmGrace = Duration.zero,
  }) async {
    final doc = await tester.runAsync(
      () => h.insertDocument(mode: mode, direction: direction, lastPage: page),
    );
    await h.pump(tester, doc!, palmGrace: palmGrace);
  }

  List<dynamic> strokes(int page) =>
      h.container.read(pageAnnotationsProvider(key(page))).strokes;

  testWidgets('stylus writes on the page in normalised coordinates and does '
      'not turn the page', (tester) async {
    await pumpReader(tester);
    expect(find.text('1 من 3'), findsOneWidget);

    await stylusLine(tester, h.onPage(0, 0.2, 0.4), h.onPage(0, 0.6, 0.4));

    expect(find.text('1 من 3'), findsOneWidget, reason: 'page unchanged');
    final s = h.container.read(pageAnnotationsProvider(key(0))).strokes.single;
    expect(s.points.first.x, closeTo(0.2, 0.005));
    expect(s.points.first.y, closeTo(0.4, 0.005));
    expect(s.points.last.x, closeTo(0.6, 0.005));
    await unmount(tester);
  });

  testWidgets('a mouse may draw (emulator) but never turns the page', (
    tester,
  ) async {
    await pumpReader(tester);
    await stylusLine(
      tester,
      h.onPage(0, 0.8, 0.5),
      h.onPage(0, 0.1, 0.5),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('1 من 3'), findsOneWidget);
    expect(strokes(0), hasLength(1));
    await unmount(tester);
  });

  testWidgets('different page sizes: ink on a landscape page is normalised '
      'to that page', (tester) async {
    await pumpReader(tester, page: 1);
    expect(find.text('2 من 3'), findsOneWidget);
    final r = h.pageRect(1);
    expect(r.width / r.height, closeTo(842 / 595, 0.01));
    await stylusLine(tester, h.onPage(1, 0.1, 0.5), h.onPage(1, 0.9, 0.5));
    final s = h.container.read(pageAnnotationsProvider(key(1))).strokes.single;
    expect(s.points.first.x, closeTo(0.1, 0.005));
    expect(s.points.first.y, closeTo(0.5, 0.005));
    expect(s.points.last.x, closeTo(0.9, 0.005));
    await unmount(tester);
  });

  group('page turning', () {
    double pixels(WidgetTester tester) => tester
        .widget<PageView>(find.byType(PageView))
        .controller!
        .position
        .pixels;

    testWidgets('LTR: swiping right-to-left goes to the next page and does '
        'not draw', (tester) async {
      await pumpReader(tester);
      await fingerDrag(tester, const Offset(900, 400), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('2 من 3'), findsOneWidget);
      expect(strokes(0), isEmpty);
      expect(strokes(1), isEmpty);
      await unmount(tester);
    });

    testWidgets('RTL: swiping left-to-right goes to the next page', (
      tester,
    ) async {
      await pumpReader(tester, direction: PageDirection.rtl);
      await fingerDrag(tester, const Offset(300, 400), const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(find.text('2 من 3'), findsOneWidget);
      // And the other way goes back.
      await fingerDrag(tester, const Offset(900, 400), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('1 من 3'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the page follows the finger from the first pixel '
        '(no jump after the touch slop)', (tester) async {
      await pumpReader(tester);
      final start = pixels(tester);
      final g = await tester.startGesture(const Offset(800, 400));
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(Offset(800.0 - i * 10, 400));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(pixels(tester) - start, closeTo(100, 0.5));
      await g.up();
      await tester.pumpAndSettle();
      expect(
        find.text('1 من 3'),
        findsOneWidget,
        reason: 'short drag snaps back',
      );
      await unmount(tester);
    });

    testWidgets(
      'stylus strokes never turn the page, even long horizontal ones',
      (tester) async {
        await pumpReader(tester);
        await stylusLine(
          tester,
          h.onPage(0, 0.95, 0.5),
          h.onPage(0, 0.02, 0.5),
        );
        await tester.pumpAndSettle();
        expect(find.text('1 من 3'), findsOneWidget);
        expect(pixels(tester), 0);
        await unmount(tester);
      },
    );

    testWidgets('book transition: the lower page stays put while the next one '
        'slides over it', (tester) async {
      await pumpReader(tester);
      final before = tester.getCenter(find.byKey(const ValueKey(0)));
      final g = await tester.startGesture(const Offset(1000, 400));
      for (var i = 1; i <= 20; i++) {
        await g.moveTo(Offset(1000.0 - i * 10, 400));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final current = tester.getCenter(find.byKey(const ValueKey(0)));
      final next = tester.getCenter(find.byKey(const ValueKey(1)));
      expect((current - before).distance, lessThan(1), reason: 'page 1 static');
      expect(next.dx, closeTo(before.dx + kScreen.width - 200, 1));
      await g.up();
      await tester.pumpAndSettle();
      await unmount(tester);
    });

    testWidgets('slide transition: both pages move with the finger', (
      tester,
    ) async {
      await h.prefs.setInt('pageTransition', PageTransitionStyle.slide.index);
      await pumpReader(tester);
      final before = tester.getCenter(find.byKey(const ValueKey(0)));
      final g = await tester.startGesture(const Offset(1000, 400));
      for (var i = 1; i <= 20; i++) {
        await g.moveTo(Offset(1000.0 - i * 10, 400));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final current = tester.getCenter(find.byKey(const ValueKey(0)));
      expect(current.dx - before.dx, closeTo(-200, 1));
      await g.up();
      await tester.pumpAndSettle();
      await unmount(tester);
    });

    testWidgets('finger swipe is ignored while the pen is on the screen '
        '(palm rejection)', (tester) async {
      await pumpReader(tester, palmGrace: const Duration(milliseconds: 700));
      final pen = await tester.createGesture(kind: PointerDeviceKind.stylus);
      await pen.down(h.onPage(0, 0.3, 0.5));
      await tester.pump();
      // A palm drags across the screen while the pen is down.
      await fingerDrag(tester, const Offset(1000, 600), const Offset(-700, 0));
      await tester.pump(const Duration(milliseconds: 50));
      await pen.moveTo(h.onPage(0, 0.5, 0.5));
      await pen.up();
      await tester.pumpAndSettle();
      expect(find.text('1 من 3'), findsOneWidget);
      expect(strokes(0), hasLength(1), reason: 'the pen stroke survives');
      // Within the grace period a finger still cannot navigate…
      await fingerDrag(tester, const Offset(1000, 400), const Offset(-700, 0));
      await tester.pumpAndSettle();
      expect(find.text('1 من 3'), findsOneWidget);
      // …afterwards it can.
      await tester.pump(const Duration(seconds: 1));
      await fingerDrag(tester, const Offset(1000, 400), const Offset(-700, 0));
      await tester.pumpAndSettle();
      expect(find.text('2 من 3'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('on a zoomed page, dragging on past the edge turns the page', (
      tester,
    ) async {
      await pumpReader(tester);
      await pinch(tester, h.onPage(0, 0.5, 0.5), 40, 120);
      await tester.pumpAndSettle();
      final g = await tester.startGesture(const Offset(1000, 400));
      for (var i = 1; i <= 40; i++) {
        await g.moveTo(Offset(1000.0 - i * 25, 400));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(find.text('2 من 3'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('on a zoomed page, a vertical pan with sideways wobble does '
        'not turn the page', (tester) async {
      await pumpReader(tester);
      await pinch(tester, h.onPage(0, 0.5, 0.5), 40, 120);
      await tester.pumpAndSettle();
      final g = await tester.startGesture(const Offset(640, 200));
      for (var i = 1; i <= 30; i++) {
        await g.moveTo(
          Offset(640.0 + (i.isEven ? 6 : -6) - i * 1.5, 200.0 + i * 15),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(find.text('1 من 3'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('last page is stored once the page has settled', (
      tester,
    ) async {
      await pumpReader(tester);
      await tester.tap(find.byTooltip('الصفحة التالية'));
      await tester.pumpAndSettle();
      expect(find.text('2 من 3'), findsOneWidget);
      final row = await tester.runAsync(() => h.db.documentById(h.docId));
      expect(row!.lastPage, 1);
      await unmount(tester);
    });
  });

  testWidgets('pinch-zoom then write: ink lands at the right page position', (
    tester,
  ) async {
    await pumpReader(tester);
    final center = h.onPage(0, 0.5, 0.5);
    await pinch(tester, center, 40, 120); // 3x around the page centre
    await tester.pumpAndSettle();
    expect(find.text('1 من 3'), findsOneWidget);

    // At 3x, 30 screen px are 10 un-zoomed px.
    final dx = 30 / h.pageRect(0).width / 3;
    await stylusLine(tester, center, center + const Offset(30, 0));
    final s = h.container.read(pageAnnotationsProvider(key(0))).strokes.single;
    expect(s.points.first.x, closeTo(0.5, 0.004));
    expect(s.points.first.y, closeTo(0.5, 0.004));
    expect(s.points.last.x - s.points.first.x, closeTo(dx, 0.004));
    await unmount(tester);
  });

  testWidgets('rotation: existing ink keeps its page position and new ink is '
      'normalised against the new page box', (tester) async {
    await pumpReader(tester);
    await stylusLine(tester, h.onPage(0, 0.2, 0.4), h.onPage(0, 0.6, 0.4));
    final before = h.container
        .read(pageAnnotationsProvider(key(0)))
        .strokes
        .single;

    const portrait = Size(800, 1280);
    h.screen = portrait;
    tester.view.physicalSize = portrait * 2;
    await tester.pumpAndSettle();
    expect(
      identical(
        h.container.read(pageAnnotationsProvider(key(0))).strokes.single,
        before,
      ),
      isTrue,
      reason: 'stored data is resolution independent; nothing is rewritten',
    );
    await stylusLine(tester, h.onPage(0, 0.2, 0.5), h.onPage(0, 0.6, 0.5));
    final s = h.container.read(pageAnnotationsProvider(key(0))).strokes.last;
    expect(s.points.first.x, closeTo(0.2, 0.005));
    expect(s.points.first.y, closeTo(0.5, 0.005));
    await unmount(tester);
  });

  testWidgets('write, close, reopen: ink restored at the same place', (
    tester,
  ) async {
    await pumpReader(tester, page: 1);
    await stylusLine(tester, h.onPage(1, 0.25, 0.3), h.onPage(1, 0.75, 0.3));
    h.container.read(toolProvider.notifier).select(Tool.highlighter);
    await stylusLine(tester, h.onPage(1, 0.2, 0.6), h.onPage(1, 0.8, 0.6));
    final before = h.container.read(pageAnnotationsProvider(key(1))).strokes;
    expect(before, hasLength(2));
    await unmount(tester); // leaving the reader flushes the write-behind queue
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );

    final stored = await tester.runAsync(
      () => AnnotationRepository(h.db).load(key(1)),
    );
    expect(stored, hasLength(2));

    // Fresh ProviderScope on the same database: "reopen the app".
    final doc = await tester.runAsync(() async {
      final row = await h.db.documentById(h.docId);
      return LibraryDocument.fromRow(row!);
    });
    expect(doc!.lastPage, 1, reason: 'last position remembered');
    await h.pump(tester, doc);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    final after = h.container.read(pageAnnotationsProvider(key(1))).strokes;
    expect(after.map((s) => s.id), before.map((s) => s.id));
    for (var i = 0; i < after.length; i++) {
      expect(after[i].type, before[i].type);
      expect(after[i].points.length, before[i].points.length);
      expect(after[i].points.first.x, closeTo(before[i].points.first.x, 1e-6));
      expect(after[i].points.first.y, closeTo(before[i].points.first.y, 1e-6));
    }
    await unmount(tester);
  });

  testWidgets('lasso selects a stroke and moves it; undo restores it; delete', (
    tester,
  ) async {
    await pumpReader(tester);
    await stylusLine(tester, h.onPage(0, 0.3, 0.4), h.onPage(0, 0.5, 0.4));
    h.container.read(toolProvider.notifier).select(Tool.lasso);
    await tester.pump();

    final g = await tester.createGesture(kind: PointerDeviceKind.stylus);
    await g.down(h.onPage(0, 0.25, 0.35));
    for (final p in [(0.55, 0.35), (0.55, 0.45), (0.25, 0.45), (0.25, 0.36)]) {
      await g.moveTo(h.onPage(0, p.$1, p.$2));
      await tester.pump();
    }
    await g.up();
    await tester.pump();
    expect(h.container.read(lassoSelectionProvider)?.ids, hasLength(1));
    expect(find.byTooltip('حذف المحدد'), findsOneWidget);

    final m = await tester.createGesture(kind: PointerDeviceKind.stylus);
    await m.down(h.onPage(0, 0.4, 0.4));
    await m.moveTo(h.onPage(0, 0.45, 0.4));
    await m.moveTo(h.onPage(0, 0.5, 0.4));
    await m.up();
    await tester.pump();
    final moved = h.container
        .read(pageAnnotationsProvider(key(0)))
        .strokes
        .single;
    expect(moved.points.first.x, closeTo(0.4, 0.005));

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    final restored = h.container
        .read(pageAnnotationsProvider(key(0)))
        .strokes
        .single;
    expect(restored.points.first.x, closeTo(0.3, 0.005));

    await tester.tap(find.byTooltip('حذف المحدد'));
    await tester.pump();
    expect(strokes(0), isEmpty);
    await unmount(tester);
  });

  testWidgets('toolbar undo / redo, S Pen eraser end and side button erase', (
    tester,
  ) async {
    await pumpReader(tester);
    await stylusLine(tester, h.onPage(0, 0.2, 0.4), h.onPage(0, 0.6, 0.4));
    expect(strokes(0), hasLength(1));

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    expect(strokes(0), isEmpty);
    await tester.tap(find.byTooltip('إعادة'));
    await tester.pump();
    expect(strokes(0), hasLength(1));

    // Eraser end (inverted stylus) erases although the pen tool is active.
    await stylusLine(
      tester,
      h.onPage(0, 0.4, 0.35),
      h.onPage(0, 0.4, 0.45),
      kind: PointerDeviceKind.invertedStylus,
    );
    expect(strokes(0), hasLength(2), reason: 'partial eraser splits the line');

    // Side button held: erases too.
    await stylusLine(
      tester,
      // Between two sample points of the line, so both sides survive.
      h.onPage(0, 0.3, 0.35),
      h.onPage(0, 0.3, 0.45),
      buttons: kPrimaryButton | kPrimaryStylusButton,
    );
    expect(strokes(0), hasLength(3));

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    expect(strokes(0), hasLength(1));
    await unmount(tester);
  });

  testWidgets('a pointer-cancel (palm detected by Android) discards the '
      'unfinished stroke', (tester) async {
    await pumpReader(tester);
    final g = await tester.createGesture(kind: PointerDeviceKind.stylus);
    await g.down(h.onPage(0, 0.2, 0.4));
    await g.moveTo(h.onPage(0, 0.4, 0.4));
    await tester.pump();
    await g.cancel();
    await tester.pump();
    expect(strokes(0), isEmpty);
    await unmount(tester);
  });

  testWidgets('finger drawing (opt-in): one finger draws, two fingers zoom '
      'and cancel the stroke in progress', (tester) async {
    await h.prefs.setBool('fingerDrawing', true);
    await pumpReader(tester);
    await stylusLine(
      tester,
      h.onPage(0, 0.2, 0.4),
      h.onPage(0, 0.6, 0.4),
      kind: PointerDeviceKind.touch,
    );
    expect(strokes(0), hasLength(1));
    expect(find.text('1 من 3'), findsOneWidget, reason: 'no page turn');

    final a = await tester.createGesture(
      kind: PointerDeviceKind.touch,
      pointer: 31,
    );
    await a.down(h.onPage(0, 0.3, 0.6));
    await a.moveTo(h.onPage(0, 0.35, 0.6));
    await tester.pump();
    final b = await tester.createGesture(
      kind: PointerDeviceKind.touch,
      pointer: 32,
    );
    await b.down(h.onPage(0, 0.6, 0.6));
    await a.moveTo(h.onPage(0, 0.2, 0.6));
    await b.moveTo(h.onPage(0, 0.8, 0.6));
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(strokes(0), hasLength(1), reason: 'second finger cancelled the ink');
    await unmount(tester);
  });

  group('continuous mode', () {
    testWidgets('stylus writes on each page with that page\'s own size; a '
        'finger scrolls; the stylus never scrolls', (tester) async {
      await pumpReader(tester, mode: ReadingMode.continuous);
      expect(find.byType(PageView), findsNothing);
      Rect rectOf(int i) => tester.getRect(find.byKey(ValueKey(i)));

      final r0 = rectOf(0);
      expect(r0.width / r0.height, closeTo(612 / 792, 0.01));
      Offset on(Rect r, double x, double y) =>
          r.topLeft + Offset(x * r.width, y * r.height);
      await stylusLine(tester, on(r0, 0.2, 0.5), on(r0, 0.7, 0.5));
      final s = h.container
          .read(pageAnnotationsProvider(key(0)))
          .strokes
          .single;
      expect(s.points.first.x, closeTo(0.2, 0.005));
      expect(s.points.first.y, closeTo(0.5, 0.005));
      expect(rectOf(0), r0, reason: 'stylus did not scroll');

      // A long stylus drag downwards does not scroll either.
      await stylusLine(tester, on(r0, 0.5, 0.3), on(r0, 0.5, 0.7));
      expect(rectOf(0), r0);

      // Finger scroll: hold still before lifting, so there is no fling.
      final g = await tester.createGesture(kind: PointerDeviceKind.touch);
      await g.down(const Offset(640, 700));
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(Offset(640, 700 - i * 50.0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      for (var i = 0; i < 8; i++) {
        await g.moveTo(const Offset(640, 200));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(rectOf(0).top, closeTo(r0.top - 500, 1));
      expect(find.text('2 من 3'), findsOneWidget);

      final r1 = rectOf(1);
      expect(r1.width / r1.height, closeTo(842 / 595, 0.01));
      await stylusLine(tester, on(r1, 0.1, 0.5), on(r1, 0.9, 0.5));
      final s1 = h.container
          .read(pageAnnotationsProvider(key(1)))
          .strokes
          .single;
      expect(s1.points.first.x, closeTo(0.1, 0.005));
      expect(s1.points.first.y, closeTo(0.5, 0.005));
      expect(s1.points.last.x, closeTo(0.9, 0.005));
      await unmount(tester);
    });

    testWidgets('pinch-zoom then write in continuous mode', (tester) async {
      await pumpReader(tester, mode: ReadingMode.continuous);
      final r0 = tester.getRect(find.byKey(const ValueKey(0)));
      final c = r0.topLeft + Offset(r0.width * 0.5, r0.height * 0.5);
      await pinch(tester, c, 40, 80); // 2x
      await tester.pumpAndSettle();
      final z = tester.getRect(find.byKey(const ValueKey(0)));
      expect(z.width, closeTo(r0.width * 2, 2));
      final p = z.topLeft + Offset(z.width * 0.3, z.height * 0.45);
      await stylusLine(tester, p, p + const Offset(40, 0));
      final s = h.container
          .read(pageAnnotationsProvider(key(0)))
          .strokes
          .single;
      expect(s.points.first.x, closeTo(0.3, 0.005));
      expect(s.points.first.y, closeTo(0.45, 0.005));
      expect(s.points.last.x - s.points.first.x, closeTo(40 / z.width, 0.004));
      await unmount(tester);
    });

    testWidgets('switching reading mode keeps the page and the ink', (
      tester,
    ) async {
      await pumpReader(tester, page: 2);
      await stylusLine(tester, h.onPage(2, 0.2, 0.4), h.onPage(2, 0.6, 0.4));
      await tester.tap(find.byTooltip('طريقة العرض'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تمرير متصل'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(640, 50)); // close the sheet
      await tester.pumpAndSettle();
      expect(find.byType(PageView), findsNothing);
      expect(find.text('3 من 3'), findsOneWidget);
      expect(strokes(2), hasLength(1));
      final row = await tester.runAsync(() => h.db.documentById(h.docId));
      expect(row!.readingMode, ReadingMode.continuous.index);
      await unmount(tester);
    });
  });

  testWidgets('reading progress: a page shown for 20 s counts; pages swiped '
      'past quickly do not; writing is unaffected', (tester) async {
    await pumpReader(tester);
    final today = dayKey(DateTime.now());
    Future<Set<(int, int)>> read() async => (await tester.runAsync(
      () => h.db.pageReadsOn(today),
    ))!.map((r) => (r.documentId, r.pageIndex)).toSet();

    await tester.pump(const Duration(seconds: 21));
    await tester.runAsync(() => h.container.read(readingTrackerProvider).idle);
    expect(await read(), {(h.docId, 0)});

    // Flick through page 2 quickly, then rest on page 3.
    for (var i = 0; i < 2; i++) {
      await fingerDrag(tester, const Offset(1000, 400), const Offset(-700, 0));
      await tester.pumpAndSettle();
    }
    expect(find.text('3 من 3'), findsOneWidget);
    await tester.pump(const Duration(seconds: 21));
    await tester.runAsync(() => h.container.read(readingTrackerProvider).idle);
    expect(await read(), {(h.docId, 0), (h.docId, 2)});

    await stylusLine(tester, h.onPage(2, 0.2, 0.4), h.onPage(2, 0.6, 0.4));
    expect(strokes(2), hasLength(1));
    await unmount(tester);
  });

  group('temporary marker (تحديد حر)', () {
    List<TempMark> marks(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<OverlayPainter>()
        .expand((p) => p.model.marks)
        .toList();

    testWidgets('marks stay 5 s, fade out, and are never saved', (
      tester,
    ) async {
      await pumpReader(tester);
      h.container.read(toolProvider.notifier).select(Tool.marker);
      await tester.pump();
      await stylusLine(tester, h.onPage(0, 0.2, 0.4), h.onPage(0, 0.6, 0.4));

      expect(marks(tester), hasLength(1));
      expect(marks(tester).single.opacity, 1);
      expect(strokes(0), isEmpty, reason: 'not part of the saved annotations');
      expect(
        h.container.read(pageAnnotationsProvider(key(0))).canUndo,
        isFalse,
        reason: 'not part of undo history',
      );

      await tester.pump(const Duration(milliseconds: 4900));
      expect(marks(tester).single.opacity, 1, reason: 'fully visible for 5 s');
      await tester.pump(const Duration(milliseconds: 200)); // timer fires
      await tester.pump(const Duration(milliseconds: 300)); // mid-fade
      expect(marks(tester).single.opacity, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(marks(tester), isEmpty);

      await tester.runAsync(
        () => h.container.read(annotationWriteBehindProvider).flush(),
      );
      final stored = await tester.runAsync(
        () => h.db.annotationsForPage(h.docId, 0),
      );
      expect(stored, isEmpty);
      await unmount(tester);
    });

    testWidgets('custom duration, weight and colour; even line', (
      tester,
    ) async {
      await h.prefs.setInt('markerSeconds', 2);
      await h.prefs.setDouble('markerSize', 12);
      await h.prefs.setInt('markerColor', 0xFF1565C0);
      await pumpReader(tester);
      h.container.read(toolProvider.notifier).select(Tool.marker);
      await tester.pump();
      await stylusLine(tester, h.onPage(0, 0.2, 0.4), h.onPage(0, 0.6, 0.4));
      final s = marks(tester).single.stroke;
      expect(s.width, closeTo(0.012, 1e-9));
      expect(s.color, 0xFF1565C0);
      expect(
        s.points.every((p) => p.pressure == kNeutralPressure),
        isTrue,
        reason: 'even line regardless of pen pressure',
      );
      await tester.pump(const Duration(milliseconds: 1900));
      expect(marks(tester), hasLength(1));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(marks(tester), isEmpty);
      await unmount(tester);
    });

    testWidgets('each mark has its own timer; pen ink is unaffected', (
      tester,
    ) async {
      await pumpReader(tester);
      await stylusLine(tester, h.onPage(0, 0.2, 0.3), h.onPage(0, 0.6, 0.3));
      h.container.read(toolProvider.notifier).select(Tool.marker);
      await tester.pump();
      await stylusLine(tester, h.onPage(0, 0.2, 0.4), h.onPage(0, 0.6, 0.4));
      await tester.pump(const Duration(seconds: 3));
      await stylusLine(tester, h.onPage(0, 0.2, 0.6), h.onPage(0, 0.6, 0.6));
      expect(marks(tester), hasLength(2));
      await tester.pump(const Duration(milliseconds: 2100)); // 1st fades
      await tester.pump(const Duration(milliseconds: 700)); // 1st gone
      expect(marks(tester), hasLength(1));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(marks(tester), isEmpty);
      expect(strokes(0), hasLength(1));
      await unmount(tester);
    });
  });

  group('saved words', () {
    /// Screen position of the middle of [word] on page 0 of the fixture.
    Future<Offset> wordOnPage0(WidgetTester tester, String word) async {
      final t = (await tester.runAsync(
        () => PageTextCache(fixture.pdf).get(0),
      ))!;
      final i = t.text.indexOf(word);
      final c = t.charRects[i + 1].center;
      return h.onPage(0, c.dx, c.dy);
    }

    Future<void> letTextLoad(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    List<Rect> underlines(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<SavedWordsPainter>()
        .expand((p) => p.underlines)
        .toList();

    Future<void> pickFirst(WidgetTester tester, {bool finger = false}) async {
      final p = await wordOnPage0(tester, 'First');
      await tester.tap(find.byTooltip('حفظ كلمة'));
      await tester.pump();
      if (finger) {
        await tester.tapAt(p);
      } else {
        final pen = await tester.createGesture(kind: PointerDeviceKind.stylus);
        await pen.down(p);
        await pen.up();
      }
      await letTextLoad(tester);
      await tester.pumpAndSettle();
    }

    Future<void> closeCard(WidgetTester tester) async {
      await tester.tapAt(const Offset(640, 20)); // the dimmed area above
      await tester.pumpAndSettle();
    }

    testWidgets('word tool: a pen tap opens the word card with translation, '
        'definitions and the sentence; one tap saves both meanings; the word '
        'is underlined and no ink is drawn', (tester) async {
      await pumpReader(tester);
      await pickFirst(tester);

      expect(find.byType(WordCard), findsOneWidget);
      expect(find.text('first'), findsOneWidget, reason: 'headword');
      expect(find.text('[ar] first'), findsOneWidget, reason: 'translation');
      expect(find.text('صفة'), findsWidgets, reason: 'adjective meanings');
      expect(find.textContaining('preceding all others'), findsWidgets);
      expect(find.textContaining('page'), findsWidgets, reason: 'the sentence');

      await tester.tap(find.widgetWithText(FilledButton, 'حفظ الكلمة'));
      await letTextLoad(tester);
      await tester.pumpAndSettle();
      expect(find.text('محفوظة'), findsOneWidget);

      final row = await tester.runAsync(
        () => h.db.savedWordByNormalized('first'),
      );
      expect(row!.word, 'first');
      expect(row.meaning, '[ar] first');
      expect(row.definition, contains('preceding all others'));
      expect(row.context, 'First page');
      expect(row.pageIndex, 0);
      expect(row.documentId, h.docId);
      expect(strokes(0), isEmpty, reason: 'the word tool never draws');

      await tester.tap(find.byTooltip('نطق'));
      await tester.pump();
      expect(h.pronouncer.spoken, ['first']);

      await closeCard(tester);
      await letTextLoad(tester);
      expect(underlines(tester), isNotEmpty, reason: 'saved word underlined');
      await unmount(tester);
    });

    testWidgets('first use: offers the language pack once, then translates; '
        'unrelated clipboard text is never offered', (tester) async {
      h.translator = FakeTranslator(arabicInstalled: false);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? {'text': 'an old unrelated message'}
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpReader(tester);
      await pickFirst(tester);
      expect(find.textContaining('حزمة اللغة العربية'), findsOneWidget);
      expect(
        find.textContaining('preceding all others'),
        findsWidgets,
        reason: 'definitions work offline without the pack',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'تنزيل'));
      await letTextLoad(tester);
      await tester.pumpAndSettle();
      expect(h.translator.downloads, 1);
      expect(find.text('[ar] first'), findsOneWidget);
      expect(find.textContaining('an old unrelated'), findsNothing);
      await closeCard(tester);
      await unmount(tester);
    });

    testWidgets('edit sheet: your own meaning is never overwritten; sentence '
        'translation can be kept in the note', (tester) async {
      await pumpReader(tester);
      await pickFirst(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'حفظ الكلمة'));
      await letTextLoad(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'تعديل'));
      await letTextLoad(tester);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, '[ar] first'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              (w.controller?.text.contains('preceding') ?? false),
        ),
        findsOneWidget,
        reason: 'definition field filled',
      );
      await tester.enterText(
        find.widgetWithText(TextField, '[ar] first'),
        'my own',
      );
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'first'), 'firsts');
      await tester.pump(const Duration(seconds: 1));
      await letTextLoad(tester);
      expect(find.widgetWithText(TextField, 'my own'), findsOneWidget);

      await tester.tap(find.text('ترجمة الجملة'));
      await letTextLoad(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('[ar] First page'), findsOneWidget);
      await tester.tap(find.byTooltip('حفظ في الملاحظة'));
      await tester.pump();
      expect(find.widgetWithText(TextField, '[ar] First page'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'إلغاء'));
      await tester.pumpAndSettle();
      await unmount(tester);
    });

    testWidgets('word tool: a finger tap picks a word and does not toggle the '
        'bars; a finger swipe still turns the page', (tester) async {
      await pumpReader(tester);
      await pickFirst(tester, finger: true);
      expect(find.byType(WordCard), findsOneWidget);
      expect(find.text('first'), findsOneWidget);
      await closeCard(tester);
      expect(
        find.byTooltip('الصفحة التالية'),
        findsOneWidget,
        reason: 'bars stay',
      );

      await fingerDrag(tester, const Offset(1000, 400), const Offset(-700, 0));
      await tester.pumpAndSettle();
      expect(find.text('2 من 3'), findsOneWidget);
      await unmount(tester);
    });
  });

  testWidgets('rainbow temporary marker: pick it in the colour panel; the '
      'mark uses the rainbow and still fades away', (tester) async {
    await pumpReader(tester);
    h.container.read(toolProvider.notifier).select(Tool.marker);
    await tester.pump();
    await tester.tap(find.byTooltip('اللون'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('ألوان قوس قزح'));
    await tester.pumpAndSettle();
    expect(h.container.read(settingsProvider).markerColor, kRainbowColor);

    await stylusLine(tester, h.onPage(0, 0.2, 0.4), h.onPage(0, 0.7, 0.45));
    final marks = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<OverlayPainter>()
        .expand((p) => p.model.marks)
        .toList();
    expect(marks.single.stroke.color, kRainbowColor);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(strokes(0), isEmpty, reason: 'never saved');
    await unmount(tester);
  });

  testWidgets('phone width: reader chrome lays out without overflow', (
    tester,
  ) async {
    final doc = await tester.runAsync(() => h.insertDocument());
    await h.pump(tester, doc!, size: const Size(390, 844));
    expect(tester.takeException(), isNull);
    expect(find.text('1 من 3'), findsOneWidget);
    await stylusLine(tester, h.onPage(0, 0.2, 0.4), h.onPage(0, 0.6, 0.4));
    expect(strokes(0), hasLength(1));
    await unmount(tester);
  });

  testWidgets('every visible toolbar control does something', (tester) async {
    await pumpReader(tester);
    for (final tip in [
      'قراءة فقط',
      'قلم',
      'قلم تظليل',
      'ممحاة',
      'تحديد حر (يختفي تلقائياً)',
      'تحديد ونقل',
      'حفظ كلمة',
    ]) {
      expect(find.byTooltip(tip), findsOneWidget, reason: tip);
    }
    await tester.tap(find.byTooltip('قلم تظليل'));
    await tester.pump();
    expect(h.container.read(toolProvider).tool, Tool.highlighter);
    await tester.tap(find.byTooltip('اللون'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('السماكة'));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsWidgets);

    await tester.tap(find.byTooltip('قراءة فقط'));
    await tester.pump();
    await stylusLine(tester, h.onPage(0, 0.2, 0.4), h.onPage(0, 0.6, 0.4));
    expect(strokes(0), isEmpty, reason: 'read-only tool does not draw');

    await tester.tap(find.byTooltip('قلم'));
    await tester.pump();
    await stylusLine(tester, h.onPage(0, 0.2, 0.4), h.onPage(0, 0.6, 0.4));
    expect(strokes(0), hasLength(1));

    await tester.tap(find.byTooltip('إخفاء الكتابة'));
    await tester.pump();
    expect(h.container.read(settingsProvider).annotationsVisible, isFalse);
    await tester.tap(find.byTooltip('إظهار الكتابة'));
    await tester.pump();

    await tester.tap(find.byTooltip('مسح كتابة الصفحة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مسح'));
    await tester.pumpAndSettle();
    expect(strokes(0), isEmpty);
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    expect(strokes(0), hasLength(1), reason: 'clear page is undoable');

    await tester.tap(find.byTooltip('إخفاء الأدوات'));
    await tester.pump();
    expect(find.byTooltip('تراجع'), findsNothing);
    await tester.tap(find.byTooltip('إظهار الأدوات'));
    await tester.pump();
    expect(find.byTooltip('تراجع'), findsOneWidget);
    await unmount(tester);
  });

  group('notes', () {
    Future<PageText> page0Text(WidgetTester tester) async =>
        (await tester.runAsync(() => PageTextCache(fixture.pdf).get(0)))!;

    Future<void> letTextLoad(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('note tool: running the pen over text opens a card with the '
        'quote; typed text is saved with the passage; the margin icon opens '
        'it again; no ink is drawn on the page', (tester) async {
      await pumpReader(tester);
      final t = await page0Text(tester);
      final a = t.charRects[t.text.indexOf('First') + 1].center;
      final b = t.charRects[t.text.indexOf('page') + 2].center;

      await tester.tap(find.byTooltip('ملاحظة على جملة أو كلمة'));
      await tester.pump();
      await stylusLine(
        tester,
        h.onPage(0, a.dx, a.dy),
        h.onPage(0, b.dx, b.dy),
      );
      await letTextLoad(tester);
      await tester.pumpAndSettle();

      expect(find.text('ملاحظة جديدة'), findsOneWidget);
      expect(find.text('First page'), findsOneWidget, reason: 'the quote');
      await tester.enterText(find.byType(TextField), 'remember this');
      await tester.tap(find.widgetWithText(FilledButton, 'تم'));
      await tester.pumpAndSettle();
      await letTextLoad(tester);
      await tester.pumpAndSettle();

      final rows = await tester.runAsync(() => h.db.notesForDocument(h.docId));
      expect(rows, hasLength(1));
      expect(rows!.single.quote, 'First page');
      expect(rows.single.body, 'remember this');
      expect(rows.single.pageIndex, 0);
      expect(strokes(0), isEmpty, reason: 'the note tool never draws');

      // The margin icon opens the saved note.
      final icon = find.descendant(
        of: find.byType(NotesLayer),
        matching: find.byType(GestureDetector),
      );
      expect(icon, findsOneWidget);
      await tester.tap(icon);
      await tester.pumpAndSettle();
      expect(find.text('ملاحظة'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'remember this'), findsOneWidget);

      // Delete it from the card.
      await tester.tap(find.byTooltip('حذف الملاحظة'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'حذف'));
      await tester.pumpAndSettle();
      await letTextLoad(tester);
      final after = await tester.runAsync(() => h.db.notesForDocument(h.docId));
      expect(after, isEmpty);
      await unmount(tester);
    });

    testWidgets('a new note closed empty is not kept', (tester) async {
      await pumpReader(tester);
      final t = await page0Text(tester);
      final a = t.charRects[t.text.indexOf('First') + 1].center;
      h.container.read(toolProvider.notifier).select(Tool.note);
      await tester.pump();
      final pen = await tester.createGesture(kind: PointerDeviceKind.stylus);
      await pen.down(h.onPage(0, a.dx, a.dy));
      await pen.up();
      await letTextLoad(tester);
      await tester.pumpAndSettle();
      expect(find.text('ملاحظة جديدة'), findsOneWidget);
      expect(find.text('First'), findsOneWidget, reason: 'a tap picks a word');
      await tester.tap(find.widgetWithText(FilledButton, 'تم'));
      await tester.pumpAndSettle();
      await letTextLoad(tester);
      final rows = await tester.runAsync(() => h.db.notesForDocument(h.docId));
      expect(rows, isEmpty);
      await unmount(tester);
    });
  });
}
