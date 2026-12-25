import 'package:pdfrx/pdfrx.dart' show PdfDocument;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../annotation/data/annotation_providers.dart';
import '../../annotation/domain/stroke.dart';
import '../../library/data/library_providers.dart';
import '../../library/domain/document.dart';
import '../../ocr/data/ocr_store.dart';
import '../../pdf/page_text_cache.dart';
import '../../pdf/pdf_engine.dart';
import '../domain/highlighted_text.dart';

typedef BookPassage = ({int page, String text});

enum HighlightsState {
  ready,

  /// The PDF needs its password before its text can be read.
  locked,

  /// The PDF is missing or cannot be opened.
  unavailable,
}

typedef BookHighlights = ({HighlightsState state, List<BookPassage> passages});

/// Reads the text under the highlights of [doc] from its PDF: [open] if it
/// is already open, otherwise the library's copy ([prompt] asks for the
/// password of an encrypted one).
Future<BookHighlights> loadBookHighlights(
  WidgetRef ref,
  LibraryDocument doc, {
  PdfDocument? open,
  PasswordPrompt? prompt,
}) async {
  // Before the first wait: the screen may be gone afterwards.
  final writes = ref.read(annotationWriteBehindProvider);
  final annotations = ref.read(annotationRepositoryProvider);
  final engine = ref.read(pdfEngineProvider);
  final path = ref.read(documentRepositoryProvider).absolutePath(doc);
  final scans = ref.read(ocrStoreProvider);

  await writes.flush();
  final byPage = await annotations.loadDocument(doc.id);
  final pages = [
    for (final e in byPage.entries)
      if (e.value.any((s) => s.type == StrokeType.highlighter)) e.key,
  ]..sort();
  if (pages.isEmpty) {
    return (state: HighlightsState.ready, passages: const <BookPassage>[]);
  }
  if (open == null && doc.encrypted && prompt == null) {
    return (state: HighlightsState.locked, passages: const <BookPassage>[]);
  }

  PdfDocument? owned;
  try {
    final pdf = open ?? (owned = await engine.open(path, prompt: prompt));
    final texts = PageTextCache(
      pdf,
      capacity: 1,
      recognized: (page) => scans.page(doc.contentHash, page),
    );
    final out = <BookPassage>[];
    for (final i in pages) {
      final t = await texts.get(i);
      if (t == null || t.isEmpty) continue;
      final page = pdf.pages[i];
      for (final passage in highlightedPassages(
        t.text,
        t.charRects,
        byPage[i]!,
        page.height / page.width,
      )) {
        out.add((page: i, text: passage));
      }
    }
    return (state: HighlightsState.ready, passages: out);
  } on PdfOpenException catch (e) {
    return (
      state: e.failure == PdfOpenFailure.passwordRequired
          ? HighlightsState.locked
          : HighlightsState.unavailable,
      passages: const <BookPassage>[],
    );
  } finally {
    await owned?.dispose();
  }
}
