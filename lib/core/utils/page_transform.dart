import 'dart:math' as math;
import 'dart:ui';

/// Conversions between *page space* (x,y in 0..1) and the local pixel
/// coordinates of the page box. The page box is the un-zoomed, fitted page
/// widget; zoom/pan is applied above it as a matrix, so pixel coordinates seen
/// by the drawing layer are always page-box coordinates regardless of zoom.
class PageTransform {
  const PageTransform(this.size);
  final Size size;

  Offset toPage(Offset local) =>
      Offset(local.dx / size.width, local.dy / size.height);

  Offset toLocal(Offset page) =>
      Offset(page.dx * size.width, page.dy * size.height);

  /// Stroke widths are stored as a fraction of page width.
  double widthToLocal(double widthFraction) => widthFraction * size.width;
  double widthToPage(double px) => px / size.width;
}

/// Zoom/pan state of a page viewer. [offset] is the translation (in viewport
/// pixels) applied after scaling about the origin: `v = scale * p + offset`.
class ZoomState {
  const ZoomState(this.scale, this.offset);
  static const identity = ZoomState(1, Offset.zero);

  final double scale;
  final Offset offset;

  static const double minScale = 1;
  static const double maxScale = 6;

  bool get isZoomed => scale > 1.02;

  Offset viewportToContent(Offset v) => (v - offset) / scale;
  Offset contentToViewport(Offset c) => c * scale + offset;

  /// Keeps the content covering the viewport when it is larger than it,
  /// and centred when it is smaller.
  ZoomState clamped(Size viewport, Size content) {
    final w = content.width * scale;
    final h = content.height * scale;
    double axis(double o, double view, double size) {
      if (size <= view) return (view - size) / 2;
      return o.clamp(view - size, 0.0);
    }

    return ZoomState(
      scale,
      Offset(
        axis(offset.dx, viewport.width, w),
        axis(offset.dy, viewport.height, h),
      ),
    );
  }

  /// Zooms to [newScale] keeping the content point under [focal] fixed.
  ZoomState zoomAbout(Offset focal, double newScale) {
    final s = newScale.clamp(minScale, maxScale);
    final content = viewportToContent(focal);
    return ZoomState(s, focal - content * s);
  }

  ZoomState panned(Offset delta) => ZoomState(scale, offset + delta);

  @override
  bool operator ==(Object other) =>
      other is ZoomState && other.scale == scale && other.offset == offset;

  @override
  int get hashCode => Object.hash(scale, offset);
}

/// The size of the largest page box with [aspect] (w/h) fitting in [viewport].
Size fitPageSize(Size viewport, double aspect) {
  if (viewport.isEmpty) return Size.zero;
  final w = math.min(viewport.width, viewport.height * aspect);
  return Size(w, w / aspect);
}
