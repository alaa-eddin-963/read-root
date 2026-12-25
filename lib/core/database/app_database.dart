import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

/// An imported PDF. Identity is the SHA-256 of the file content, so the same
/// file imported twice (even renamed or from another folder) maps to the same
/// row and therefore to the same annotations.
@DataClassName('DocumentRow')
class Documents extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get contentHash => text().unique()();

  /// Display title; renaming changes only this column.
  TextColumn get title => text()();

  /// File name the PDF had when it was first imported.
  TextColumn get originalName => text()();

  /// Path of the private copy, *relative* to the app's documents directory,
  /// so a changed absolute data path (backup/restore) does not break it.
  TextColumn get filePath => text()();
  IntColumn get fileSize => integer()();
  IntColumn get pageCount => integer()();
  BoolColumn get encrypted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get importedAt => dateTime()();
  DateTimeColumn get lastOpenedAt => dateTime().nullable()();

  /// Zero-based index of the page the reader was last on.
  IntColumn get lastPage => integer().withDefault(const Constant(0))();
  IntColumn get readingMode => integer().withDefault(const Constant(0))();
  IntColumn get direction => integer().withDefault(const Constant(0))();

  /// Optional "finish by" date (`yyyy-MM-dd`). Added in schema v2.
  TextColumn get targetDate => text().nullable()();
}

