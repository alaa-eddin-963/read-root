import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/app_storage.dart';
import '../../ocr/data/ocr_store.dart';
import '../../search/data/text_index.dart';
import '../../settings/data/app_settings.dart';
import '../domain/document.dart';
import 'thumbnail_service.dart';

class DocumentRepository {
  DocumentRepository(
    this._db,
    this._storage,
    this._thumbs, [
    this._texts,
    this._scans,
  ]);
  final AppDatabase _db;
  final AppStorage _storage;
  final ThumbnailService _thumbs;
  final TextIndex? _texts;
  final OcrStore? _scans;

  Stream<List<LibraryDocument>> watchAll() => _db.watchDocuments().map(
    (rows) => [for (final r in rows) LibraryDocument.fromRow(r)],
  );

  Stream<LibraryDocument?> watch(int id) => _db
      .watchDocument(id)
      .map((r) => r == null ? null : LibraryDocument.fromRow(r));

  Future<LibraryDocument?> byId(int id) async {
    final r = await _db.documentById(id);
    return r == null ? null : LibraryDocument.fromRow(r);
  }

  String absolutePath(LibraryDocument d) => _storage.absolute(d.filePath);

  /// Changes only the display title; the hash, file and annotations stay.
  Future<void> rename(int id, String title) {
    final t = title.trim();
    if (t.isEmpty) return Future.value();
    return _db.updateDocument(id, DocumentsCompanion(title: Value(t)));
  }

  /// Removes the document, its annotations, bookmarks, private copy,
  /// thumbnail and searchable text. Reading history is kept (it is about past days).
  Future<void> delete(LibraryDocument d) async {
    await _db.deleteDocument(d.id);
    _texts?.remove(d.contentHash);
    _scans?.remove(d.contentHash);
    try {
      final f = File(_storage.absolute(d.filePath));
      if (await f.exists()) await f.delete();
      await _thumbs.delete(d.contentHash);
    } on FileSystemException catch (e) {
      debugPrint('Could not delete files of ${d.id}: $e');
    }
  }

  Future<void> markOpened(int id) => _db.updateDocument(
    id,
    DocumentsCompanion(lastOpenedAt: Value(DateTime.now())),
  );

  Future<void> setLastPage(int id, int pageIndex) =>
      _db.updateDocument(id, DocumentsCompanion(lastPage: Value(pageIndex)));

  Future<void> setReadingMode(int id, ReadingMode mode) => _db.updateDocument(
    id,
    DocumentsCompanion(readingMode: Value(mode.index)),
  );

  Future<void> setDirection(int id, PageDirection dir) =>
      _db.updateDocument(id, DocumentsCompanion(direction: Value(dir.index)));

  Future<void> setTargetDate(int id, String? day) =>
      _db.updateDocument(id, DocumentsCompanion(targetDate: Value(day)));
}

/// Sorts and filters the library grid.
List<LibraryDocument> sortDocuments(
  Iterable<LibraryDocument> docs,
  LibrarySort sort, {
  String query = '',
}) {
  final q = query.trim().toLowerCase();
  final out = [
    for (final d in docs)
      if (q.isEmpty || d.title.toLowerCase().contains(q)) d,
  ];
  int byRecent(LibraryDocument a, LibraryDocument b) =>
      (b.lastOpenedAt ?? b.importedAt).compareTo(
        a.lastOpenedAt ?? a.importedAt,
      );
  out.sort(switch (sort) {
    LibrarySort.recent => byRecent,
    LibrarySort.title => (a, b) => a.title.toLowerCase().compareTo(
      b.title.toLowerCase(),
    ),
    LibrarySort.progress => (a, b) {
      final c = b.progress.compareTo(a.progress);
      return c != 0 ? c : byRecent(a, b);
    },
  });
  return out;
}
