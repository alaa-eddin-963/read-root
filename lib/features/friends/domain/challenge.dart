import '../../reading_progress/domain/reading_day.dart';

/// A shared challenge: "read [goalPages] pages a day for [days] days,
/// together". Each member writes only their own pages per challenge day.

/// Limits that the Firestore rules enforce as well.
const kChallengeMaxMembers = 5;
const kChallengeLengths = [3, 7, 14, 30];
const kChallengeMaxGoal = 999;

/// A finished challenge stays in the list this long, then it is hidden.
const kFinishedVisibleDays = 7;

enum ChallengePhase { upcoming, active, finished }

/// How one member did on one challenge day.
enum ChallengeDayState { met, partial, missed, today, future }

class Challenge {
  const Challenge({
    required this.id,
    required this.creator,
    required this.goalPages,
    required this.startDay,
    required this.days,
    required this.members,
    required this.joined,
    required this.names,
    required this.progress,
  });

  final String id;
  final String creator;
  final int goalPages;

  /// `yyyy-MM-dd`, the first challenge day.
  final String startDay;

  /// Length in days.
  final int days;

  /// Everyone invited, the creator first. Leaving removes a member.
  final List<String> members;

  /// Members who joined (the creator joins on creating).
  final List<String> joined;
  final Map<String, String> names;

  /// uid -> {day -> pages}, challenge days only.
  final Map<String, Map<String, int>> progress;

  String get endDay => addDays(startDay, days - 1);

  /// Every challenge day, in order.
  List<String> get dayKeys => [
    for (var i = 0; i < days; i++) addDays(startDay, i),
  ];

  ChallengePhase phaseOn(String today) {
    final t = dayIndex(today);
    if (t < dayIndex(startDay)) return ChallengePhase.upcoming;
    if (t > dayIndex(endDay)) return ChallengePhase.finished;
    return ChallengePhase.active;
  }

  /// 1-based day of the challenge on [today] (clamped to the range).
  int dayNumberOn(String today) =>
      (dayIndex(today) - dayIndex(startDay) + 1).clamp(1, days);

  /// Hidden once finished for more than [kFinishedVisibleDays].
  bool visibleOn(String today) =>
      dayIndex(today) <= dayIndex(endDay) + kFinishedVisibleDays;

  bool isInvited(String uid) => members.contains(uid) && !joined.contains(uid);

  String nameOf(String uid) => names[uid] ?? '';

  int pagesOf(String uid, String day) => progress[uid]?[day] ?? 0;

  ChallengeDayState stateOf(String uid, String day, String today) {
    final pages = pagesOf(uid, day);
    if (pages >= goalPages) return ChallengeDayState.met;
    final d = dayIndex(day), t = dayIndex(today);
    if (d > t) return ChallengeDayState.future;
    if (d == t) return ChallengeDayState.today;
    return pages > 0 ? ChallengeDayState.partial : ChallengeDayState.missed;
  }

  int daysMet(String uid) => [
    for (final d in dayKeys)
      if (pagesOf(uid, d) >= goalPages) d,
  ].length;

  /// Every challenge day met.
  bool completedBy(String uid) => daysMet(uid) == days;

  static Challenge? fromMap(String id, Map<String, dynamic> m) {
    final creator = m['creator'], start = m['startDay'];
    final goal = m['goalPages'], days = m['days'];
    if (creator is! String ||
        start is! String ||
        !_dayPattern.hasMatch(start) ||
        goal is! num ||
        days is! num ||
        days < 1) {
      return null;
    }
    List<String> uids(Object? v) =>
        v is List ? v.whereType<String>().toList() : <String>[];
    final names = <String, String>{
      for (final e in ((m['names'] as Map?) ?? const {}).entries)
        if (e.key is String && e.value is String)
          e.key as String: e.value as String,
    };
    final progress = <String, Map<String, int>>{
      for (final e in ((m['progress'] as Map?) ?? const {}).entries)
        if (e.key is String && e.value is Map)
          e.key as String: {
            for (final p in (e.value as Map).entries)
              if (p.key is String && p.value is num)
                p.key as String: (p.value as num).toInt(),
          },
    };
    return Challenge(
      id: id,
      creator: creator,
      goalPages: goal.toInt(),
      startDay: start,
      days: days.toInt(),
      members: uids(m['members']),
      joined: uids(m['joined']),
      names: names,
      progress: progress,
    );
  }
}

final _dayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// The reader's own pages for each challenge day up to [today] (days
/// without reading are left out, which reads as 0).
Map<String, int> myChallengeProgress(
  Challenge c,
  Iterable<ReadingDay> readingDays,
  String today,
) {
  final last = dayIndex(today);
  final byDay = {for (final d in readingDays) d.day: d.pagesRead};
  return {
    for (final day in c.dayKeys)
      if (dayIndex(day) <= last && (byDay[day] ?? 0) > 0) day: byDay[day]!,
  };
}

bool sameProgress(Map<String, int>? a, Map<String, int> b) {
  if ((a ?? const {}).length != b.length) return false;
  for (final e in b.entries) {
    if (a![e.key] != e.value) return false;
  }
  return true;
}
