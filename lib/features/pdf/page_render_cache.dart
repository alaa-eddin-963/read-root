import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import 'pdf_engine.dart';

/// Rendered page bitmaps of one open document, with a hard memory budget.
///
/// * Pages are rendered by PDFium on pdfrx's background worker at the width
///   actually needed (page box width × device pixel ratio, rounded up to a
///   [bucket] so small layout changes reuse the same bitmap).
/// * Least recently used bitmaps are evicted once [budgetBytes] is exceeded;
///   the pages currently shown hold their own [ui.Image.clone] handles, so
///   eviction never pulls an image out from under a widget.
/// * Concurrent requests for the same bitmap share one render.
class PageRenderCache {
  PageRenderCache(
    this.doc, {
    this.engine = const PdfEngine(),
    this.budgetBytes = 192 << 20,
    this.maxWidth = 3072,
    this.bucket = 128,
  });

  final PdfDocument doc;
  final PdfEngine engine;
  final int budgetBytes;

  /// Upper bound for full-page renders. Sharper detail when zoomed in comes
  /// from region renders (see [renderRegion]), not from larger full pages.
  final int maxWidth;
  final int bucket;

  /// Insertion-ordered: the first key is the least recently used.
  final _lru = <(int, int), ui.Image>{};
  final _inflight = <(int, int), Future<ui.Image?>>{};
  int _bytes = 0;
  bool _disposed = false;

  int get bytes => _bytes;
  int get length => _lru.length;
  int get pageCount => doc.pages.length;

  /// Aspect ratio (width / height) of page [index], rotation included.
  double aspectOf(int index) {
    final p = doc.pages[index];
    return p.height <= 0 ? 1 : p.width / p.height;
  }

  /// Rounds a requested pixel width to the bitmap width actually rendered.
  int widthFor(double logicalWidth, double devicePixelRatio) {
    final px = (logicalWidth * devicePixelRatio).ceil();
    final b = ((px + bucket - 1) ~/ bucket) * bucket;
    return b.clamp(bucket, maxWidth);
  }

  /// A clone of the bitmap of [page] closest to [width] that is already in
  /// memory (preferring sharper ones), or null. Never renders.
  ui.Image? peekBest(int page, int width) {
    (int, int)? best;
    for (final k in _lru.keys) {
      if (k.$1 != page) continue;
      if (best == null) {
        best = k;
        continue;
      }
      final bOk = best.$2 >= width, kOk = k.$2 >= width;
      if (kOk && (!bOk || k.$2 < best.$2)) best = k;
      if (!kOk && !bOk && k.$2 > best.$2) best = k;
    }
    if (best == null) return null;
    final img = _lru.remove(best)!;
    _lru[best] = img; // mark as recently used
    return img.clone();
  }

  /// The bitmap of [page] at [width] pixels; a clone the caller disposes.
  Future<ui.Image?> get(int page, int width) async {
    if (_disposed || page < 0 || page >= pageCount) return null;
    final key = (page, width);
    final hit = _lru.remove(key);
    if (hit != null) {
      _lru[key] = hit;
      return hit.clone();
    }
    await (_inflight[key] ??= _render(key));
    if (_disposed) return null;
    // Look it up again: under a tight budget another render may already
    // have evicted (and disposed) it.
    return _lru[key]?.clone();
  }

  /// Renders neighbours ahead of time so a page turn never shows a blank
  /// page. Fire and forget.
  void prefetch(int page, int width) {
    if (_disposed || page < 0 || page >= pageCount) return;
    if (_lru.containsKey((page, width)) ||
        _inflight.containsKey((page, width))) {
      return;
    }
    unawaited(get(page, width).then((img) => img?.dispose()));
  }

  Future<ui.Image?> _render((int, int) key) async {
    try {
      final img = await engine.renderPage(doc, key.$1, width: key.$2);
      if (img == null) return null;
      if (_disposed) {
        img.dispose();
        return null;
      }
      _lru[key] = img;
      _bytes += _sizeOf(img);
      _evict(keep: key);
      return img;
    } catch (e) {
      debugPrint('Render of page ${key.$1} failed: $e');
      return null;
    } finally {
      _inflight.remove(key);
    }
  }

  void _evict({required (int, int) keep}) {
    while (_bytes > budgetBytes && _lru.length > 1) {
      final victim = _lru.keys.firstWhere((k) => k != keep);
      final img = _lru.remove(victim)!;
      _bytes -= _sizeOf(img);
      img.dispose();
    }
  }

  /// Renders the sub-rectangle [region] (in page-box logical pixels of a box
  /// [boxSize] wide/high) at [scale] × [devicePixelRatio]. Not cached; used
  /// for the sharp patch shown over a zoomed-in page.
  Future<ui.Image?> renderRegion(
    int page,
    ui.Size boxSize,
    ui.Rect region,
    double scale,
    double devicePixelRatio, {
    PdfPageRenderCancellationToken? token,
  }) async {
    if (_disposed) return null;
    final f = scale * devicePixelRatio;
    final fullW = boxSize.width * f, fullH = boxSize.height * f;
    final x = (region.left * f).floor(), y = (region.top * f).floor();
    final w = math.min((region.width * f).ceil(), 4096);
    final h = math.min((region.height * f).ceil(), 4096);
    if (w <= 0 || h <= 0) return null;
    try {
      final pdfImage = await doc.pages[page].render(
        x: x,
        y: y,
        width: w,
        height: h,
        fullWidth: fullW,
        fullHeight: fullH,
        backgroundColor: 0xFFFFFFFF,
        cancellationToken: token,
      );
      if (pdfImage == null) return null;
      try {
        return await pdfImage.createImage();
      } finally {
        pdfImage.dispose();
      }
    } catch (e) {
      debugPrint('Region render of page $page failed: $e');
      return null;
    }
  }

  static int _sizeOf(ui.Image i) => i.width * i.height * 4;

  void dispose() {
    _disposed = true;
    for (final img in _lru.values) {
      img.dispose();
    }
    _lru.clear();
    _bytes = 0;
  }
}
