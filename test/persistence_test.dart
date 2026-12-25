import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/features/annotation/data/annotation_repository.dart';
import 'package:read_root/features/annotation/domain/annotation_history.dart';
import 'package:read_root/features/annotation/domain/stroke.dart';
import 'package:read_root/features/annotation/domain/stroke_codec.dart';

Stroke stroke(String id, double y, {int seq = 1, StrokeType? type}) {
  final t = DateTime(2026, 5, 1);
  return Stroke(
    id: id,
    type: type ?? StrokeType.highlighter,
    color: 0xFFFFD54F,
    width: 0.028,
    points: [
      for (var i = 0; i < 20; i++) StrokePoint(0.1 + i * 0.03, y, i / 20),
    ],
    createdAt: t,
    updatedAt: t,
    seq: seq,
  );
}

/// The schema as shipped in version 1 (documents, annotations, bookmarks;
/// no target_date, no reading tables), exactly as drift created it.
const _v1 = [
  'CREATE TABLE "documents" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
      '"content_hash" TEXT NOT NULL UNIQUE, "title" TEXT NOT NULL, '
      '"original_name" TEXT NOT NULL, "file_path" TEXT NOT NULL, '
      '"file_size" INTEGER NOT NULL, "page_count" INTEGER NOT NULL, '
      '"encrypted" INTEGER NOT NULL DEFAULT 0 CHECK ("encrypted" IN (0, 1)), '
      '"imported_at" INTEGER NOT NULL, "last_opened_at" INTEGER NULL, '
      '"last_page" INTEGER NOT NULL DEFAULT 0, '
      '"reading_mode" INTEGER NOT NULL DEFAULT 0, '
      '"direction" INTEGER NOT NULL DEFAULT 0)',
  'CREATE TABLE "annotations" ("id" TEXT NOT NULL, "document_id" INTEGER NOT '
      'NULL REFERENCES documents (id) ON DELETE CASCADE, "page_index" INTEGER '
      'NOT NULL, "type" INTEGER NOT NULL, "color" INTEGER NOT NULL, '
      '"stroke_width" REAL NOT NULL, "seq" INTEGER NOT NULL, "created_at" '
      'INTEGER NOT NULL, "updated_at" INTEGER NOT NULL, "points_data" BLOB NOT '
      'NULL, PRIMARY KEY ("id"))',
  'CREATE TABLE "bookmarks" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
      '"document_id" INTEGER NOT NULL REFERENCES documents (id) ON DELETE '
      'CASCADE, "page_index" INTEGER NOT NULL, "title" TEXT NOT NULL DEFAULT '
      '\'\', "created_at" INTEGER NOT NULL, UNIQUE ("document_id", "page_index"))',
  'CREATE INDEX annotations_doc_page ON annotations (document_id, page_index)',
];

