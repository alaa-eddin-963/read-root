import 'dart:math' as math;
import 'dart:ui';

import '../../../core/utils/text_fold.dart';

/// A word found in a page's text.
class WordHit {
  const WordHit({
    required this.word,
    required this.start,
    required this.end,
    required this.rects,
    required this.sentence,
  });

  final String word;

  /// Range in the page text, `[start, end)`.
  final int start, end;

  /// Boxes of the word, normalised to the page, one per line.
  final List<Rect> rects;

  /// The sentence around the word, whitespace collapsed (≤ 300 chars).
  final String sentence;
}

final _wordChar = RegExp(r'[\p{L}\p{M}\p{N}]', unicode: true);
const _joiners = {"'", '’', '-', '‑'};

/// Line breaks are not sentence ends: PDF text breaks lines mid-sentence.
const _sentenceEnd = {'.', '!', '?', '؟', '۔'};

bool isWordChar(String c) => _wordChar.hasMatch(c);

/// Identity of a saved word: folded (case, Arabic diacritics, tatweel and
/// letter variants) and stripped of surrounding punctuation.
String normalizeWord(String word) => FoldedText(word.trim()).text;

/// The word under [point] (normalised page coordinates). A character box
/// counts if [point] is inside it grown by [tolerance] (in page widths);
/// the nearest such box wins (0.012 ≈ a fingertip's slack on a tablet page). Returns null over blank areas or punctuation.
WordHit? wordAt(
  String text,
  List<Rect> charRects,
  Offset point, {
  double tolerance = 0.012,
}) {
  var best = -1;
  var bestDist = double.infinity;
  final n = math.min(text.length, charRects.length);
  for (var i = 0; i < n; i++) {
    final r = charRects[i];
    if (r == Rect.zero || !isWordChar(text[i])) continue;
    if (!r.inflate(tolerance).contains(point)) continue;
    final d = (r.center - point).distanceSquared;
    if (d < bestDist) {
      bestDist = d;
      best = i;
    }
  }
  if (best < 0) return null;
  return wordAtIndex(text, charRects, best);
}

/// The word containing character [index].
WordHit? wordAtIndex(String text, List<Rect> charRects, int index) {
  if (index < 0 || index >= text.length || !isWordChar(text[index])) {
    return null;
  }
  bool inWord(int i) {
    if (i < 0 || i >= text.length) return false;
    if (isWordChar(text[i])) return true;
    // "don't", "e-mail": a joiner between two word characters.
    return _joiners.contains(text[i]) &&
        i > 0 &&
        i + 1 < text.length &&
        isWordChar(text[i - 1]) &&
        isWordChar(text[i + 1]);
  }

  var start = index, end = index + 1;
  while (inWord(start - 1)) {
    start--;
  }
  while (inWord(end)) {
    end++;
  }
  final rects = <Rect>[];
  for (var i = start; i < end && i < charRects.length; i++) {
    if (charRects[i] != Rect.zero) rects.add(charRects[i]);
  }
  return WordHit(
    word: text.substring(start, end),
    start: start,
    end: end,
    rects: mergeRects(rects),
    sentence: sentenceAround(text, start, end),
  );
}

/// The sentence containing `[start, end)`: from after the previous sentence
/// end to the next one (inclusive), whitespace collapsed, at most [maxLength]
/// characters kept around the word.
String sentenceAround(String text, int start, int end, {int maxLength = 300}) {
  var a = start;
  while (a > 0 && !_sentenceEnd.contains(text[a - 1])) {
    a--;
  }
  var b = end;
  while (b < text.length && !_sentenceEnd.contains(text[b])) {
    b++;
  }
  if (b < text.length) b++; // keep the full stop
  var s = text.substring(a, b);
  // A line break inside a paragraph is not a sentence end when the next
  // line continues the sentence; join hyphenated breaks ("acquisi-\ntion").
  s = s
      .replaceAll(RegExp(r'-\s*[\r\n]+\s*'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (s.length <= maxLength) return s;
  final w = text.substring(start, end);
  final at = math.max(0, s.indexOf(w));
  final from = math.max(0, at - maxLength ~/ 2);
  final to = math.min(s.length, from + maxLength);
  return '${from > 0 ? '…' : ''}${s.substring(from, to).trim()}${to < s.length ? '…' : ''}';
}

/// Every occurrence of the words in [normalized] (folded forms) in [text],
/// as whole words. [forms] adds other forms a word may stand for (its base
/// forms: "leads" → "lead"), so inflections of a saved word match too.
/// Returns the boxes per occurrence.
List<List<Rect>> findSavedWords(
  String text,
  List<Rect> charRects,
  Set<String> normalized, {
  Iterable<String> Function(String word)? forms,
}) {
  if (normalized.isEmpty) return const [];
  final out = <List<Rect>>[];
  var i = 0;
  while (i < text.length) {
    if (!isWordChar(text[i])) {
      i++;
      continue;
    }
    final hit = wordAtIndex(text, charRects, i);
    if (hit == null) {
      i++;
      continue;
    }
    final key = normalizeWord(hit.word);
    final match =
        normalized.contains(key) ||
        (forms != null && forms(hit.word).any(normalized.contains));
    if (match && hit.rects.isNotEmpty) out.add(hit.rects);
    i = hit.end;
  }
  return out;
}

/// Merges character boxes that sit on the same line into one box per line.
List<Rect> mergeRects(List<Rect> chars) {
  final out = <Rect>[];
  for (final r in chars) {
    if (out.isNotEmpty) {
      final last = out.last;
      final overlap =
          math.min(last.bottom, r.bottom) - math.max(last.top, r.top);
      final minH = math.min(last.height, r.height);
      if (minH > 0 && overlap > minH * 0.5) {
        out[out.length - 1] = last.expandToInclude(r);
        continue;
      }
    }
    out.add(r);
  }
  return out;
}
