import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/utils/app_storage.dart';
import '../../pdf/pdf_engine.dart';

/// Generates first-page thumbnails once and caches them as PNG files.
/// Work is serialised so a bulk import never renders many pages at once.
class ThumbnailService {
  ThumbnailService(this.storage, this.engine, {this.width = 360});

  final AppStorage storage;
  final PdfEngine engine;

  /// Thumbnail width in pixels (≈ 2× the grid cell width on a tablet).
  final int width;

  final _updates = StreamController<String>.broadcast();
  Future<void> _queue = Future.value();

  /// Emits a content hash whenever its thumbnail file was (re)written.
  Stream<String> get updates => _updates.stream;

  File fileFor(String hash) => storage.thumbnailFor(hash);

  /// Creates the thumbnail of [hash] unless it exists. When [openDoc] is
  /// given (an encrypted document already unlocked by the reader) it is used
  /// instead of opening [pdfPath].
  Future<void> ensure(String hash, String pdfPath, {PdfDocument? openDoc}) {
    final job = _queue.then((_) => _generate(hash, pdfPath, openDoc));
    _queue = job.catchError((Object _) {});
    return _queue;
  }

  Future<void> _generate(String hash, String path, PdfDocument? open) async {
    final file = fileFor(hash);
    if (await file.exists()) return;
    PdfDocument? owned;
    try {
      final doc = open ?? (owned = await engine.open(path));
      final png = await engine.renderPng(doc, 0, width);
      if (png == null) return;
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(png, flush: true);
      await tmp.rename(file.path);
      _updates.add(hash);
    } catch (e) {
      debugPrint('Thumbnail for $hash failed: $e');
    } finally {
      await owned?.dispose();
    }
  }

  Future<void> delete(String hash) async {
    final f = fileFor(hash);
    if (await f.exists()) await f.delete();
  }

  void dispose() => _updates.close();
}
