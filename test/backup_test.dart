import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/backup/data/account_service.dart';
import 'package:read_root/features/backup/data/backup_service.dart';
import 'package:read_root/features/backup/data/cloud_backup_store.dart';
import 'package:read_root/features/backup/data/cloud_sync.dart';
import 'package:read_root/features/backup/domain/backup_archive.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/features/study/data/study_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeAccounts implements AccountService {
  Account? user;
  @override
  bool get available => true;
  @override
  Account? get current => user;
  @override
  Stream<Account?> changes() => Stream.value(user);
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class FakeStore implements CloudBackupStore {
  final data = <String, (Uint8List, String)>{};
  var uploads = 0;
  @override
  Future<CloudBackupInfo?> info(String uid) async => data[uid] == null
      ? null
      : CloudBackupInfo(
          createdAt: DateTime(2026),
          size: data[uid]!.$1.length,
          contentHash: data[uid]!.$2,
        );
  @override
  Future<void> upload(
    String uid,
    Uint8List bytes,
    String hash, {
    required String? replacing,
  }) async {
    duringUpload?.call();
    if (data[uid]?.$2 != replacing) throw const CloudConflictException();
    uploads++;
    data[uid] = (bytes, hash);
    if (loseReply) throw const CloudBackupException('connection lost');
  }

  /// Runs after the upload started, before it replaces the cloud copy.
  void Function()? duringUpload;

  /// The upload arrives but the device never hears about it.
  bool loseReply = false;

  /// Another device replaces the cloud copy.
  void fromOtherDevice(String uid, [String hash = 'other']) =>
      data[uid] = (Uint8List.fromList([1, 2, 3]), hash);

  @override
  Future<Uint8List> download(String uid) async => data[uid]!.$1;
  @override
  Future<void> deleteAll(String uid) async => data.remove(uid);
}

/// A device: app storage in a temp folder, a real SQLite file, settings.
class Device {
  Device._(this.dir, this.storage, this.prefs, this.db, this.container);
  final Directory dir;
  final AppStorage storage;
  final SharedPreferences prefs;
  AppDatabase db;
  ProviderContainer container;
  final accounts = FakeAccounts();
  final store = FakeStore();

