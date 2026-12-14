import 'dart:ui';

import 'geometry.dart';
import 'stroke.dart';

enum EraserMode { stroke, partial }

/// Erases at [center] (page space) with [radius] (fractions of page width).
///
/// * [EraserMode.stroke]: every touched stroke is removed entirely.
/// * [EraserMode.partial]: touched strokes are cut; the surviving pieces
///   remain (the first piece keeps the original id, others get [newId]).
///
/// Returns the same list instance when nothing was touched.
List<Stroke> eraseAt(
  List<Stroke> strokes,
  Offset center,
  double radius,
  double heightOverWidth,
  EraserMode mode,
  String Function() newId,
) {
  var touched = false;
  final out = <Stroke>[];
  for (final s in strokes) {
    if (!strokeHitsCircle(s, center, radius, heightOverWidth)) {
      out.add(s);
      continue;
    }
    touched = true;
    if (mode == EraserMode.partial) {
      out.addAll(_cut(s, center, radius, heightOverWidth, newId));
    }
  }
  return touched ? out : strokes;
}

List<Stroke> _cut(
  Stroke s,
  Offset center,
  double radius,
  double hw,
  String Function() newId,
) {
  final c = toMetric(center, hw);
  final pts = s.points;
  final runs = <List<StrokePoint>>[];
  var current = <StrokePoint>[];
  void flush() {
    if (current.length >= 2 || (current.length == 1 && pts.length == 1)) {
      runs.add(current);
    }
    current = <StrokePoint>[];
  }

  for (var i = 0; i < pts.length; i++) {
    final m = toMetric(pts[i].offset, hw);
    if ((m - c).distance <= radius) {
      flush();
      continue;
    }
    if (current.isNotEmpty) {
      final prev = toMetric(current.last.offset, hw);
      if (distanceToSegment(c, prev, m) <= radius) flush();
    }
    current.add(pts[i]);
  }
  flush();

  final now = DateTime.now();
  return [
    for (var i = 0; i < runs.length; i++)
      s.copyWith(id: i == 0 ? s.id : newId(), points: runs[i], updatedAt: now),
  ];
}
