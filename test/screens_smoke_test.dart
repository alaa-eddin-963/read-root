import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/friends/presentation/friends_screen.dart';
import 'package:read_root/features/library/presentation/library_screen.dart';
import 'package:read_root/features/reading_progress/domain/reading_day.dart';
import 'package:read_root/features/reading_progress/presentation/history_screen.dart';
import 'package:read_root/features/reading_progress/presentation/progress_screen.dart';
import 'package:read_root/features/reading_progress/presentation/reports_screen.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/features/settings/presentation/settings_screen.dart';
import 'package:read_root/features/library/domain/document.dart';
import 'package:read_root/features/search/presentation/search_screen.dart';
import 'package:read_root/features/study/data/study_repository.dart';
import 'package:read_root/features/study/presentation/book_review_screen.dart';
import 'package:read_root/features/study/presentation/study_screen.dart';
import 'package:read_root/features/study/presentation/study_session_screen.dart';
import 'package:read_root/main.dart';
import 'package:read_root/features/vocabulary/data/word_translator.dart';
import 'helpers/fake_translator.dart';
import 'package:read_root/features/vocabulary/data/vocabulary_repository.dart';
import 'package:read_root/features/vocabulary/presentation/review_screen.dart';
import 'package:read_root/features/vocabulary/presentation/vocabulary_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Renders every non-reader screen in both languages, light and dark, at
/// tablet and phone widths. Layout overflows and build errors fail the test.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  setUpAll(() async => dir = await Directory.systemTemp.createTemp('smoke'));
  tearDownAll(() => dir.delete(recursive: true));

  // Closed outside the fake-async test body: closing inside it waits on
  // stream clean-up that fake time never runs.
  final open = <AppDatabase>[];
  tearDown(() async {
    for (final db in open) {
      await db.close();
    }
    open.clear();
  });

  Future<AppDatabase> seeded(
    WidgetTester tester, {
    bool withData = true,
  }) async {
    final db = AppDatabase(NativeDatabase.memory());
    open.add(db);
    if (!withData) return db;
    await tester.runAsync(() async {
      final today = dayKey(DateTime.now());
      final id = await db.insertDocument(
        DocumentsCompanion.insert(
          contentHash: 'h1',
          title: 'كتاب تجريبي بعنوان طويل جداً لاختبار التفاف النص في البطاقة',
          originalName: 'a.pdf',
          filePath: 'pdfs/h1.pdf',
          fileSize: 2048,
          pageCount: 120,
          importedAt: DateTime(2026),
          lastPage: const Value(41),
          lastOpenedAt: Value(
            DateTime.now().subtract(const Duration(hours: 3)),
          ),
          targetDate: Value(addDays(today, 20)),
        ),
      );
      final words = VocabularyRepository(db);
      for (final (w, m) in [
        ('qualification', 'تأهيل'),
        ('الإِسْلَامُ', 'Islam'),
        ('lead', ''),
      ]) {
        await words.save(
          word: w,
          meaning: m,
          context:
              'A long sentence about $w that wraps over several lines in a narrow card.',
          documentId: id,
          documentTitle: 'Book',
          pageIndex: 3,
          today: today,
        );
      }
      final study = StudyRepository(db);
      for (final (q, a) in [
        ('Why do reviews spread out over time, and what happens if not?', 'A'),
        ('ما الفرق بين الفهم والحفظ في هذا الفصل الطويل من الكتاب؟', 'الجواب'),
      ]) {
        await study.add(
          question: q,
          answer: a,
          source: (documentId: id, title: 'Book', page: 3),
          today: today,
        );
      }
      await study.saveSummary(id, 'ملخص طويل يكتبه القارئ من ذاكرته');
      await study.setFinished(id, true);
      final c = await db.insertCollection(
        CollectionsCompanion.insert(
          name: 'مجموعة باسم طويل للاختبار',
          createdAt: DateTime(2026),
        ),
      );
      await db.addToCollection(c, id);
      for (var d = 0; d < 12; d++) {
        final day = addDays(today, -d);
        for (var p = 0; p < (d * 3) % 13; p++) {
          await db.recordPageRead(
            day,
            id,
            p + d * 10,
            'Book',
            DateTime.now(),
            10,
          );
        }
        await db.addReadingSeconds(day, 600 + d * 60, 10);
      }
    });
    return db;
  }

  /// Lets drift streams emit (real async) and frames render, without
  /// pumpAndSettle (indeterminate spinners would never settle).
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> pumpApp(
    WidgetTester tester,
    AppDatabase db,
    Widget home, {
    required String lang,
    required Size size,
    ThemeMode theme = ThemeMode.light,
  }) async {
    SharedPreferences.setMockInitialValues({
      'language': AppLanguage.values.byName(lang).index,
      'themeMode': theme.index,
    });
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs!),
          databaseProvider.overrideWithValue(db),
          appStorageProvider.overrideWithValue(AppStorage(dir)),
          wordTranslatorProvider.overrideWithValue(FakeTranslator()),
        ],
        child: ReadRootApp(home: home),
      ),
    );
    await settle(tester);
  }

  for (final lang in ['ar', 'en']) {
    for (final size in const [Size(1280, 800), Size(400, 860)]) {
      final label = '$lang ${size.width.toInt()}';

      testWidgets('library with documents ($label)', (tester) async {
        final db = await seeded(tester);
        await pumpApp(
          tester,
          db,
          const LibraryScreen(),
          lang: lang,
          size: size,
        );
        expect(find.textContaining('كتاب تجريبي'), findsOneWidget);
        // Marked as finished: shown instead of the page.
        expect(
          find.descendant(
            of: find.byType(DocumentCard),
            matching: find.text(lang == 'ar' ? 'منتهٍ' : 'Finished'),
          ),
          findsOneWidget,
        );
        // The options menu fits, or scrolls.
        await tester.tap(find.byIcon(Icons.more_vert).first);
        await settle(tester);
        expect(find.text(lang == 'ar' ? 'المجموعات' : 'Collections'), findsOne);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      });

      testWidgets('dashboard, reports, history, settings ($label)', (
        tester,
      ) async {
        final db = await seeded(tester);
        final book = LibraryDocument.fromRow(
          (await tester.runAsync(() async => (await db.documentById(1))!))!,
        );
        for (final screen in <Widget>[
          const ProgressScreen(),
          const ReportsScreen(),
          const HistoryScreen(),
          const SettingsScreen(),
          const VocabularyScreen(),
          const ReviewScreen(),
          const FriendsScreen(),
          const StudyScreen(),
          const StudySessionScreen(),
          BookReviewScreen(document: book),
          const SearchScreen(),
          const SearchScreen(query: 'lead'),
        ]) {
          await pumpApp(
            tester,
            db,
            screen,
            lang: lang,
            size: size,
            theme: ThemeMode.dark,
          );
          expect(tester.takeException(), isNull);
        }
        // Reports: switch periods and the table view.
        await pumpApp(
          tester,
          db,
          const ReportsScreen(),
          lang: lang,
          size: size,
        );
        for (final t
            in lang == 'ar'
                ? ['الشهر', 'اليوم', 'الأسبوع']
                : ['Month', 'Day', 'Week']) {
          await tester.tap(find.text(t).first);
          await settle(tester);
        }
        await tester.tap(find.text(lang == 'ar' ? 'عرض كجدول' : 'Show table'));
        await settle(tester);
        expect(find.byType(DataTable), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      });
    }
  }

  testWidgets('flashcard review: reveal, grade, finish', (tester) async {
    final db = await seeded(tester);
    await pumpApp(
      tester,
      db,
      const ReviewScreen(),
      lang: 'en',
      size: const Size(1280, 800),
    );
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Show meaning'));
      await settle(tester);
      await tester.tap(find.text('Knew it'));
      await settle(tester);
    }
    expect(find.text("Today's review is done"), findsOneWidget);
    final due = await tester.runAsync(() => db.savedWordByNormalized('lead'));
    expect(due!.reviews, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  for (final (device, title) in [
    ('en', 'My library'),
    ('ar', 'مكتبتي'),
    ('fr', 'My library'),
  ]) {
    testWidgets('"device language" follows the system ($device)', (
      tester,
    ) async {
      final db = await seeded(tester, withData: false);
      SharedPreferences.setMockInitialValues({});
      final prefs = await tester.runAsync(SharedPreferences.getInstance);
      tester.platformDispatcher.localesTestValue = [Locale(device)];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      tester.view.physicalSize = const Size(1280, 800) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs!),
            databaseProvider.overrideWithValue(db),
            appStorageProvider.overrideWithValue(AppStorage(dir)),
          ],
          child: const ReadRootApp(),
        ),
      );
      await settle(tester);
      expect(find.text(title), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('empty library shows the import invitation', (tester) async {
    final db = await seeded(tester, withData: false);
    await pumpApp(
      tester,
      db,
      const LibraryScreen(),
      lang: 'ar',
      size: const Size(1280, 800),
    );
    expect(find.text('ابدأ مكتبتك'), findsOneWidget);
    expect(find.text('استيراد PDF'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
