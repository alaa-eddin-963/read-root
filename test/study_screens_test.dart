import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/annotation/data/annotation_repository.dart';
import 'package:read_root/features/annotation/domain/stroke.dart';
import 'package:read_root/features/library/domain/document.dart';
import 'package:read_root/features/notes/presentation/notes_layer.dart';
import 'package:read_root/features/pdf/page_text_cache.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/features/study/data/study_repository.dart';
import 'package:read_root/features/study/presentation/book_review_screen.dart';
import 'package:read_root/features/study/presentation/study_screen.dart';
import 'package:read_root/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/reader_harness.dart';

final fixture = ReaderFixture();
late ReaderHarness h;

/// The study screens on a real PDF, and the ways into them from the reader.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUpAll(() => fixture.open());
  tearDownAll(() => fixture.close());
  setUp(() async {
    SharedPreferences.setMockInitialValues({'language': AppLanguage.en.index});
    final prefs = await SharedPreferences.getInstance();
    h = ReaderHarness(fixture, AppDatabase(NativeDatabase.memory()), prefs);
  });
  tearDown(() => h.db.close());

  Future<void> settle(WidgetTester tester, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
      await settle(tester, 1);
    }
    expect(finder, findsOneWidget);
  }

  /// Highlights all of the text of page [index].
  Future<void> highlight(int index) async {
    final t = (await PageTextCache(fixture.pdf).get(index))!;
    final box = t.charRects
        .where((r) => r != Rect.zero)
        .reduce((a, b) => a.expandToInclude(b));
    final at = DateTime(2026);
    await AnnotationRepository(h.db).write([
      PendingStroke(
        (doc: h.docId, page: index),
        Stroke(
          id: 'hl$index',
          type: StrokeType.highlighter,
          color: 0xFFFFEB3B,
          width: 0.04,
          points: [
            StrokePoint(box.left, box.center.dy),
            StrokePoint(box.right, box.center.dy),
          ],
          createdAt: at,
          updatedAt: at,
          seq: 1,
        ),
      ),
    ], []);
  }

  Future<void> pumpScreen(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(h.prefs),
          databaseProvider.overrideWithValue(h.db),
          appStorageProvider.overrideWithValue(AppStorage(fixture.dir)),
        ],
        child: ReadRootApp(home: home),
      ),
    );
    await settle(tester);
  }

  Future<List<StudyCardRow>> cards(WidgetTester tester) async =>
      (await tester.runAsync(() => h.db.watchStudyCards().first))!;

  testWidgets('finished book: a highlight becomes a card with hidden words, '
      'is reviewed, and the summary is kept', (tester) async {
    late LibraryDocument doc;
    await tester.runAsync(() async {
      doc = await h.insertDocument();
      await highlight(2);
    });
    await pumpScreen(tester, BookReviewScreen(document: doc));
    await waitFor(tester, find.text('Third page'));

    await tester.tap(find.byType(Switch));
    await tester.enterText(find.byType(TextField), 'What I remember');

    await tester.tap(find.text('Make a card'));
    await settle(tester);
    final save = find.widgetWithText(FilledButton, 'Save card');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.tap(find.text('Hide words'));
    await settle(tester);
    await tester.tap(find.text('Third'));
    await tester.pump();
    await tester.tap(save);
    await settle(tester);

    final card = (await cards(tester)).single;
    expect((card.question, card.answer), ('_____ page', 'Third'));
    expect((card.documentId, card.pageIndex), (h.docId, 2));
    expect(find.text('Card added'), findsOneWidget);
    expect(find.text('Cards: 1 · Due today: 1'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Review'));
    await settle(tester);
    expect(find.text('_____ page'), findsOneWidget);
    expect(find.text('Third'), findsNothing);
    await tester.tap(find.text('Show answer'));
    await settle(tester);
    expect(find.text('Third'), findsOneWidget);
    // Forgotten: the card returns in the same session.
    await tester.tap(find.text('Again'));
    await settle(tester);
    await tester.tap(find.text('Show answer'));
    await settle(tester);
    await tester.tap(find.text('Knew it'));
    await settle(tester);
    expect(find.text("Today's review is done"), findsOneWidget);
    await tester.tap(find.text('Back'));
    await settle(tester);
    expect(find.text('Cards: 1 · Due today: 0'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    final review = await tester.runAsync(() => h.db.bookReview(h.docId));
    expect(review!.summary, 'What I remember');
    expect(review.finishedAt, isNotNull);
  });

  testWidgets('a summary typed just before leaving is saved', (tester) async {
    final doc = await tester.runAsync(h.insertDocument);
    await pumpScreen(tester, BookReviewScreen(document: doc!));
    await tester.enterText(find.byType(TextField), 'last words');
    await tester.pumpWidget(const SizedBox()); // before the typing pause
    await settle(tester);
    final review = await tester.runAsync(() => h.db.bookReview(h.docId));
    expect(review!.summary, 'last words');
  });

  testWidgets('a missing PDF is explained; the rest still works', (
    tester,
  ) async {
    late LibraryDocument doc;
    await tester.runAsync(() async {
      await h.insertDocument();
      await highlight(0);
      await h.db.customStatement("UPDATE documents SET file_path = 'gone.pdf'");
      doc = LibraryDocument.fromRow((await h.db.documentById(h.docId))!);
    });
    await pumpScreen(tester, BookReviewScreen(document: doc));
    await waitFor(tester, find.textContaining('could not be read'));
    expect(find.byType(TextField), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('all cards: write a question, edit it, delete it', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await h.insertDocument();
      await StudyRepository(h.db).add(
        question: 'Old question',
        answer: 'Old answer',
        source: (documentId: h.docId, title: 'Fixture', page: 1),
        today: '2020-01-01',
      );
    });
    await pumpScreen(tester, const StudyScreen());
    expect(find.text('Due today: 1'), findsOneWidget);
    await tester.tap(find.text('Old question'));
    await settle(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Old question'),
      'New question',
    );
    await tester.pump();
    await tester.tap(find.text('Save card'));
    await settle(tester);
    expect(find.text('New question'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete card'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester);
    expect(await cards(tester), isEmpty);
    expect(find.text('Remember what you read'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  group('from the reader', () {
    // The reader harness runs in Arabic.
    Future<void> openLastPage(WidgetTester tester, {int read = 0}) async {
      late LibraryDocument doc;
      await tester.runAsync(() async {
        doc = await h.insertDocument(lastPage: 1);
        for (var p = 0; p < read; p++) {
          await h.db.recordPageRead(
            '2026-10-30',
            h.docId,
            p,
            'Fixture',
            DateTime(2026),
            5,
          );
        }
        await highlight(0);
      });
      await h.pump(tester, doc);
      await fingerDrag(tester, const Offset(900, 400), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('3 من 3'), findsOneWidget);
      await settle(tester, 4);
    }

    testWidgets('reaching the end offers the review; picking a page there '
        'returns to it', (tester) async {
      await openLastPage(tester, read: 2);
      expect(find.textContaining('وصلت إلى نهاية الكتاب'), findsOneWidget);
      await tester.tap(find.text('راجع الكتاب'));
      await settle(tester);
      expect(find.byType(BookReviewScreen), findsOneWidget);
      final review = await tester.runAsync(() => h.db.bookReview(h.docId));
      expect(review!.finishedAt, isNotNull);

      await waitFor(tester, find.text('First page'));
      final open = find.widgetWithText(TextButton, 'صفحة 1');
      await tester.ensureVisible(open);
      await tester.pump();
      await tester.tap(open);
      await settle(tester);
      expect(find.byType(BookReviewScreen), findsNothing);
      expect(find.text('1 من 3'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the offer goes away by itself (it covers the toolbar)', (
      tester,
    ) async {
      await openLastPage(tester, read: 2);
      expect(find.byType(SnackBar), findsOneWidget);
      await tester.pump(const Duration(seconds: 9));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      await unmount(tester);
    });

    testWidgets('a note becomes a card from its sentence', (tester) async {
      late LibraryDocument doc;
      await tester.runAsync(() async {
        doc = await h.insertDocument();
        await h.db.upsertNote(
          NotesCompanion.insert(
            id: 'n1',
            documentId: h.docId,
            pageIndex: 0,
            anchor: '0.1,0.2,0.5,0.22',
            quote: const Value('A sentence worth keeping'),
            color: 0xFFF9A825,
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
        );
      });
      await h.pump(tester, doc);
      await settle(tester, 4);
      await tester.tap(
        find.descendant(
          of: find.byType(NotesLayer),
          matching: find.byType(GestureDetector),
        ),
      );
      await settle(tester, 4);
      await tester.tap(find.byTooltip('اصنع بطاقة دراسة'));
      await settle(tester, 4);
      await tester.enterText(find.widgetWithText(TextField, 'السؤال'), 'Q?');
      await tester.pump();
      await tester.tap(find.text('حفظ البطاقة'));
      await settle(tester, 4);
      final card = (await cards(tester)).single;
      expect(
        (card.question, card.answer, card.documentTitle, card.pageIndex),
        ('Q?', 'A sentence worth keeping', 'Fixture', 0),
      );
      await unmount(tester);
    });

    testWidgets('jumping to the end of an unread book offers nothing', (
      tester,
    ) async {
      await openLastPage(tester);
      expect(find.textContaining('وصلت إلى نهاية الكتاب'), findsNothing);
      await unmount(tester);
    });

    testWidgets('the More menu opens the book review', (tester) async {
      await openLastPage(tester);
      await tester.tap(find.byType(PopupMenuButton<VoidCallback>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('دراسة هذا الكتاب'));
      await settle(tester);
      expect(find.byType(BookReviewScreen), findsOneWidget);
      await unmount(tester);
    });
  });
}
