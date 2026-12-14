import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../domain/note.dart';

class NotesRepository {
  NotesRepository(this._db);
  final AppDatabase _db;

  Stream<List<Note>> watchDocument(int documentId) => _db
      .watchNotes(documentId)
      .map((rows) => [for (final r in rows) ?_fromRow(r)]);

  Future<List<Note>> forDocument(int documentId) async => [
    for (final r in await _db.notesForDocument(documentId)) ?_fromRow(r),
  ];

  Future<void> save(Note n) => _db.upsertNote(
    NotesCompanion.insert(
      id: n.id,
      documentId: n.documentId,
      pageIndex: n.pageIndex,
      anchor: NoteAnchorCodec.encode(n.anchor),
      quote: Value(n.quote),
      body: Value(n.body.trim()),
      ink: Value(n.ink.isEmpty ? null : NoteInkCodec.encode(n.ink)),
      color: n.color,
      createdAt: n.createdAt,
      updatedAt: n.updatedAt,
    ),
  );

  Future<void> delete(String id) => _db.deleteNote(id);

  /// Null when the row cannot be read; one bad note must not hide the rest.
  static Note? _fromRow(NoteRow r) {
    try {
      final ink = r.ink;
      return Note(
        id: r.id,
        documentId: r.documentId,
        pageIndex: r.pageIndex,
        anchor: NoteAnchorCodec.decode(r.anchor),
        quote: r.quote,
        body: r.body,
        ink: ink == null ? const [] : NoteInkCodec.decode(ink, r.updatedAt),
        color: r.color,
        createdAt: r.createdAt,
        updatedAt: r.updatedAt,
      );
    } on FormatException catch (e) {
      debugPrint('Skipping unreadable note ${r.id}: $e');
      return null;
    }
  }
}

final notesRepositoryProvider = Provider<NotesRepository>(
  (ref) => NotesRepository(ref.watch(databaseProvider)),
);

/// Every note of a document, by page.
final documentNotesProvider = StreamProvider.family<List<Note>, int>(
  (ref, documentId) =>
      ref.watch(notesRepositoryProvider).watchDocument(documentId),
);

/// The notes on one page, top to bottom.
final pageNotesProvider = Provider.family<List<Note>, ({int doc, int page})>((
  ref,
  key,
) {
  final all = ref.watch(documentNotesProvider(key.doc)).value ?? const [];
  return [
    for (final n in all)
      if (n.pageIndex == key.page) n,
  ]..sort((a, b) => a.top.compareTo(b.top));
});
