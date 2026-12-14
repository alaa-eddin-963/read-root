import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';

final bookmarksProvider = StreamProvider.family<List<BookmarkRow>, int>(
  (ref, documentId) => ref.watch(databaseProvider).watchBookmarks(documentId),
);

/// Whether page [key.page] of document [key.doc] is bookmarked.
final isBookmarkedProvider = Provider.family<bool, ({int doc, int page})>((
  ref,
  key,
) {
  final list = ref.watch(bookmarksProvider(key.doc)).value ?? const [];
  return list.any((b) => b.pageIndex == key.page);
});

Future<void> toggleBookmark(
  WidgetRef ref,
  int documentId,
  int pageIndex,
  String title,
) async {
  final db = ref.read(databaseProvider);
  if (ref.read(isBookmarkedProvider((doc: documentId, page: pageIndex)))) {
    await db.removeBookmark(documentId, pageIndex);
  } else {
    await db.addBookmark(documentId, pageIndex, title);
  }
}
