import 'dart:math' as math;

import '../../reading_progress/domain/reading_day.dart';

/// How well a word was remembered in a flashcard review.
enum ReviewGrade { again, good, easy }

/// Spaced-repetition state of one word (a simplified SM-2).
class ReviewState {
  const ReviewState({
    required this.dueDay,
    this.intervalDays = 0,
    this.ease = 2.5,
    this.reviews = 0,
    this.lapses = 0,
  });

  /// `yyyy-MM-dd`; the word is due on and after this day.
  final String dueDay;
  final int intervalDays;
  final double ease;
  final int reviews;
  final int lapses;

  bool isDue(String today) => dayIndex(dueDay) <= dayIndex(today);

  /// A new word is due right away (today).
  factory ReviewState.fresh(String today) => ReviewState(dueDay: today);
}

const double kMinEase = 1.3;

/// The next state after grading on [today]. Pure calendar arithmetic, so a
/// daylight-saving change never shifts a due day.
///
/// * again: back to a 1-day interval, ease −0.2 (the card is also repeated
///   later in the same session by the review screen).
/// * good: 1 day, then 3 days, then interval × ease.
/// * easy: like good but longer (×1.3, at least 4 days) and ease +0.15.
ReviewState scheduleNext(ReviewState s, ReviewGrade g, String today) {
  final int interval;
  var ease = s.ease;
  var lapses = s.lapses;
  switch (g) {
    case ReviewGrade.again:
      interval = 1;
      ease = math.max(kMinEase, ease - 0.2);
      lapses++;
    case ReviewGrade.good:
      interval = _goodInterval(s);
    case ReviewGrade.easy:
      interval = math.max(4, (_goodInterval(s) * 1.3).round());
      ease += 0.15;
  }
  return ReviewState(
    dueDay: addDays(today, interval),
    intervalDays: interval,
    ease: ease,
    reviews: s.reviews + 1,
    lapses: lapses,
  );
}

int _goodInterval(ReviewState s) {
  if (s.intervalDays <= 0) return 1;
  if (s.intervalDays == 1) return 3;
  return math.max(s.intervalDays + 1, (s.intervalDays * s.ease).round());
}

/// Short label of the interval a grade would give, for the review buttons.
int previewInterval(ReviewState s, ReviewGrade g, String today) =>
    scheduleNext(s, g, today).intervalDays;
