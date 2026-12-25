import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/annotation/data/annotation_repository.dart';
import 'package:read_root/features/annotation/domain/stroke.dart';
import 'package:read_root/features/library/data/document_repository.dart';
import 'package:read_root/features/library/data/pdf_importer.dart';
import 'package:read_root/features/library/data/thumbnail_service.dart';
import 'package:read_root/features/library/domain/document.dart';
import 'package:read_root/features/pdf/pdf_engine.dart';
import 'package:read_root/features/settings/data/app_settings.dart';

import 'helpers/pdf_fixtures.dart';

Stroke ink(String id, {double x = 0.5}) {
  final t = DateTime(2026);
  return Stroke(
    id: id,
    type: StrokeType.pen,
    color: 0xFF000000,
    width: 0.003,
    points: [StrokePoint(x, 0.2), StrokePoint(x + 0.1, 0.4)],
    createdAt: t,
    updatedAt: t,
    seq: 1,
  );
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory root, outside;
  late AppDatabase db;
  late AppStorage storage;
  late ThumbnailService thumbs;
  late PdfImporter importer;
  late DocumentRepository repo;

  setUpAll(() => pdfrxInitialize());
  setUp(() async {
    root = await Directory.systemTemp.createTemp('lib_root');
    outside = await Directory.systemTemp.createTemp('lib_src');
    db = AppDatabase(NativeDatabase.memory());
    storage = AppStorage(root);
    thumbs = ThumbnailService(storage, const PdfEngine(), width: 120);
    importer = PdfImporter(
      db: db,
      storage: storage,
      engine: const PdfEngine(),
      thumbnails: thumbs,
    );
    repo = DocumentRepository(db, storage, thumbs);
  });
  tearDown(() async {
    await thumbs.ensure('none', 'none'); // let queued thumbnail work finish
    await db.close();
    await root.delete(recursive: true);
    await outside.delete(recursive: true);
  });

  Future<ImportResult> importFile(File f, {PasswordPrompt? prompt}) =>
      importer.import(
        bytes: f.openRead(),
        fileName: f.uri.pathSegments.last,
        sizeHint: f.lengthSync(),
        passwordPrompt: prompt,
      );

  final threePages = buildPdf(const [
    FixturePage(612, 792, text: 'One'),
    FixturePage(842, 595),
    FixturePage(612, 792),
  ]);

  test('import copies into private storage, identified by SHA-256; the '
      'original stays byte-for-byte unchanged', () async {
    final src = await writePdf(outside, 'My Book.pdf', threePages);
    final r = await importFile(src);
    expect(r.alreadyInLibrary, isFalse);

    final doc = (await repo.byId(r.documentId))!;
    final hash = sha256.convert(threePages).toString();
    expect(doc.contentHash, hash);
    expect(doc.title, 'My Book');
    expect(doc.pageCount, 3);
    expect(doc.fileSize, threePages.length);
    expect(doc.encrypted, isFalse);
    final copy = File(storage.absolute(doc.filePath));
    expect(await copy.readAsBytes(), threePages);
    expect(await src.readAsBytes(), threePages, reason: 'source untouched');
    expect(storage.incomingDir.listSync(), isEmpty, reason: 'no temp files');

    // Still opens after the original is deleted.
    await src.delete();
    final pdf = await const PdfEngine().open(copy.path);
    expect(pdf.pages.length, 3);
    await pdf.dispose();

    await thumbs.ensure(hash, copy.path);
    expect(thumbs.fileFor(hash).existsSync(), isTrue, reason: 'thumbnail');
  });

  test('re-importing the same content (other name, other folder) reuses the '
      'document and its annotations; no duplicate', () async {
    final a = await writePdf(outside, 'a.pdf', threePages);
    final first = await importFile(a);
    final key = (doc: first.documentId, page: 1);
    await AnnotationRepository(db).write([PendingStroke(key, ink('ink'))], []);

    final otherDir = await Directory('${outside.path}/sub').create();
    final b = await writePdf(otherDir, 'Renamed copy.pdf', threePages);
    final second = await importFile(b);
    expect(second.alreadyInLibrary, isTrue);
    expect(second.documentId, first.documentId);
    expect(await db.allDocuments(), hasLength(1));
    expect((await AnnotationRepository(db).load(key)).single.id, 'ink');

    // Different content is a different document.
    final c = await writePdf(
      outside,
      'a.pdf',
      buildPdf(const [FixturePage(100, 100)]),
    );
    final third = await importFile(c);
    expect(third.documentId, isNot(first.documentId));
  });

  test('re-import repairs a missing private copy', () async {
    final a = await writePdf(outside, 'a.pdf', threePages);
    final r = await importFile(a);
    final doc = (await repo.byId(r.documentId))!;
    await File(storage.absolute(doc.filePath)).delete();
    await importFile(a);
    expect(
      await File(storage.absolute(doc.filePath)).readAsBytes(),
      threePages,
    );
  });

  group('putting a missing PDF back', () {
    late ImportResult book;
    late File copy;
    late PageKey key;
    setUp(() async {
      final src = await writePdf(outside, 'a.pdf', threePages);
      book = await importFile(src);
      final doc = (await repo.byId(book.documentId))!;
      copy = File(storage.absolute(doc.filePath));
      await thumbs.ensure(doc.contentHash, copy.path);
      key = (doc: book.documentId, page: 1);
      await AnnotationRepository(
        db,
      ).write([PendingStroke(key, ink('ink'))], []);
      await copy.delete();
    });

    Future<void> relink(File f) => importer.relink(
      documentId: book.documentId,
      bytes: f.openRead(),
      sizeHint: f.lengthSync(),
    );

    test('the same PDF under another name restores it with its ink', () async {
      await relink(await writePdf(outside, 'other name.pdf', threePages));
      expect(await copy.readAsBytes(), threePages);
      expect(await db.allDocuments(), hasLength(1));
      expect((await AnnotationRepository(db).load(key)).single.id, 'ink');
      expect(storage.incomingDir.listSync(), isEmpty, reason: 'no temp files');
    });

    test('a different PDF is refused and changes nothing', () async {
      final other = await writePdf(
        outside,
        'a.pdf',
        buildPdf(const [FixturePage(100, 100)]),
      );
      await expectLater(
        relink(other),
        throwsA(
          isA<ImportException>().having(
            (e) => e.failure,
            'failure',
            ImportFailure.differentFile,
          ),
        ),
      );
      expect(copy.existsSync(), isFalse);
      expect(await db.allDocuments(), hasLength(1));
      expect((await AnnotationRepository(db).load(key)).single.id, 'ink');
      expect(storage.incomingDir.listSync(), isEmpty, reason: 'no temp files');
    });
  });

  test('rename changes only the title', () async {
    final r = await importFile(await writePdf(outside, 'a.pdf', threePages));
    final before = (await repo.byId(r.documentId))!;
    await repo.rename(r.documentId, '  كتاب جديد ');
    await repo.rename(r.documentId, '   '); // ignored
    final after = (await repo.byId(r.documentId))!;
    expect(after.title, 'كتاب جديد');
    expect(after.contentHash, before.contentHash);
    expect(after.filePath, before.filePath);
  });

  test('delete removes row, file, thumbnail, ink and bookmarks; keeps the '
      'reading history', () async {
    final r = await importFile(await writePdf(outside, 'a.pdf', threePages));
    final doc = (await repo.byId(r.documentId))!;
    final path = storage.absolute(doc.filePath);
    await thumbs.ensure(doc.contentHash, path);
    await db.addBookmark(doc.id, 1, 'b');
    await db.recordPageRead(
      '2026-10-30',
      doc.id,
      0,
      doc.title,
      DateTime(2026),
      5,
    );
    await AnnotationRepository(
      db,
    ).write([PendingStroke((doc: doc.id, page: 0), ink('x'))], []);

    await repo.delete(doc);
    expect(await repo.byId(doc.id), isNull);
    expect(File(path).existsSync(), isFalse);
    expect(thumbs.fileFor(doc.contentHash).existsSync(), isFalse);
    expect(await db.annotationsForDocument(doc.id), isEmpty);
    expect(await db.watchBookmarks(doc.id).first, isEmpty);
    final reads = await db.pageReadsOn('2026-10-30');
    expect(reads.single.documentTitle, doc.title);
  });

  test(
    'page direction defaults from the PDF metadata (/Direction /R2L)',
    () async {
      final rtl = await importFile(
        await writePdf(
          outside,
          'ar.pdf',
          buildPdf(const [FixturePage(500, 700)], rightToLeft: true),
        ),
      );
      final ltr = await importFile(
        await writePdf(outside, 'en.pdf', threePages),
      );
      expect((await repo.byId(rtl.documentId))!.direction, PageDirection.rtl);
      expect((await repo.byId(ltr.documentId))!.direction, PageDirection.ltr);
    },
  );

  group('errors', () {
    Future<ImportFailure?> failureOf(File f, {PasswordPrompt? prompt}) async {
      try {
        await importFile(f, prompt: prompt);
        return null;
      } on ImportException catch (e) {
        return e.failure;
      }
    }

    test('not a PDF, corrupt, empty and zero-page files are rejected and '
        'leave nothing behind', () async {
      final notPdf = File('${outside.path}/x.pdf')..writeAsStringSync('hello');
      expect(await failureOf(notPdf), ImportFailure.notPdf);
      final corrupt = File('${outside.path}/c.pdf')
        ..writeAsBytesSync([
          ...'%PDF-1.7\n'.codeUnits,
          ...List.filled(500, 0x41),
        ]);
      expect(await failureOf(corrupt), ImportFailure.corrupt);
      final empty = File('${outside.path}/e.pdf')..writeAsBytesSync([]);
      expect(await failureOf(empty), ImportFailure.empty);
      final zero = await writePdf(outside, 'z.pdf', buildPdf(const []));
      expect(await failureOf(zero), ImportFailure.empty);

      expect(await db.allDocuments(), isEmpty);
      expect(storage.pdfDir.listSync(), isEmpty);
      expect(storage.incomingDir.listSync(), isEmpty);
    });

    test('files over the size limit are refused', () async {
      final small = PdfImporter(
        db: db,
        storage: storage,
        engine: const PdfEngine(),
        thumbnails: thumbs,
        maxBytes: 100,
      );
      final f = await writePdf(outside, 'a.pdf', threePages);
      await expectLater(
        small.import(bytes: f.openRead(), fileName: 'a.pdf'),
        throwsA(
          isA<ImportException>().having(
            (e) => e.failure,
            'failure',
            ImportFailure.tooLarge,
          ),
        ),
      );
      expect(storage.incomingDir.listSync(), isEmpty);
    });

    test('password-protected: prompts until correct and never stores the '
        'password; cancelling imports nothing', () async {
      final bytes = buildPdf(const [
        FixturePage(300, 400, text: 'Secret'),
      ], userPassword: 'abc');
      final f = await writePdf(outside, 'locked.pdf', bytes);

      expect(
        await failureOf(f, prompt: (_) async => null),
        ImportFailure.passwordCancelled,
      );
      expect(await db.allDocuments(), isEmpty);
      expect(storage.pdfDir.listSync(), isEmpty);

      final attempts = <int>[];
      final r = await importFile(
        f,
        prompt: (attempt) async {
          attempts.add(attempt);
          return attempt == 1 ? 'wrong' : 'abc';
        },
      );
      expect(attempts, [1, 2]);
      final doc = (await repo.byId(r.documentId))!;
      expect(doc.encrypted, isTrue);
      expect(doc.pageCount, 1);
      final dump = (await db.allDocuments()).map((d) => '$d').join();
      expect(dump.contains('abc'), isFalse, reason: 'password not stored');
      expect(
        thumbs.fileFor(doc.contentHash).existsSync(),
        isFalse,
        reason: 'no thumbnail without the password',
      );
    });
  });

  test('sort and search', () {
    LibraryDocument d(int id, String title, int last, DateTime? opened) =>
        LibraryDocument(
          id: id,
          contentHash: '$id',
          title: title,
          originalName: '',
          filePath: '',
          fileSize: 0,
          pageCount: 10,
          encrypted: false,
          importedAt: DateTime(2026),
          lastOpenedAt: opened,
          lastPage: last,
          readingMode: ReadingMode.page,
          direction: PageDirection.ltr,
          targetDate: null,
        );
    final docs = [
      d(1, 'banana', 9, DateTime(2026, 5)),
      d(2, 'Apple', 0, DateTime(2026, 9)),
      d(3, 'cherry', 4, null),
    ];
    expect(sortDocuments(docs, LibrarySort.recent).map((e) => e.id), [2, 1, 3]);
    expect(sortDocuments(docs, LibrarySort.title).map((e) => e.id), [2, 1, 3]);
    expect(sortDocuments(docs, LibrarySort.progress).map((e) => e.id), [
      1,
      3,
      2,
    ]);
    expect(
      sortDocuments(docs, LibrarySort.title, query: 'AN').map((e) => e.id),
      [1],
    );
  });
}
