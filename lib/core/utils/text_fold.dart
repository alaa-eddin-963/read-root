/// Text folded for matching, with a map back to the original indices.
class FoldedText {
  FoldedText._(this.text, this.indexMap);

  /// Lower-cases Latin, drops Arabic diacritics (tashkeel) and tatweel and
  /// unifies common letter variants (أ إ آ ٱ → ا, ى → ي), so a search for
  /// "اسلام" also finds "إِسْلَام".
  ///
  /// With [collapseSpaces], spaces and line breaks in a row count as one
  /// space, so a phrase is also found across a line break.
  factory FoldedText(String source, {bool collapseSpaces = false}) {
    final out = StringBuffer();
    final map = <int>[];
    for (var i = 0; i < source.length; i++) {
      final c = source.codeUnitAt(i);
      if (_isIgnorable(c)) continue;
      if (collapseSpaces && _isSpace(c)) {
        if (map.isEmpty || !_isSpace(source.codeUnitAt(map.last))) {
          out.writeCharCode(0x20);
          map.add(i);
        }
        continue;
      }
      out.writeCharCode(_fold(c));
      map.add(i);
    }
    return FoldedText._(out.toString(), map);
  }

  final String text;

  /// `indexMap[i]` is the index in the source of folded character `i`.
  final List<int> indexMap;

  static bool _isIgnorable(int c) =>
      (c >= 0x064B && c <= 0x065F) || c == 0x0670 || c == 0x0640;

  static bool _isSpace(int c) =>
      c == 0x20 || (c >= 0x09 && c <= 0x0D) || c == 0xA0;

  static int _fold(int c) {
    switch (c) {
      case 0x0623 || 0x0625 || 0x0622 || 0x0671:
        return 0x0627;
      case 0x0649:
        return 0x064A;
    }
    if (c >= 0x41 && c <= 0x5A) return c + 32;
    if (c >= 0xC0 && c <= 0xDE && c != 0xD7) return c + 32;
    return c;
  }
}
