import '../../reading_progress/domain/reading_day.dart';

/// Days planned ahead. Someone who has not opened the app for this long is
/// not reminded any more.
const kReminderDays = 14;

/// What is still to do on [day] if nothing more is done before.
typedef ReminderDay = ({String day, int pagesLeft, int reviews});

/// The coming days that need a reminder, from [today] on.
///
/// Today counts what was already read and reviewed; later days start with the
/// full goal. [dueDays] holds the due day of every saved word and study card:
/// what is not reviewed stays due.
List<ReminderDay> planReminders({
  required String today,
  required int goalPages,
  required int pagesToday,
  required Iterable<String> dueDays,
}) {
  final due = [for (final d in dueDays) dayIndex(d)];
  final first = dayIndex(today);
  return [
    for (var i = 0; i < kReminderDays; i++)
      if ((
            day: addDays(today, i),
            pagesLeft: i > 0
                ? goalPages
                : (goalPages - pagesToday).clamp(0, goalPages),
            reviews: due.where((d) => d <= first + i).length,
          )
          case final d when d.pagesLeft > 0 || d.reviews > 0)
        d,
  ];
}
