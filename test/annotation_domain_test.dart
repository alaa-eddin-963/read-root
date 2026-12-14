import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/utils/page_transform.dart';
import 'package:read_root/features/annotation/domain/annotation_history.dart';
import 'package:read_root/features/annotation/domain/eraser.dart';
import 'package:read_root/features/annotation/domain/geometry.dart';
import 'package:read_root/features/annotation/domain/stroke.dart';
import 'package:read_root/features/annotation/domain/stroke_codec.dart';

int _ids = 0;
String nextId() => 'gen${_ids++}';

Stroke line(
  String id,
  List<(double, double)> pts, {
  int seq = 1,
  double width = 0.004,
}) {
  final t = DateTime(2026);
  return Stroke(
    id: id,
    type: StrokeType.pen,
    color: 0xFF000000,
    width: width,
    points: [for (final p in pts) StrokePoint(p.$1, p.$2, 0.5)],
    createdAt: t,
    updatedAt: t,
    seq: seq,
  );
}

/// Horizontal line at y from x0 to x1 sampled every 0.01.
Stroke hLine(
  String id,
  double y, {
  double x0 = 0.1,
  double x1 = 0.9,
  int seq = 1,
}) {
  final n = ((x1 - x0) / 0.01).round();
  return line(id, [for (var i = 0; i <= n; i++) (x0 + i * 0.01, y)], seq: seq);
}

