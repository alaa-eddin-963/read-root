import 'dart:math' as math;
import 'dart:ui';

import '../../settings/data/app_settings.dart';

/// Vertical layout of all pages for continuous mode, in un-zoomed content
/// coordinates. Each page keeps its own aspect ratio; pages are centred
/// horizontally in a column as wide as the viewport.
class ContinuousLayout {
  factory ContinuousLayout(
    List<double> aspects,
    Size viewport,
    PageFitMode fit, {
    double gap = 12,
    double padding = 12,
  }) {
    final availW = math.max(1.0, viewport.width - 2 * padding);
    final availH = math.max(1.0, viewport.height - 2 * padding);
    final rects = <Rect>[];
    var y = padding;
    for (final a in aspects) {
      final aspect = a > 0 ? a : 1.0;
      final w = fit == PageFitMode.width
          ? availW
          : math.min(availW, availH * aspect);
      final h = w / aspect;
      rects.add(Rect.fromLTWH((viewport.width - w) / 2, y, w, h));
      y += h + gap;
    }
    final height = rects.isEmpty ? 0.0 : y - gap + padding;
    return ContinuousLayout._(
      rects,
      Size(viewport.width, height),
      viewport,
      padding,
    );
  }

  ContinuousLayout._(
    this.pageRects,
    this.contentSize,
    this.viewport,
    this.padding,
  );

  final List<Rect> pageRects;
  final Size contentSize;
  final Size viewport;
  final double padding;

  int get pageCount => pageRects.length;

  /// The page at content height [y]: the page containing it, or the nearest
  /// one when [y] falls in a gap or outside the content.
  int pageAt(double y) {
    if (pageRects.isEmpty) return 0;
    var lo = 0, hi = pageRects.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (pageRects[mid].top <= y) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    // In the gap after page lo: pick whichever page edge is closer.
    if (y > pageRects[lo].bottom && lo + 1 < pageRects.length) {
      final toNext = pageRects[lo + 1].top - y;
      final toPrev = y - pageRects[lo].bottom;
      return toNext < toPrev ? lo + 1 : lo;
    }
    return lo;
  }

  /// Indices of pages intersecting the content rectangle [r].
  (int, int) visibleRange(Rect r) {
    if (pageRects.isEmpty) return (0, -1);
    var first = pageAt(r.top);
    if (pageRects[first].bottom < r.top && first + 1 < pageCount) first++;
    var last = pageAt(r.bottom);
    if (pageRects[last].top > r.bottom && last > 0) last--;
    return (first, math.max(first, last));
  }

  /// Fraction (0..1) of page [index] at content height [y].
  double fractionIn(int index, double y) {
    final r = pageRects[index];
    return ((y - r.top) / r.height).clamp(0.0, 1.0);
  }
}
