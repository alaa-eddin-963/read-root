import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/features/dictionary/data/dictionary.dart';
import 'package:read_root/features/dictionary/domain/lemmatizer.dart';

void main() {
  group('base forms (pure rules)', () {
    List<String> lemmas(
      String w, [
      Map<String, List<(String, Pos)>> exc = const {},
    ]) => [for (final f in baseForms(w, exceptions: exc)) f.lemma];

    test('regular inflections', () {
      expect(lemmas('studies'), containsAll(['studies', 'study']));
      expect(lemmas('running'), contains('run'), reason: 'doubled consonant');
      expect(
        lemmas('qualified'),
        containsAll(['qualify', 'qualifie', 'qualified']),
      );
      expect(lemmas('boxes'), contains('box'));
      expect(lemmas('women'), contains('woman'));
      expect(lemmas('bigger'), contains('big'));
    });

    test('irregular forms come before rules; cleaning', () {
      final exc = {
        'went': [('go', Pos.v)],
      };
      expect(baseForms('Went,', exceptions: exc)[1].lemma, 'go');
      expect(cleanWord("“Customer’s”"), 'customer');
      expect(baseForms('  '), isEmpty);
    });
  });

  group('WordNet dictionary (bundled data)', () {
    late Directory dir;
    late EnglishDictionary dict;

    setUpAll(() async {
      dir = await Directory.systemTemp.createTemp('dict');
      final gz = File('assets/dictionary/wordnet.sqlite.gz').readAsBytesSync();
      final file = File('${dir.path}/w.sqlite')
        ..writeAsBytesSync(gzip.decode(gz));
      dict = EnglishDictionary.open(file.path);
    });
    tearDownAll(() async {
      dict.close();
      await dir.delete(recursive: true);
    });

    test(
      'a common word: parts of speech, frequent meaning first, examples',
      () {
        final r = dict.lookup('book');
        expect(r.found, isTrue);
        expect(r.lemma, 'book');
        final noun = r.entries.firstWhere((e) => e.pos == Pos.n);
        expect(noun.senses.first.definition, contains('written work'));
        expect(noun.senses.first.examples, isNotEmpty);
        expect(r.entries.any((e) => e.pos == Pos.v), isTrue, reason: 'to book');
      },
    );

    test('inflected and irregular forms find their base form', () {
      expect(dict.lookup('qualifications').lemma, 'qualification');
      expect(
        dict.lookup('running').entries.map((e) => e.lemma),
        contains('run'),
      );
      expect(dict.lookup('went').entries.map((e) => e.lemma), contains('go'));
      expect(dict.lookup('mice').lemma, 'mouse');
      expect(
        dict.lookup('Studies.').entries.map((e) => e.lemma),
        contains('study'),
      );
    });

    test('synonyms, summary, unknown words', () {
      final r = dict.lookup('buy');
      expect(r.entries.first.senses.first.synonyms, contains('purchase'));
      expect(r.summary(), startsWith('v. '));
      expect(dict.lookup('qwzxv').found, isFalse);
      expect(dict.lookup('qwzxv').lemma, 'qwzxv');
      expect(dict.knows('book'), isTrue);
    });

    test('lookups are fast enough for tapping', () {
      final sw = Stopwatch()..start();
      for (final w in [
        'running',
        'qualifications',
        'went',
        'leads',
        'better',
      ]) {
        dict.lookup(w);
      }
      expect(sw.elapsedMilliseconds, lessThan(500));
    });
  });
}
