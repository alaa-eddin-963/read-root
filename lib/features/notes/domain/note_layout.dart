import 'dart:math' as math;
import 'dart:ui';

import 'note.dart';

/// Top-left corners (in [size]'s units, y down) of the margin icons of [notes]:
/// beside the first line of each passage, in the margin nearer to it, moved
/// outwards when icons would overlap.
List<Offset> noteIconSpots(List<Note> notes, Size size, double icon) {
  final gap = icon * 0.25;
  final placed = <Rect>[];
  final out = <Offset>[];
  for (final n in notes) {
    final first = n.anchor.isEmpty ? Rect.zero : n.anchor.first;
    final left = n.anchor.isEmpty
        ? 0.0
        : n.anchor.map((r) => r.left).reduce(math.min);
    final right = n.anchor.isEmpty
        ? 0.0
        : n.anchor.map((r) => r.right).reduce(math.max);
    // The margin nearer to the passage.
    final onRight = (1 - right) <= left;
    final y = (first.center.dy * size.height - icon / 2)
        .clamp(0.0, math.max(0.0, size.height - icon))
        .toDouble();
    var x = onRight ? right * size.width + gap : left * size.width - gap - icon;
    Rect at(double x) => Rect.fromLTWH(x, y, icon, icon);
    // Step outwards past icons already on this line.
    while (placed.any((p) => p.overlaps(at(x)))) {
      x += onRight ? icon + gap / 2 : -(icon + gap / 2);
    }
    x = x.clamp(0.0, math.max(0.0, size.width - icon)).toDouble();
    placed.add(at(x));
    out.add(Offset(x, y));
  }
  return out;
}
