import 'stroke.dart';

/// One point of handwriting as a recogniser expects it: x and y in a square
/// unit (page width = [kInkScale]), t in milliseconds.
typedef InkPoint = ({double x, double y, int t});

/// Page width in recogniser units. ML Kit wants plausible pixel-like
/// coordinates; normalised 0..1 values are too small to read.
const kInkScale = 1000.0;

/// The pen strokes among [strokes] as timed ink, in the order they were
/// written (paint order). Highlighter strokes are not handwriting and are
/// left out. Saved strokes have no timestamps, so time is synthesised: a
/// steady [pointMs] per point and a [gapMs] pause between strokes, enough
/// for the recogniser to tell strokes apart.
List<List<InkPoint>> inkFromStrokes(
  Iterable<Stroke> strokes,
  double heightOverWidth, {
  int pointMs = 8,
  int gapMs = 120,
}) {
  final pen = [
    for (final s in strokes)
      if (s.type == StrokeType.pen && s.points.isNotEmpty) s,
  ]..sort((a, b) => a.seq.compareTo(b.seq));
  var t = 0;
  final out = <List<InkPoint>>[];
  for (final s in pen) {
    final pts = <InkPoint>[];
    for (final p in s.points) {
      pts.add((x: p.x * kInkScale, y: p.y * heightOverWidth * kInkScale, t: t));
      t += pointMs;
    }
    out.add(pts);
    t += gapMs;
  }
  return out;
}
