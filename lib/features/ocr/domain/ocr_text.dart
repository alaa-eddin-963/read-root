import 'dart:ui';

import '../../pdf/page_text_cache.dart';

/// A word read from the picture of a page; [box] is normalised to the page.
class OcrWord {
  const OcrWord(this.text, this.box, {this.startsLine = false});
  final String text;
  final Rect box;
  final bool startsLine;
}

final _marks = RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069]');
final _rtl = RegExp('[\u0590-\u08ff\ufb1d-\ufdff\ufe70-\ufefc]');

/// The page text made of [words] in reading order. Only whole words have a
/// known box; it is shared out evenly among the word's characters.
PageText pageTextOf(Iterable<OcrWord> words) {
  final text = StringBuffer();
  final rects = <Rect>[];
  for (final w in words) {
    // Direction marks would split words and spoil searching.
    final word = w.text.replaceAll(_marks, '');
    if (word.isEmpty) continue;
    if (rects.isNotEmpty) {
      text.write(w.startsLine ? '\n' : ' ');
      rects.add(Rect.zero);
    }
    text.write(word);
    final rtl = _rtl.hasMatch(word);
    final step = w.box.width / word.length;
    for (var i = 0; i < word.length; i++) {
      final left = rtl ? w.box.right - (i + 1) * step : w.box.left + i * step;
      rects.add(Rect.fromLTWH(left, w.box.top, step, w.box.height));
    }
  }
  return PageText(text.toString(), rects);
}
