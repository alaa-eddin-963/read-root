import '../../../core/database/app_database.dart';
import 'review_schedule.dart';

/// A word kept for later, with where it was met and its review schedule.
class SavedWord {
  const SavedWord({
    required this.id,
    required this.word,
    required this.normalized,
    required this.meaning,
    this.definition = '',
    required this.note,
    required this.context,
    required this.documentId,
    required this.documentTitle,
    required this.pageIndex,
    required this.createdAt,
    required this.updatedAt,
    required this.review,
  });

  factory SavedWord.fromRow(SavedWordRow r) => SavedWord(
    id: r.id,
    word: r.word,
    normalized: r.normalized,
    meaning: r.meaning,
    definition: r.definition,
    note: r.note,
    context: r.context,
    documentId: r.documentId,
    documentTitle: r.documentTitle,
    pageIndex: r.pageIndex,
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
    review: ReviewState(
      dueDay: r.dueDay,
      intervalDays: r.intervalDays,
      ease: r.ease,
      reviews: r.reviews,
      lapses: r.lapses,
    ),
  );

  final int id;
  final String word;
  final String normalized;
  final String meaning;

  /// English dictionary definition ("v. …"), possibly several lines.
  final String definition;
  final String note;

  /// The sentence the word was saved from.
  final String context;
  final int? documentId;
  final String documentTitle;

  /// Zero-based page the word was saved from.
  final int? pageIndex;
  final DateTime createdAt;
  final DateTime updatedAt;
  final ReviewState review;

  SavedWord withReview(ReviewState r) => SavedWord(
    id: id,
    word: word,
    normalized: normalized,
    meaning: meaning,
    definition: definition,
    note: note,
    context: context,
    documentId: documentId,
    documentTitle: documentTitle,
    pageIndex: pageIndex,
    createdAt: createdAt,
    updatedAt: updatedAt,
    review: r,
  );
}

/// Comma-separated values with a UTF-8 byte-order mark, so Excel shows
/// Arabic correctly; also imports into Anki (word, meaning, … columns).
String wordsToCsv(Iterable<SavedWord> words) {
  String cell(Object? v) {
    final s = '${v ?? ''}';
    return s.contains(RegExp(r'[",\r\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  final b = StringBuffer('﻿')
    ..write(
      'word,meaning,definition,note,sentence,book,page,added,next_review\r\n',
    );
  for (final w in words) {
    b
      ..write(
        [
          w.word,
          w.meaning,
          w.definition,
          w.note,
          w.context,
          w.documentTitle,
          w.pageIndex == null ? '' : w.pageIndex! + 1,
          w.createdAt.toIso8601String().substring(0, 10),
          w.review.dueDay,
        ].map(cell).join(','),
      )
      ..write('\r\n');
  }
  return b.toString();
}
