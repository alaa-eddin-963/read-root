import 'dart:async';

import 'reading_day.dart';

/// One page of one document.
typedef ReadPage = ({int doc, int page});

/// Persistence used by [ReadingTracker]. Implementations must be idempotent:
/// recording the same (day, page) twice stores it once.
abstract interface class ReadingStore {
  Future<Set<ReadPage>> pagesReadOn(String day);

  /// Returns true if the page was newly recorded for [day].
  Future<bool> recordPage(
    String day,
    ReadPage page,
    DateTime at,
    int goalPages,
  );
  Future<void> addReadingSeconds(String day, int seconds, int goalPages);
}

/// Time source and one-shot timers, injectable for tests.
abstract interface class TrackerClock {
  DateTime now();
  TrackerTimer schedule(Duration delay, void Function() callback);
}

abstract interface class TrackerTimer {
  void cancel();
}

class SystemTrackerClock implements TrackerClock {
  const SystemTrackerClock();
  @override
  DateTime now() => DateTime.now();
  @override
  TrackerTimer schedule(Duration delay, void Function() callback) =>
      _SystemTimer(Timer(delay, callback));
}

class _SystemTimer implements TrackerTimer {
  _SystemTimer(this._t);
  final Timer _t;
  @override
  void cancel() => _t.cancel();
}

/// Decides when a PDF page counts as *read* and records it.
///
/// A page counts once it has been the visible page for [minDwell] of
/// *active* time: the reader is open, the app is in the foreground, and the
/// page has not been swiped away. Time in the background, in another screen
/// or on pages flicked past quickly never counts. Each page counts at most
/// once per local calendar day (per document).
///
/// Battery: no polling. While a page is uncounted there is exactly one
/// one-shot timer; once counted, there is none. Storage is written when a
/// page is counted and when an active segment ends (page change, pause,
/// close); never on a schedule.
///
/// Crash safety: a counted page is written immediately. Reading time is
/// written at the end of each active segment, so a crash loses at most the
/// current segment (capped at [maxVisitCredit]).
class ReadingTracker {
  ReadingTracker({
    required this._store,
    required this._goalPages,
    this.clock = const SystemTrackerClock(),
    this.minDwell = const Duration(seconds: 20),
    this.maxVisitCredit = const Duration(minutes: 5),
    this.onGoalReached,
  });

  final ReadingStore _store;
  final int Function() _goalPages;
  final TrackerClock clock;
  Duration minDwell;

  /// Reading time credited per page visit is capped, so a tablet left open
  /// on one page does not report hours of reading.
  final Duration maxVisitCredit;

  /// Called once on the day the goal is reached, with the day's page count.
  void Function(int pagesToday)? onGoalReached;

  bool _readerOpen = false;
  bool _foreground = true;
  bool _covered = false;
  ReadPage? _page;

  /// Active time already spent on the current page visit.
  Duration _visitDwell = Duration.zero;
  Duration _visitCredited = Duration.zero;
  DateTime? _segmentStart;
  TrackerTimer? _timer;

  /// Pages already counted, per day. Only ever loaded or changed inside the
  /// serial [_queue], so concurrent storage calls cannot race on it.
  final Map<String, Set<ReadPage>> _counted = {};
  Future<void> _writes = Future.value();

  bool get isActive => _readerOpen && _foreground && !_covered && _page != null;
  ReadPage? get currentPage => _page;

  /// Completes when all storage work queued so far has finished.
  Future<void> get idle => _writes;

  // ---------------------------------------------------------------------
  // inputs

  /// The reader opened on [page].
  Future<void> open(ReadPage page) async {
    _readerOpen = true;
    final day = dayKey(clock.now());
    _queue(() => _load(day));
    await _writes;
    setPage(page);
  }

  /// The reader closed (or another screen covers it for good).
  void close() {
    _endSegment();
    _readerOpen = false;
    _page = null;
  }

