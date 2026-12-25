// "Hide words": a passage becomes a question with gaps, and the hidden
// words its answer.

const kGap = '_____';

/// The words of [passage], as shown for picking.
List<String> clozeWords(String passage) => [
  for (final w in passage.split(RegExp(r'\s+')))
    if (w.isNotEmpty) w,
];

final _edges = RegExp(
  r'^([^\p{L}\p{N}]*)(.*?)([^\p{L}\p{N}\p{M}]*)$',
  unicode: true,
  dotAll: true,
);

/// Hides the words at [hidden]. Neighbouring hidden words share one gap, so
/// the gap does not give their number away; punctuation around a gap stays.
({String question, String answer}) makeCloze(
  List<String> words,
  Set<int> hidden,
) {
  final question = <String>[];
  final answer = <String>[];
  for (var i = 0; i < words.length; i++) {
    if (!hidden.contains(i)) {
      question.add(words[i]);
      continue;
    }
    final from = i;
    while (hidden.contains(i + 1) && i + 1 < words.length) {
      i++;
    }
    final m = _edges.firstMatch(words.sublist(from, i + 1).join(' '))!;
    question.add('${m[1]}$kGap${m[3]}');
    answer.add(m[2]!);
  }
  return (question: question.join(' '), answer: answer.join(' / '));
}