void main() {
  group('PageTransform (normalised coordinates)', () {
    test('round-trips local <-> page coordinates', () {
      const t = PageTransform(Size(800, 1200));
      expect(t.toPage(const Offset(200, 480)), const Offset(0.25, 0.4));
      expect(t.toLocal(const Offset(0.25, 0.4)), const Offset(200, 480));
    });

    test('the same normalised point maps to the same relative spot after '
        'a resize (rotation)', () {
      const portrait = PageTransform(Size(800, 1212));
      const landscape = PageTransform(Size(500, 757.5));
      final page = portrait.toPage(const Offset(600, 303));
      final l = landscape.toLocal(page);
      expect(l.dx / 500, closeTo(0.75, 1e-9));
      expect(l.dy / 757.5, closeTo(0.25, 1e-9));
    });

    test('stroke width scales with the page width', () {
      const t = PageTransform(Size(1000, 1500));
      expect(t.widthToLocal(0.003), 3);
      expect(t.widthToPage(3), 0.003);
    });

    test('fitPageSize keeps aspect ratio and fits viewport', () {
      final s = fitPageSize(const Size(1000, 700), 0.66);
      expect(s.height, closeTo(700, 1e-9));
      expect(s.width, closeTo(462, 1e-9));
      final p = fitPageSize(const Size(800, 2000), 0.66);
      expect(p.width, 800);
    });
  });

  group('ZoomState', () {
    test('zoomAbout keeps the focal content point fixed', () {
      const z = ZoomState(1, Offset(10, 20));
      const focal = Offset(300, 400);
      final before = z.viewportToContent(focal);
      final z2 = z.zoomAbout(focal, 3);
      expect(z2.scale, 3);
      final after = z2.viewportToContent(focal);
      expect(after.dx, closeTo(before.dx, 1e-9));
      expect(after.dy, closeTo(before.dy, 1e-9));
    });

    test('scale is clamped', () {
      expect(
        ZoomState.identity.zoomAbout(Offset.zero, 100).scale,
        ZoomState.maxScale,
      );
      expect(
        ZoomState.identity.zoomAbout(Offset.zero, 0.1).scale,
        ZoomState.minScale,
      );
    });

    test('clamped centres small content and bounds large content', () {
      const viewport = Size(1000, 800), content = Size(500, 800);
      final c = ZoomState.identity.clamped(viewport, content);
      expect(c.offset, const Offset(250, 0));
      final big = const ZoomState(
        2,
        Offset(100, 100),
      ).clamped(viewport, content);
      // 1000x1600 content in a 1000x800 viewport: x fixed at 0, y in [-800,0]
      expect(big.offset, const Offset(0, 0));
      final far = const ZoomState(
        2,
        Offset(-5000, -5000),
      ).clamped(viewport, content);
      expect(far.offset, const Offset(0, -800));
    });

    test('a point drawn while zoomed maps to the same page location as '
        'when unzoomed', () {
      // Page box 500x750 shown at 3x with an arbitrary pan.
      const z = ZoomState(3, Offset(-400, -900));
      const pt = PageTransform(Size(500, 750));
      const screen = Offset(620, 480);
      final contentLocal = z.viewportToContent(screen);
      final page = pt.toPage(contentLocal);
      // Unzoomed, that page point is drawn here:
      final unzoomed = pt.toLocal(page);
      expect(z.contentToViewport(unzoomed).dx, closeTo(screen.dx, 1e-9));
      expect(z.contentToViewport(unzoomed).dy, closeTo(screen.dy, 1e-9));
    });
  });

  group('StrokeCodec', () {
    test('round-trips points', () {
      final pts = [
        const StrokePoint(0, 0, 0),
        const StrokePoint(0.25, 0.4, 0.5),
        const StrokePoint(1, 1, 1),
        const StrokePoint(0.123456, 0.987654, 0.333),
      ];
      final decoded = StrokeCodec.decode(StrokeCodec.encode(pts));
      expect(decoded.length, pts.length);
      for (var i = 0; i < pts.length; i++) {
        expect(decoded[i].x, closeTo(pts[i].x, 1e-6));
        expect(decoded[i].y, closeTo(pts[i].y, 1e-6));
        expect(decoded[i].pressure, closeTo(pts[i].pressure, 1e-6));
      }
    });

    test('empty stroke encodes to header only', () {
      expect(StrokeCodec.encode(const []).length, 4);
      expect(StrokeCodec.decode(StrokeCodec.encode(const [])), isEmpty);
    });

    test('uses 12 bytes per point', () {
      final pts = List.generate(100, (i) => StrokePoint(i / 100, 0.5));
      expect(StrokeCodec.encode(pts).length, 4 + 1200);
    });

    test('rejects corrupt data', () {
      expect(() => StrokeCodec.decode(Uint8List(7)), throwsFormatException);
      final bad = StrokeCodec.encode(const [StrokePoint(0, 0)]);
      bad[0] = 99;
      expect(() => StrokeCodec.decode(bad), throwsFormatException);
    });
  });

  group('AnnotationHistory undo/redo', () {
    test('add, undo, redo', () {
      var h = const AnnotationHistory();
      final a = hLine('a', 0.2, seq: 1);
      final b = hLine('b', 0.4, seq: 2);
      StrokeChange c;
      (h, c) = h.apply(StrokeOp(added: [a]));
      expect(c.upserts.single.id, 'a');
      (h, _) = h.apply(StrokeOp(added: [b]));
      expect(h.strokes.map((s) => s.id), ['a', 'b']);

      (h, c) = h.undo();
      expect(h.strokes.map((s) => s.id), ['a']);
      expect(c.deleteIds, ['b']);
      expect(h.canRedo, isTrue);

      (h, c) = h.redo();
      expect(h.strokes.map((s) => s.id), ['a', 'b']);
      expect(c.upserts.single.id, 'b');
    });

    test('a new edit clears the redo stack', () {
      var h = const AnnotationHistory();
      (h, _) = h.apply(StrokeOp(added: [hLine('a', 0.2)]));
      (h, _) = h.undo();
      expect(h.canRedo, isTrue);
      (h, _) = h.apply(StrokeOp(added: [hLine('b', 0.3)]));
      expect(h.canRedo, isFalse);
    });

    test('a move (same id in removed and added) undoes to the original', () {
      var h = const AnnotationHistory();
      final a = hLine('a', 0.2);
      (h, _) = h.apply(StrokeOp(added: [a]));
      final moved = a.copyWith(
        points: [for (final p in a.points) p.translated(0.1, 0.1)],
      );
      StrokeChange c;
      (h, c) = h.apply(StrokeOp(removed: [a], added: [moved]));
      expect(c.deleteIds, isEmpty, reason: 'move must upsert, not delete');
      expect(h.strokes.single.points.first.y, closeTo(0.3, 1e-9));
      (h, c) = h.undo();
      expect(h.strokes.single.points.first.y, closeTo(0.2, 1e-9));
      expect(c.deleteIds, isEmpty);
    });

    test('clear is undoable', () {
      var h = const AnnotationHistory();
      (h, _) = h.apply(
        StrokeOp(added: [hLine('a', 0.2), hLine('b', 0.3, seq: 2)]),
      );
      (h, _) = h.clear();
      expect(h.strokes, isEmpty);
      (h, _) = h.undo();
      expect(h.strokes.length, 2);
    });

    test('StrokeOp.diff detects removed, added and modified strokes', () {
      final a = hLine('a', 0.2), b = hLine('b', 0.3), c = hLine('c', 0.4);
      final b2 = b.copyWith(width: 0.01);
      final op = StrokeOp.diff([a, b], [b2, c]);
      expect(op.removed.map((s) => s.id), unorderedEquals(['a', 'b']));
      expect(op.added.map((s) => s.id), unorderedEquals(['b', 'c']));
      expect(StrokeOp.diff([a, b], [a, b]).isEmpty, isTrue);
    });

    test('history depth is bounded', () {
      var h = const AnnotationHistory();
      for (var i = 0; i < AnnotationHistory.maxDepth + 20; i++) {
        (h, _) = h.apply(StrokeOp(added: [hLine('s$i', 0.5, seq: i)]));
      }
      expect(h.undoStack.length, AnnotationHistory.maxDepth);
    });
  });

  group('Eraser', () {
    const hw = 1.5; // page height / width

    test('stroke mode removes touched strokes only', () {
      final strokes = [hLine('a', 0.2), hLine('b', 0.6)];
      final out = eraseAt(
        strokes,
        const Offset(0.5, 0.2),
        0.01,
        hw,
        EraserMode.stroke,
        nextId,
      );
      expect(out.map((s) => s.id), ['b']);
    });

    test('nothing touched returns the same list instance', () {
      final strokes = [hLine('a', 0.2)];
      final out = eraseAt(
        strokes,
        const Offset(0.5, 0.8),
        0.01,
        hw,
        EraserMode.stroke,
        nextId,
      );
      expect(identical(out, strokes), isTrue);
    });

    test('partial mode splits a stroke into two pieces', () {
      final a = hLine('a', 0.2);
      final out = eraseAt(
        [a],
        const Offset(0.5, 0.2),
        0.02,
        hw,
        EraserMode.partial,
        nextId,
      );
      expect(out.length, 2);
      expect(out[0].id, 'a', reason: 'first piece keeps the original id');
      expect(out[1].id, isNot('a'));
      for (final s in out) {
        for (final p in s.points) {
          expect((p.x - 0.5).abs(), greaterThan(0.02 - 1e-9));
        }
        expect(s.seq, a.seq);
      }
    });

    test('partial erase at the end trims rather than splits', () {
      final out = eraseAt(
        [hLine('a', 0.2)],
        const Offset(0.9, 0.2),
        0.05,
        hw,
        EraserMode.partial,
        nextId,
      );
      expect(out.length, 1);
      expect(out.single.points.last.x, lessThan(0.85 + 1e-9));
    });

    test('erasing cuts a segment that passes between two sparse points', () {
      final s = line('a', [(0.1, 0.5), (0.9, 0.5)]);
      final out = eraseAt(
        [s],
        const Offset(0.5, 0.5),
        0.01,
        hw,
        EraserMode.partial,
        nextId,
      );
      // Both endpoints survive but are no longer connected -> single points
      // are dropped as remnants.
      expect(out, isEmpty);
    });

    test('vertical radius accounts for page aspect ratio', () {
      // Stroke at y=0.2; eraser centre 0.01 page-heights below = 0.015 page
      // widths away. A radius of 0.012 widths must miss it.
      final s = hLine('a', 0.2);
      final miss = eraseAt(
        [s],
        const Offset(0.5, 0.21),
        0.012 - 0.002,
        hw,
        EraserMode.stroke,
        nextId,
      );
      expect(miss.length, 1);
      final hit = eraseAt(
        [s],
        const Offset(0.5, 0.21),
        0.016,
        hw,
        EraserMode.stroke,
        nextId,
      );
      expect(hit, isEmpty);
    });

    test('erase + undo restores the original stroke', () {
      var h = const AnnotationHistory();
      final a = hLine('a', 0.2);
      (h, _) = h.apply(StrokeOp(added: [a]));
      final after = eraseAt(
        h.strokes,
        const Offset(0.5, 0.2),
        0.02,
        hw,
        EraserMode.partial,
        nextId,
      );
      (h, _) = h.apply(StrokeOp.diff(h.strokes, after));
      expect(h.strokes.length, 2);
      StrokeChange c;
      (h, c) = h.undo();
      expect(h.strokes.single.points.length, a.points.length);
      expect(c.upserts.single.id, 'a');
      expect(c.deleteIds.length, 1, reason: 'the second piece is deleted');
    });
  });

  group('Lasso', () {
    test('selects strokes mostly inside the polygon', () {
      final inside = hLine('in', 0.3, x0: 0.3, x1: 0.5);
      final outside = hLine('out', 0.8, x0: 0.3, x1: 0.5);
      final poly = const [
        Offset(0.2, 0.2),
        Offset(0.6, 0.2),
        Offset(0.6, 0.4),
        Offset(0.2, 0.4),
      ];
      final sel = strokesInLasso([inside, outside], poly, 1.5);
      expect(sel.map((s) => s.id), ['in']);
    });

    test('transformStroke maps between rectangles', () {
      final s = line('a', [(0.1, 0.1), (0.2, 0.3)]);
      final t = transformStroke(
        s,
        const Rect.fromLTRB(0.1, 0.1, 0.2, 0.3),
        const Rect.fromLTRB(0.5, 0.5, 0.7, 0.9),
        DateTime(2026),
      );
      expect(t.points.first.offset, const Offset(0.5, 0.5));
      expect(t.points.last.x, closeTo(0.7, 1e-9));
      expect(t.points.last.y, closeTo(0.9, 1e-9));
      expect(t.id, s.id);
    });

    test('pointInPolygon', () {
      final sq = const [Offset(0, 0), Offset(1, 0), Offset(1, 1), Offset(0, 1)];
      expect(pointInPolygon(const Offset(0.5, 0.5), sq), isTrue);
      expect(pointInPolygon(const Offset(1.5, 0.5), sq), isFalse);
    });
  });
}
