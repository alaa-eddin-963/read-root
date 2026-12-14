import 'dart:io';
import 'dart:ui';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/core/utils/page_transform.dart';
import 'package:read_root/features/annotation/data/annotation_providers.dart';
import 'package:read_root/features/annotation/data/annotation_repository.dart';
import 'package:read_root/features/annotation/domain/stroke.dart';
import 'package:read_root/features/export/annotation_backup.dart';
import 'package:read_root/features/export/export_service.dart';
import 'package:read_root/features/library/domain/document.dart';
import 'package:read_root/features/pdf/page_render_cache.dart';
import 'package:read_root/features/reader/presentation/continuous_layout.dart';
import 'package:read_root/features/reader/search/text_search.dart';
import 'package:read_root/features/settings/data/app_settings.dart';

import 'helpers/pdf_fixtures.dart';

Stroke s(String id, {double x = 0.2, int seq = 1}) {
  final t = DateTime.utc(2026, 3, 4, 5, 6, 7);
  return Stroke(
    id: id,
    type: StrokeType.pen,
    color: 0xFF1565C0,
    width: 0.004,
    points: [StrokePoint(x, 0.3, 0.25), StrokePoint(x + 0.1, 0.35, 0.75)],
    createdAt: t,
    updatedAt: t,
    seq: seq,
  );
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;

  setUpAll(() async {
    await pdfrxInitialize();
    dir = await Directory.systemTemp.createTemp('features');
  });
  tearDownAll(() => dir.delete(recursive: true));

  group('text search', () {
    test('folding: case, Arabic diacritics, tatweel and alef variants; '
        'ranges map back to the original text', () {
      expect(findMatches('Hello WORLD hello', 'hello'), [(0, 5), (12, 17)]);
      const ar = 'قال: الإِسْلَامُ دينٌ';
      final m = findMatches(ar, 'الاسلام');
      expect(m, hasLength(1));
      expect(
        ar.substring(m.single.$1, m.single.$2),
        'الإِسْلَامُ'.substring(0, 10),
      );
      expect(findMatches('كتـــاب', 'كتاب'), hasLength(1));
      expect(findMatches('مستشفى', 'مستشفي'), hasLength(1));
      expect(findMatches('abc', '  '), isEmpty);
    });

    test('character boxes on one line merge; separate lines stay apart', () {
      final merged = mergeLineRects(const [
        Rect.fromLTRB(0, 0, 10, 10),
        Rect.fromLTRB(10, 1, 20, 10),
        Rect.fromLTRB(0, 20, 10, 30),
      ]);
      expect(merged, const [
        Rect.fromLTRB(0, 0, 20, 10),
        Rect.fromLTRB(0, 20, 10, 30),
      ]);
    });

    test('searches a real PDF; hits are normalised to their page', () async {
      final f = await writePdf(
        dir,
        's.pdf',
        buildPdf(const [
          FixturePage(612, 792, text: 'Alpha page'),
          FixturePage(842, 595, text: 'Beta page'),
          FixturePage(612, 792),
        ]),
      );
      final doc = await PdfDocument.openFile(f.path);
      addTearDown(doc.dispose);
      final c = PdfSearchController(doc);
      addTearDown(c.dispose);
      await c.search('PAGE', startPage: 1);
      expect(c.matches.map((m) => m.page), [0, 1]);
      expect(c.noTextLayer, isFalse);
      final r = c.matches[1].rects.single;
      // Text is drawn at x=40, baseline 80 pt below the top of the page.
      expect(r.left, inInclusiveRange(0.05, 0.25));
      expect(r.top, inInclusiveRange(0.05, 0.15));
      expect(r.right, lessThan(0.4));
      expect(c.next()!.page, 1);
      expect(c.next()!.page, 0, reason: 'wraps around');
      expect(c.previous()!.page, 1);
    });

    test(
      'a scanned PDF (no text layer) says so instead of failing silently',
      () async {
        final f = await writePdf(
          dir,
          'scan.pdf',
          buildPdf(const [FixturePage(612, 792), FixturePage(612, 792)]),
        );
        final doc = await PdfDocument.openFile(f.path);
        addTearDown(doc.dispose);
        final c = PdfSearchController(doc);
        addTearDown(c.dispose);
        await c.search('anything');
        expect(c.matches, isEmpty);
        expect(c.noTextLayer, isTrue);
      },
    );
  });

  group('JSON backup', () {
    test('round-trips strokes exactly (float32 points)', () {
      final b = AnnotationBackup(
        contentHash: 'abc',
        title: 'كتاب',
        pageCount: 9,
        pages: {
          0: [s('a'), s('b', x: 0.5, seq: 2)],
          7: [s('c')],
          3: const [],
        },
      );
      final back = AnnotationBackup.decode(b.encode());
      expect(back.contentHash, 'abc');
      expect(back.title, 'كتاب');
      expect(back.pages.keys.toSet(), {0, 7}, reason: 'empty pages omitted');
      final a = back.pages[0]!.first;
      expect(a.id, 'a');
      expect(a.color, 0xFF1565C0);
      expect(a.points[1].pressure, 0.75);
      expect(a.points[0].x, closeTo(0.2, 1e-6));
      expect(a.createdAt.toUtc(), DateTime.utc(2026, 3, 4, 5, 6, 7));
      expect(back.strokeCount, 3);
    });

    test('rejects foreign files; skips corrupt strokes', () {
      expect(() => AnnotationBackup.decode('not json'), throwsFormatException);
      expect(
        () => AnnotationBackup.decode('{"format":"x"}'),
        throwsFormatException,
      );
      expect(
        () => AnnotationBackup.decode(
          '{"format":"readroot-annotations","version":99,"document":{},"pages":{}}',
        ),
        throwsFormatException,
      );
      final good = AnnotationBackup(
        contentHash: 'h',
        title: 't',
        pageCount: 1,
        pages: {
          0: [s('ok')],
        },
      ).encode();
      final broken = good.replaceFirst(
        '"pages": {',
        '"pages": { "2": [ {"id": "bad", "type": "pen", "points": "%%%"} ], "x": [], ',
      );
      final b = AnnotationBackup.decode(broken);
      expect(b.pages.keys, [0]);
      expect(b.pages[0]!.single.id, 'ok');
    });

    test('restore merges by stroke id (idempotent) and refuses a backup of '
        'another file unless forced', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          appStorageProvider.overrideWithValue(AppStorage(dir)),
          sharedPrefsProvider.overrideWith((ref) => throw UnimplementedError()),
        ],
      );
      addTearDown(() async {
        c.dispose();
        await db.close();
      });
      final id = await db.insertDocument(
        DocumentsCompanion.insert(
          contentHash: 'mine',
          title: 'Mine',
          originalName: 'm.pdf',
          filePath: 'm.pdf',
          fileSize: 1,
          pageCount: 5,
          importedAt: DateTime(2026),
          lastPage: const Value(0),
        ),
      );
      final doc = LibraryDocument.fromRow((await db.documentById(id))!);
      await AnnotationRepository(
        db,
      ).write([PendingStroke((doc: id, page: 0), s('existing'))], []);

      final backup = AnnotationBackup(
        contentHash: 'mine',
        title: 'Mine',
        pageCount: 5,
        pages: {
          0: [s('a')],
          1: [s('b')],
          9: [s('beyond')], // page that does not exist: ignored
        },
      );
      final svc = c.read(exportServiceProvider);
      var r = await svc.restore(doc, backup);
      expect(r.outcome, RestoreOutcome.restored);
      expect(r.strokes, 2);
      r = await svc.restore(doc, backup);
      final all = await AnnotationRepository(db).loadDocument(id);
      expect(all[0]!.map((e) => e.id).toSet(), {'existing', 'a'});
      expect(all[1]!.single.id, 'b');
      expect(all.containsKey(9), isFalse);
      expect(c.read(annotationWriteBehindProvider).hasPending, isFalse);

      final foreign = AnnotationBackup(
        contentHash: 'other',
        title: 'Other',
        pageCount: 5,
        pages: {
          2: [s('f')],
        },
      );
      expect(
        (await svc.restore(doc, foreign)).outcome,
        RestoreOutcome.otherDocument,
      );
      expect(
        (await AnnotationRepository(db).loadDocument(id)).containsKey(2),
        isFalse,
      );
      expect((await svc.restore(doc, foreign, force: true)).strokes, 1);
    });
  });

  group('layout and zoom maths', () {
    test('continuous layout keeps every page\'s own aspect ratio', () {
      final l = ContinuousLayout(
        [612 / 792, 842 / 595, 1.0],
        const Size(1000, 800),
        PageFitMode.page,
        gap: 10,
        padding: 10,
      );
      for (final (i, a) in [612 / 792, 842 / 595, 1.0].indexed) {
        expect(l.pageRects[i].width / l.pageRects[i].height, closeTo(a, 1e-9));
        expect(l.pageRects[i].height, lessThanOrEqualTo(780 + 1e-9));
        expect(l.pageRects[i].center.dx, closeTo(500, 1e-9), reason: 'centred');
      }
      expect(l.pageRects[1].top, closeTo(l.pageRects[0].bottom + 10, 1e-9));
      expect(l.contentSize.height, closeTo(l.pageRects.last.bottom + 10, 1e-9));
      // Fit width: every page as wide as the viewport minus padding.
      final w = ContinuousLayout(
        [0.5, 2.0],
        const Size(1000, 800),
        PageFitMode.width,
        padding: 10,
      );
      expect(w.pageRects.map((r) => r.width), [980, 980]);
    });

    test('pageAt, visibleRange and fractions', () {
      final l = ContinuousLayout(
        [1, 1, 1],
        const Size(100, 100),
        PageFitMode.width,
        gap: 10,
        padding: 0,
      );
      // Pages: [0,100], [110,210], [220,320].
      expect(l.pageAt(-50), 0);
      expect(l.pageAt(50), 0);
      expect(l.pageAt(104), 0, reason: 'gap, closer to page 0');
      expect(l.pageAt(107), 1, reason: 'gap, closer to page 1');
      expect(l.pageAt(1e6), 2);
      expect(l.visibleRange(const Rect.fromLTRB(0, 150, 100, 250)), (1, 2));
      expect(l.visibleRange(const Rect.fromLTRB(0, 101, 100, 109)), (1, 1));
      expect(l.fractionIn(1, 160), closeTo(0.5, 1e-9));
    });

    test('fit sizes and zoomed input mapping for pages of different sizes', () {
      const viewport = Size(1280, 800);
      for (final aspect in [612 / 792, 842 / 595, 0.25, 4.0]) {
        final box = fitPageSize(viewport, aspect);
        expect(box.width / box.height, closeTo(aspect, 1e-9));
        expect(
          box.width <= viewport.width + 1e-9 &&
              box.height <= viewport.height + 1e-9,
          isTrue,
        );
        // A viewport tap at 3x about the box centre maps back to the point
        // that was under it.
        final z = ZoomState.identity.zoomAbout(box.center(Offset.zero), 3);
        final p = PageTransform(box);
        final page = p.toPage(
          z.viewportToContent(box.center(Offset.zero) + const Offset(30, 0)),
        );
        expect(page.dx, closeTo(0.5 + 10 / box.width, 1e-9));
        expect(page.dy, closeTo(0.5, 1e-9));
      }
    });
  });

  test('render cache: hard memory budget, shared renders, best-available '
      'bitmap', () async {
    final f = await writePdf(
      dir,
      'c.pdf',
      buildPdf(const [
        FixturePage(612, 792),
        FixturePage(842, 595),
        FixturePage(612, 792),
        FixturePage(612, 792),
      ]),
    );
    final doc = await PdfDocument.openFile(f.path);
    addTearDown(doc.dispose);
    // Room for about two 256 px-wide pages (256 x 331 x 4 ≈ 339 KB).
    final cache = PageRenderCache(doc, budgetBytes: 700 << 10);
    addTearDown(cache.dispose);

    expect(cache.widthFor(300, 2), 640, reason: 'rounded up to the bucket');
    expect(cache.widthFor(5000, 3), cache.maxWidth);
    expect(cache.aspectOf(1), closeTo(842 / 595, 1e-9));

    final both = await Future.wait([cache.get(0, 256), cache.get(0, 256)]);
    expect(both.every((i) => i != null && i.width == 256), isTrue);
    expect(cache.length, 1, reason: 'one render shared by both requests');
    for (final i in both) {
      i!.dispose();
    }
    for (var p = 1; p < 4; p++) {
      (await cache.get(p, 256))?.dispose();
    }
    expect(cache.bytes, lessThanOrEqualTo(700 << 10));
    expect(cache.length, lessThan(4), reason: 'oldest pages evicted');

    final hi = await cache.get(3, 512);
    hi!.dispose();
    final best = cache.peekBest(3, 300);
    expect(best!.width, 512, reason: 'prefers a sharper bitmap in memory');
    best.dispose();
    expect(cache.peekBest(0, 256), isNull, reason: 'evicted page not cached');
  });
}
