import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../domain/lemmatizer.dart';

/// One meaning of a word.
class Sense {
  const Sense({
    required this.definition,
    required this.examples,
    required this.synonyms,
  });
  final String definition;
  final List<String> examples;

  /// Other words with this meaning (at most a few).
  final List<String> synonyms;
}

/// The meanings of one base form in one part of speech.
class DictEntry {
  const DictEntry({
    required this.lemma,
    required this.pos,
    required this.senses,
  });
  final String lemma;
  final Pos pos;

  /// Most frequent meaning first.
  final List<Sense> senses;
}

/// Result of looking up a word as it appears in the text.
class Lookup {
  const Lookup(this.word, this.entries);
  final String word;
  final List<DictEntry> entries;

  bool get found => entries.isNotEmpty;

  /// The base form to save and translate ("running" → "run"): the word
  /// itself if the dictionary knows it, else the first base form found.
  String get lemma => entries.isEmpty ? cleanWord(word) : entries.first.lemma;

  /// A short definition for a saved word: the first meaning of each part of
  /// speech, e.g. "noun: …\nverb: …".
  String summary({int perPos = 1}) => [
    for (final e in entries)
      for (final s in e.senses.take(perPos)) '${e.pos.name}. ${s.definition}',
  ].join('\n');
}

/// Offline English dictionary: Princeton WordNet 3.0 (about 117,000
/// meanings) in a read-only SQLite file.
class EnglishDictionary {
  EnglishDictionary._(this._db, this.exceptions);

  final Database _db;

  /// Irregular forms: "went" → [(go, verb)].
  final Map<String, List<(String, Pos)>> exceptions;

  static EnglishDictionary open(String path) {
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    final exc = <String, List<(String, Pos)>>{};
    for (final r in db.select('SELECT form, lemma, pos FROM exceptions')) {
      (exc[r['form'] as String] ??= []).add((
        r['lemma'] as String,
        Pos.values.byName(r['pos'] as String),
      ));
    }
    return EnglishDictionary._(db, exc);
  }

  late final _senses = _db.prepare(
    'SELECT s.id, s.pos, s.definition, s.examples FROM senses x '
    'JOIN synsets s ON s.id = x.synset WHERE x.lemma = ? ORDER BY x.rank',
  );
  late final _synonyms = _db.prepare(
    'SELECT lemma FROM senses WHERE synset = ? AND lemma <> ? '
    'ORDER BY rank LIMIT 4',
  );

  /// Looks [word] up through its base forms. Entries come grouped by base
  /// form and part of speech, the word as written first.
  Lookup lookup(String word, {int maxSensesPerPos = 8}) {
    final entries = <DictEntry>[];
    final done = <String>{};
    for (final f in baseForms(word, exceptions: exceptions)) {
      final rows = _senses.select([f.lemma]);
      final byPos = <Pos, List<Sense>>{};
      for (final r in rows) {
        final pos = Pos.values.byName(r['pos'] as String);
        if (f.pos != null && f.pos != pos) continue;
        if (!done.add('${f.lemma}|${pos.name}|${r['id']}')) continue;
        final list = byPos[pos] ??= [];
        if (list.length >= maxSensesPerPos) continue;
        final examples = (r['examples'] as String)
            .split('\n')
            .where((e) => e.trim().isNotEmpty)
            .toList();
        list.add(
          Sense(
            definition: r['definition'] as String,
            examples: examples,
            synonyms: [
              for (final s in _synonyms.select([r['id'], f.lemma]))
                s['lemma'] as String,
            ],
          ),
        );
      }
      // The part of speech with more meanings is usually the main one
      // ("buy" the verb before "a good buy").
      final parts = byPos.entries.where((e) => e.value.isNotEmpty).toList()
        ..sort((a, b) => b.value.length.compareTo(a.value.length));
      for (final MapEntry(key: pos, value: senses) in parts) {
        entries.add(DictEntry(lemma: f.lemma, pos: pos, senses: senses));
      }
    }
    return Lookup(word, entries);
  }

  /// Whether [lemma] is a dictionary word (any part of speech).
  bool knows(String lemma) => _senses.select([lemma]).isNotEmpty;

  void close() {
    _senses.close();
    _synonyms.close();
    _db.close();
  }
}

/// Unpacks the bundled dictionary (gzip asset, ~6 MB) into app storage on
/// first use (~15 MB), then opens it.
class DictionaryInstaller {
  const DictionaryInstaller({
    this.asset = 'assets/dictionary/wordnet.sqlite.gz',
    this.fileName = 'wordnet-3.0-v1.sqlite',
  });

  final String asset;

  /// Versioned: a new dictionary build gets a new name and replaces the old.
  final String fileName;

  Future<EnglishDictionary> open({Directory? dir}) async {
    final base = dir ?? await getApplicationSupportDirectory();
    final folder = Directory(p.join(base.path, 'dictionary'));
    final file = File(p.join(folder.path, fileName));
    if (!await file.exists()) {
      await folder.create(recursive: true);
      final data = await rootBundle.load(asset);
      final bytes = await compute(
        _gunzip,
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
      // Remove older dictionary builds.
      await for (final f in folder.list()) {
        if (f is File && f.path != file.path) await f.delete();
      }
    }
    return EnglishDictionary.open(file.path);
  }
}

Uint8List _gunzip(Uint8List gz) => Uint8List.fromList(gzip.decode(gz));

final dictionaryInstallerProvider = Provider<DictionaryInstaller>(
  (ref) => const DictionaryInstaller(),
);

/// The opened dictionary (null if it could not be opened).
final englishDictionaryProvider = FutureProvider<EnglishDictionary?>((
  ref,
) async {
  try {
    final d = await ref.watch(dictionaryInstallerProvider).open();
    ref.onDispose(d.close);
    return d;
  } catch (e) {
    debugPrint('Dictionary unavailable: $e');
    return null;
  }
});
