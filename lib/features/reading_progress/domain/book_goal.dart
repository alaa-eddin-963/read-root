import 'reading_day.dart';

/// Plan for an optional per-book goal ("finish this book by …").
class BookGoalPlan {
  const BookGoalPlan({
    required this.daysLeft,
    required this.pagesPerDay,
    required this.remainingPages,
  });

  /// Calendar days left including today (0 when the date has passed).
  final int daysLeft;

  /// Pages per day needed from today on to finish by the target date.
  final int pagesPerDay;
  final int remainingPages;

  bool get finished => remainingPages <= 0;
  bool get overdue => daysLeft <= 0 && !finished;
}

/// Pure calendar arithmetic on `yyyy-MM-dd` keys, so daylight-saving changes
/// never shift the count.
BookGoalPlan planBookGoal({
  required int remainingPages,
  required String today,
  required String targetDay,
}) {
  final days = dayIndex(targetDay) - dayIndex(today) + 1;
  final left = days < 0 ? 0 : days;
  final remaining = remainingPages < 0 ? 0 : remainingPages;
  final perDay = remaining == 0
      ? 0
      : left == 0
      ? remaining
      : (remaining + left - 1) ~/ left;
  return BookGoalPlan(
    daysLeft: left,
    pagesPerDay: perDay,
    remainingPages: remaining,
  );
}
