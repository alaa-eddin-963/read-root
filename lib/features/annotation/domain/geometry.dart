import 'dart:math' as math;
import 'dart:ui';

import 'stroke.dart';

/// All hit-testing is done in a *metric* page space where one unit equals the
/// page width: `(x, y * heightOverWidth)`. This makes circles round on screen
/// even though page space is normalised separately per axis.
Offset toMetric(Offset page, double heightOverWidth) =>
    Offset(page.dx, page.dy * heightOverWidth);

double distanceToSegment(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
  if (len2 == 0) return (p - a).distance;
  final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2).clamp(0.0, 1.0);
  return (p - (a + ab * t)).distance;
}

/// Even-odd point-in-polygon test.
bool pointInPolygon(Offset p, List<Offset> polygon) {
  if (polygon.length < 3) return false;
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final a = polygon[i], b = polygon[j];
    if ((a.dy > p.dy) != (b.dy > p.dy) &&
        p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) {
      inside = !inside;
    }
  }
  return inside;
}

/// True if any part of [s] (centre line thickened by half its width) comes
/// within [radius] of [center]. [center] is in page space, [radius] in page
/// widths.
bool strokeHitsCircle(
  Stroke s,
  Offset center,
  double radius,
  double heightOverWidth,
) {
  final c = toMetric(center, heightOverWidth);
  final reach = radius + s.width / 2;
  final pts = s.points;
  if (pts.isEmpty) return false;
  if (pts.length == 1) {
    return (toMetric(pts[0].offset, heightOverWidth) - c).distance <= reach;
  }
  for (var i = 0; i < pts.length - 1; i++) {
    final a = toMetric(pts[i].offset, heightOverWidth);
    final b = toMetric(pts[i + 1].offset, heightOverWidth);
    if (distanceToSegment(c, a, b) <= reach) return true;
  }
  return false;
}

/// Strokes with at least half of their points inside the lasso [polygon]
/// (page space) are selected.
List<Stroke> strokesInLasso(
  List<Stroke> strokes,
  List<Offset> polygon,
  double heightOverWidth,
) {
  final poly = [for (final p in polygon) toMetric(p, heightOverWidth)];
  final out = <Stroke>[];
  for (final s in strokes) {
    if (s.points.isEmpty) continue;
    var inside = 0;
    for (final p in s.points) {
      if (pointInPolygon(toMetric(p.offset, heightOverWidth), poly)) inside++;
    }
    if (inside * 2 >= s.points.length) out.add(s);
  }
  return out;
}

Rect? unionBounds(Iterable<Stroke> strokes) {
  Rect? r;
  for (final s in strokes) {
    if (s.points.isEmpty) continue;
    r = r == null ? s.bounds : r.expandToInclude(s.bounds);
  }
  return r;
}

/// Maps [s] so that content in [from] ends up in [to] (page space).
Stroke transformStroke(Stroke s, Rect from, Rect to, DateTime now) {
  final sx = from.width == 0 ? 1.0 : to.width / from.width;
  final sy = from.height == 0 ? 1.0 : to.height / from.height;
  return s.copyWith(
    points: [
      for (final p in s.points)
        StrokePoint(
          to.left + (p.x - from.left) * sx,
          to.top + (p.y - from.top) * sy,
          p.pressure,
        ),
    ],
    updatedAt: now,
  );
}

double clampDouble(double v, double lo, double hi) =>
    math.max(lo, math.min(hi, v));
