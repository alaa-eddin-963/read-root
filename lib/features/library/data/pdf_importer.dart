import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../../core/database/app_database.dart';
import '../../../core/utils/app_storage.dart';
import '../../pdf/pdf_engine.dart';
import '../domain/document.dart';
import 'thumbnail_service.dart';

/// Larger files are refused.
const int kMaxPdfBytes = 2 * 1024 * 1024 * 1024;

enum ImportFailure {
  notPdf,
  corrupt,
  empty,
  passwordCancelled,
  tooLarge,
  io,

  /// The app that handed the file over did not let it be read.
  unreadable,

  /// Not the file the book was imported from (see [PdfImporter.relink]).
  differentFile,
}

class ImportException implements Exception {
  const ImportException(this.failure, [this.detail]);
  final ImportFailure failure;
  final Object? detail;

  @override
  String toString() => 'ImportException($failure, $detail)';
}

class ImportResult {
  const ImportResult(this.documentId, {required this.alreadyInLibrary});
  final int documentId;

  /// True when a file with the same content was imported before: its
  /// existing row (and annotations) are reused, nothing is duplicated.
  final bool alreadyInLibrary;
}

/// Imports PDFs into private storage, identified by SHA-256 of their bytes.
///
/// The source is read once: bytes are written to a temporary file while the
/// hash is computed, so even very large files are never held in memory.
class PdfImporter {
  PdfImporter({
    required this.db,
    required this.storage,
    required this.engine,
    required this.thumbnails,
    this.maxBytes = kMaxPdfBytes,
  });

  final AppDatabase db;
  final AppStorage storage;
  final PdfEngine engine;
  final ThumbnailService thumbnails;

  /// Hard limit; larger files are rejected before anything is copied.
  final int maxBytes;

  Future<ImportResult> import({
    required Stream<List<int>> bytes,
    required String fileName,
    int? sizeHint,
    PasswordPrompt? passwordPrompt,
  }) async {
    final (temp, hash, size) = await _receive(bytes, sizeHint);
    try {
      final existing = await db.documentByHash(hash);
      final target = File(storage.absolute(storage.relativePdfPath(hash)));
      if (existing != null) {
        // Same content: reuse the row. Repair the private copy if it went
        // missing (e.g. after restoring a backup without PDFs).
        await _repair(existing, temp);
        return ImportResult(existing.id, alreadyInLibrary: true);
      }

      if (!await _looksLikePdf(temp)) {
        throw const ImportException(ImportFailure.notPdf);
      }

      final info = await _inspect(temp.path, passwordPrompt);
      await temp.rename(target.path);
      final id = await db.insertDocument(
        DocumentsCompanion.insert(
          contentHash: hash,
          title: titleFromFileName(fileName),
          originalName: fileName,
          filePath: storage.relativePdfPath(hash),
          fileSize: size,
          pageCount: info.pageCount,
          encrypted: Value(info.encrypted),
          importedAt: DateTime.now(),
          direction: Value(
            info.rightToLeft == true
                ? PageDirection.rtl.index
                : PageDirection.ltr.index,
          ),
        ),
      );
      if (!info.encrypted) {
        // Encrypted files get their thumbnail the first time they are
        // opened with the password; it is never kept for later.
        unawaited(thumbnails.ensure(hash, target.path));
      }
      return ImportResult(id, alreadyInLibrary: false);
    } finally {
      await _deleteQuietly(temp);
    }
  }

  /// Puts back the missing private copy of the book [documentId] from the
  /// same PDF. Its ink, notes and bookmarks are untouched. Any other file
  /// is refused ([ImportFailure.differentFile]) and changes nothing: the
  /// ink would not match its pages.
  Future<void> relink({
    required int documentId,
    required Stream<List<int>> bytes,
    int? sizeHint,
  }) async {
    final (temp, hash, _) = await _receive(bytes, sizeHint);
    try {
      final doc = await db.documentById(documentId);
      if (doc == null || doc.contentHash != hash) {
        throw const ImportException(ImportFailure.differentFile);
      }
      await _repair(doc, temp);
    } on FileSystemException catch (e) {
      throw ImportException(ImportFailure.io, e);
    } finally {
      await _deleteQuietly(temp);
    }
  }

  /// Makes [temp] (the same content) the private copy of [doc] if that is
  /// missing.
  Future<void> _repair(DocumentRow doc, File temp) async {
    final target = File(storage.absolute(doc.filePath));
    if (await target.exists()) return;
    await temp.rename(target.path);
    if (!doc.encrypted) {
      unawaited(thumbnails.ensure(doc.contentHash, target.path));
    }
  }

  /// Copies [bytes] to a temporary file; returns it with its hash and size.
  Future<(File, String, int)> _receive(
    Stream<List<int>> bytes,
    int? sizeHint,
  ) async {
    if (sizeHint != null && sizeHint > maxBytes) {
      throw const ImportException(ImportFailure.tooLarge);
    }
    await storage.ensureDirs();
    final temp = File(
      p.join(
        storage.incomingDir.path,
        '${DateTime.now().microsecondsSinceEpoch}.part',
      ),
    );
    try {
      final (hash, size) = await _copyAndHash(bytes, temp);
      return (temp, hash, size);
    } on ImportException {
      await _deleteQuietly(temp);
      rethrow;
    } catch (e) {
      await _deleteQuietly(temp);
      throw ImportException(ImportFailure.io, e);
    }
  }

  Future<(String, int)> _copyAndHash(
    Stream<List<int>> source,
    File temp,
  ) async {
    final digest = _DigestSink();
    final hashSink = sha256.startChunkedConversion(digest);
    final out = temp.openWrite();
    var size = 0;
    try {
      await for (final chunk in source) {
        size += chunk.length;
        if (size > maxBytes) {
          throw const ImportException(ImportFailure.tooLarge);
        }
        hashSink.add(chunk);
        out.add(chunk);
      }
    } finally {
      await out.close();
    }
    hashSink.close();
    if (size == 0) throw const ImportException(ImportFailure.empty);
    return (digest.value.toString(), size);
  }

  Future<PdfInfo> _inspect(String path, PasswordPrompt? prompt) async {
    try {
      final doc = await engine.open(path, prompt: prompt);
      try {
        return await engine.info(doc);
      } finally {
        await doc.dispose();
      }
    } on PdfOpenException catch (e) {
      throw switch (e.failure) {
        PdfOpenFailure.passwordRequired => const ImportException(
          ImportFailure.passwordCancelled,
        ),
        PdfOpenFailure.empty => const ImportException(ImportFailure.empty),
        _ => ImportException(ImportFailure.corrupt, e),
      };
    }
  }

  /// Checks the `%PDF-` signature in the first KB (some files carry junk
  /// before it, which PDF readers tolerate).
  static Future<bool> _looksLikePdf(File f) async {
    final raf = await f.open();
    try {
      final head = await raf.read(1024);
      final s = String.fromCharCodes(head);
      return s.contains('%PDF-');
    } finally {
      await raf.close();
    }
  }

  static Future<void> _deleteQuietly(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException catch (e) {
      debugPrint('Could not delete ${f.path}: $e');
    }
  }
}

/// "My Book_v2.pdf" -> "My Book_v2".
String titleFromFileName(String name) {
  final base = p.basenameWithoutExtension(name).trim();
  return base.isEmpty ? name : base;
}

class _DigestSink implements Sink<Digest> {
  Digest? _value;
  Digest get value => _value!;

  @override
  void add(Digest data) => _value = data;

  @override
  void close() {}
}
