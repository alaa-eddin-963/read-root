/// Calendar-day helpers and the per-day reading record.
///
/// Days are identified by the *local* calendar date at the moment the
/// reading happened, stored as `yyyy-MM-dd`. A stored key never changes when
/// the device's timezone changes later, and day arithmetic is done on UTC
/// dates so daylight-saving shifts can never make a day 23 or 25 hours long.
library;

String dayKey(DateTime local) =>
    '${local.year.toString().padLeft(4, '0')}-'
    '${local.month.toString().padLeft(2, '0')}-'
    '${local.day.toString().padLeft(2, '0')}';

/// The calendar date of [key] as a UTC midnight (for arithmetic only).
DateTime dayDate(String key) {
  final p = key.split('-');
  return DateTime.utc(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

/// Days since 1970-01-01 for [key]; consecutive days differ by exactly 1.
int dayIndex(String key) =>
    dayDate(key).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

String keyForIndex(int index) => dayKey(
  DateTime.fromMillisecondsSinceEpoch(
    index * Duration.millisecondsPerDay,
    isUtc: true,
  ),
);

String addDays(String key, int days) => keyForIndex(dayIndex(key) + days);

/// One day of reading as stored.
class ReadingDay {
  const ReadingDay({
    required this.day,
    required this.pagesRead,
    required this.goalPages,
    required this.readingSeconds,
  });

  final String day;

  /// Distinct Mushaf pages read that day.
  final int pagesRead;

  /// The daily goal in force that day (snapshot, so changing the goal later
  /// does not rewrite history).
  final int goalPages;
  final int readingSeconds;

  bool get active => pagesRead > 0;
  bool get goalMet => goalPages > 0 && pagesRead >= goalPages;

  double get completion =>
      goalPages <= 0 ? 0 : (pagesRead / goalPages).clamp(0.0, 1.0);
}

enum DayStatus { none, partial, complete }

DayStatus statusOf(ReadingDay? d) {
  if (d == null || !d.active) return DayStatus.none;
  return d.goalMet ? DayStatus.complete : DayStatus.partial;
}
