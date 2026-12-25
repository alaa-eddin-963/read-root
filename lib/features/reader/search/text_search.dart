import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/utils/text_fold.dart';
import '../../pdf/page_text_cache.dart';

/// Finds every occurrence of [query] in [source]; returns source index
/// ranges `[start, end)`. Matching is done on folded text.
List<(int, int)> findMatches(String source, String query) {
  final q = FoldedText(query.trim(), collapseSpaces: true).text;
  if (q.isEmpty) return const [];
  final folded = FoldedText(source, collapseSpaces: true);
  final out = <(int, int)>[];
  var from = 0;
  while (true) {
    final i = folded.text.indexOf(q, from);
    if (i < 0) break;
    final start = folded.indexMap[i];
    final end = folded.indexMap[i + q.length - 1] + 1;
    out.add((start, end));
    from = i + q.length;
  }
  return out;
}

/// Merges character boxes that sit on the same line into one box per line.
List<Rect> mergeLineRects(List<Rect> chars) {
  final out = <Rect>[];
  for (final r in chars) {
    if (r.isEmpty && r.width == 0 && r.height == 0) continue;
    if (out.isNotEmpty) {
      final last = out.last;
      final overlap =
          (last.bottom < r.bottom ? last.bottom : r.bottom) -
          (last.top > r.top ? last.top : r.top);
      final minH = last.height < r.height ? last.height : r.height;
      if (minH > 0 && overlap > minH * 0.5) {
        out[out.length - 1] = last.expandToInclude(r);
        continue;
      }
    }
    out.add(r);
  }
  return out;
}

/// One search hit: page index and its boxes normalised to the page (0..1).
class SearchMatch {
  const SearchMatch(this.page, this.rects);
  final int page;
  final List<Rect> rects;
}

/// Searches a document page by page in the background. Listeners are told
/// about progress, hits and whether the document has any text at all.
class PdfSearchController extends ChangeNotifier {
  PdfSearchController(this.doc, {PageTextCache? texts})
    : texts = texts ?? PageTextCache(doc);
  final PdfDocument doc;
  final PageTextCache texts;

  String _query = '';
  List<SearchMatch> _matches = const [];
  int _current = -1;
  int _searchedPages = 0;
  final _found = <int, List<SearchMatch>>{};

  /// Searched pages that are pictures nobody has read the text of.
  final _scans = <int>{};
  bool _running = false;
  int _gen = 0;

  /// Pages that turned out to have extractable text.
  int _pagesWithText = 0;

  String get query => _query;
  List<SearchMatch> get matches => _matches;
  int get currentIndex => _current;
  SearchMatch? get current =>
      _current >= 0 && _current < _matches.length ? _matches[_current] : null;
  bool get running => _running;
  double get progress =>
      doc.pages.isEmpty ? 1 : _searchedPages / doc.pages.length;

  /// True once the whole document was scanned and no page had any text:
  /// a scanned PDF without a text layer.
  bool get noTextLayer =>
      !_running && _searchedPages == doc.pages.length && _pagesWithText == 0;

  /// True if the whole document was searched and most of it is scanned pages
  /// whose text has not been read.
  bool get mostlyUnread =>
      !_running &&
      _searchedPages == doc.pages.length &&
      _scans.length * 2 > doc.pages.length;

  List<SearchMatch> matchesOn(int page) => [
    for (final m in _matches)
      if (m.page == page) m,
  ];

  /// Starts a new search. [startPage] is searched first so the nearest hit
  /// appears quickly.
  Future<void> search(String query, {int startPage = 0}) async {
    final gen = ++_gen;
    _query = query.trim();
    _matches = const [];
    _current = -1;
    _searchedPages = 0;
    _pagesWithText = 0;
    _found.clear();
    _scans.clear();
    if (_query.isEmpty) {
      _running = false;
      notifyListeners();
      return;
    }
    _running = true;
    notifyListeners();

    final n = doc.pages.length;
    var lastNotify = DateTime.now();
    for (var k = 0; k < n; k++) {
      final i = (startPage + k) % n;
      final text = await texts.get(i);
      if (gen != _gen) return; // superseded
      _searchedPages++;
      _look(i, text);
      final now = DateTime.now();
      if (now.difference(lastNotify) > const Duration(milliseconds: 150) ||
          k == n - 1) {
        lastNotify = now;
        _publish();
      }
    }
    _running = false;
    _publish();
  }

  void _look(int i, PageText? text) {
    texts.isScan(i, text) ? _scans.add(i) : _scans.remove(i);
    if (text == null || text.isEmpty) return;
    _pagesWithText++;
    _found[i] = [
      for (final (s, e) in findMatches(text.text, _query))
        if (mergeLineRects(
              text.charRects.sublist(s, e.clamp(s, text.charRects.length)),
            )
            case final rects when rects.isNotEmpty)
          SearchMatch(i, rects),
    ];
  }

  /// The scanned page [i] has now been read: looks for the query there too.
  void pageRead(int i, PageText text) {
    if (_query.isEmpty) return;
    _look(i, text);
    _publish();
  }

  void _publish() {
    final sorted = [
      for (final i in _found.keys.toList()..sort()) ..._found[i]!,
    ];
    final cur = current;
    _matches = sorted;
    if (cur == null) {
      _current = sorted.isEmpty ? -1 : 0;
    } else {
      _current = sorted.indexWhere((m) => identical(m, cur));
      if (_current < 0) _current = 0;
    }
    notifyListeners();
  }

  /// Selects the first match on or after [page].
  void selectNearest(int page) {
    if (_matches.isEmpty) return;
    final i = _matches.indexWhere((m) => m.page >= page);
    _current = i < 0 ? 0 : i;
    notifyListeners();
  }

  SearchMatch? next() => _step(1);
  SearchMatch? previous() => _step(-1);

  SearchMatch? _step(int d) {
    if (_matches.isEmpty) return null;
    _current = (_current + d) % _matches.length;
    if (_current < 0) _current += _matches.length;
    notifyListeners();
    return current;
  }

  void clear() {
    _gen++;
    _query = '';
    _matches = const [];
    _current = -1;
    _running = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _gen++;
    super.dispose();
  }
}