  static Future<Device> create(Map<String, Object> prefs) async {
    final dir = await Directory.systemTemp.createTemp('rr-backup');
    final storage = AppStorage(dir);
    await storage.ensureDirs();
    SharedPreferences.setMockInitialValues(prefs);
    final p = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase(storage.databaseFile));
    final d = Device._(dir, storage, p, db, ProviderContainer());
    d.container = d._container();
    return d;
  }

  ProviderContainer _container() => ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      appStorageProvider.overrideWithValue(storage),
      databaseProvider.overrideWithValue(db),
      accountServiceProvider.overrideWithValue(accounts),
      cloudBackupStoreProvider.overrideWithValue(store),
    ],
  );

  BackupService get backups => container.read(backupServiceProvider);
  CloudSync get sync => container.read(cloudSyncProvider);

  Future<int> addBook(String hash) async {
    await File(
      storage.absolute(storage.relativePdfPath(hash)),
    ).writeAsString('%PDF $hash');
    return db.insertDocument(
      DocumentsCompanion.insert(
        contentHash: hash,
        title: 'Book $hash',
        originalName: '$hash.pdf',
        filePath: storage.relativePdfPath(hash),
        fileSize: 10,
        pageCount: 3,
        importedAt: DateTime(2026),
      ),
    );
  }

  /// Closes the database (as the app does before a restore), runs [body],
  /// then reopens everything.
  Future<void> whileDown(Future<void> Function() body) async {
    container.dispose();
    await db.close();
    await body();
    db = AppDatabase(NativeDatabase(storage.databaseFile));
    container = _container();
  }

  Future<void> dispose() async {
    container.dispose();
    await db.close();
    await dir.delete(recursive: true);
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('backup file format', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('rr-arc'));
    tearDown(() => dir.delete(recursive: true));

    test('entries round-trip, compressed or streamed', () async {
      final big = File('${dir.path}/big.bin')
        ..writeAsBytesSync(List.generate(300000, (i) => i % 251));
      final f = File('${dir.path}/a.readroot');
      final w = BackupWriter.create(f)..addBytes('note', utf8.encode('héllo'));
      await w.addFile('pdfs/big.bin', big);
      await w.close();

      final r = await BackupReader.open(f);
      expect(r.entries.map((e) => e.name), ['note', 'pdfs/big.bin']);
      expect(utf8.decode(await r.readBytes(r['note']!)), 'héllo');
      final out = File('${dir.path}/out.bin');
      await r.copyTo(r['pdfs/big.bin']!, out);
      expect(await out.readAsBytes(), await big.readAsBytes());
    });

    test('rejects other files, truncated and newer backups', () async {
      final other = File('${dir.path}/x')..writeAsStringSync('hello world!');
      await expectLater(
        BackupReader.open(other),
        throwsA(isA<BackupFormatException>()),
      );

      final f = File('${dir.path}/a.readroot');
      final w = BackupWriter.create(f)
        ..addBytes('db', List.filled(5000, 7), compress: false);
      await w.close();
      final bytes = await f.readAsBytes();
      final cut = File('${dir.path}/cut')
        ..writeAsBytesSync(bytes.sublist(0, bytes.length - 100));
      await expectLater(
        BackupReader.open(cut),
        throwsA(isA<BackupFormatException>()),
      );

      final newer = Uint8List.fromList(bytes);
      newer.buffer.asByteData().setUint16(8, kBackupFormat + 1);
      final nf = File('${dir.path}/newer')..writeAsBytesSync(newer);
      await expectLater(
        BackupReader.open(nf),
        throwsA(
          isA<BackupFormatException>().having(
            (e) => e.message,
            'message',
            contains('newer'),
          ),
        ),
      );
    });

    test('settings keep their types', () {
      final values = <String, Object>{
        'penSize': 3.0,
        'goalPages': 10,
        'pressure': true,
        'translateTo': 'ar',
        'list': ['a', 'b'],
      };
      final back = decodePrefs(
        jsonDecode(jsonEncode(encodePrefs(values))) as Map<String, Object?>,
      );
      expect(back, values);
      expect(back['penSize'], isA<double>());
      expect(back['goalPages'], isA<int>());
    });

    test('chunks cover the data exactly', () {
      final data = Uint8List.fromList(List.generate(2500, (i) => i % 256));
      final chunks = splitChunks(data, 1000);
      expect(chunks.map((c) => c.length), [1000, 1000, 500]);
      expect([for (final c in chunks) ...c], data);
    });
  });

  group('back up and restore', () {
    late Device device;
    setUp(() async {
      device = await Device.create({
        'penSize': 5.0,
        'language': 1,
        'cloud.linkedUid': 'device-link',
      });
    });
    tearDown(() => device.dispose());

    test('restores database, PDFs and settings; keeps device links', () async {
      await device.addBook('aaa');
      final archive = await device.backups.create(includePdfs: true);
      final info = await device.backups.inspect(archive.file);
      expect(info.documents, 1);
      expect(info.pdfs, 1);

      // Things change after the backup.
      await device.addBook('bbb');
      await device.prefs.setDouble('penSize', 9);
      await device.prefs.setString('cloud.linkedUid', 'kept');
      await File(
        device.storage.absolute(device.storage.relativePdfPath('aaa')),
      ).delete();

      await device.whileDown(
        () => BackupService.applyRestore(
          archive.file,
          storage: device.storage,
          prefs: device.prefs,
        ),
      );

      final docs = await device.db.allDocuments();
      expect(docs.map((d) => d.contentHash), ['aaa']);
      expect(device.prefs.getDouble('penSize'), 5.0);
      expect(device.prefs.getInt('language'), 1);
      expect(device.prefs.getString('cloud.linkedUid'), 'kept');
      expect(
        File(
          device.storage.absolute(device.storage.relativePdfPath('aaa')),
        ).existsSync(),
        isTrue,
      );
    });

    test('study cards and book summaries are restored', () async {
      await device.addBook('aaa');
      final id = (await device.db.allDocuments()).single.id;
      final study = StudyRepository(device.db);
      await study.add(
        question: 'Why?',
        answer: 'Because.',
        source: (documentId: id, title: 'Book', page: 2),
        today: '2026-10-30',
      );
      await study.saveSummary(id, 'In my words');
      final archive = await device.backups.create(includePdfs: false);

      await study.delete((await study.watchCards().first).single.id);
      await study.saveSummary(id, 'changed');
      await device.whileDown(
        () => BackupService.applyRestore(
          archive.file,
          storage: device.storage,
          prefs: device.prefs,
        ),
      );

      final restored = StudyRepository(device.db);
      expect((await restored.watchCards().first).single.answer, 'Because.');
      expect((await restored.review(id))!.summary, 'In my words');
    });

    test('the content hash changes only when the data does', () async {
      await device.addBook('aaa');
      final a = await device.backups.create(includePdfs: false);
      final b = await device.backups.create(includePdfs: false);
      expect(b.contentHash, a.contentHash);
      await device.prefs.setDouble('penSize', 7);
      final c = await device.backups.create(includePdfs: false);
      expect(c.contentHash, isNot(a.contentHash));
      // A device link is not user data.
      await device.prefs.setString('cloud.lastAt', 'x');
      final d = await device.backups.create(includePdfs: false);
      expect(d.contentHash, c.contentHash);
    });

    test('a backup from a newer app is refused', () async {
      await device.db.customStatement('PRAGMA user_version = 99');
      final archive = await device.backups.create(includePdfs: false);
      await expectLater(
        device.backups.inspect(archive.file),
        throwsA(isA<BackupFormatException>()),
      );
    });
  });

  group('cloud sync', () {
    late Device device;
    const me = Account(uid: 'u1', email: 'me@example.com');
    setUp(() async => device = await Device.create({}));
    tearDown(() => device.dispose());

    test('nothing is uploaded until the device is linked', () async {
      device.accounts.user = me;
      await device.addBook('aaa');
      expect(await device.sync.backupNow(), isFalse);
      await device.sync.maybeBackup();
      expect(device.store.uploads, 0);

      await device.sync.linkAndBackup(me);
      expect(device.store.uploads, 1);
      expect(device.sync.lastBackupAt, isNotNull);
    });

    test('uploads only when something changed', () async {
      device.accounts.user = me;
      await device.sync.linkAndBackup(me);
      expect(await device.sync.backupNow(), isFalse);
      await device.addBook('aaa');
      expect(await device.sync.backupNow(), isTrue);
      expect(device.store.uploads, 2);
    });

    test('signing out stops uploads', () async {
      device.accounts.user = me;
      await device.sync.linkAndBackup(me);
      await device.sync.unlink();
      await device.addBook('aaa');
      expect(await device.sync.backupNow(), isFalse);
    });

    test('a restored cloud backup is not uploaded again', () async {
      device.accounts.user = me;
      await device.addBook('aaa');
      await device.sync.linkAndBackup(me);
      final hash = device.store.data['u1']!.$2;
      await device.sync.unlink();

      final file = await device.sync.download(me);
      await device.whileDown(() async {
        await BackupService.applyRestore(
          file,
          storage: device.storage,
          prefs: device.prefs,
        );
        await CloudSync.markRestored(device.prefs, me, hash);
      });
      expect(device.sync.isLinked(me), isTrue);
      expect(await device.sync.backupNow(), isFalse);
      expect(device.store.uploads, 1);
    });

    group('another device replaced the cloud copy', () {
      setUp(() async {
        device.accounts.user = me;
        await device.addBook('aaa');
        await device.sync.linkAndBackup(me);
        device.store.fromOtherDevice('u1');
        await device.addBook('bbb');
      });

      test('it is not overwritten, by hand or automatically', () async {
        for (final force in [false, true]) {
          await expectLater(
            device.sync.backupNow(force: force),
            throwsA(isA<CloudConflictException>()),
          );
        }
        expect(device.store.data['u1']!.$2, 'other');
        expect(device.store.uploads, 1);
        expect(device.sync.hasConflict, isTrue);
        expect(device.sync.isLinked(me), isTrue);
      });

      test('an automatic backup stays silent but records it', () async {
        // A fresh sync object: the last attempt was not just now.
        device.container.invalidate(cloudSyncProvider);
        await device.sync.maybeBackup();
        expect(device.store.data['u1']!.$2, 'other');
        expect(device.sync.hasConflict, isTrue);
      });

      test('choosing this device replaces it and resumes backups', () async {
        await expectLater(
          device.sync.backupNow(),
          throwsA(isA<CloudConflictException>()),
        );
        await device.sync.linkAndBackup(me, replaceCloud: true);
        expect(device.store.data['u1']!.$2, isNot('other'));
        expect(device.sync.hasConflict, isFalse);
        await device.addBook('ccc');
        expect(await device.sync.backupNow(), isTrue);
      });

      test('restoring the cloud copy resumes backups', () async {
        await expectLater(
          device.sync.backupNow(),
          throwsA(isA<CloudConflictException>()),
        );
        await CloudSync.markRestored(device.prefs, me, 'other');
        expect(device.sync.hasConflict, isFalse);
        await device.addBook('ccc');
        expect(await device.sync.backupNow(), isTrue);
      });

      test('signing out forgets the conflict', () async {
        await expectLater(
          device.sync.backupNow(),
          throwsA(isA<CloudConflictException>()),
        );
        await device.sync.unlink();
        expect(device.sync.hasConflict, isFalse);
      });
    });

    test('another device uploading at the same moment is kept', () async {
      device.accounts.user = me;
      await device.sync.linkAndBackup(me);
      await device.addBook('aaa');
      device.store.duringUpload = () => device.store.fromOtherDevice('u1');
      await expectLater(
        device.sync.backupNow(),
        throwsA(isA<CloudConflictException>()),
      );
      expect(device.store.data['u1']!.$2, 'other');
      expect(device.sync.hasConflict, isTrue);
    });

    test('an upload whose reply was lost is not a conflict', () async {
      device.accounts.user = me;
      await device.sync.linkAndBackup(me);
      await device.addBook('aaa');
      device.store.loseReply = true;
      await expectLater(
        device.sync.backupNow(),
        throwsA(isA<CloudBackupException>()),
      );
      device.store.loseReply = false;
      await device.addBook('bbb');
      expect(await device.sync.backupNow(), isTrue);
      expect(device.sync.hasConflict, isFalse);
    });

    test('deleting the account data removes the cloud copy', () async {
      device.accounts.user = me;
      await device.sync.linkAndBackup(me);
      await device.sync.deleteCloudData(me);
      expect(device.store.data, isEmpty);
      expect(device.sync.isLinked(me), isFalse);
    });
  });
}
