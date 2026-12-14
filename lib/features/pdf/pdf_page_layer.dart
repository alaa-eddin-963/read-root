import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import 'page_render_cache.dart';

/// The part of a page that is on screen once zooming/panning has settled:
/// [visible] is in page-box logical pixels, [scale] the viewer zoom.
@immutable
class PageDetail {
  const PageDetail(this.visible, this.scale);
  final Rect visible;
  final double scale;

  @override
  bool operator ==(Object other) =>
      other is PageDetail && other.visible == visible && other.scale == scale;

  @override
  int get hashCode => Object.hash(visible, scale);
}

/// The static page layer: the PDF page bitmap at the resolution the page box
/// needs, plus (when zoomed in and settled) a sharp render of just the
/// visible region on top.
///
/// It must be laid out at exactly the page box size; the bitmap is drawn with
/// [BoxFit.fill] so it coincides with the annotation coordinate space.
class PdfPageLayer extends StatefulWidget {
  const PdfPageLayer({
    super.key,
    required this.cache,
    required this.pageIndex,
    this.detail,
  });

  final PageRenderCache cache;
  final int pageIndex;
  final ValueListenable<PageDetail?>? detail;

  @override
  State<PdfPageLayer> createState() => _PdfPageLayerState();
}

class _PdfPageLayerState extends State<PdfPageLayer> {
  ui.Image? _image;
  int _imageWidth = 0;
  int _wanted = 0;

  ui.Image? _patch;
  Rect _patchRect = Rect.zero;
  int _patchGen = 0;
  PdfPageRenderCancellationToken? _patchToken;
  Timer? _patchTimer;
  Size _box = Size.zero;
  double _dpr = 1;

  @override
  void initState() {
    super.initState();
    widget.detail?.addListener(_onDetail);
  }

  @override
  void didUpdateWidget(PdfPageLayer old) {
    super.didUpdateWidget(old);
    if (old.detail != widget.detail) {
      old.detail?.removeListener(_onDetail);
      widget.detail?.addListener(_onDetail);
    }
    if (old.pageIndex != widget.pageIndex || old.cache != widget.cache) {
      _setImage(null, 0);
      _clearPatch();
      _wanted = 0;
    }
  }

  @override
  void dispose() {
    widget.detail?.removeListener(_onDetail);
    _patchTimer?.cancel();
    _patchToken?.cancel();
    _image?.dispose();
    _patch?.dispose();
    super.dispose();
  }

  void _setImage(ui.Image? img, int width) {
    final old = _image;
    _image = img;
    _imageWidth = width;
    old?.dispose();
  }

  void _request(Size box, double dpr) {
    final width = widget.cache.widthFor(box.width, dpr);
    if (width == _wanted) return;
    _wanted = width;
    if (_image == null || _imageWidth < width) {
      // Show the best bitmap already in memory immediately (no blank page),
      // then fetch the right resolution.
      final best = widget.cache.peekBest(widget.pageIndex, width);
      if (best != null) _setImage(best, best.width);
    }
    if (_imageWidth == width) return;
    final page = widget.pageIndex;
    widget.cache.get(page, width).then((img) {
      if (!mounted || page != widget.pageIndex || width != _wanted) {
        img?.dispose();
        return;
      }
      if (img != null) setState(() => _setImage(img, width));
    });
  }

  /// Called once zooming/panning has settled. A patch rendered for another
  /// scale stays up until its replacement is ready: it is in page-box
  /// coordinates, so it is still in exactly the right place, just at a
  /// slightly different sharpness.
  void _onDetail() {
    _patchTimer?.cancel();
    final d = widget.detail?.value;
    if (d == null || d.scale < 1.25) {
      if (_patch != null) setState(_clearPatch);
      return;
    }
    _patchTimer = Timer(
      const Duration(milliseconds: 60),
      () => _renderPatch(d),
    );
  }

  Future<void> _renderPatch(PageDetail d) async {
    if (!mounted || _box.isEmpty) return;
    final region = d.visible.intersect(Offset.zero & _box);
    if (region.isEmpty) return;
    // A little margin so small pans stay sharp.
    final r = region.inflate(24 / d.scale).intersect(Offset.zero & _box);
    final gen = ++_patchGen;
    _patchToken?.cancel();
    final token = _patchToken = widget.cache.doc.pages[widget.pageIndex]
        .createCancellationToken();
    final img = await widget.cache.renderRegion(
      widget.pageIndex,
      _box,
      r,
      d.scale,
      _dpr,
      token: token,
    );
    if (!mounted || gen != _patchGen || img == null) {
      img?.dispose();
      return;
    }
    setState(() {
      _patch?.dispose();
      _patch = img;
      _patchRect = r;
    });
  }

  void _clearPatch() {
    _patchGen++;
    _patchToken?.cancel();
    _patch?.dispose();
    _patch = null;
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, c) {
        final box = c.biggest;
        if (box != _box || dpr != _dpr) {
          if (box != _box && _patch != null) _clearPatch();
          _box = box;
          _dpr = dpr;
        }
        if (!box.isEmpty) _request(box, dpr);
        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.white),
            if (_image != null)
              RawImage(
                image: _image,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.medium,
              ),
            if (_patch != null)
              Positioned.fromRect(
                rect: _patchRect,
                child: RawImage(
                  image: _patch,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.low,
                ),
              ),
          ],
        );
      },
    );
  }
}
