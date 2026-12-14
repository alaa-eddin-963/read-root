import 'dart:math' as math;

import '../../reading_progress/domain/reading_day.dart';
import '../../reading_progress/domain/reading_stats.dart';

/// What a reader shares with their friends: a small summary, never the
/// library or the backup. Pure data, so it is easy to test.

/// Limits that the Firestore rules enforce as well.
const kMaxNameLength = 40;
const kMaxSharedBooks = 5;
const kMaxBookTitleLength = 80;

/// A per-book "finish by" goal, shared only when the reader allows it.
class SharedBookGoal {
  const SharedBookGoal({
    required this.title,
    required this.percent,
    required this.targetDate,
  });

  final String title;

  /// 0..100.
  final int percent;

  /// `yyyy-MM-dd`.
  final String targetDate;

  Map<String, Object> toMap() => {
    'title': title,
    'percent': percent,
    'target': targetDate,
  };

  static SharedBookGoal? fromMap(Object? m) {
    if (m is! Map) return null;
    final title = m['title'], percent = m['percent'], target = m['target'];
    if (title is! String || percent is! num || target is! String) return null;
    return SharedBookGoal(
      title: title,
      percent: percent.toInt().clamp(0, 100),
      targetDate: target,
    );
  }
}

class FriendSummary {
  const FriendSummary({
    required this.name,
    required this.day,
    required this.todayPages,
    required this.goalPages,
    required this.streak,
    required this.longestStreak,
    this.books = const [],
  });

  final String name;

  /// The publisher's local date when this was written (`yyyy-MM-dd`).
  final String day;
  final int todayPages;
  final int goalPages;
  final int streak;
  final int longestStreak;
  final List<SharedBookGoal> books;

  bool get goalMet => goalPages > 0 && todayPages >= goalPages;

  /// Pages read on [viewerToday]. A summary written on an earlier day says
  /// nothing about today, so it counts as 0. A summary from the viewer's
  /// "tomorrow" (friend in a later timezone) is shown as is.
  int pagesOn(String viewerToday) =>
      dayIndex(day) >= dayIndex(viewerToday) ? todayPages : 0;

  /// The streak as the viewer should see it: still alive if the friend
  /// wrote it today or yesterday (today not read *yet* does not break a
  /// streak), otherwise broken.
  int streakOn(String viewerToday) =>
      dayIndex(day) >= dayIndex(viewerToday) - 1 ? streak : 0;

  Map<String, Object> toMap() => {
    'name': name,
    'day': day,
    'todayPages': todayPages,
    'goalPages': goalPages,
    'streak': streak,
    'longestStreak': longestStreak,
    'books': [for (final b in books) b.toMap()],
  };

  static FriendSummary? fromMap(Map<String, dynamic>? m) {
    if (m == null) return null;
    final day = m['day'];
    if (day is! String || !_dayPattern.hasMatch(day)) return null;
    int n(String k) => (m[k] as num?)?.toInt() ?? 0;
    return FriendSummary(
      name: m['name'] as String? ?? '',
      day: day,
      todayPages: n('todayPages'),
      goalPages: n('goalPages'),
      streak: n('streak'),
      longestStreak: n('longestStreak'),
      books: [
        for (final b in (m['books'] as List?) ?? const [])
          ?SharedBookGoal.fromMap(b),
      ],
    );
  }

  /// Same content (used to skip writes that change nothing).
  bool sameAs(FriendSummary o) =>
      name == o.name &&
      day == o.day &&
      todayPages == o.todayPages &&
      goalPages == o.goalPages &&
      streak == o.streak &&
      longestStreak == o.longestStreak &&
      books.length == o.books.length &&
      [
        for (var i = 0; i < books.length; i++)
          books[i].title == o.books[i].title &&
              books[i].percent == o.books[i].percent &&
              books[i].targetDate == o.books[i].targetDate,
      ].every((same) => same);
}

final _dayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// A book as the summary builder needs it.
typedef BookGoalInput = ({String title, double progress, String? targetDate});

/// Builds the summary from local data. Only unfinished books with a goal
/// that is not long overdue are shared, soonest first.
FriendSummary buildSummary({
  required String name,
  required Iterable<ReadingDay> days,
  required String today,
  required int goalPages,
  Iterable<BookGoalInput> books = const [],
  bool shareBooks = false,
}) {
  final streaks = computeStreaks(days, today);
  final todayRec = days.where((d) => d.day == today).firstOrNull;
  final shared = <SharedBookGoal>[];
  if (shareBooks) {
    final withGoal = [
      for (final b in books)
        if (b.targetDate != null && b.progress < 1) b,
    ]..sort((a, b) => a.targetDate!.compareTo(b.targetDate!));
    for (final b in withGoal.take(kMaxSharedBooks)) {
      shared.add(
        SharedBookGoal(
          title: clip(b.title, kMaxBookTitleLength),
          percent: (b.progress * 100).floor().clamp(0, 100),
          targetDate: b.targetDate!,
        ),
      );
    }
  }
  return FriendSummary(
    name: clip(name.trim(), kMaxNameLength),
    day: today,
    todayPages: todayRec?.pagesRead ?? 0,
    goalPages: goalPages,
    streak: streaks.current,
    longestStreak: streaks.longest,
    books: shared,
  );
}

