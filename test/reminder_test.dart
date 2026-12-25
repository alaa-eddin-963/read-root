import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/reading_progress/domain/reading_day.dart';
import 'package:read_root/features/reminder/data/daily_reminder.dart';
import 'package:read_root/features/reminder/domain/reminder_plan.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/features/settings/presentation/settings_screen.dart';
import 'package:read_root/features/study/data/study_repository.dart';
import 'package:read_root/features/vocabulary/data/vocabulary_repository.dart';
import 'package:read_root/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Platform implements ReminderPlatform {
  bool permitted = true;
  int asked = 0, opened = 0, cancelled = 0;
  int? minutes;

  /// Null when no reminder is set.
  List<ReminderMessage>? days;

  @override
  Future<void> schedule(int minutes, List<ReminderMessage> days) async {
    this.minutes = minutes;
    this.days = days;
  }

  @override
  Future<void> cancel() async {
    cancelled++;
    days = null;
  }

  @override
  Future<bool> allowed() async => permitted;
  @override
  Future<bool> ask() async {
    asked++;
    return permitted;
  }

  @override
  Future<void> openSettings() async => opened++;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('plan', () {
    List<ReminderDay> plan({int read = 0, List<String> due = const []}) =>
        planReminders(
          today: '2026-12-30',
          goalPages: 10,
          pagesToday: read,
          dueDays: due,
        );

    test('today counts what was read; later days start afresh', () {
      final days = plan(read: 4);
      expect(days, hasLength(kReminderDays));
      expect(days.first, (day: '2026-12-30', pagesLeft: 6, reviews: 0));
      expect(days[2], (day: '2027-01-01', pagesLeft: 10, reviews: 0));
    });

    test('no reminder today when the goal is met and nothing is due', () {
      expect(plan(read: 12).first.day, '2026-12-31');
      expect(plan(read: 12, due: ['2026-12-30']).first, (
        day: '2026-12-30',
        pagesLeft: 0,
        reviews: 1,
      ));
    });

    test('what is not reviewed stays due; later cards join on their day', () {
      final days = plan(due: ['2026-12-01', '2026-12-31', '2027-01-02']);
      expect([for (final d in days.take(5)) d.reviews], [1, 2, 2, 3, 3]);
    });
  });

  group('app', () {
    late Directory dir;
    late AppDatabase db;
    late _Platform platform;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('reminder');
      db = AppDatabase(NativeDatabase.memory());
      platform = _Platform();
    });
    tearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    Future<SharedPreferences> pump(
      WidgetTester tester, {
      Map<String, Object> prefs = const {},
      AppLanguage language = AppLanguage.en,
    }) async {
      SharedPreferences.setMockInitialValues({
        'language': language.index,
        ...prefs,
      });
      final p = (await tester.runAsync(SharedPreferences.getInstance))!;
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(p),
            databaseProvider.overrideWithValue(db),
            appStorageProvider.overrideWithValue(AppStorage(dir)),
            reminderPlatformProvider.overrideWithValue(platform),
          ],
          child: const ReadRootApp(home: SettingsScreen()),
        ),
      );
      await settle(tester);
      return p;
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    }

    testWidgets('off by default; turning it on asks, plans and is kept; '
        'turning it off removes it', (tester) async {
      final prefs = await pump(tester);
      expect(platform.days, isNull);
      expect(platform.asked, 0, reason: 'never asks by itself');
      expect(find.text('Reminder time'), findsNothing);

      await tester.tap(find.text('Daily reminder'));
      await settle(tester);
      expect(platform.asked, 1);
      expect(platform.minutes, 20 * 60);
      expect(platform.days, hasLength(kReminderDays));
      expect(prefs.getBool('reminder'), isTrue);
      expect(find.text('8:00 PM'), findsOneWidget);
      expect(find.textContaining('notifications are off'), findsNothing);

      await tester.tap(find.text('Daily reminder'));
      await settle(tester);
      expect(platform.days, isNull);
      expect(prefs.getBool('reminder'), isFalse);
      await close(tester);
    });

    testWidgets('without permission it says so, until it is given', (
      tester,
    ) async {
      platform.permitted = false;
      await pump(tester, prefs: {'reminder': true});
      final warning = find.textContaining('notifications are off');
      expect(warning, findsOneWidget);
      await tester.tap(warning);
      expect(platform.opened, 1);

      platform.permitted = true;
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await settle(tester);
      expect(warning, findsNothing);
      await close(tester);
    });

    testWidgets('leaving the app plans again with what was done', (
      tester,
    ) async {
      final today = dayKey(DateTime.now());
      await pump(
        tester,
        prefs: {'reminder': true, 'reminderMinutes': 450, 'goalPages': 3},
      );
      expect(platform.minutes, 450);
      expect(platform.days!.first, (
        day: today,
        title: 'Time to read',
        body: "Left for today's goal: 3 pages",
      ));

      // Not in runAsync: the app's own queries wait for the test's clock, and
      // these would wait for them.
      var written = false;
      Future<void> write() async {
        for (var p = 0; p < 3; p++) {
          await db.recordPageRead(today, 1, p, 'Book', DateTime.now(), 3);
        }
        await VocabularyRepository(
          db,
        ).save(word: 'light', meaning: 'm', today: today);
        await StudyRepository(db).add(
          question: 'q',
          answer: 'a',
          source: (documentId: 1, title: 'Book', page: 0),
          today: today,
        );
        written = true;
      }

      unawaited(write());
      await settle(tester);
      expect(written, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await settle(tester);
      expect(platform.days!.first, (
        day: today,
        title: 'Time to review',
        body: 'Words and cards to review: 2',
      ));
      expect(
        platform.days![1].body,
        "Left for today's goal: 3 pages • Words and cards to review: 2",
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await close(tester);
    });

    testWidgets('changing the language rewrites the messages', (tester) async {
      await pump(tester, prefs: {'reminder': true});
      await tester.tap(find.text('العربية'));
      await settle(tester);
      expect(platform.days!.first.title, 'حان وقت القراءة');
      expect(platform.days!.first.body, 'بقي لهدف اليوم: 10 صفحات');
      await close(tester);
    });
  });
}
