import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../domain/library_filter.dart';

class CollectionsRepository {
  CollectionsRepository(this._db);
  final AppDatabase _db;

  /// Creates a collection, or returns the one already called [name].
  /// Null when the name is empty.
  Future<int?> create(String name) => _db.transaction(() async {
    final n = name.trim();
    if (n.isEmpty) return null;
    return await _named(n) ??
        await _db.insertCollection(
          CollectionsCompanion.insert(name: n, createdAt: DateTime.now()),
        );
  });

  /// False when the name is empty or another collection has it.
  Future<bool> rename(int id, String name) => _db.transaction(() async {
    final n = name.trim();
    final taken = await _named(n);
    if (n.isEmpty || (taken != null && taken != id)) return false;
    await _db.renameCollection(id, n);
    return true;
  });

  /// The books stay in the library.
  Future<void> delete(int id) => _db.deleteCollection(id);

  Future<void> setMember(int id, int documentId, bool member) => member
      ? _db.addToCollection(id, documentId)
      : _db.removeFromCollection(id, documentId);

  Future<int?> _named(String name) async {
    final key = name.toLowerCase();
    for (final c in await _db.allCollections()) {
      if (c.name.toLowerCase() == key) return c.id;
    }
    return null;
  }
}

final collectionsRepositoryProvider = Provider<CollectionsRepository>(
  (ref) => CollectionsRepository(ref.watch(databaseProvider)),
);

final _collectionRowsProvider = StreamProvider<List<CollectionRow>>(
  (ref) => ref.watch(databaseProvider).watchCollections(),
);

final _collectionBooksProvider = StreamProvider<List<CollectionBookRow>>(
  (ref) => ref.watch(databaseProvider).watchCollectionBooks(),
);

/// Every collection with its books, by name.
final collectionsProvider = Provider<AsyncValue<List<BookCollection>>>((ref) {
  final books = <int, Set<int>>{};
  for (final b
      in ref.watch(_collectionBooksProvider).value ??
          const <CollectionBookRow>[]) {
    (books[b.collectionId] ??= {}).add(b.documentId);
  }
  return ref
      .watch(_collectionRowsProvider)
      .whenData(
        (rows) => [
          for (final r in rows)
            BookCollection(
              id: r.id,
              name: r.name,
              bookIds: books[r.id] ?? const {},
            ),
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
      );
});