String _hex(Uint8List b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// Throws on the first write, then behaves.
class _FlakyRepo extends AnnotationRepository {
  _FlakyRepo(super.db);
  int calls = 0;
  @override
  Future<void> write(List<PendingStroke> upserts, List<String> deleteIds) {
    calls++;
    if (calls == 1) return Future.error(StateError('disk full'));
    return super.write(upserts, deleteIds);
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late int doc1, doc2;

  Future<int> addDoc(AppDatabase d, String hash) => d.insertDocument(
    DocumentsCompanion.insert(
      contentHash: hash,
      title: hash,
      originalName: '$hash.pdf',
      filePath: 'pdfs/$hash.pdf',
      fileSize: 1,
      pageCount: 10,
      importedAt: DateTime(2026),
    ),
  );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    doc1 = await addDoc(db, 'a');
    doc2 = await addDoc(db, 'b');
  });
  tearDown(() => db.close());

  test('strokes round-trip per document and page; same page number in two '
      'documents stays separate', () async {
    final repo = AnnotationRepository(db);
    await repo.write([
      PendingStroke((doc: doc1, page: 5), stroke('a', 0.25)),
      PendingStroke((doc: doc1, page: 6), stroke('b', 0.5)),
      PendingStroke((
        doc: doc2,
        page: 5,
      ), stroke('c', 0.75, type: StrokeType.pen)),
    ], []);

    final p = (await repo.load((doc: doc1, page: 5))).single;
    expect(p.id, 'a');
    expect(p.type, StrokeType.highlighter);
    expect(p.points.length, 20);
    expect(p.points[3].x, closeTo(0.19, 1e-6));
    expect(p.points[3].pressure, closeTo(0.15, 1e-6));
    expect((await repo.load((doc: doc2, page: 5))).single.id, 'c');
    expect((await repo.loadDocument(doc1)).keys, {5, 6});

    await repo.write([], ['a']);
    expect(await repo.load((doc: doc1, page: 5)), isEmpty);
  });

  test('corrupt rows are skipped, the rest of the page loads', () async {
    final repo = AnnotationRepository(db);
    await repo.write([
      PendingStroke((doc: doc1, page: 1), stroke('good', 0.2)),
    ], []);
    await db.customStatement(
      'INSERT INTO annotations VALUES (?, ?, 1, 0, 0, 0.01, 2, 0, 0, ?)',
      [
        'bad-len',
        doc1,
        Uint8List.fromList([1, 0, 0, 0, 9, 9]),
      ],
    );
    await db.customStatement(
      'INSERT INTO annotations VALUES (?, ?, 1, 0, 0, 0.01, 3, 0, 0, ?)',
      [
        'bad-ver',
        doc1,
        Uint8List.fromList([7, 0, 0, 0]),
      ],
    );
    await db.customStatement(
      'INSERT INTO annotations VALUES (?, ?, 1, 99, 0, 0.01, 4, 0, 0, ?)',
      [
        'bad-type',
        doc1,
        StrokeCodec.encode(const [StrokePoint(0, 0)]),
      ],
    );
    final loaded = await repo.load((doc: doc1, page: 1));
    expect(loaded.map((s) => s.id), ['good']);
  });

  group('write-behind', () {
    test('coalesces edits per stroke id; one transaction per flush; never '
        'before the debounce', () async {
      final repo = AnnotationRepository(db);
      final wb = AnnotationWriteBehind(
        repo,
        delay: const Duration(milliseconds: 30),
      );
      final key = (doc: doc1, page: 2);
      wb.enqueue(key, StrokeChange([stroke('s', 0.1)], const []));
      wb.enqueue(key, StrokeChange([stroke('s', 0.9)], const [])); // moved
      wb.enqueue(key, StrokeChange([stroke('t', 0.5)], const []));
      wb.enqueue(key, const StrokeChange([], ['t'])); // erased again
      expect(wb.pendingCount, 2);
      expect(await repo.load(key), isEmpty, reason: 'nothing written yet');

      await Future<void>.delayed(const Duration(milliseconds: 80));
      await wb.flush();
      final stored = await repo.load(key);
      expect(stored.map((s) => s.id), ['s']);
      expect(stored.single.points.first.y, closeTo(0.9, 1e-6));
      expect(wb.hasPending, isFalse);
    });

    test(
      'flush() writes immediately (page change, leaving, app pause)',
      () async {
        final repo = AnnotationRepository(db);
        final wb = AnnotationWriteBehind(repo, delay: const Duration(hours: 1));
        wb.enqueue((
          doc: doc1,
          page: 0,
        ), StrokeChange([stroke('x', 0.3)], const []));
        await wb.flush();
        expect(await repo.load((doc: doc1, page: 0)), hasLength(1));
        wb.dispose();
      },
    );

    test('a failed write is retried on the next flush, without overwriting '
        'newer edits', () async {
      final repo = _FlakyRepo(db);
      final wb = AnnotationWriteBehind(repo, delay: const Duration(hours: 1));
      final key = (doc: doc1, page: 0);
      wb.enqueue(key, StrokeChange([stroke('x', 0.3)], const []));
      await wb.flush(); // fails, work is put back
      expect(wb.hasPending, isTrue);
      await wb.flush();
      expect((await repo.load(key)).single.id, 'x');
      wb.dispose();
    });

    test('undo/redo/clear produce the right storage changes', () async {
      final repo = AnnotationRepository(db);
      final key = (doc: doc1, page: 3);
      var h = const AnnotationHistory();
      Future<void> apply((AnnotationHistory, StrokeChange) r) async {
        h = r.$1;
        await repo.write([
          for (final s in r.$2.upserts) PendingStroke(key, s),
        ], r.$2.deleteIds);
      }

      await apply(h.apply(StrokeOp(added: [stroke('a', 0.1)])));
      await apply(h.apply(StrokeOp(added: [stroke('b', 0.2, seq: 2)])));
      await apply(h.clear());
      expect(await repo.load(key), isEmpty);
      await apply(h.undo());
      expect((await repo.load(key)).map((s) => s.id), ['a', 'b']);
      await apply(h.undo());
      expect((await repo.load(key)).map((s) => s.id), ['a']);
      await apply(h.redo());
      expect((await repo.load(key)).map((s) => s.id), ['a', 'b']);
    });
  });

  test(
    'ink survives closing and reopening the database file (restart)',
    () async {
      final dir = await Directory.systemTemp.createTemp('restart');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/rr.sqlite');
      var d = AppDatabase(NativeDatabase(file));
      final id = await addDoc(d, 'h');
      final wb = AnnotationWriteBehind(AnnotationRepository(d));
      wb.enqueue((
        doc: id,
        page: 4,
      ), StrokeChange([stroke('keep', 0.4)], const []));
      await wb.flush();
      await d.close();

      d = AppDatabase(NativeDatabase(file));
      final s = (await AnnotationRepository(d).load((doc: id, page: 4))).single;
      expect(s.id, 'keep');
      expect(s.points.first.x, closeTo(0.1, 1e-6));
      expect(s.points.first.y, closeTo(0.4, 1e-6));
      await d.close();
    },
  );

  test('upgrading a version-1 database (v1 → … → v7) keeps documents, ink '
      'and bookmarks and adds the newer tables', () async {
    final blob = StrokeCodec.encode(const [StrokePoint(0.25, 0.5, 0.7)]);
    final upgraded = AppDatabase(
      NativeDatabase.memory(
        setup: (raw) {
          final ver = raw.select('PRAGMA user_version').first.values.first;
          if (ver != 0) return;
          for (final sql in _v1) {
            raw.execute(sql);
          }
          raw.execute(
            'INSERT INTO documents (content_hash, title, original_name, '
            "file_path, file_size, page_count, imported_at, last_page) VALUES "
            "('hash1', 'Old book', 'old.pdf', 'pdfs/hash1.pdf', 10, 12, 0, 7)",
          );
          raw.execute(
            "INSERT INTO annotations VALUES ('a1', 1, 3, 0, 4278190080, 0.003, "
            "1, 0, 0, x'${_hex(blob)}')",
          );
          raw.execute(
            "INSERT INTO bookmarks (document_id, page_index, title, created_at) "
            "VALUES (1, 3, 'x', 0)",
          );
          raw.execute('PRAGMA user_version = 1');
        },
      ),
    );
    addTearDown(upgraded.close);

    final doc = (await upgraded.documentById(1))!;
    expect(doc.title, 'Old book');
    expect(doc.lastPage, 7);
    expect(doc.targetDate, isNull, reason: 'new column added with no value');
    final ink = await AnnotationRepository(upgraded).load((doc: 1, page: 3));
    expect(ink.single.points.single.x, closeTo(0.25, 1e-6));
    expect(await upgraded.watchBookmarks(1).first, hasLength(1));

    // v2 features work on the upgraded file.
    await upgraded.updateDocument(
      1,
      const DocumentsCompanion(targetDate: Value('2026-12-31')),
    );
    expect((await upgraded.documentById(1))!.targetDate, '2026-12-31');
    expect(
      await upgraded.recordPageRead(
        '2026-10-30',
        1,
        3,
        'Old book',
        DateTime(2026),
        5,
      ),
      isTrue,
    );
    // v3: saved words.
    await upgraded.insertSavedWord(
      SavedWordsCompanion.insert(
        word: 'w',
        normalized: 'w',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        dueDay: '2026-10-30',
      ),
    );
    expect(await upgraded.savedWordByNormalized('w'), isNotNull);
    // v5: notes.
    await upgraded.upsertNote(
      NotesCompanion.insert(
        id: 'n1',
        documentId: 1,
        pageIndex: 3,
        anchor: '0.1,0.2,0.5,0.22',
        color: 0xFFF9A825,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
    expect(await upgraded.notesForDocument(1), hasLength(1));
    // v6: study cards and book reviews.
    await upgraded.insertStudyCard(
      StudyCardsCompanion.insert(
        question: 'q',
        answer: 'a',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        dueDay: '2026-10-30',
      ),
    );
    expect(await upgraded.watchStudyCards().first, hasLength(1));
    await upgraded.upsertBookReview(
      const BookReviewsCompanion(documentId: Value(1), summary: Value('s')),
    );
    expect((await upgraded.bookReview(1))!.summary, 's');
    // v7: collections.
    final c = await upgraded.insertCollection(
      CollectionsCompanion.insert(name: 'c', createdAt: DateTime(2026)),
    );
    await upgraded.addToCollection(c, 1);
    expect(await upgraded.watchCollectionBooks().first, hasLength(1));
    final v = await upgraded.customSelect('PRAGMA user_version').getSingle();
    expect(v.data.values.first, 7);
  });
}
