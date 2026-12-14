import 'dart:ui';

enum StrokeType { pen, highlighter }

/// A sample of a stroke in *page space*: x and y are fractions (0..1) of the
/// page width and height respectively, never screen pixels.
class StrokePoint {
  const StrokePoint(this.x, this.y, [this.pressure = 1.0]);
  final double x;
  final double y;

  /// Normalised stylus pressure in 0..1 (1.0 when the device has none).
  final double pressure;

  Offset get offset => Offset(x, y);

  StrokePoint translated(double dx, double dy) =>
      StrokePoint(x + dx, y + dy, pressure);

  @override
  bool operator ==(Object other) =>
      other is StrokePoint &&
      other.x == x &&
      other.y == y &&
      other.pressure == pressure;

  @override
  int get hashCode => Object.hash(x, y, pressure);
}

/// One piece of handwriting. Immutable; edits produce new instances.
class Stroke {
  const Stroke({
    required this.id,
    required this.type,
    required this.color,
    required this.width,
    required this.points,
    required this.createdAt,
    required this.updatedAt,
    required this.seq,
  });

  final String id;
  final StrokeType type;

  /// ARGB colour value (alpha is applied by the painter for highlighters).
  final int color;

  /// Stroke width as a fraction of the page *width*.
  final double width;
  final List<StrokePoint> points;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Paint order. Pieces produced by partial erasing keep the original seq.
  final int seq;

  Stroke copyWith({
    String? id,
    double? width,
    List<StrokePoint>? points,
    DateTime? updatedAt,
  }) => Stroke(
    id: id ?? this.id,
    type: type,
    color: color,
    width: width ?? this.width,
    points: points ?? this.points,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    seq: seq,
  );

  /// Bounding box of the centre line in page space (0..1 coordinates).
  Rect get bounds {
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (final p in points) {
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }
}
