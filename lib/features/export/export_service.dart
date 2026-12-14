import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_storage.dart';
import '../annotation/data/annotation_providers.dart';
import '../annotation/data/annotation_repository.dart';
import '../annotation/domain/stroke.dart';
import '../library/domain/document.dart';
import '../notes/data/notes_repository.dart';
import 'annotated_pdf_exporter.dart';
import 'annotation_backup.dart';
import 'notes_appendix.dart';

enum RestoreOutcome { restored, otherDocument }

class RestoreResult {
  const RestoreResult(this.outcome, this.strokes, this.backup);
  final RestoreOutcome outcome;
  final int strokes;
  final AnnotationBackup backup;
}

/// Export and backup actions. Every "save" goes through the system
/// "save as" dialog (Storage Access Framework): the user picks a new file,
/// so the original PDF is never overwritten.
class ExportService {
  ExportService(this._ref);
  final Ref _ref;

  AnnotationRepository get _repo => _ref.read(annotationRepositoryProvider);

  Future<Map<int, List<Stroke>>> _allStrokes(LibraryDocument doc) async {
    // Make sure the latest finished strokes are in the database first.
    await _ref.read(annotationWriteBehindProvider).flush();
    return _repo.loadDocument(doc.id);
  }

  /// Builds the annotated copy, with the document's notes. Returns null if
  /// the user cancelled saving.
  Future<Uri?> exportAnnotatedPdf(
    LibraryDocument doc, {
    NotesExportLabels? labels,
    String? password,
    void Function(int done, int total)? onProgress,
  }) async {
    final storage = _ref.read(appStorageProvider);
    final bytes = await const AnnotatedPdfExporter().export(
      sourcePath: storage.absolute(doc.filePath),
      strokesByPage: await _allStrokes(doc),
      notes: await _ref.read(notesRepositoryProvider).forDocument(doc.id),
      labels: labels,
      password: password,
      onProgress: onProgress,
    );
    return FilePicker.saveFile(
      fileName: '${_safeName(doc.title)} (annotated).pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
    );
  }

  Future<Uri?> exportBackup(LibraryDocument doc) async {
    final backup = AnnotationBackup(
      contentHash: doc.contentHash,
      title: doc.title,
      pageCount: doc.pageCount,
      pages: await _allStrokes(doc),
    );
    return FilePicker.saveFile(
      fileName: '${_safeName(doc.title)} - annotations.json',
      bytes: Uint8List.fromList(utf8.encode(backup.encode())),
      mimeType: 'application/json',
    );
  }

  /// Lets the user pick a backup file and parses it. Returns null if the
  /// picker was cancelled. Throws [FormatException] for invalid files.
  Future<AnnotationBackup?> pickBackup() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    if (files.isEmpty) return null;
    final bytes = await files.first.readAsBytes();
    return AnnotationBackup.decode(utf8.decode(bytes, allowMalformed: true));
  }

  /// Merges [backup] into [doc]: strokes are upserted by id (restoring the
  /// same backup twice changes nothing); strokes not in the backup stay.
  /// Pages beyond the document's page count are ignored. Refuses a backup
  /// of another file unless [force] is set.
  Future<RestoreResult> restore(
    LibraryDocument doc,
    AnnotationBackup backup, {
    bool force = false,
  }) async {
    if (backup.contentHash != doc.contentHash && !force) {
      return RestoreResult(RestoreOutcome.otherDocument, 0, backup);
    }
    await _ref.read(annotationWriteBehindProvider).flush();
    final pending = <PendingStroke>[];
    for (final e in backup.pages.entries) {
      if (e.key >= doc.pageCount) continue;
      for (final s in e.value) {
        pending.add(PendingStroke((doc: doc.id, page: e.key), s));
      }
    }
    await _repo.write(pending, const []);
    // Reload the pages so open readers show the restored ink.
    for (final page in {for (final p in pending) p.key.page}) {
      _ref.invalidate(pageAnnotationsProvider((doc: doc.id, page: page)));
    }
    return RestoreResult(RestoreOutcome.restored, pending.length, backup);
  }

  static String _safeName(String s) {
    final cleaned = s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return cleaned.isEmpty ? 'document' : cleaned;
  }
}

final exportServiceProvider = Provider<ExportService>(ExportService.new);
