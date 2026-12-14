/// English base forms ("lemmas") of a word, following WordNet's "morphy":
/// first irregular forms (went → go), then suffix rules per part of speech
/// (studies → study, running → run/runn… — callers keep only forms the
/// dictionary knows).
library;

/// Part of speech: noun, verb, adjective, adverb.
enum Pos { n, v, a, r }

/// A possible base form and the part of speech it applies to (null: the
/// word as written, any part of speech).
typedef BaseForm = ({String lemma, Pos? pos});

const _rules = <Pos, List<(String, String)>>{
  Pos.n: [
    ('s', ''),
    ('ses', 's'),
    ('xes', 'x'),
    ('zes', 'z'),
    ('ches', 'ch'),
    ('shes', 'sh'),
    ('men', 'man'),
    ('ies', 'y'),
  ],
  Pos.v: [
    ('s', ''),
    ('ies', 'y'),
    ('es', 'e'),
    ('es', ''),
    ('ed', 'e'),
    ('ed', ''),
    ('ing', 'e'),
    ('ing', ''),
    ('ied', 'y'), // not in morphy: qualified → qualify
  ],
  Pos.a: [
    ('er', ''),
    ('est', ''),
    ('er', 'e'),
    ('est', 'e'),
    ('ier', 'y'), // happier → happy
    ('iest', 'y'),
  ],
};

/// Lower-cases and strips what is not part of the word: surrounding
/// punctuation and a possessive "'s".
String cleanWord(String raw) {
  var w = raw.trim().toLowerCase().replaceAll('’', "'");
  w = w.replaceAll(RegExp(r"^[^a-z0-9]+|[^a-z0-9]+$"), '');
  if (w.endsWith("'s")) w = w.substring(0, w.length - 2);
  return w;
}

/// Base-form candidates of [word], most likely first, without duplicates.
/// [exceptions] maps an irregular form to its (lemma, pos) pairs.
List<BaseForm> baseForms(
  String word, {
  Map<String, List<(String, Pos)>> exceptions = const {},
}) {
  final w = cleanWord(word);
  if (w.isEmpty) return const [];
  final out = <BaseForm>[(lemma: w, pos: null)];
  final seen = <String>{'$w|'};
  void add(String lemma, Pos pos) {
    if (lemma.length < 2 || !seen.add('$lemma|${pos.name}')) return;
    out.add((lemma: lemma, pos: pos));
  }

  for (final (lemma, pos) in exceptions[w] ?? const <(String, Pos)>[]) {
    add(lemma, pos);
  }
  for (final MapEntry(key: pos, value: rules) in _rules.entries) {
    for (final (suffix, replacement) in rules) {
      if (w.length > suffix.length && w.endsWith(suffix)) {
        final stem = w.substring(0, w.length - suffix.length) + replacement;
        add(stem, pos);
        // "running" → "runn" → "run": a doubled final consonant.
        if (replacement.isEmpty &&
            (suffix == 'ing' ||
                suffix == 'ed' ||
                suffix == 'er' ||
                suffix == 'est') &&
            stem.length > 2 &&
            stem[stem.length - 1] == stem[stem.length - 2]) {
          add(stem.substring(0, stem.length - 1), pos);
        }
      }
    }
  }
  return out;
}
