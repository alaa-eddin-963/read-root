import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

/// The text layer of one page: the characters and, for each, its box
/// normalised to the page (0..1, rotation applied). Boxes of characters with
/// no geometry (spaces, line breaks) are [Rect.zero].
class PageText {
  const PageText(this.text, this.charRects);
  final String text;
  final List<Rect> charRects;

  bool get isEmpty => text.trim().isEmpty;
}

/// Loads page text through PDFium once and keeps the most recent pages.
/// Shared by search, word picking and saved-word underlines.
class PageTextCache {
  PageTextCache(this.doc, {this.capacity = 64});
  final PdfDocument doc;
  final int capacity;

  final _cache = <int, PageText?>{};
  final _inflight = <int, Future<PageText?>>{};

  /// Already loaded text of page [i], without loading it.
  PageText? peek(int i) => _cache[i];

  Future<PageText?> get(int i) {
    if (i < 0 || i >= doc.pages.length) return Future.value();
    if (_cache.containsKey(i)) {
      final v = _cache.remove(i);
      _cache[i] = v; // most recently used
      return Future.value(v);
    }
    return _inflight[i] ??= _load(i);
  }

  Future<PageText?> _load(int i) async {
    try {
      final page = doc.pages[i];
      final t = await page.loadStructuredText();
      final rects = [
        for (final r in t.charRects) _normalise(r.toRect(page: page), page),
      ];
      return _store(i, PageText(t.fullText, rects));
    } catch (e) {
      debugPrint('No text for page $i: $e');
      return _store(i, null);
    } finally {
      _inflight.remove(i);
    }
  }

  PageText? _store(int i, PageText? t) {
    _cache[i] = t;
    while (_cache.length > capacity) {
      _cache.remove(_cache.keys.first);
    }
    return t;
  }

  static Rect _normalise(Rect r, PdfPage page) {
    if (r.width <= 0 && r.height <= 0) return Rect.zero;
    return Rect.fromLTRB(
      r.left / page.width,
      r.top / page.height,
      r.right / page.width,
      r.bottom / page.height,
    );
  }
}
