import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/features/annotation/domain/text_snap.dart';

/// Fake two-line layout: 0.02-wide boxes, line 1 at y 0.30, line 2 at y 0.40.
/// Spaces and line breaks get no geometry (as PDFium reports them).
const text = 'Read the book\nwith care';

List<Rect> layout() {
  final rects = <Rect>[];
  var col = 0;
  var y = 0.30;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (c == '\n') {
      rects.add(Rect.zero);
      col = 0;
      y = 0.40;
      continue;
    }
    rects.add(
      c == ' ' ? Rect.zero : Rect.fromLTWH(0.1 + col * 0.02, y, 0.018, 0.03),
    );
    col++;
  }
  return rects;
}

Offset charAt(int line, int col) =>
    Offset(0.1 + col * 0.02 + 0.009, line == 0 ? 0.315 : 0.415);

void main() {
  group('highlight snapped to text', () {
    test('a stroke inside one word covers the whole word', () {
      // "book" is columns 9..12 of line 1; the stroke runs over "oo" only.
      final lines = snapToText(text, layout(), charAt(0, 10), charAt(0, 11));
      expect(lines, hasLength(1));
      expect(lines.single.left, closeTo(0.1 + 9 * 0.02, 1e-9));
      expect(lines.single.right, closeTo(0.1 + 12 * 0.02 + 0.018, 1e-9));
    });

    test('a stroke across lines gives one box per line, in reading order', () {
      // From "the" (line 1) to "with" (line 2), drawn backwards.
      final lines = snapToText(text, layout(), charAt(1, 1), charAt(0, 6));
      expect(lines, hasLength(2));
      expect(lines[0].top, closeTo(0.30, 1e-9));
      expect(lines[0].left, closeTo(0.1 + 5 * 0.02, 1e-9)); // "the"
      expect(lines[0].right, closeTo(0.1 + 12 * 0.02 + 0.018, 1e-9));
      expect(lines[1].top, closeTo(0.40, 1e-9));
      expect(lines[1].left, closeTo(0.1, 1e-9));
      expect(lines[1].right, closeTo(0.1 + 3 * 0.02 + 0.018, 1e-9)); // "with"
    });

    test('stays freehand when an end is not over text', () {
      expect(
        snapToText(text, layout(), charAt(0, 1), const Offset(0.8, 0.8)),
        isEmpty,
      );
      expect(
        snapToText(
          '',
          const [],
          const Offset(0.2, 0.3),
          const Offset(0.3, 0.3),
        ),
        isEmpty,
      );
    });

    test('a bar covers its line and is sampled densely for the eraser', () {
      const line = Rect.fromLTRB(0.1, 0.30, 0.6, 0.33);
      final (:points, :width) = highlightBar(line, 1.4, padding: 1);
      expect(width, closeTo(0.03 * 1.4, 1e-9));
      expect(points.first.x - width / 2, closeTo(0.1, 1e-9));
      expect(points.last.x + width / 2, closeTo(0.6, 1e-9));
      expect(points.every((p) => p.y == line.center.dy), isTrue);
      for (var i = 1; i < points.length; i++) {
        expect(points[i].x - points[i - 1].x, lessThanOrEqualTo(0.004 + 1e-9));
      }
    });

    test('a bar shorter than its height collapses to the centre', () {
      const line = Rect.fromLTRB(0.1, 0.30, 0.11, 0.33);
      final (:points, width: _) = highlightBar(line, 1.4);
      expect(points.every((p) => p.x == line.center.dx), isTrue);
    });
  });
}
