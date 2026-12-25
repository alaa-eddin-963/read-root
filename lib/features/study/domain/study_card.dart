import '../../../core/database/app_database.dart';
import '../../vocabulary/domain/review_schedule.dart';

/// A question about a book, with its answer and review schedule.
class StudyCard {
  const StudyCard({
    required this.id,
    required this.question,
    required this.answer,
    required this.documentId,
    required this.documentTitle,
    required this.pageIndex,
    required this.review,
  });

  factory StudyCard.fromRow(StudyCardRow r) => StudyCard(
    id: r.id,
    question: r.question,
    answer: r.answer,
    documentId: r.documentId,
    documentTitle: r.documentTitle,
    pageIndex: r.pageIndex,
    review: ReviewState(
      dueDay: r.dueDay,
      intervalDays: r.intervalDays,
      ease: r.ease,
      reviews: r.reviews,
      lapses: r.lapses,
    ),
  );

  final int id;
  final String question;
  final String answer;

  /// Where it comes from; the book may have been deleted since.
  final int? documentId;
  final String documentTitle;
  final int? pageIndex;
  final ReviewState review;

  StudyCard withReview(ReviewState r) => StudyCard(
    id: id,
    question: question,
    answer: answer,
    documentId: documentId,
    documentTitle: documentTitle,
    pageIndex: pageIndex,
    review: r,
  );
}
