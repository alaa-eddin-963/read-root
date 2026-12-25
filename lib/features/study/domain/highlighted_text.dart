import 'dart:math' as math;
import 'dart:ui';

import '../../annotation/domain/stroke.dart';
import '../../annotation/domain/text_snap.dart';

/// The passages of a page's text that its highlighter [strokes] cover, in
/// reading order. [charRects] are the boxes of the characters of [text],
/// normalised to the page; [heightOverWidth] is the page's aspect ratio.
///
/// Highlights on neighbouring lines join into one passage. Works for bars
/// snapped to the text and for freehand strokes; strokes that cover no text
/// (figures, scanned pages) give nothing.
List<String> highlightedPassages(
  String text,
  List<Rect> charRects,
  Iterable<Stroke> strokes,
  double heightOverWidth,
) {
  final n = math.min(text.length, charRects.length);
  final covered = List.filled(n, false);
  for (final s in strokes) {
    if (s.type != StrokeType.highlighter || s.points.isEmpty) continue;
    final dx = s.width / 2, dy = dx / heightOverWidth;
    final b = s.bounds;
    final reach = Rect.fromLTRB(
      b.left - dx,
      b.top - dy,
      b.right + dx,
      b.bottom + dy,
    );
    for (var i = 0; i < n; i++) {
      if (covered[i] || charRects[i] == Rect.zero) continue;
      final c = charRects[i].center;
      if (reach.contains(c) && _covers(s.points, c, dx, dy)) covered[i] = true;
    }
  }

  final out = <String>[];
  int? start;
  var end = 0;
  void close() {
    if (start == null) return;
    final passage = cleanQuote(text.substring(start!, end));
    if (passage.length > 1) out.add(passage);
    start = null;
  }

  for (var i = 0; i < n; i++) {
    if (covered[i]) {
      start ??= i;
      end = i + 1;
    } else if (text[i].trim().isNotEmpty) {
      close(); // spaces and line breaks do not end a passage
    }
  }
  close();
  return out;
}

/// Whether the stroke through [points], [dx] and [dy] thick on each side,
/// covers [c].
bool _covers(List<StrokePoint> points, Offset c, double dx, double dy) {
  bool near(double x, double y) =>
      (x - c.dx).abs() <= dx && (y - c.dy).abs() <= dy;
  if (near(points.first.x, points.first.y)) return true;
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1], b = points[i];
    // The point of the segment nearest to c along x.
    final w = b.x - a.x;
    final t = w == 0 ? 1.0 : ((c.dx - a.x) / w).clamp(0.0, 1.0);
    if (near(a.x + w * t, a.y + (b.y - a.y) * t) || near(b.x, b.y)) {
      return true;
    }
  }
  return false;
}
