import 'dart:ui';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/features/annotation/domain/stroke.dart';
import 'package:read_root/features/reading_progress/domain/reading_day.dart';
import 'package:read_root/features/study/data/study_repository.dart';
import 'package:read_root/features/study/domain/cloze.dart';
import 'package:read_root/features/study/domain/highlighted_text.dart';
import 'package:read_root/features/vocabulary/domain/review_schedule.dart';

Stroke _stroke(
  List<(double, double)> points, {
  double width = 0.03,
  StrokeType type = StrokeType.highlighter,
}) => Stroke(
  id: 's${points.hashCode}',
  type: type,
  color: 0xFFFFEB3B,
  width: width,
  points: [for (final (x, y) in points) StrokePoint(x, y)],
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  seq: 1,
);

/// Lays [lines] out on a page: characters 0.02 wide, lines 0.05 apart.
({String text, List<Rect> rects}) _layout(List<String> lines) {
  final rects = <Rect>[];
  for (final (l, line) in lines.indexed) {
    for (var i = 0; i < line.length; i++) {
      rects.add(Rect.fromLTWH(0.1 + i * 0.02, 0.1 + l * 0.05, 0.02, 0.02));
    }
    if (l < lines.length - 1) rects.add(Rect.zero); // the line break
  }
  return (text: lines.join('\n'), rects: rects);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('hiding words', () {
    test('a gap replaces the word; punctuation stays', () {
      final words = clozeWords('Water boils at  100 degrees, usually.');
      expect(words, hasLength(6));
      expect(makeCloze(words, {4}), (
        question: 'Water boils at 100 _____, usually.',
        answer: 'degrees',
      ));
    });

    test('neighbours share a gap, separate gaps are separate answers', () {
      final words = clozeWords('Water boils at 100 degrees.');
      expect(makeCloze(words, {0, 3, 4}), (
        question: '_____ boils at _____.',
        answer: 'Water / 100 degrees',
      ));
      expect(makeCloze(words, {}).answer, '');
    });

    test('Arabic keeps its diacritics and punctuation', () {
      final words = clozeWords('العِلْمُ، نورٌ؟');
      expect(makeCloze(words, {0}), (
        question: '_____، نورٌ؟',
        answer: 'العِلْمُ',
      ));
      expect(makeCloze(words, {1}).answer, 'نورٌ');
    });
  });

  group('highlighted text', () {
    final page = _layout(['one two three', 'four five six', 'seven']);

    test('only what the highlighter covers', () {
      // "two" is characters 4-6 of the first line.
      expect(
        highlightedPassages(page.text, page.rects, [
          _stroke([(0.19, 0.11), (0.23, 0.11)]),
        ], 1.3),
        ['two'],
      );
    });

    test('lines that follow on join; a gap in between separates', () {
      final joined = [
        _stroke([(0.27, 0.11), (0.35, 0.11)]), // three
        _stroke([(0.11, 0.16), (0.17, 0.16)]), // four
      ];
      expect(highlightedPassages(page.text, page.rects, joined, 1.3), [
        'three four',
      ]);
      expect(
        highlightedPassages(page.text, page.rects, [
          joined.first,
          _stroke([(0.11, 0.21), (0.19, 0.21)]), // seven
        ], 1.3),
        ['three', 'seven'],
      );
    });

    test('pen ink and strokes away from the text give nothing', () {
      expect(
        highlightedPassages(page.text, page.rects, [
          _stroke([(0.1, 0.11), (0.4, 0.11)], type: StrokeType.pen),
          _stroke([(0.1, 0.8), (0.4, 0.8)]),
        ], 1.3),
        isEmpty,
      );
    });
  });

  group('cards and reviews', () {
    const today = '2026-10-30';
    late AppDatabase db;
    late StudyRepository repo;
    late int book;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = StudyRepository(db);
      book = await db.insertDocument(
        DocumentsCompanion.insert(
          contentHash: 'h',
          title: 'Book',
          originalName: 'b.pdf',
          filePath: 'b.pdf',
          fileSize: 1,
          pageCount: 10,
          importedAt: DateTime(2026),
        ),
      );
    });
    tearDown(() => db.close());

    Future<int> add() => repo.add(
      question: ' Why? ',
      answer: ' Because. ',
      source: (documentId: book, title: 'Book', page: 4),
      today: today,
    );

    test('a new card is due at once, then after 1 day, 3 days and about a '
        'week; forgetting brings it back sooner', () async {
      await add();
      var day = today;
      final gaps = <int>[];
      for (var i = 0; i < 3; i++) {
        final c = (await repo.watchCards().first).single;
        expect(c.review.isDue(day), isTrue);
        final next = await repo.grade(c, ReviewGrade.good, day);
        gaps.add(next.intervalDays);
        expect(next.dueDay, addDays(day, next.intervalDays));
        day = next.dueDay;
      }
      expect(gaps.take(2), [1, 3]);
      expect(gaps.last, inInclusiveRange(6, 9));

      final c = (await repo.watchCards().first).single;
      final next = await repo.grade(c, ReviewGrade.again, day);
      expect(next.intervalDays, lessThan(gaps.last));
      expect(next.lapses, 1);
    });

    test('editing trims the text and keeps the schedule', () async {
      final id = await add();
      final c = (await repo.watchCards().first).single;
      expect((c.question, c.answer), ('Why?', 'Because.'));
      await repo.grade(c, ReviewGrade.good, today);
      await repo.edit(id, question: 'How?', answer: 'So.');
      final after = (await repo.watchCards().first).single;
      expect((after.question, after.answer), ('How?', 'So.'));
      expect(after.review.reviews, 1);
      expect(after.pageIndex, 4);
    });

    test('summary and finished date do not overwrite each other', () async {
      await repo.saveSummary(book, 'mine');
      await repo.setFinished(book, true);
      await repo.saveSummary(book, 'mine, longer');
      final r = (await repo.review(book))!;
      expect(r.summary, 'mine, longer');
      expect(r.finishedAt, isNotNull);
      await repo.setFinished(book, false);
      expect((await repo.review(book))!.finishedAt, isNull);
      expect((await repo.review(book))!.summary, 'mine, longer');
    });

    test('deleting a book deletes its review but keeps its cards', () async {
      await add();
      await repo.saveSummary(book, 'mine');
      await db.deleteDocument(book);
      expect(await repo.review(book), isNull);
      expect((await repo.watchCards().first).single.documentTitle, 'Book');
    });

    test('a review is offered only for a book that was read', () async {
      Future<void> read(int pages) async {
        for (var p = 0; p < pages; p++) {
          await db.recordPageRead(today, book, p, 'Book', DateTime(2026), 5);
        }
      }

      expect(await repo.shouldOfferReview(book, 1), isFalse);
      await read(4);
      expect(await repo.shouldOfferReview(book, 10), isFalse);
      await read(5);
      expect(await repo.shouldOfferReview(book, 10), isTrue);
      await repo.setFinished(book, true);
      expect(await repo.shouldOfferReview(book, 10), isFalse);
    });
  });
}
