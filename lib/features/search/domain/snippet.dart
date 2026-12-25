import '../../reader/search/text_search.dart';

/// A piece of text around its first match, and where the matches are in it.
class Snippet {
  const Snippet(this.text, this.matches);
  final String text;
  final List<(int, int)> matches;
}

final _spaces = RegExp(r'\s+');

/// The part of [source] around the first match of [query], cut at word
/// edges; null when there is no match.
Snippet? snippetOf(
  String source,
  String query, {
  int before = 50,
  int after = 110,
}) {
  final text = source.replaceAll(_spaces, ' ').trim();
  final all = findMatches(text, query);
  if (all.isEmpty) return null;
  final (first, firstEnd) = all.first;
  var from = first - before;
  if (from <= 0) {
    from = 0;
  } else {
    final space = text.indexOf(' ', from);
    from = space >= 0 && space < first ? space + 1 : first;
  }
  var to = firstEnd + after;
  if (to >= text.length) {
    to = text.length;
  } else {
    final space = text.lastIndexOf(' ', to);
    to = space > firstEnd ? space : firstEnd;
  }
  final lead = from > 0 ? '…' : '';
  final shift = lead.length - from;
  return Snippet(
    '$lead${text.substring(from, to)}${to < text.length ? '…' : ''}',
    [
      for (final (s, e) in all)
        if (e <= to) (s + shift, e + shift),
    ],
  );
}
