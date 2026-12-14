import 'dart:math' as math;

import 'reading_day.dart';

/// Pure, deterministic statistics over stored [ReadingDay] records. Nothing
/// here reads the clock: "today" is always passed in.

class StreakInfo {
  const StreakInfo({
    required this.current,
    required this.longest,
    required this.activeDays,
    required this.totalPages,
    required this.totalSeconds,
  });
  final int current;
  final int longest;
  final int activeDays;
  final int totalPages;
  final int totalSeconds;
}

StreakInfo computeStreaks(Iterable<ReadingDay> days, String today) {
  final active = <int>{
    for (final d in days)
      if (d.active) dayIndex(d.day),
  };
  var totalPages = 0, totalSeconds = 0;
  for (final d in days) {
    totalPages += d.pagesRead;
    totalSeconds += d.readingSeconds;
  }
  if (active.isEmpty) {
    return StreakInfo(
      current: 0,
      longest: 0,
      activeDays: 0,
      totalPages: totalPages,
      totalSeconds: totalSeconds,
    );
  }

  // Longest run of consecutive active days.
  final sorted = active.toList()..sort();
  var longest = 1, run = 1;
  for (var i = 1; i < sorted.length; i++) {
    run = sorted[i] == sorted[i - 1] + 1 ? run + 1 : 1;
    longest = math.max(longest, run);
  }

  // Current streak. Anchor on today, or on the newest record if it lies
  // "after" today (the device moved to an earlier timezone): a timezone
  // change must never break a streak. Today not read *yet* does not break
  // the streak either; it is still alive until the day ends.
  final anchor = math.max(dayIndex(today), sorted.last);
  var cursor = active.contains(anchor) ? anchor : anchor - 1;
  var current = 0;
  while (active.contains(cursor)) {
    current++;
    cursor--;
  }

  return StreakInfo(
    current: current,
    longest: longest,
    activeDays: active.length,
    totalPages: totalPages,
    totalSeconds: totalSeconds,
  );
}

/// A day in a report. [record] is null when nothing was read.
class ReportDay {
  const ReportDay(this.day, this.record, this.goalPages);
  final String day;
  final ReadingDay? record;

  /// The day's goal snapshot, or the current goal for days without one.
  final int goalPages;

  int get pages => record?.pagesRead ?? 0;
  int get seconds => record?.readingSeconds ?? 0;
  DayStatus get status => statusOf(record);
}

class PeriodReport {
  const PeriodReport({
    required this.days,
    required this.totalPages,
    required this.totalSeconds,
    required this.averagePages,
    required this.goalsMet,
    required this.activeDays,
    required this.longestStreak,
    required this.bestDay,
  });

  /// Every calendar day of the period, in order (future days excluded).
  final List<ReportDay> days;
  final int totalPages;
  final int totalSeconds;

  /// Pages per elapsed day of the period (inactive days count as 0).
  final double averagePages;
  final int goalsMet;
  final int activeDays;

  /// Longest run of consecutive active days *within* the period.
  final int longestStreak;
  final ReportDay? bestDay;
}

PeriodReport _report(
  Map<String, ReadingDay> byDay,
  String first,
  String last,
  int currentGoal,
) {
  final days = <ReportDay>[];
  for (var i = dayIndex(first); i <= dayIndex(last); i++) {
    final key = keyForIndex(i);
    final rec = byDay[key];
    days.add(ReportDay(key, rec, rec?.goalPages ?? currentGoal));
  }
  var total = 0, seconds = 0, met = 0, active = 0, run = 0, longest = 0;
  ReportDay? best;
  for (final d in days) {
    total += d.pages;
    seconds += d.seconds;
    if (d.record?.goalMet ?? false) met++;
    if (d.pages > 0) {
      active++;
      run++;
      longest = math.max(longest, run);
      if (best == null || d.pages > best.pages) best = d;
    } else {
      run = 0;
    }
  }
  return PeriodReport(
    days: days,
    totalPages: total,
    totalSeconds: seconds,
    averagePages: days.isEmpty ? 0 : total / days.length,
    goalsMet: met,
    activeDays: active,
    longestStreak: longest,
    bestDay: best,
  );
}

Map<String, ReadingDay> indexDays(Iterable<ReadingDay> days) => {
  for (final d in days) d.day: d,
};

/// The seven days ending with [today].
PeriodReport weeklyReport(
  Iterable<ReadingDay> days,
  String today,
  int currentGoal,
) => _report(indexDays(days), addDays(today, -6), today, currentGoal);

/// Calendar month [year]/[month]; days after [today] are not included.
PeriodReport monthlyReport(
  Iterable<ReadingDay> days,
  int year,
  int month,
  String today,
  int currentGoal,
) {
  final first = dayKey(DateTime(year, month, 1));
  final lastOfMonth = dayKey(DateTime(year, month + 1, 0));
  final last = dayIndex(lastOfMonth) <= dayIndex(today) ? lastOfMonth : today;
  if (dayIndex(last) < dayIndex(first)) {
    return _report(const {}, first, addDays(first, -1), currentGoal);
  }
  return _report(indexDays(days), first, last, currentGoal);
}
