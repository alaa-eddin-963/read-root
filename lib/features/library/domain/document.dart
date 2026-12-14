import '../../../core/database/app_database.dart';

enum ReadingMode { page, continuous }

/// Page-turn direction. [rtl] is for Arabic books: the next page is on the
/// left, so swiping right moves forward.
enum PageDirection { ltr, rtl }

/// A PDF in the library.
class LibraryDocument {
  const LibraryDocument({
    required this.id,
    required this.contentHash,
    required this.title,
    required this.originalName,
    required this.filePath,
    required this.fileSize,
    required this.pageCount,
    required this.encrypted,
    required this.importedAt,
    required this.lastOpenedAt,
    required this.lastPage,
    required this.readingMode,
    required this.direction,
    required this.targetDate,
  });

  factory LibraryDocument.fromRow(DocumentRow r) => LibraryDocument(
    id: r.id,
    contentHash: r.contentHash,
    title: r.title,
    originalName: r.originalName,
    filePath: r.filePath,
    fileSize: r.fileSize,
    pageCount: r.pageCount,
    encrypted: r.encrypted,
    importedAt: r.importedAt,
    lastOpenedAt: r.lastOpenedAt,
    lastPage: r.lastPage.clamp(0, r.pageCount > 0 ? r.pageCount - 1 : 0),
    readingMode: ReadingMode
        .values[r.readingMode.clamp(0, ReadingMode.values.length - 1)],
    direction: PageDirection
        .values[r.direction.clamp(0, PageDirection.values.length - 1)],
    targetDate: r.targetDate,
  );

  final int id;
  final String contentHash;
  final String title;
  final String originalName;

  /// Relative to the app storage root.
  final String filePath;
  final int fileSize;
  final int pageCount;
  final bool encrypted;
  final DateTime importedAt;
  final DateTime? lastOpenedAt;

  /// Zero-based.
  final int lastPage;
  final ReadingMode readingMode;
  final PageDirection direction;

  /// Optional "finish by" date as `yyyy-MM-dd`.
  final String? targetDate;

  LibraryDocument copyWith({
    String? title,
    int? lastPage,
    ReadingMode? readingMode,
    PageDirection? direction,
  }) => LibraryDocument(
    id: id,
    contentHash: contentHash,
    title: title ?? this.title,
    originalName: originalName,
    filePath: filePath,
    fileSize: fileSize,
    pageCount: pageCount,
    encrypted: encrypted,
    importedAt: importedAt,
    lastOpenedAt: lastOpenedAt,
    lastPage: lastPage ?? this.lastPage,
    readingMode: readingMode ?? this.readingMode,
    direction: direction ?? this.direction,
    targetDate: targetDate,
  );

  /// Position-based progress in 0..1 (the last page reached counts as read).
  double get progress => pageCount <= 0 ? 0 : (lastPage + 1) / pageCount;

  /// Pages after the current one.
  int get remainingPages => pageCount <= 0 ? 0 : pageCount - lastPage - 1;
}
