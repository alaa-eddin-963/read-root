import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

/// Locations of the app's private files. Everything lives under [root]
/// (the app documents directory on Android, which other apps cannot read and
/// which is not part of the APK).
///
/// * `pdfs/<sha256>.pdf`: private copies of imported PDFs.
/// * `thumbs/<sha256>.png`: cached first-page thumbnails.
/// * `incoming/`: partial copies while an import is in progress.
/// * `book_text.sqlite`: text of the books for searching; can be rebuilt, so
///   it is in no backup.
/// * `ocr_text.sqlite`: text read from scanned pages; in no backup either.
class AppStorage {
  AppStorage(this.root);
  final Directory root;

  Directory get pdfDir => Directory(p.join(root.path, 'pdfs'));
  Directory get thumbDir => Directory(p.join(root.path, 'thumbs'));
  Directory get incomingDir => Directory(p.join(root.path, 'incoming'));

  /// Database paths are stored relative to [root].
  String relativePdfPath(String hash) => p.join('pdfs', '$hash.pdf');
  String absolute(String relative) => p.join(root.path, relative);
  File thumbnailFor(String hash) => File(p.join(thumbDir.path, '$hash.png'));

  /// The app database (drift_flutter keeps it in the documents directory).
  File get databaseFile => File(p.join(root.path, 'read_root.sqlite'));

  File get textIndexFile => File(p.join(root.path, 'book_text.sqlite'));
  File get ocrFile => File(p.join(root.path, 'ocr_text.sqlite'));

  Future<void> ensureDirs() async {
    for (final d in [pdfDir, thumbDir, incomingDir]) {
      await d.create(recursive: true);
    }
  }

  /// Removes partial imports left behind by a crash or a killed process.
  Future<void> cleanIncoming() async {
    if (!await incomingDir.exists()) return;
    await for (final f in incomingDir.list()) {
      try {
        await f.delete(recursive: true);
      } on FileSystemException {
        // Best effort; it will be retried on the next start.
      }
    }
  }
}

final appStorageProvider = Provider<AppStorage>(
  (ref) => throw UnimplementedError('Override appStorageProvider in main()'),
);
