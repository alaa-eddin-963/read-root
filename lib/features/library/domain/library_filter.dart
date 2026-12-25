import 'document.dart';

/// A named group of books; a book can be in several.
class BookCollection {
  const BookCollection({
    required this.id,
    required this.name,
    required this.bookIds,
  });
  final int id;
  final String name;
  final Set<int> bookIds;
}

enum BookStatus { all, reading, notStarted, finished }

/// Which books the library shows.
sealed class LibraryFilter {
  const LibraryFilter();
}

class StatusFilter extends LibraryFilter {
  const StatusFilter(this.status);
  final BookStatus status;
}

class CollectionFilter extends LibraryFilter {
  const CollectionFilter(this.id);
  final int id;
}

/// The books of [docs] that [filter] shows. [finished] holds the ids of the
/// books the user marked as finished; reaching the last page is not enough.
Iterable<LibraryDocument> filterDocuments(
  Iterable<LibraryDocument> docs,
  LibraryFilter filter,
  Set<int> finished,
  List<BookCollection> collections,
) => switch (filter) {
  StatusFilter(status: BookStatus.all) => docs,
  StatusFilter(status: BookStatus.finished) => docs.where(
    (d) => finished.contains(d.id),
  ),
  StatusFilter(status: BookStatus.reading) => docs.where(
    (d) => d.lastOpenedAt != null && !finished.contains(d.id),
  ),
  StatusFilter(status: BookStatus.notStarted) => docs.where(
    (d) => d.lastOpenedAt == null && !finished.contains(d.id),
  ),
  CollectionFilter(:final id) => docs.where(
    (d) => collections.any((c) => c.id == id && c.bookIds.contains(d.id)),
  ),
};