/// Shortens [s] to at most [max] characters (UTF-16 safe at the cut).
String clip(String s, int max) {
  if (s.length <= max) return s;
  var end = max;
  // Do not cut a surrogate pair in half.
  final last = s.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return s.substring(0, end);
}

// ---------------------------------------------------------------------------
// Friendships and invite codes

/// One document per pair of readers, the same id whoever asked first.
String pairId(String a, String b) => a.compareTo(b) < 0 ? '${a}_$b' : '${b}_$a';

/// Letters and digits that cannot be mixed up when read aloud or typed
/// (no 0/O, 1/I/L).
const kCodeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const kCodeLength = 8;

String generateInviteCode([math.Random? random]) {
  final r = random ?? math.Random.secure();
  return String.fromCharCodes([
    for (var i = 0; i < kCodeLength; i++)
      kCodeAlphabet.codeUnitAt(r.nextInt(kCodeAlphabet.length)),
  ]);
}

/// Turns what the user typed into a code, or null if it cannot be one.
/// Accepts lower case, spaces and dashes ("abcd-2345").
String? normalizeInviteCode(String input) {
  final s = input.toUpperCase().replaceAll(RegExp(r'[\s\-]'), '');
  if (s.length != kCodeLength) return null;
  for (final c in s.codeUnits) {
    if (!kCodeAlphabet.codeUnits.contains(c)) return null;
  }
  return s;
}

/// "ABCD-2345": easier to read and to dictate.
String formatInviteCode(String code) => code.length == kCodeLength
    ? '${code.substring(0, 4)}-${code.substring(4)}'
    : code;

enum FriendshipStatus { pending, accepted }

class Friendship {
  const Friendship({
    required this.id,
    required this.friendUid,
    required this.friendName,
    required this.status,
    required this.incoming,
  });

  final String id;
  final String friendUid;

  /// The name the friend gave when the request was sent or accepted.
  final String friendName;
  final FriendshipStatus status;

  /// A pending request the *friend* sent (the viewer can accept it).
  final bool incoming;

  static Friendship? fromMap(String id, Map<String, dynamic> m, String me) {
    final members = (m['members'] as List?)?.whereType<String>().toList();
    if (members == null || members.length != 2 || !members.contains(me)) {
      return null;
    }
    final friend = members.firstWhere((u) => u != me, orElse: () => me);
    if (friend == me) return null;
    final names = (m['names'] as Map?) ?? const {};
    final status = m['status'] == 'accepted'
        ? FriendshipStatus.accepted
        : FriendshipStatus.pending;
    return Friendship(
      id: id,
      friendUid: friend,
      friendName: names[friend] as String? ?? '',
      status: status,
      incoming: status == FriendshipStatus.pending && m['requester'] == friend,
    );
  }
}

// ---------------------------------------------------------------------------
// Nudges: a short in-app message to a friend, at most one per friend every
// [kNudgeCooldown] (the Firestore rules enforce the same).

/// [nudge]: "time to read" (the friend has not met today's goal).
/// [cheer]: "well done" (they have).
enum NudgeKind { nudge, cheer }

const kNudgeCooldown = Duration(hours: 6);

/// One document per sender and recipient; a new nudge replaces the last.
String nudgeId(String from, String to) => '${from}_$to';

/// What sending to a friend means right now: cheer a friend who met
/// today's goal, nudge one who has not (or whose reading is not shared).
NudgeKind nudgeKindFor(FriendSummary? s, String viewerToday) {
  if (s == null || s.goalPages <= 0) return NudgeKind.nudge;
  return s.pagesOn(viewerToday) >= s.goalPages
      ? NudgeKind.cheer
      : NudgeKind.nudge;
}

/// When the next nudge to the same friend is allowed, or null if now.
DateTime? nextNudgeAt(DateTime? lastSent, DateTime now) {
  if (lastSent == null) return null;
  final next = lastSent.add(kNudgeCooldown);
  return next.isAfter(now) ? next : null;
}

class Nudge {
  const Nudge({
    required this.id,
    required this.fromUid,
    required this.fromName,
    required this.kind,
    required this.sentAt,
    required this.seen,
  });

  final String id;
  final String fromUid;
  final String fromName;
  final NudgeKind kind;

  /// Null only for a moment, while the server time is being written.
  final DateTime? sentAt;
  final bool seen;

  /// Identifies this particular sending (the document is reused).
  String get key => '$id@${sentAt?.millisecondsSinceEpoch}';

  static Nudge? fromMap(
    String id,
    Map<String, dynamic> m, {
    DateTime? Function(Object?)? time,
  }) {
    final from = m['from'];
    if (from is! String) return null;
    return Nudge(
      id: id,
      fromUid: from,
      fromName: m['fromName'] as String? ?? '',
      kind: m['kind'] == 'cheer' ? NudgeKind.cheer : NudgeKind.nudge,
      sentAt: time?.call(m['sentAt']),
      seen: m['seen'] == true,
    );
  }
}
