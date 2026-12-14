import 'dart:io';
import 'dart:ui';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/features/annotation/painter/stroke_painter.dart';
import 'package:read_root/features/dictionary/domain/lemmatizer.dart';
import 'package:read_root/features/pdf/page_text_cache.dart';
import 'package:read_root/features/vocabulary/data/translator.dart';
import 'package:read_root/features/vocabulary/data/vocabulary_repository.dart';
import 'package:read_root/features/vocabulary/data/word_translator.dart';
import 'package:read_root/features/vocabulary/domain/review_schedule.dart';
import 'package:read_root/features/vocabulary/domain/saved_word.dart';
import 'package:read_root/features/vocabulary/domain/word_finder.dart';

import 'helpers/pdf_fixtures.dart';

/// Fake text layout: one 0.02-wide box per character on a single line,
/// spaces get no geometry (as PDFium reports them).
List<Rect> layout(String text, {double y = 0.5}) => [
  for (var i = 0; i < text.length; i++)
    text[i] == ' ' || text[i] == '\n'
        ? Rect.zero
        : Rect.fromLTWH(0.1 + i * 0.02, y, 0.018, 0.03),
];

Offset at(int charIndex, {double y = 0.515}) =>
    Offset(0.1 + charIndex * 0.02 + 0.009, y);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('word picking', () {
    test('finds the English word under the point, with its sentence', () {
      const t = 'Most leads die early. Qualify them well! Next one.';
      final hit = wordAt(t, layout(t), at(t.indexOf('Qualify') + 3))!;
      expect(hit.word, 'Qualify');
      expect(hit.sentence, 'Qualify them well!');
      expect(hit.rects, hasLength(1), reason: 'one box per line');
      expect(
        hit.rects.single.left,
        closeTo(0.1 + t.indexOf('Qualify') * 0.02, 1e-9),
      );
    });

    test('apostrophes and hyphens inside a word; blank areas miss', () {
      const t = "don't re-sell it, ok";
      expect(wordAt(t, layout(t), at(2))!.word, "don't");
      expect(wordAt(t, layout(t), at(9))!.word, 're-sell');
      // A tap on the comma snaps to the word right next to it (finger slack).
      expect(wordAt(t, layout(t), at(t.indexOf(',')))!.word, 'it');
      expect(
        wordAt(t, layout(t), const Offset(0.5, 0.9)),
        isNull,
        reason: 'blank',
      );
    });

    test('Arabic words keep their diacritics; normalised form drops them', () {
      const t = 'قال: الإِسْلَامُ دينٌ قيّم';
      final hit = wordAt(t, layout(t), at(t.indexOf('س')))!;
      expect(hit.word, 'الإِسْلَامُ');
      expect(normalizeWord(hit.word), 'الاسلام');
      expect(normalizeWord('Hello'), normalizeWord('hello'));
    });

    test('a slightly-off tap snaps to the nearest letter', () {
      const t = 'one two';
      final p = at(5) + const Offset(0, 0.024); // just below the line
      expect(wordAt(t, layout(t), p)!.word, 'two');
      expect(wordAt(t, layout(t), at(5) + const Offset(0, 0.08)), isNull);
    });

    test('sentences join hyphenated line breaks and are capped', () {
      const t = 'It is an acquisi-\ntion strategy. Other.';
      expect(sentenceAround(t, 9, 16), 'It is an acquisition strategy.');
      final long = '${'word ' * 200}target ${'word ' * 200}.';
      final s = sentenceAround(
        long,
        long.indexOf('target'),
        long.indexOf('target') + 6,
      );
      expect(s.length, lessThanOrEqualTo(302));
      expect(s, contains('target'));
    });

    test('inflected forms of a saved word are underlined too', () {
      const t = 'He leads; she led the leading team. Misleading.';
      final hits = findSavedWords(
        t,
        layout(t),
        {'lead'},
        forms: (w) => [
          for (final f in baseForms(
            w,
            exceptions: {
              'led': [('lead', Pos.v)],
            },
          ))
            normalizeWord(f.lemma),
        ],
      );
      expect(hits, hasLength(3), reason: 'leads, led, leading; not misleading');
    });

    test('saved words are found as whole words only', () {
      const t = 'The lead and the leader; LEAD again';
      final hits = findSavedWords(t, layout(t), {normalizeWord('lead')});
      expect(hits, hasLength(2), reason: 'not "leader"');
      expect(findSavedWords(t, layout(t), {}), isEmpty);
    });
  });

  group('review schedule', () {
    const today = '2026-10-30';
    test('new words are due today; good grows 1 → 3 → ×ease', () {
      var s = ReviewState.fresh(today);
      expect(s.isDue(today), isTrue);
      s = scheduleNext(s, ReviewGrade.good, today);
      expect((s.intervalDays, s.dueDay), (1, '2026-10-31'));
      s = scheduleNext(s, ReviewGrade.good, '2026-10-31');
      expect(s.intervalDays, 3);
      s = scheduleNext(s, ReviewGrade.good, '2026-11-03');
      expect(s.intervalDays, 8); // round(3 × 2.5)
      expect(s.isDue('2026-11-10'), isFalse);
      expect(s.isDue('2026-11-11'), isTrue);
      expect(s.reviews, 3);
    });

    test('again resets to 1 day and lowers ease (not below the floor)', () {
      var s = const ReviewState(dueDay: today, intervalDays: 20, ease: 1.4);
      s = scheduleNext(s, ReviewGrade.again, today);
      expect(s.intervalDays, 1);
      expect(s.ease, kMinEase);
      expect(s.lapses, 1);
    });

    test('easy is longer than good and raises ease', () {
      const s = ReviewState(dueDay: today);
      final good = scheduleNext(s, ReviewGrade.good, today);
      final easy = scheduleNext(s, ReviewGrade.easy, today);
      expect(easy.intervalDays, greaterThan(good.intervalDays));
      expect(easy.intervalDays, greaterThanOrEqualTo(4));
      expect(easy.ease, greaterThan(s.ease));
    });

    test('due days are calendar arithmetic (DST-safe)', () {
      final s = scheduleNext(
        const ReviewState(dueDay: '2026-10-24', intervalDays: 3),
        ReviewGrade.good,
        '2026-10-24',
      );
      expect(s.dueDay, '2026-11-01');
    });
  });

  group('repository', () {
    late AppDatabase db;
    late VocabularyRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = VocabularyRepository(db);
    });
    tearDown(() => db.close());

    test(
      'saving the same word again (other case / diacritics) updates it',
      () async {
        final id = await repo.save(
          word: 'Lead',
          meaning: 'عميل محتمل',
          context: 'Qualify the lead.',
          documentId: 3,
          documentTitle: 'Book',
          pageIndex: 20,
          today: '2026-10-30',
        );
        final again = await repo.save(
          word: 'lead ',
          meaning: 'عميل',
          context: 'Another sentence.',
          today: '2026-11-02',
        );
        expect(again, id);
        final all = await repo.watchAll().first;
        expect(all, hasLength(1));
        final w = all.single;
        expect(w.word, 'lead');
        expect(w.meaning, 'عميل');
        expect(w.context, 'Qualify the lead.', reason: 'first sentence kept');
        expect(w.pageIndex, 20);
        expect(w.review.dueDay, '2026-10-30', reason: 'schedule kept');
        expect((await repo.find('LEAD'))!.id, id);
        expect(
          () => repo.save(word: '  ', meaning: '', today: '2026-10-30'),
          throwsArgumentError,
        );
      },
    );

    test('grade stores the schedule; delete removes', () async {
      final id = await repo.save(
        word: 'سَلام',
        meaning: 'peace',
        today: '2026-10-30',
      );
      final w = (await repo.find('سلام'))!;
      expect(w.id, id);
      await repo.grade(w, ReviewGrade.good, '2026-10-30');
      final g = (await repo.find('سلام'))!;
      expect(g.review.dueDay, '2026-10-31');
      expect(g.review.reviews, 1);
      await repo.update(id, meaning: ' salam ', note: 'greeting');
      expect((await repo.find('سلام'))!.meaning, 'salam');
      await repo.delete(id);
      expect(await repo.find('سلام'), isNull);
    });
  });

  test('CSV export: BOM, header, quoting of commas, quotes and newlines', () {
    final w = SavedWord(
      id: 1,
      word: 'lead',
      normalized: 'lead',
      meaning: 'عميل, محتمل',
      note: 'say "leed"',
      context: 'line one\nline two',
      documentId: 1,
      documentTitle: 'Sales',
      pageIndex: 4,
      createdAt: DateTime(2026, 10, 30),
      updatedAt: DateTime(2026, 10, 30),
      review: const ReviewState(dueDay: '2026-11-01'),
    );
    final csv = wordsToCsv([w]);
    expect(csv.startsWith('﻿word,meaning,definition,'), isTrue);
    expect(
      csv.split('\r\n')[1],
      // Empty definition column after the meaning.
      'lead,"عميل, محتمل",,"say ""leed""","line one\nline two",Sales,5,2026-10-30,2026-11-01'
          .split('\r\n')
          .first,
    );
  });

  test('on-device translation direction', () {
    expect(detectLanguage('lead'), 'en');
    expect(detectLanguage('سَلام'), 'ar');
    expect(targetLanguageFor('lead', 'ar'), 'ar');
    expect(targetLanguageFor('سلام', 'ar'), 'en', reason: 'already Arabic');
    expect(targetLanguageFor('lead', 'en'), 'ar', reason: 'already English');
  });

  test('translate target: Latin words to Arabic, Arabic words to English', () {
    expect(Translator.targetFor('lead'), 'ar');
    expect(Translator.targetFor('سلام'), 'en');
  });

  test('rainbow colours cycle along the stroke', () {
    expect(rainbowAt(0), isNot(rainbowAt(kRainbowCycle / 2)));
    expect(rainbowAt(0).toARGB32(), rainbowAt(kRainbowCycle).toARGB32());
    expect(kRainbowColor >> 24, 1, reason: 'never a real (opaque) ink colour');
  });

  test('upgrading a v2 database adds saved words and keeps everything', () async {
    final db = AppDatabase(
      NativeDatabase.memory(
        setup: (raw) {
          if (raw.select('PRAGMA user_version').first.values.first != 0) return;
          // v2 = current schema without saved_words.
          raw.execute(
            'CREATE TABLE "documents" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
            '"content_hash" TEXT NOT NULL UNIQUE, "title" TEXT NOT NULL, '
            '"original_name" TEXT NOT NULL, "file_path" TEXT NOT NULL, '
            '"file_size" INTEGER NOT NULL, "page_count" INTEGER NOT NULL, '
            '"encrypted" INTEGER NOT NULL DEFAULT 0 CHECK ("encrypted" IN (0, 1)), '
            '"imported_at" INTEGER NOT NULL, "last_opened_at" INTEGER NULL, '
            '"last_page" INTEGER NOT NULL DEFAULT 0, "reading_mode" INTEGER NOT NULL '
            'DEFAULT 0, "direction" INTEGER NOT NULL DEFAULT 0, "target_date" TEXT NULL)',
          );
          raw.execute(
            'CREATE TABLE "reading_days" ("day" TEXT NOT NULL, "pages_read" INTEGER '
            'NOT NULL DEFAULT 0, "goal_pages" INTEGER NOT NULL, "reading_seconds" '
            'INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("day"))',
          );
          for (final t in ['annotations', 'bookmarks', 'page_reads']) {
            raw.execute(
              'CREATE TABLE "$t" (x INTEGER)',
            ); // contents irrelevant here
          }
          raw.execute(
            "INSERT INTO documents (content_hash, title, original_name, file_path, "
            "file_size, page_count, imported_at) VALUES ('h', 'Kept', 'k.pdf', 'p', 1, 2, 0)",
          );
          raw.execute(
            "INSERT INTO reading_days VALUES ('2026-10-01', 3, 5, 60)",
          );
          raw.execute('PRAGMA user_version = 2');
        },
      ),
    );
    addTearDown(db.close);
    expect((await db.documentById(1))!.title, 'Kept');
    expect((await db.watchReadingDays().first).single.pagesRead, 3);
    final repo = VocabularyRepository(db);
    await repo.save(word: 'kept', meaning: 'm', today: '2026-10-30');
    expect(await repo.find('kept'), isNotNull);
  });

  test('upgrading a v3 database adds the definition column and keeps saved '
      'words with their review schedule', () async {
    final db = AppDatabase(
      NativeDatabase.memory(
        setup: (raw) {
          if (raw.select('PRAGMA user_version').first.values.first != 0) return;
          // v3 saved_words, exactly as drift created it (no definition).
          raw.execute(
            'CREATE TABLE "saved_words" ("id" INTEGER NOT NULL PRIMARY KEY '
            'AUTOINCREMENT, "word" TEXT NOT NULL, "normalized" TEXT NOT NULL '
            'UNIQUE, "meaning" TEXT NOT NULL DEFAULT \'\', "note" TEXT NOT NULL '
            'DEFAULT \'\', "context" TEXT NOT NULL DEFAULT \'\', "document_id" '
            'INTEGER NULL, "document_title" TEXT NOT NULL DEFAULT \'\', '
            '"page_index" INTEGER NULL, "created_at" INTEGER NOT NULL, '
            '"updated_at" INTEGER NOT NULL, "due_day" TEXT NOT NULL, '
            '"interval_days" INTEGER NOT NULL DEFAULT 0, "ease" REAL NOT NULL '
            'DEFAULT 2.5, "reviews" INTEGER NOT NULL DEFAULT 0, "lapses" '
            'INTEGER NOT NULL DEFAULT 0)',
          );
          raw.execute(
            "INSERT INTO saved_words (word, normalized, meaning, created_at, "
            "updated_at, due_day, interval_days, reviews) VALUES "
            "('lead', 'lead', 'عميل', 0, 0, '2026-11-05', 8, 3)",
          );
          for (final t in [
            'documents',
            'annotations',
            'bookmarks',
            'reading_days',
            'page_reads',
          ]) {
            raw.execute('CREATE TABLE "$t" (x INTEGER)');
          }
          raw.execute('PRAGMA user_version = 3');
        },
      ),
    );
    addTearDown(db.close);
    final repo = VocabularyRepository(db);
    final w = (await repo.find('lead'))!;
    expect(w.meaning, 'عميل');
    expect(w.definition, '');
    expect(
      (w.review.dueDay, w.review.intervalDays, w.review.reviews),
      ('2026-11-05', 8, 3),
    );
    await repo.update(w.id, definition: 'n. a clue');
    expect((await repo.find('lead'))!.definition, 'n. a clue');
  });

  test('picks a word from a real PDF text layer', () async {
    await pdfrxInitialize();
    final dir = await Directory.systemTemp.createTemp('vocab');
    addTearDown(() => dir.delete(recursive: true));
    final f = await writePdf(
      dir,
      'w.pdf',
      buildPdf(const [
        FixturePage(612, 792, text: 'Qualify the lead. Then sell.'),
      ]),
    );
    final doc = await PdfDocument.openFile(f.path);
    addTearDown(doc.dispose);
    final texts = PageTextCache(doc);
    final t = (await texts.get(0))!;
    final i = t.text.indexOf('lead');
    expect(i, greaterThan(0));
    final hit = wordAt(t.text, t.charRects, t.charRects[i + 1].center)!;
    expect(hit.word, 'lead');
    expect(hit.sentence, 'Qualify the lead.');
    expect(identical(await texts.get(0), t), isTrue, reason: 'cached');
    final saved = findSavedWords(t.text, t.charRects, {'lead', 'sell'});
    expect(saved, hasLength(2));
  });
}
