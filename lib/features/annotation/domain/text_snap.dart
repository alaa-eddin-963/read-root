import 'dart:math' as math;
import 'dart:ui';

import '../../vocabulary/domain/word_finder.dart';
import 'stroke.dart';

/// Text-snapped highlighting: a highlighter stroke drawn over text becomes
/// straight bars over the text lines it covers, like selecting text.

/// The line boxes (normalised to the page) of the text from the word under
/// [start] to the word under [end], in reading order. Empty when either end
/// is not over text, so the stroke stays freehand (figures, scanned pages).
List<Rect> snapToText(
  String text,
  List<Rect> charRects,
  Offset start,
  Offset end, {
  double tolerance = 0.012,
}) =>
    snapRange(text, charRects, start, end, tolerance: tolerance)?.rects ??
    const [];

/// A run of page text picked between two points, whole words at both ends.
typedef SnappedText = ({int start, int end, List<Rect> rects});

/// The text from the word under [start] to the word under [end]: its range
/// `[start, end)` in [text] and its line boxes. Null when either point is
/// not over text.
SnappedText? snapRange(
  String text,
  List<Rect> charRects,
  Offset start,
  Offset end, {
  double tolerance = 0.012,
}) {
  final a = _charAt(text, charRects, start, tolerance);
  final b = _charAt(text, charRects, end, tolerance);
  if (a == null || b == null) return null;
  var from = math.min(a, b), to = math.max(a, b) + 1;
  // Whole words at both ends, as a text selection would.
  final first = wordAtIndex(text, charRects, from);
  if (first != null) from = first.start;
  final last = wordAtIndex(text, charRects, to - 1);
  if (last != null) to = last.end;
  final n = math.min(to, charRects.length);
  final rects = mergeRects([
    for (var i = from; i < n; i++)
      if (charRects[i] != Rect.zero) charRects[i],
  ]);
  if (rects.isEmpty) return null;
  return (start: from, end: to, rects: rects);
}

/// [text] as one line: hyphenated line breaks joined, whitespace collapsed.
String cleanQuote(String text) => text
    .replaceAll(RegExp(r'-\s*[\r\n]+\s*'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// The visible character nearest [p], if within [tolerance].
int? _charAt(String text, List<Rect> charRects, Offset p, double tolerance) {
  int? best;
  var bestDist = double.infinity;
  final n = math.min(text.length, charRects.length);
  for (var i = 0; i < n; i++) {
    final r = charRects[i];
    if (r == Rect.zero || text[i].trim().isEmpty) continue;
    final dx = math.max(0.0, math.max(r.left - p.dx, p.dx - r.right));
    final dy = math.max(0.0, math.max(r.top - p.dy, p.dy - r.bottom));
    final d = math.sqrt(dx * dx + dy * dy);
    if (d <= tolerance && d < bestDist) {
      bestDist = d;
      best = i;
    }
  }
  return best;
}

/// Centre-line points and width (fraction of page width) of a highlighter
/// bar that covers [line]. [heightOverWidth] is the page's aspect ratio.
/// Points are spaced at most [step] apart so the partial eraser can cut the
/// bar like any hand-drawn stroke.
({List<StrokePoint> points, double width}) highlightBar(
  Rect line,
  double heightOverWidth, {
  double padding = 1.2,
  double step = 0.004,
}) {
  final width = line.height * heightOverWidth * padding;
  final y = line.center.dy;
  // Round caps reach width/2 past the end points.
  var left = line.left + width / 2, right = line.right - width / 2;
  if (right < left) left = right = line.center.dx;
  final n = math.max(1, ((right - left) / step).ceil());
  return (
    points: [
      for (var i = 0; i <= n; i++)
        StrokePoint(left + (right - left) * i / n, y),
    ],
    width: width,
  );
}
