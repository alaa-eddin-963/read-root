import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../domain/review_schedule.dart';
import '../domain/saved_word.dart';
import '../domain/word_finder.dart';

class VocabularyRepository {
  VocabularyRepository(this._db);
  final AppDatabase _db;

  Stream<List<SavedWord>> watchAll() => _db.watchSavedWords().map(
    (rows) => [for (final r in rows) SavedWord.fromRow(r)],
  );

  Future<SavedWord?> find(String word) async {
    final r = await _db.savedWordByNormalized(normalizeWord(word));
    return r == null ? null : SavedWord.fromRow(r);
  }

  /// Saves [word], or updates it if the same word (in folded form) is
  /// already saved; the first place it was met and its review schedule are
  /// kept. Returns the row id. Throws [ArgumentError] for an empty word.
  Future<int> save({
    required String word,
    required String meaning,
    String definition = '',
    String note = '',
    String context = '',
    int? documentId,
    String documentTitle = '',
    int? pageIndex,
    required String today,
  }) async {
    final w = word.trim();
    final key = normalizeWord(w);
    if (key.isEmpty) throw ArgumentError.value(word, 'word', 'empty');
    final now = DateTime.now();
    final existing = await _db.savedWordByNormalized(key);
    if (existing != null) {
      await _db.updateSavedWord(
        existing.id,
        SavedWordsCompanion(
          word: Value(w),
          meaning: Value(meaning.trim()),
          definition: definition.trim().isEmpty
              ? const Value.absent()
              : Value(definition.trim()),
          note: Value(note.trim()),
          context: existing.context.isEmpty
              ? Value(context)
              : const Value.absent(),
          updatedAt: Value(now),
        ),
      );
      return existing.id;
    }
    return _db.insertSavedWord(
      SavedWordsCompanion.insert(
        word: w,
        normalized: key,
        meaning: Value(meaning.trim()),
        definition: Value(definition.trim()),
        note: Value(note.trim()),
        context: Value(context),
        documentId: Value(documentId),
        documentTitle: Value(documentTitle),
        pageIndex: Value(pageIndex),
        createdAt: now,
        updatedAt: now,
        dueDay: ReviewState.fresh(today).dueDay,
      ),
    );
  }

  Future<void> update(
    int id, {
    String? word,
    String? meaning,
    String? definition,
    String? note,
  }) => _db.updateSavedWord(
    id,
    SavedWordsCompanion(
      word: word == null ? const Value.absent() : Value(word.trim()),
      normalized: word == null
          ? const Value.absent()
          : Value(normalizeWord(word)),
      meaning: meaning == null ? const Value.absent() : Value(meaning.trim()),
      definition: definition == null
          ? const Value.absent()
          : Value(definition.trim()),
      note: note == null ? const Value.absent() : Value(note.trim()),
      updatedAt: Value(DateTime.now()),
    ),
  );

  Future<void> delete(int id) => _db.deleteSavedWord(id);

  Future<ReviewState> grade(SavedWord w, ReviewGrade g, String today) async {
    final next = scheduleNext(w.review, g, today);
    await _db.updateSavedWord(
      w.id,
      SavedWordsCompanion(
        dueDay: Value(next.dueDay),
        intervalDays: Value(next.intervalDays),
        ease: Value(next.ease),
        reviews: Value(next.reviews),
        lapses: Value(next.lapses),
      ),
    );
    return next;
  }
}

final vocabularyRepositoryProvider = Provider<VocabularyRepository>(
  (ref) => VocabularyRepository(ref.watch(databaseProvider)),
);

final savedWordsProvider = StreamProvider<List<SavedWord>>(
  (ref) => ref.watch(vocabularyRepositoryProvider).watchAll(),
);

/// Folded forms of all saved words, for underlining them in the book.
final savedWordKeysProvider = Provider<Set<String>>(
  (ref) => {
    for (final w in ref.watch(savedWordsProvider).value ?? const <SavedWord>[])
      w.normalized,
  },
);

/// Words due for review today.
final dueWordsProvider = Provider<List<SavedWord>>((ref) {
  final today = ref.watch(todayProvider);
  final words = ref.watch(savedWordsProvider).value ?? const <SavedWord>[];
  return [
    for (final w in words)
      if (w.review.isDue(today)) w,
  ]..sort((a, b) => a.review.dueDay.compareTo(b.review.dueDay));
});
