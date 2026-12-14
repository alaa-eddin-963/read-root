import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../settings/data/app_settings.dart';
import '../domain/reading_day.dart';
import '../domain/reading_tracker.dart';
import 'reading_repository.dart';

final readingRepositoryProvider = Provider<ReadingRepository>(
  (ref) => ReadingRepository(ref.watch(databaseProvider)),
);

/// The daily goal in pages.
final dailyGoalPagesProvider = Provider<int>(
  (ref) => ref.watch(settingsProvider.select((s) => s.goalPages)).clamp(1, 999),
);

/// Today's local date key. Rebuilds itself just after midnight so open
/// screens roll over to the new day.
final todayProvider = Provider<String>((ref) {
  final now = DateTime.now();
  final midnight = DateTime(now.year, now.month, now.day + 1);
  final timer = Timer(
    midnight.difference(now) + const Duration(seconds: 1),
    ref.invalidateSelf,
  );
  ref.onDispose(timer.cancel);
  return dayKey(now);
});

final readingDaysProvider = StreamProvider<List<ReadingDay>>(
  (ref) => ref.watch(readingRepositoryProvider).watchDays(),
);

/// Increments each time today's goal is reached, so the reader can show a
/// quiet acknowledgement.
final goalReachedProvider = NotifierProvider<GoalReachedNotifier, int>(
  GoalReachedNotifier.new,
);

class GoalReachedNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void reached() => state++;
}

/// The single tracker for the app. Pauses automatically when the app is
/// hidden or backgrounded (screen off, home button, recent apps) and resumes
/// when it is shown again; an "inactive" state (notification shade,
/// split-screen focus change) keeps counting because the page is still
/// visible.
final readingTrackerProvider = Provider<ReadingTracker>((ref) {
  final repo = ref.watch(readingRepositoryProvider);
  final tracker = ReadingTracker(
    store: repo,
    goalPages: () => ref.read(dailyGoalPagesProvider),
    minDwell: Duration(seconds: ref.read(settingsProvider).minPageSeconds),
    onGoalReached: (_) => ref.read(goalReachedProvider.notifier).reached(),
  );

  ref.listen(settingsProvider.select((s) => s.minPageSeconds), (_, secs) {
    tracker.minDwell = Duration(seconds: secs);
  });
  // Changing the goal updates today's snapshot; earlier days keep theirs.
  ref.listen(dailyGoalPagesProvider, (_, goal) {
    repo.updateDayGoal(dayKey(DateTime.now()), goal);
  });

  final lifecycle = AppLifecycleListener(
    onHide: tracker.pause,
    onPause: tracker.pause,
    onShow: tracker.resume,
    onResume: tracker.resume,
  );
  ref.onDispose(() {
    tracker.close();
    lifecycle.dispose();
  });
  return tracker;
});