/// One stroke of handwriting on one page of one document. `pointsData` is a
/// StrokeCodec blob of page-normalised points; `strokeWidth` is a fraction
/// of that page's width.
@TableIndex(name: 'annotations_doc_page', columns: {#documentId, #pageIndex})
class Annotations extends Table {
  TextColumn get id => text()();
  IntColumn get documentId =>
      integer().references(Documents, #id, onDelete: KeyAction.cascade)();
  IntColumn get pageIndex => integer()();
  IntColumn get type => integer()(); // StrokeType.index
  IntColumn get color => integer()(); // ARGB
  RealColumn get strokeWidth => real()();
  IntColumn get seq => integer()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BlobColumn get pointsData => blob()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('BookmarkRow')
class Bookmarks extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get documentId =>
      integer().references(Documents, #id, onDelete: KeyAction.cascade)();
  IntColumn get pageIndex => integer()();
  TextColumn get title => text().withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {documentId, pageIndex},
  ];
}

/// One row per local calendar day with any reading (all documents). `day`
/// is `yyyy-MM-dd` in the device's timezone *at the time of reading*.
/// `goalPages` is that day's goal snapshot. Added in schema v2.
@DataClassName('ReadingDayRow')
class ReadingDays extends Table {
  TextColumn get day => text()();
  IntColumn get pagesRead => integer().withDefault(const Constant(0))();
  IntColumn get goalPages => integer()();
  IntColumn get readingSeconds => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {day};
}

/// Pages counted as read. The (day, document, page) key makes counting the
/// same page twice on one day impossible. Not tied to [Documents] by a
/// foreign key: deleting a book keeps the reading history. Added in v2.
@DataClassName('PageReadRow')
class PageReads extends Table {
  TextColumn get day => text()();
  IntColumn get documentId => integer()();
  IntColumn get pageIndex => integer()();
  DateTimeColumn get readAt => dateTime()();

  /// Title at the time of reading, so history stays readable after the
  /// document is deleted.
  TextColumn get documentTitle => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {day, documentId, pageIndex};
}

/// A word saved to remember, one row per word (matched by its folded form).
/// Keeps where it was first met (document, page, sentence) and the
/// flashcard schedule. Not tied to [Documents] by a foreign key: deleting a
/// book keeps the vocabulary. Added in schema v3.
@DataClassName('SavedWordRow')
class SavedWords extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get word => text()();

  /// Lower-cased, Arabic diacritics removed: the identity of the word.
  TextColumn get normalized => text().unique()();
  TextColumn get meaning => text().withDefault(const Constant(''))();

  /// English dictionary definition (WordNet). Added in schema v4.
  TextColumn get definition => text().withDefault(const Constant(''))();
  TextColumn get note => text().withDefault(const Constant(''))();
  TextColumn get context => text().withDefault(const Constant(''))();
  IntColumn get documentId => integer().nullable()();
  TextColumn get documentTitle => text().withDefault(const Constant(''))();
  IntColumn get pageIndex => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  /// Next review day (`yyyy-MM-dd`).
  TextColumn get dueDay => text()();
  IntColumn get intervalDays => integer().withDefault(const Constant(0))();
  RealColumn get ease => real().withDefault(const Constant(2.5))();
  IntColumn get reviews => integer().withDefault(const Constant(0))();
  IntColumn get lapses => integer().withDefault(const Constant(0))();
}

/// A note attached to a passage of a page: a sentence or word picked with
/// the note tool. The note itself is handwriting ([ink], a NoteInkCodec
/// blob), typed text, or both. Added in schema v5.
@DataClassName('NoteRow')
class Notes extends Table {
  TextColumn get id => text()();
  IntColumn get documentId =>
      integer().references(Documents, #id, onDelete: KeyAction.cascade)();
  IntColumn get pageIndex => integer()();

  /// Boxes of the passage, normalised to the page, one per text line
  /// (NoteAnchorCodec). A drawn box on pages without text.
  TextColumn get anchor => text()();

  /// The passage's text; empty on pages without text.
  TextColumn get quote => text().withDefault(const Constant(''))();
  TextColumn get body => text().withDefault(const Constant(''))();
  BlobColumn get ink => blob().nullable()();
  IntColumn get color => integer()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A question and answer made while studying a book, reviewed with the same
/// spaced repetition as [SavedWords]. Like those, not tied to [Documents] by
/// a foreign key: deleting a book keeps what was learned. Added in schema v6.
@DataClassName('StudyCardRow')
class StudyCards extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get question => text()();
  TextColumn get answer => text()();
  IntColumn get documentId => integer().nullable()();
  TextColumn get documentTitle => text().withDefault(const Constant(''))();
  IntColumn get pageIndex => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  /// Next review day (`yyyy-MM-dd`).
  TextColumn get dueDay => text()();
  IntColumn get intervalDays => integer().withDefault(const Constant(0))();
  RealColumn get ease => real().withDefault(const Constant(2.5))();
  IntColumn get reviews => integer().withDefault(const Constant(0))();
  IntColumn get lapses => integer().withDefault(const Constant(0))();
}

/// What the reader wrote when finishing a book. Added in schema v6.
@DataClassName('BookReviewRow')
class BookReviews extends Table {
  IntColumn get documentId =>
      integer().references(Documents, #id, onDelete: KeyAction.cascade)();
  TextColumn get summary => text().withDefault(const Constant(''))();

  /// When the book was marked as finished; null while still reading.
  DateTimeColumn get finishedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {documentId};
}

/// A named group of books made by the user. Added in schema v7.
@DataClassName('CollectionRow')
class Collections extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  DateTimeColumn get createdAt => dateTime()();
}

/// Which books are in which collections; a book can be in several. Added in
/// schema v7.
@DataClassName('CollectionBookRow')
class CollectionBooks extends Table {
  IntColumn get collectionId =>
      integer().references(Collections, #id, onDelete: KeyAction.cascade)();
  IntColumn get documentId =>
      integer().references(Documents, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column> get primaryKey => {collectionId, documentId};
}

typedef NoteText = ({
  String id,
  int documentId,
  int page,
  String quote,
  String body,
});

@DriftDatabase(
  tables: [
    Documents,
    Annotations,
    Bookmarks,
    ReadingDays,
    PageReads,
    SavedWords,
    Notes,
    StudyCards,
    BookReviews,
    Collections,
    CollectionBooks,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'read_root'));

  /// 1: documents, annotations, bookmarks.
  /// 2: reading progress (reading_days, page_reads), documents.target_date.
  /// 3: saved words (vocabulary and flashcards).
  /// 4: saved_words.definition (English dictionary definition).
  /// 5: notes (notes on a sentence or word).
  /// 6: study cards and book reviews.
  /// 7: collections of books.
  static const kSchemaVersion = 7;

  @override
  int get schemaVersion => kSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(documents, documents.targetDate);
        await m.createTable(readingDays);
        await m.createTable(pageReads);
      }
      if (from < 3) {
        await m.createTable(savedWords);
      } else if (from < 4) {
        // v3 databases have the table without the new column (a v1/v2
        // upgrade just created the full v4 table above).
        await m.addColumn(savedWords, savedWords.definition);
      }
      if (from < 5) {
        await m.createTable(notes);
      }
      if (from < 6) {
        await m.createTable(studyCards);
        await m.createTable(bookReviews);
      }
      if (from < 7) {
        await m.createTable(collections);
        await m.createTable(collectionBooks);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  // ---- documents --------------------------------------------------------

  Stream<List<DocumentRow>> watchDocuments() => select(documents).watch();

  Future<List<DocumentRow>> allDocuments() => select(documents).get();

  Stream<DocumentRow?> watchDocument(int id) =>
      (select(documents)..where((d) => d.id.equals(id))).watchSingleOrNull();

  Future<DocumentRow?> documentById(int id) =>
      (select(documents)..where((d) => d.id.equals(id))).getSingleOrNull();

  Future<DocumentRow?> documentByHash(String hash) => (select(
    documents,
  )..where((d) => d.contentHash.equals(hash))).getSingleOrNull();

  Future<int> insertDocument(DocumentsCompanion row) =>
      into(documents).insert(row);

  Future<void> updateDocument(int id, DocumentsCompanion patch) =>
      (update(documents)..where((d) => d.id.equals(id))).write(patch);

  /// Deletes the document row together with its annotations, bookmarks,
  /// notes, review and places in collections (explicitly, so it does not
  /// depend on foreign-key enforcement).
  Future<void> deleteDocument(int id) => transaction(() async {
    await (delete(annotations)..where((a) => a.documentId.equals(id))).go();
    await (delete(notes)..where((n) => n.documentId.equals(id))).go();
    await (delete(bookmarks)..where((b) => b.documentId.equals(id))).go();
    await (delete(bookReviews)..where((r) => r.documentId.equals(id))).go();
    await (delete(collectionBooks)..where((c) => c.documentId.equals(id))).go();
    await (delete(documents)..where((d) => d.id.equals(id))).go();
  });

  // ---- collections ------------------------------------------------------

  Stream<List<CollectionRow>> watchCollections() => select(collections).watch();

  Future<List<CollectionRow>> allCollections() => select(collections).get();

  Future<int> insertCollection(CollectionsCompanion row) =>
      into(collections).insert(row);

  Future<void> renameCollection(int id, String name) =>
      (update(collections)..where((c) => c.id.equals(id))).write(
        CollectionsCompanion(name: Value(name)),
      );

  /// Deletes the collection only; its books stay in the library.
  Future<void> deleteCollection(int id) => transaction(() async {
    await (delete(
      collectionBooks,
    )..where((c) => c.collectionId.equals(id))).go();
    await (delete(collections)..where((c) => c.id.equals(id))).go();
  });

  Stream<List<CollectionBookRow>> watchCollectionBooks() =>
      select(collectionBooks).watch();

  Future<void> addToCollection(int collectionId, int documentId) =>
      into(collectionBooks).insert(
        CollectionBooksCompanion.insert(
          collectionId: collectionId,
          documentId: documentId,
        ),
        mode: InsertMode.insertOrIgnore,
      );

  Future<void> removeFromCollection(int collectionId, int documentId) =>
      (delete(collectionBooks)..where(
            (c) =>
                c.collectionId.equals(collectionId) &
                c.documentId.equals(documentId),
          ))
          .go();

  // ---- annotations ------------------------------------------------------

  Future<List<Annotation>> annotationsForPage(int documentId, int pageIndex) =>
      (select(annotations)
            ..where(
              (a) =>
                  a.documentId.equals(documentId) &
                  a.pageIndex.equals(pageIndex),
            )
            ..orderBy([(a) => OrderingTerm.asc(a.seq)]))
          .get();

  Future<List<Annotation>> annotationsForDocument(int documentId) =>
      (select(annotations)
            ..where((a) => a.documentId.equals(documentId))
            ..orderBy([
              (a) => OrderingTerm.asc(a.pageIndex),
              (a) => OrderingTerm.asc(a.seq),
            ]))
          .get();

  Future<void> applyAnnotationChanges({
    required List<AnnotationsCompanion> upserts,
    required List<String> deleteIds,
  }) => transaction(() async {
    if (deleteIds.isNotEmpty) {
      await (delete(annotations)..where((a) => a.id.isIn(deleteIds))).go();
    }
    if (upserts.isNotEmpty) {
      await batch((b) => b.insertAllOnConflictUpdate(annotations, upserts));
    }
  });

  /// Pages of [documentId] that carry at least one stroke.
  Future<Set<int>> annotatedPages(int documentId) async {
    final q = selectOnly(annotations, distinct: true)
      ..addColumns([annotations.pageIndex])
      ..where(annotations.documentId.equals(documentId));
    final rows = await q.get();
    return {for (final r in rows) r.read(annotations.pageIndex)!};
  }

  // ---- bookmarks --------------------------------------------------------

  Stream<List<BookmarkRow>> watchBookmarks(int documentId) =>
      (select(bookmarks)
            ..where((b) => b.documentId.equals(documentId))
            ..orderBy([(b) => OrderingTerm.asc(b.pageIndex)]))
          .watch();

  Future<void> addBookmark(int documentId, int pageIndex, String title) =>
      into(bookmarks).insert(
        BookmarksCompanion.insert(
          documentId: documentId,
          pageIndex: pageIndex,
          title: Value(title),
          createdAt: DateTime.now(),
        ),
        mode: InsertMode.insertOrIgnore,
      );

  Future<void> removeBookmark(int documentId, int pageIndex) =>
      (delete(bookmarks)..where(
            (b) =>
                b.documentId.equals(documentId) & b.pageIndex.equals(pageIndex),
          ))
          .go();

  // ---- notes ------------------------------------------------------------

  /// Notes of [documentId] by page, then oldest first.
  Stream<List<NoteRow>> watchNotes(int documentId) =>
      (select(notes)
            ..where((n) => n.documentId.equals(documentId))
            ..orderBy([
              (n) => OrderingTerm.asc(n.pageIndex),
              (n) => OrderingTerm.asc(n.createdAt),
            ]))
          .watch();

  /// The text of every note, without its handwriting (which can be large).
  Stream<List<NoteText>> watchNoteTexts() {
    final q = selectOnly(notes)
      ..addColumns([
        notes.id,
        notes.documentId,
        notes.pageIndex,
        notes.quote,
        notes.body,
      ])
      ..orderBy([OrderingTerm.desc(notes.updatedAt)]);
    return q
        .map(
          (r) => (
            id: r.read(notes.id)!,
            documentId: r.read(notes.documentId)!,
            page: r.read(notes.pageIndex)!,
            quote: r.read(notes.quote)!,
            body: r.read(notes.body)!,
          ),
        )
        .watch();
  }

  Future<List<NoteRow>> notesForDocument(int documentId) =>
      (select(notes)
            ..where((n) => n.documentId.equals(documentId))
            ..orderBy([
              (n) => OrderingTerm.asc(n.pageIndex),
              (n) => OrderingTerm.asc(n.createdAt),
            ]))
          .get();

  Future<void> upsertNote(NotesCompanion row) =>
      into(notes).insertOnConflictUpdate(row);

  Future<void> deleteNote(String id) =>
      (delete(notes)..where((n) => n.id.equals(id))).go();

  // ---- reading progress -------------------------------------------------

  Future<List<PageReadRow>> pageReadsOn(String day) =>
      (select(pageReads)
            ..where((r) => r.day.equals(day))
            ..orderBy([(r) => OrderingTerm.asc(r.readAt)]))
          .get();

  Stream<List<PageReadRow>> watchPageReadsOn(String day) =>
      (select(pageReads)
            ..where((r) => r.day.equals(day))
            ..orderBy([(r) => OrderingTerm.asc(r.readAt)]))
          .watch();

  /// Inserts (day, document, page) if absent and bumps the day's count,
  /// atomically. Returns true if the page was newly recorded.
  Future<bool> recordPageRead(
    String day,
    int documentId,
    int pageIndex,
    String documentTitle,
    DateTime at,
    int goalPages,
  ) => transaction(() async {
    final exists =
        await (select(pageReads)..where(
              (r) =>
                  r.day.equals(day) &
                  r.documentId.equals(documentId) &
                  r.pageIndex.equals(pageIndex),
            ))
            .getSingleOrNull();
    if (exists != null) return false;
    await into(pageReads).insert(
      PageReadsCompanion.insert(
        day: day,
        documentId: documentId,
        pageIndex: pageIndex,
        readAt: at,
        documentTitle: Value(documentTitle),
      ),
    );
    await customStatement(
      'INSERT INTO reading_days (day, pages_read, goal_pages, reading_seconds) '
      'VALUES (?, 1, ?, 0) '
      'ON CONFLICT(day) DO UPDATE SET pages_read = pages_read + 1, '
      'goal_pages = excluded.goal_pages',
      [day, goalPages],
    );
    markTablesUpdated({readingDays});
    return true;
  });

  Future<void> addReadingSeconds(
    String day,
    int seconds,
    int goalPages,
  ) => customStatement(
    'INSERT INTO reading_days (day, pages_read, goal_pages, reading_seconds) '
    'VALUES (?, 0, ?, ?) '
    'ON CONFLICT(day) DO UPDATE SET '
    'reading_seconds = reading_seconds + excluded.reading_seconds',
    [day, goalPages, seconds],
  ).then((_) => markTablesUpdated({readingDays}));

  /// Updates the goal snapshot of [day] if that day already has a row.
  Future<void> updateDayGoal(String day, int goalPages) =>
      (update(readingDays)..where((d) => d.day.equals(day))).write(
        ReadingDaysCompanion(goalPages: Value(goalPages)),
      );

  Stream<List<ReadingDayRow>> watchReadingDays() =>
      (select(readingDays)..orderBy([(d) => OrderingTerm.asc(d.day)])).watch();

  // ---- study ------------------------------------------------------------

  Stream<List<StudyCardRow>> watchStudyCards() =>
      (select(studyCards)..orderBy([(c) => OrderingTerm.desc(c.id)])).watch();

  Future<int> insertStudyCard(StudyCardsCompanion row) =>
      into(studyCards).insert(row);

  Future<void> updateStudyCard(int id, StudyCardsCompanion patch) =>
      (update(studyCards)..where((c) => c.id.equals(id))).write(patch);

  Future<void> deleteStudyCard(int id) =>
      (delete(studyCards)..where((c) => c.id.equals(id))).go();

  Stream<BookReviewRow?> watchBookReview(int documentId) => (select(
    bookReviews,
  )..where((r) => r.documentId.equals(documentId))).watchSingleOrNull();

  /// Reviews of the books marked as finished.
  Stream<List<BookReviewRow>> watchFinishedBooks() =>
      (select(bookReviews)..where((r) => r.finishedAt.isNotNull())).watch();

  Future<BookReviewRow?> bookReview(int documentId) => (select(
    bookReviews,
  )..where((r) => r.documentId.equals(documentId))).getSingleOrNull();

  /// Changes only the columns present in [row].
  Future<void> upsertBookReview(BookReviewsCompanion row) =>
      into(bookReviews).insertOnConflictUpdate(row);

  // ---- saved words ------------------------------------------------------

  Stream<List<SavedWordRow>> watchSavedWords() => (select(
    savedWords,
  )..orderBy([(w) => OrderingTerm.desc(w.createdAt)])).watch();

  Future<SavedWordRow?> savedWordByNormalized(String normalized) => (select(
    savedWords,
  )..where((w) => w.normalized.equals(normalized))).getSingleOrNull();

  Future<int> insertSavedWord(SavedWordsCompanion row) =>
      into(savedWords).insert(row);

  Future<void> updateSavedWord(int id, SavedWordsCompanion patch) =>
      (update(savedWords)..where((w) => w.id.equals(id))).write(patch);

  Future<void> deleteSavedWord(int id) =>
      (delete(savedWords)..where((w) => w.id.equals(id))).go();

  /// Distinct pages of [documentId] ever counted as read.
  Future<int> distinctPagesRead(int documentId) async {
    final row = await customSelect(
      'SELECT COUNT(DISTINCT page_index) AS c FROM page_reads '
      'WHERE document_id = ?',
      variables: [Variable.withInt(documentId)],
      readsFrom: {pageReads},
    ).getSingle();
    return row.read<int>('c');
  }
}
