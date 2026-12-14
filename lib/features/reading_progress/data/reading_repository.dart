import '../../../core/database/app_database.dart';
import '../domain/reading_day.dart';
import '../domain/reading_tracker.dart';

/// A page counted as read on some day, for the history screen.
class PageReadEntry {
  const PageReadEntry({
    required this.documentId,
    required this.pageIndex,
    required this.documentTitle,
    required this.readAt,
  });
  final int documentId;
  final int pageIndex;
  final String documentTitle;
  final DateTime readAt;
}

/// Drift-backed storage for reading progress.
class ReadingRepository implements ReadingStore {
  ReadingRepository(this._db);
  final AppDatabase _db;

  @override
  Future<Set<ReadPage>> pagesReadOn(String day) async {
    final rows = await _db.pageReadsOn(day);
    return {for (final r in rows) (doc: r.documentId, page: r.pageIndex)};
  }

  @override
  Future<bool> recordPage(
    String day,
    ReadPage page,
    DateTime at,
    int goalPages,
  ) async {
    final doc = await _db.documentById(page.doc);
    return _db.recordPageRead(
      day,
      page.doc,
      page.page,
      doc?.title ?? '',
      at,
      goalPages,
    );
  }

  @override
  Future<void> addReadingSeconds(String day, int seconds, int goalPages) =>
      _db.addReadingSeconds(day, seconds, goalPages);

  Future<void> updateDayGoal(String day, int goalPages) =>
      _db.updateDayGoal(day, goalPages);

  Stream<List<PageReadEntry>> watchPageReadsOn(String day) =>
      _db.watchPageReadsOn(day).map(_entries);

  Future<List<PageReadEntry>> pageReadsOn(String day) async =>
      _entries(await _db.pageReadsOn(day));

  /// Current titles win over the snapshot taken at reading time, so a
  /// renamed book shows its new name; deleted books keep the snapshot.
  Future<Map<int, String>> currentTitles() async => {
    for (final d in await _db.allDocuments()) d.id: d.title,
  };

  static List<PageReadEntry> _entries(List<PageReadRow> rows) => [
    for (final r in rows)
      PageReadEntry(
        documentId: r.documentId,
        pageIndex: r.pageIndex,
        documentTitle: r.documentTitle,
        readAt: r.readAt,
      ),
  ];

  Stream<List<ReadingDay>> watchDays() => _db.watchReadingDays().map(
    (rows) => [
      for (final r in rows)
        ReadingDay(
          day: r.day,
          pagesRead: r.pagesRead,
          goalPages: r.goalPages,
          readingSeconds: r.readingSeconds,
        ),
    ],
  );
}
