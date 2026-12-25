import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/annotation/data/annotation_repository.dart';
import 'package:read_root/features/annotation/domain/stroke.dart';
import 'package:read_root/features/backup/data/account_service.dart';
import 'package:read_root/features/backup/data/cloud_backup_store.dart';
import 'package:read_root/features/library/data/library_providers.dart';
import 'package:read_root/features/library/data/pdf_importer.dart';
import 'package:read_root/features/library/data/thumbnail_service.dart';
import 'package:read_root/features/library/presentation/import_flow.dart';
import 'package:read_root/features/pdf/pdf_engine.dart';
import 'package:read_root/features/reader/presentation/reader_screen.dart';
import 'package:read_root/features/reader/presentation/reader_view.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/features/vocabulary/data/word_translator.dart';
import 'package:read_root/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_translator.dart';
import 'helpers/pdf_fixtures.dart';

class _Accounts implements AccountService {
  @override
  bool get available => true;
  @override
  Account? get current => const Account(uid: 'u1', email: 'me@example.com');
  @override
  Stream<Account?> changes() => Stream.value(current);
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

/// Holds a backup saved by another device.
class _Store implements CloudBackupStore {
  @override
  Future<CloudBackupInfo?> info(String uid) async => CloudBackupInfo(
    createdAt: DateTime(2026, 5, 4),
    size: 2048,
    contentHash: 'other',
  );
  @override
  Future<void> upload(
    String uid,
    Uint8List data,
    String contentHash, {
    required String? replacing,
  }) async => fail('nothing may be uploaded before the user chooses');
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

/// What the user sees in the two situations that used to lose data.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  setUpAll(() => pdfrxInitialize());
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('data_loss');
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  /// Real file and PDFium work: keeps going until [finder] matches.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 150 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(finder, findsOneWidget);
  }

  testWidgets('a book without its PDF: the wrong file is refused, the right '
      'one opens it with its ink', (tester) async {
    SharedPreferences.setMockInitialValues({'language': AppLanguage.en.index});
    final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
    final storage = AppStorage(dir);
    final pdf = buildPdf(const [FixturePage(612, 792, text: 'One')]);
    // Created with real async: its queue would never move in fake time.
    late ThumbnailService thumbs;
    const wrong = 'wrong.pdf', right = 'right.pdf';
    final files = {
      wrong: buildPdf(const [FixturePage(100, 100)]),
      right: pdf,
    };
    late int id;
    await tester.runAsync(() async {
      thumbs = ThumbnailService(storage, const PdfEngine(), width: 60);
      final r = await PdfImporter(
        db: db,
        storage: storage,
        engine: const PdfEngine(),
        thumbnails: thumbs,
      ).import(bytes: Stream.value(pdf), fileName: 'Book.pdf');
      id = r.documentId;
      final doc = (await db.documentById(id))!;
      final t = DateTime(2026);
      await AnnotationRepository(db).write([
        PendingStroke(
          (doc: id, page: 0),
          Stroke(
            id: 'ink',
            type: StrokeType.pen,
            color: 0xFF000000,
            width: 0.003,
            points: const [StrokePoint(0.2, 0.2), StrokePoint(0.4, 0.4)],
            createdAt: t,
            updatedAt: t,
            seq: 1,
          ),
        ),
      ], []);
      final copy = File(storage.absolute(doc.filePath));
      await thumbs.ensure(doc.contentHash, copy.path);
      await copy.delete();
    });

    var pick = wrong;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
          appStorageProvider.overrideWithValue(storage),
          thumbnailServiceProvider.overrideWithValue(thumbs),
          wordTranslatorProvider.overrideWithValue(FakeTranslator()),
          pdfPickerProvider.overrideWithValue(
            () async => (
              name: pick,
              size: files[pick]!.length,
              open: () => Stream<List<int>>.value(files[pick]!),
            ),
          ),
        ],
        child: ReadRootApp(home: ReaderScreen(documentId: id)),
      ),
    );
    await settle(tester);
    expect(find.textContaining('your ink and notes are safe'), findsOneWidget);

    await tester.tap(find.text('Find the PDF'));
    await waitFor(tester, find.textContaining('not the same file'));
    await tester.tap(find.text('OK'));
    await settle(tester);

    pick = right;
    await tester.tap(find.text('Find the PDF'));
    await waitFor(tester, find.byType(ReaderView));
    final ink = await tester.runAsync(
      () => AnnotationRepository(db).load((doc: id, page: 0)),
    );
    expect(ink!.single.id, 'ink');

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('a book that was deleted offers no PDF to find', (tester) async {
    SharedPreferences.setMockInitialValues({'language': AppLanguage.en.index});
    final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
          appStorageProvider.overrideWithValue(AppStorage(dir)),
        ],
        child: const ReadRootApp(home: ReaderScreen(documentId: 99)),
      ),
    );
    await settle(tester);
    expect(find.text('Book not found'), findsOneWidget);
    expect(find.text('Find the PDF'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  for (final (lang, width) in [
    (AppLanguage.en, 1280.0),
    (AppLanguage.ar, 400.0),
  ]) {
    testWidgets('a paused cloud backup is announced and offers the choice '
        '(${lang.name})', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'language': lang.index,
        'cloud.linkedUid': 'u1',
        'cloud.lastHash': 'mine',
        'cloud.conflict': true,
      });
      final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
            appStorageProvider.overrideWithValue(AppStorage(dir)),
            accountServiceProvider.overrideWithValue(_Accounts()),
            accountProvider.overrideWith(
              (_) => Stream.value(_Accounts().current),
            ),
            cloudBackupStoreProvider.overrideWithValue(_Store()),
            documentsProvider.overrideWith((_) => Stream.value(const [])),
          ],
          child: const ReadRootApp(home: Scaffold()),
        ),
      );
      await settle(tester); // the message slides in
      final en = lang == AppLanguage.en;
      await tester.tap(find.text(en ? 'Choose' : 'اختيار'));
      await settle(tester);
      expect(
        find.textContaining(
          en ? 'Another device saved a different' : 'حفظ جهاز آخر نسخة مختلفة',
        ),
        findsWidgets,
      );
      expect(find.text(en ? 'Restore backup' : 'استعادة النسخة'), findsOne);
      expect(
        find.text(en ? "Use this device's data" : 'استخدم بيانات هذا الجهاز'),
        findsOne,
      );
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    });
  }
}
