import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../../vocabulary/domain/review_schedule.dart';
import '../domain/study_card.dart';

/// Where a card comes from.
typedef CardSource = ({int documentId, String title, int page});

class StudyRepository {
  StudyRepository(this._db);
  final AppDatabase _db;

  Stream<List<StudyCard>> watchCards() => _db.watchStudyCards().map(
    (rows) => [for (final r in rows) StudyCard.fromRow(r)],
  );

  /// Adds a card, due right away.
  Future<int> add({
    required String question,
    required String answer,
    required CardSource source,
    required String today,
  }) {
    final now = DateTime.now();
    return _db.insertStudyCard(
      StudyCardsCompanion.insert(
        question: question.trim(),
        answer: answer.trim(),
        documentId: Value(source.documentId),
        documentTitle: Value(source.title),
        pageIndex: Value(source.page),
        createdAt: now,
        updatedAt: now,
        dueDay: ReviewState.fresh(today).dueDay,
      ),
    );
  }

  /// Changes the text; the review schedule is kept.
  Future<void> edit(
    int id, {
    required String question,
    required String answer,
  }) => _db.updateStudyCard(
    id,
    StudyCardsCompanion(
      question: Value(question.trim()),
      answer: Value(answer.trim()),
      updatedAt: Value(DateTime.now()),
    ),
  );

  Future<void> delete(int id) => _db.deleteStudyCard(id);

  Future<ReviewState> grade(StudyCard c, ReviewGrade g, String today) async {
    final next = scheduleNext(c.review, g, today);
    await _db.updateStudyCard(
      c.id,
      StudyCardsCompanion(
        dueDay: Value(next.dueDay),
        intervalDays: Value(next.intervalDays),
        ease: Value(next.ease),
        reviews: Value(next.reviews),
        lapses: Value(next.lapses),
      ),
    );
    return next;
  }

  Stream<BookReviewRow?> watchReview(int documentId) =>
      _db.watchBookReview(documentId);

  Stream<Set<int>> watchFinished() => _db.watchFinishedBooks().map(
    (rows) => {for (final r in rows) r.documentId},
  );

  Future<BookReviewRow?> review(int documentId) => _db.bookReview(documentId);

  Future<void> saveSummary(int documentId, String summary) =>
      _db.upsertBookReview(
        BookReviewsCompanion(
          documentId: Value(documentId),
          summary: Value(summary),
        ),
      );

  Future<void> setFinished(int documentId, bool finished) =>
      _db.upsertBookReview(
        BookReviewsCompanion(
          documentId: Value(documentId),
          finishedAt: Value(finished ? DateTime.now() : null),
        ),
      );

  /// Whether to offer a review on reaching the last page: the book is not
  /// marked as finished yet, and at least half of the other pages were
  /// really read (not just a jump to the end).
  Future<bool> shouldOfferReview(int documentId, int pageCount) async {
    if ((await review(documentId))?.finishedAt != null) return false;
    final read = await _db.distinctPagesRead(documentId);
    return read > 0 && read * 2 >= pageCount - 1;
  }
}

final studyRepositoryProvider = Provider<StudyRepository>(
  (ref) => StudyRepository(ref.watch(databaseProvider)),
);

/// Every card, newest first.
final studyCardsProvider = StreamProvider<List<StudyCard>>(
  (ref) => ref.watch(studyRepositoryProvider).watchCards(),
);

/// Cards due today, the longest overdue first.
final dueStudyCardsProvider = Provider<List<StudyCard>>((ref) {
  final today = ref.watch(todayProvider);
  final cards = ref.watch(studyCardsProvider).value ?? const <StudyCard>[];
  return [
    for (final c in cards)
      if (c.review.isDue(today)) c,
  ]..sort((a, b) {
    final byDay = a.review.dueDay.compareTo(b.review.dueDay);
    return byDay != 0 ? byDay : a.id.compareTo(b.id);
  });
});

/// Ids of the books marked as finished.
final finishedBooksProvider = StreamProvider<Set<int>>(
  (ref) => ref.watch(studyRepositoryProvider).watchFinished(),
);

final bookReviewProvider = StreamProvider.family<BookReviewRow?, int>(
  (ref, documentId) =>
      ref.watch(studyRepositoryProvider).watchReview(documentId),
);
