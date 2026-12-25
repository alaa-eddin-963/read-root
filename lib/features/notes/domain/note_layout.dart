import 'dart:math' as math;
import 'dart:ui';

import 'note.dart';

/// The area of a page that its text covers, from the normalised boxes of its
/// characters. Null on pages without text.
Rect? textBounds(Iterable<Rect> charRects) {
  Rect? out;
  for (final r in charRects) {
    if (r.isEmpty) continue;
    out = out?.expandToInclude(r) ?? r;
  }
  return out;
}

/// Boxes (in [size]'s units, y down) of the margin icons of [notes]: beside
/// the first line of each passage, in the margin nearer to it, so that no
/// word is covered.
///
/// [text] is the normalised area the page's text covers (see [textBounds]);
/// icons go outside it, shrinking down to 60% of [icon] in a narrow margin.
/// Without it they go at the edge of the page. Icons that would overlap are
/// stacked downwards.
List<Rect> noteIconSpots(
  List<Note> notes,
  Size size,
  double icon, {
  Rect? text,
}) {
  final pad = icon * 0.1;
  final placed = <Rect>[];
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

    var side = icon;
    double x;
    if (text == null) {
      x = onRight ? size.width - side - pad : pad;
    } else {
      // Where the text ends on that side (a drawn box may reach further).
      final edge =
          (onRight ? math.max(right, text.right) : math.min(left, text.left)) *
          size.width;
      final margin = onRight ? size.width - edge : edge;
      side = (margin - 2 * pad).clamp(icon * 0.6, icon).toDouble();
      x = onRight ? edge + pad : edge - pad - side;
    }
    x = x.clamp(0.0, math.max(0.0, size.width - side)).toDouble();

    final maxY = math.max(0.0, size.height - side);
    var box = Rect.fromLTWH(
      x,
      (first.center.dy * size.height - side / 2).clamp(0.0, maxY).toDouble(),
      side,
      side,
    );
    // Step down past icons already here.
    while (box.top < maxY && placed.any((p) => p.overlaps(box))) {
      box = box.shift(Offset(0, math.min(side + pad, maxY - box.top)));
    }
    placed.add(box);
  }
  return placed;
}
