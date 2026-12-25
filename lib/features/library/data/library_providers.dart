import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/utils/app_storage.dart';
import '../../ocr/data/ocr_store.dart';
import '../../pdf/pdf_engine.dart';
import '../../search/data/text_index.dart';
import '../domain/document.dart';
import 'document_repository.dart';
import 'pdf_importer.dart';
import 'thumbnail_service.dart';

final pdfEngineProvider = Provider<PdfEngine>((ref) => const PdfEngine());

final thumbnailServiceProvider = Provider<ThumbnailService>((ref) {
  final s = ThumbnailService(
    ref.watch(appStorageProvider),
    ref.watch(pdfEngineProvider),
  );
  ref.onDispose(s.dispose);
  return s;
});

final documentRepositoryProvider = Provider<DocumentRepository>(
  (ref) => DocumentRepository(
    ref.watch(databaseProvider),
    ref.watch(appStorageProvider),
    ref.watch(thumbnailServiceProvider),
    ref.watch(textIndexProvider),
    ref.watch(ocrStoreProvider),
  ),
);

final pdfImporterProvider = Provider<PdfImporter>(
  (ref) => PdfImporter(
    db: ref.watch(databaseProvider),
    storage: ref.watch(appStorageProvider),
    engine: ref.watch(pdfEngineProvider),
    thumbnails: ref.watch(thumbnailServiceProvider),
  ),
);

final documentsProvider = StreamProvider<List<LibraryDocument>>(
  (ref) => ref.watch(documentRepositoryProvider).watchAll(),
);

final documentProvider = StreamProvider.family<LibraryDocument?, int>(
  (ref, id) => ref.watch(documentRepositoryProvider).watch(id),
);

/// Bumped whenever a thumbnail file is written, so cards reload it.
final thumbnailUpdatesProvider = StreamProvider<String>(
  (ref) => ref.watch(thumbnailServiceProvider).updates,
);
