import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../pdf/page_text_cache.dart';
import '../domain/ocr_text.dart';
import 'ocr_engine.dart';
import 'ocr_store.dart';

/// Reads the scanned pages of the open book: the page being looked at, and
/// all others once the user asked for the [whole] book. One page at a time;
/// it carries on the next time the book is opened.
class BookOcr extends ChangeNotifier {
  BookOcr({
    required this.pdf,
    required this.texts,
    required this.engine,
    required this.hash,
    required this.store,
    this.onRead,
  }) {
    texts.recognized = _recognized;
    _whole = store?.isWhole(hash) ?? false;
    engine.available().then((yes) {
      if (_disposed || !yes) return;
      _available = true;
      notifyListeners();
      _run();
    });
  }

  final PdfDocument pdf;
  final PageTextCache texts;
  final OcrEngine engine;
  final String hash;

  /// Null for a password-protected book: its text is only kept in memory,
  /// since stored it would lie there without that protection.
  final OcrStore? store;

  /// A scanned page has just been read.
  final void Function(int page, PageText text)? onRead;

  bool _available = false, _whole = false, _running = false;
  bool _paused = false, _disposed = false;
  int _visible = 0;

  /// Pages with nothing left to do: they have text, or were read or failed.
  final _done = <int>{};
  final _memory = <int, PageText>{};
  final _asked = <int, Future<PageText?>>{};
  Future<void> _turn = Future.value();
  int _readNow = 0;

  bool get available => _available;
  bool get whole => _whole;
  int get pagesDone => _done.length;
  int get pageCount => pdf.pages.length;

  /// Scanned pages read since the book was opened.
  int get pagesRead => _readNow;
  bool get finished => _done.length == pageCount;

  PageText? _recognized(int page) =>
      store == null ? _memory[page] : store!.page(hash, page);

  /// [page] is on screen: it is read before the others.
  void visit(int page) {
    _visible = page;
    _run();
  }

  /// Reads the whole book, or stops doing so.
  void setWhole(bool whole) {
    if (_whole == whole) return;
    _whole = whole;
    store?.setWhole(hash, whole);
    notifyListeners();
    _run();
  }

  /// No reading while the app is in the background.
  void setPaused(bool paused) {
    _paused = paused;
    _run();
  }

  /// The text of [page], read from its picture first if it is a scan.
  Future<PageText?> textOf(int page) async {
    if (_available && !_done.contains(page)) await _read(page);
    return texts.get(page);
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    try {
      while (_available && !_paused && !_disposed) {
        final page = _next();
        if (page == null) break;
        await _read(page);
      }
    } finally {
      _running = false;
    }
  }

  int? _next() {
    if (!_done.contains(_visible)) return _visible;
    if (!_whole) return null;
    for (var k = 1; k < pageCount; k++) {
      final i = (_visible + k) % pageCount;
      if (!_done.contains(i)) return i;
    }
    return null;
  }

  /// One at a time, each page once.
  Future<PageText?> _read(int page) => _asked[page] ??= () {
    final result = _turn.then((_) => _readPage(page));
    _turn = result;
    // A block: returning the removed future would make it wait for itself.
    return result.whenComplete(() {
      _asked.remove(page);
    });
  }();

  Future<PageText?> _readPage(int page) async {
    if (_disposed || _done.contains(page)) return null;
    PageText? read;
    try {
      final had = await texts.get(page);
      if (_disposed) return null;
      if (texts.isScan(page, had)) {
        final words = await _words(page);
        if (_disposed) return null;
        read = pageTextOf(words);
        store == null ? _memory[page] = read : store!.put(hash, page, words);
        _readNow++;
        texts.forget(page);
        final text = await texts.get(page);
        if (_disposed) return null;
        if (text != null && !text.isEmpty) onRead?.call(page, text);
      }
    } catch (e) {
      if (_disposed) return null;
      // Tried again when the book is next opened.
      debugPrint('Page $page not read: $e');
    }
    _done.add(page);
    if (_whole && finished) {
      _whole = false;
      store?.setWhole(hash, false);
    }
    notifyListeners();
    return read;
  }

  Future<List<OcrWord>> _words(int page) async {
    final p = pdf.pages[page];
    // Of 150 to 300 dpi, 250 read full Arabic pages most reliably. Some
    // scans claim to be metres wide.
    final scale = math.min(250 / 72, 3000 / math.max(p.width, p.height));
    final image = await p.render(
      fullWidth: p.width * scale,
      fullHeight: p.height * scale,
      backgroundColor: 0xFFFFFFFF,
    );
    if (image == null) throw StateError('not rendered');
    try {
      return await engine.read(
        image.pixels,
        image.width,
        image.height,
        dpi: math.max(70, (scale * 72).round()),
      );
    } finally {
      image.dispose();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