  /// A different page became the visible page.
  void setPage(ReadPage page) {
    if (page == _page && _segmentStart != null) return;
    _endSegment();
    _page = page;
    _visitDwell = Duration.zero;
    _visitCredited = Duration.zero;
    _startSegment();
  }

  /// App went to the background, screen turned off, or the reader is
  /// temporarily covered (settings screen).
  void pause() {
    _endSegment();
    _foreground = false;
  }

  void resume() {
    if (_foreground) return;
    _foreground = true;
    _startSegment();
  }

  /// Another screen (e.g. Settings) covers the reader. Independent of
  /// [pause]/[resume], so returning from the background while still covered
  /// does not start counting.
  void setCovered(bool covered) {
    if (covered == _covered) return;
    if (covered) {
      _endSegment();
      _covered = true;
    } else {
      _covered = false;
      _startSegment();
    }
  }

  // ---------------------------------------------------------------------

  void _startSegment() {
    if (!isActive) return;
    _segmentStart = clock.now();
    _timer?.cancel();
    _timer = null;
    final page = _page!;
    if (_isCounted(dayKey(_segmentStart!), page)) return;
    final remaining = minDwell - _visitDwell;
    _timer = clock.schedule(
      remaining.isNegative ? Duration.zero : remaining,
      _onDwellReached,
    );
  }

  void _endSegment() {
    _timer?.cancel();
    _timer = null;
    final start = _segmentStart;
    if (start == null) return;
    _segmentStart = null;
    final end = clock.now();
    final elapsed = end.difference(start);
    if (elapsed <= Duration.zero) return;
    _visitDwell += elapsed;

    // Credit reading time, capped per visit, split at local midnight.
    final room = maxVisitCredit - _visitCredited;
    if (room <= Duration.zero) return;
    final credit = elapsed < room ? elapsed : room;
    _visitCredited += credit;
    final goal = _goalPages();
    for (final part in splitByDay(start, start.add(credit))) {
      if (part.seconds > 0) {
        _queue(() => _store.addReadingSeconds(part.day, part.seconds, goal));
      }
    }
  }

  void _onDwellReached() {
    _timer = null;
    final page = _page;
    if (!isActive || page == null) return;
    final now = clock.now();
    final day = dayKey(now);
    final goal = _goalPages();
    _queue(() async {
      await _load(day);
      final pages = _counted[day]!;
      if (pages.contains(page)) return;
      final isNew = await _store.recordPage(day, page, now, goal);
      pages.add(page);
      if (isNew && pages.length == goal) onGoalReached?.call(pages.length);
    });
  }

  /// Synchronous check for scheduling; a miss is harmless because recording
  /// is idempotent (it only costs one timer).
  bool _isCounted(String day, ReadPage page) =>
      _counted[day]?.contains(page) ?? false;

  /// Loads the pages already read on [day]. Call only from inside [_queue].
  Future<void> _load(String day) async {
    if (_counted.containsKey(day)) return;
    final pages = await _store.pagesReadOn(day);
    _counted.putIfAbsent(day, () => {...pages});
  }

  void _queue(Future<void> Function() job) {
    _writes = _writes.then((_) => job()).catchError((Object _) {});
  }
}

class DayPart {
  const DayPart(this.day, this.seconds);
  final String day;
  final int seconds;
}

/// Splits the local interval [start, end) at local midnights.
List<DayPart> splitByDay(DateTime start, DateTime end) {
  final parts = <DayPart>[];
  var cursor = start;
  while (cursor.isBefore(end)) {
    final nextMidnight = DateTime(cursor.year, cursor.month, cursor.day + 1);
    final stop = nextMidnight.isBefore(end) ? nextMidnight : end;
    final secs = stop.difference(cursor).inMilliseconds / 1000;
    parts.add(DayPart(dayKey(cursor), secs.round()));
    cursor = stop;
  }
  return [
    for (final p in parts)
      if (p.seconds > 0) p,
  ];
}
