import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../library/data/library_providers.dart';
import '../../library/domain/document.dart';
import '../../ocr/data/ocr_store.dart';
import '../../pdf/page_text_cache.dart';
import '../../pdf/pdf_engine.dart';
import 'text_index.dart';

class IndexingState {
  const IndexingState({
    this.running = true,
    this.pagesDone = 0,
    this.pagesTotal = 0,
    this.revision = 0,
    this.locked = 0,
    this.unreadable = 0,
  });
  final bool running;
  final int pagesDone, pagesTotal;

  /// Goes up whenever a book has been read, so a search can be repeated.
  final int revision;

  /// Password-protected books. Their text is never stored: it would lie
  /// there without the protection the password gives.
  final int locked;

  /// Books whose PDF is missing or damaged.
  final int unreadable;

  double? get progress => pagesTotal == 0 ? null : pagesDone / pagesTotal;

  IndexingState copyWith({
    bool? running,
    int? pagesDone,
    int? pagesTotal,
    int? revision,
    int? locked,
    int? unreadable,
  }) => IndexingState(
    running: running ?? this.running,
    pagesDone: pagesDone ?? this.pagesDone,
    pagesTotal: pagesTotal ?? this.pagesTotal,
    revision: revision ?? this.revision,
    locked: locked ?? this.locked,
    unreadable: unreadable ?? this.unreadable,
  );
}

/// Reads the text of books that have not been read yet, while someone
/// listens (the search screen). Stops when left and carries on from the same
/// page next time.
class TextIndexer extends Notifier<IndexingState> {
  static const _batch = 8;

  @override
  IndexingState build() {
    Future(_run);
    return const IndexingState();
  }

  Future<void> _run() async {
    if (!ref.mounted) return;
    final index = ref.read(textIndexProvider);
    final engine = ref.read(pdfEngineProvider);
    final repo = ref.read(documentRepositoryProvider);
    try {
      final docs = await repo.watchAll().first;
      if (!ref.mounted) return;
      index.keepOnly({for (final d in docs) d.contentHash});
      final todo = [
        for (final d in docs)
          if (index.pagesDone(d.contentHash) < d.pageCount) d,
      ];
      state = state.copyWith(
        pagesTotal: todo.fold<int>(
          0,
          (n, d) => n + d.pageCount - index.pagesDone(d.contentHash),
        ),
      );
      for (final d in todo) {
        await _read(d, index, engine, repo.absolutePath(d));
        if (!ref.mounted) return;
      }
    } catch (e) {
      // Searching what has been read so far still works.
      debugPrint('Reading books for search stopped: $e');
    }
    if (ref.mounted) state = state.copyWith(running: false);
  }

  Future<void> _read(
    LibraryDocument d,
    TextIndex index,
    PdfEngine engine,
    String path,
  ) async {
    final start = index.pagesDone(d.contentHash);
    try {
      final pdf = await engine.open(path);
      try {
        final scans = ref.read(ocrStoreProvider);
        final texts = PageTextCache(
          pdf,
          capacity: 1,
          recognized: (page) => scans.page(d.contentHash, page),
        );
        var batch = <String>[];
        for (var i = start; i < d.pageCount; i++) {
          batch.add((await texts.get(i))?.text ?? '');
          if (!ref.mounted) return;
          if (batch.length < _batch && i < d.pageCount - 1) continue;
          index.addPages(d.contentHash, i + 1 - batch.length, batch);
          state = state.copyWith(pagesDone: state.pagesDone + batch.length);
          batch = [];
        }
      } finally {
        await pdf.dispose();
      }
      if (ref.mounted) state = state.copyWith(revision: state.revision + 1);
    } on PdfOpenException catch (e) {
      if (!ref.mounted) return;
      final locked = e.failure == PdfOpenFailure.passwordRequired;
      state = state.copyWith(
        pagesDone: state.pagesDone + d.pageCount - start,
        locked: state.locked + (locked ? 1 : 0),
        unreadable: state.unreadable + (locked ? 0 : 1),
      );
    }
  }
}

final textIndexerProvider =
    NotifierProvider.autoDispose<TextIndexer, IndexingState>(TextIndexer.new);
