import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/library/data/collections_repository.dart';
import 'package:read_root/features/library/domain/document.dart';
import 'package:read_root/features/library/domain/library_filter.dart';
import 'package:read_root/features/library/presentation/library_screen.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;
  late CollectionsRepository repo;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = CollectionsRepository(db);
  });
  tearDown(() => db.close());

  Future<int> book(String title, {bool opened = false, int lastPage = 0}) =>
      db.insertDocument(
        DocumentsCompanion.insert(
          contentHash: title,
          title: title,
          originalName: '$title.pdf',
          filePath: '$title.pdf',
          fileSize: 1,
          pageCount: 10,
          importedAt: DateTime(2026),
          lastPage: Value(lastPage),
          lastOpenedAt: Value(opened ? DateTime(2026, 2) : null),
        ),
      );

  test('filters: reading, not started, finished, collection', () async {
    final fresh = await book('fresh');
    final reading = await book('reading', opened: true);
    // On the last page, but not marked as finished.
    final atEnd = await book('atEnd', opened: true, lastPage: 9);
    final done = await book('done', opened: true);
    final docs = [
      for (final r in await db.allDocuments()) LibraryDocument.fromRow(r),
    ];
    final collections = [
      BookCollection(id: 7, name: 'c', bookIds: {fresh, done}),
    ];
    Set<int> ids(LibraryFilter f) => {
      for (final d in filterDocuments(docs, f, {done}, collections)) d.id,
    };
    expect(ids(const StatusFilter(BookStatus.all)), hasLength(4));
    expect(ids(const StatusFilter(BookStatus.reading)), {reading, atEnd});
    expect(ids(const StatusFilter(BookStatus.notStarted)), {fresh});
    expect(ids(const StatusFilter(BookStatus.finished)), {done});
    expect(ids(const CollectionFilter(7)), {fresh, done});
  });

  test('names are trimmed and never doubled', () async {
    final a = (await repo.create('  History '))!;
    expect(await repo.create('history'), a);
    expect(await repo.create('   '), isNull);
    final b = (await repo.create('Science'))!;
    expect(await repo.rename(b, 'HISTORY'), isFalse);
    expect(await repo.rename(b, ''), isFalse);
    expect(await repo.rename(a, 'HISTORY'), isTrue, reason: 'its own name');
    expect((await db.allCollections()).map((c) => c.name), [
      'HISTORY',
      'Science',
    ]);
  });

  test('deleting a collection keeps its books; deleting a book leaves the '
      'collection', () async {
    final x = await book('x'), y = await book('y');
    final a = (await repo.create('A'))!, b = (await repo.create('B'))!;
    await repo.setMember(a, x, true);
    await repo.setMember(a, x, true); // twice is fine
    await repo.setMember(b, x, true);
    await repo.setMember(b, y, true);
    await repo.delete(a);
    expect(await db.allDocuments(), hasLength(2));
    await db.deleteDocument(x);
    final left = await db.watchCollectionBooks().first;
    expect([for (final r in left) (r.collectionId, r.documentId)], [(b, y)]);
    await repo.setMember(b, y, false);
    expect(await db.watchCollectionBooks().first, isEmpty);
    expect(await db.allCollections(), hasLength(1));
  });

  testWidgets('library: make a collection, add a book, filter, finish, '
      'delete the collection', (tester) async {
    late Directory dir;
    late SharedPreferences prefs;
    SharedPreferences.setMockInitialValues({'language': AppLanguage.en.index});
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('collections');
      prefs = await SharedPreferences.getInstance();
      await book('Alpha');
      await book('Beta');
    });
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await settle();
    }

    Finder card(String title) => find.widgetWithText(DocumentCard, title);
    Finder options(String title) =>
        find.descendant(of: card(title), matching: find.byTooltip('Options'));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
          appStorageProvider.overrideWithValue(AppStorage(dir)),
        ],
        child: const ReadRootApp(home: LibraryScreen()),
      ),
    );
    await settle();

    // A new collection from the book's menu contains the book.
    await tap(options('Alpha'));
    await tap(find.text('Collections'));
    await tap(find.widgetWithText(ListTile, 'New collection'));
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Exams');
    await tester.pump();
    await tap(find.text('Save'));
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );
    await tester.tapAt(const Offset(10, 10));
    await settle();

    await tap(find.text('Exams (1)'));
    expect(card('Alpha'), findsOneWidget);
    expect(card('Beta'), findsNothing);

    // Deleting it shows every book again.
    await tap(find.byTooltip('Collection options'));
    await tap(find.text('Delete'));
    await tap(find.widgetWithText(FilledButton, 'Delete'));
    expect(find.textContaining('Exams'), findsNothing);
    expect(find.byType(DocumentCard), findsNWidgets(2));

    await tap(find.widgetWithText(ChoiceChip, 'Finished'));
    expect(find.textContaining('No finished books yet'), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, 'All'));
    await tap(options('Beta'));
    await tap(find.text('Mark as finished'));
    await tap(find.widgetWithText(ChoiceChip, 'Finished'));
    expect(card('Beta'), findsOneWidget);
    expect(card('Alpha'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await settle();
  });
}
