import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/utils/app_storage.dart';
import '../../annotation/data/annotation_providers.dart';
import '../../settings/data/app_settings.dart';
import '../domain/backup_archive.dart';

/// Settings that describe this device's link to the cloud, not the user's
/// data: never backed up, and kept as they are by a restore.
const kLocalPrefsPrefix = 'cloud.';

/// Result of the last restore (true: success), shown once the app has
/// restarted; the screen that started it is gone by then.
final restoreOutcome = ValueNotifier<bool?>(null);

const _manifest = 'manifest.json';
const _prefs = 'prefs.json';
const _database = 'database.sqlite';

/// A backup file written to disk.
class BackupArchive {
  const BackupArchive(this.file, this.contentHash);
  final File file;

  /// SHA-256 of the user's data (database and settings), independent of
  /// when the archive was made: equal hashes mean nothing changed.
  final String contentHash;
}

/// What a backup file contains, read before restoring it.
class BackupInfo {
  const BackupInfo({
    required this.createdAt,
    required this.documents,
    required this.pdfs,
  });
  final DateTime? createdAt;
  final int documents;
  final int pdfs;
}

/// "Back up everything": the database (ink, saved words, reading progress,
/// library), the settings and optionally the PDFs, in one `.readroot` file.
class BackupService {
  BackupService(this._ref);
  final Ref _ref;

  AppStorage get _storage => _ref.read(appStorageProvider);
  SharedPreferences get _prefsStore => _ref.read(sharedPrefsProvider);

  /// Builds a backup in the app's scratch folder (`incoming/`, emptied on
  /// every start). The caller deletes it when done.
  Future<BackupArchive> create({required bool includePdfs}) async {
    await _ref.read(annotationWriteBehindProvider).flush();
    final dir = _storage.incomingDir;
    await dir.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final dbCopy = File(p.join(dir.path, 'snapshot-$stamp.sqlite'));
    final out = File(p.join(dir.path, 'backup-$stamp.readroot'));
    try {
      final db = _ref.read(databaseProvider);
      final prefsBytes = utf8.encode(jsonEncode(encodePrefs(_userPrefs())));
      // Hash before the copy: a write in between then only causes one extra
      // upload later, never a change marked as uploaded that is not.
      final hash = await _contentHash(db, prefsBytes);
      // A consistent copy even while the app keeps writing.
      final path = dbCopy.path.replaceAll("'", "''");
      await db.customStatement("VACUUM INTO '$path'");
      final dbBytes = await dbCopy.readAsBytes();

      final pdfs = <File>[];
      final thumbs = <File>[];
      if (includePdfs) {
        for (final d in await _ref.read(databaseProvider).allDocuments()) {
          final pdf = File(_storage.absolute(d.filePath));
          if (await pdf.exists()) pdfs.add(pdf);
          final thumb = _storage.thumbnailFor(d.contentHash);
          if (await thumb.exists()) thumbs.add(thumb);
        }
      }

      final w = BackupWriter.create(out)
        ..addBytes(
          _manifest,
          utf8.encode(
            jsonEncode({
              'app': 'ReadRoot',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
              'schemaVersion': AppDatabase.kSchemaVersion,
              'pdfs': pdfs.length,
            }),
          ),
        )
        ..addBytes(_prefs, prefsBytes)
        ..addBytes(_database, dbBytes);
      for (final f in pdfs) {
        await w.addFile('pdfs/${p.basename(f.path)}', f);
      }
      for (final f in thumbs) {
        await w.addFile('thumbs/${p.basename(f.path)}', f);
      }
      await w.close();
      return BackupArchive(out, hash);
    } catch (_) {
      if (await out.exists()) await out.delete();
      rethrow;
    } finally {
      if (await dbCopy.exists()) await dbCopy.delete();
    }
  }

  /// SHA-256 of the rows of every table (in a fixed order) and the settings.
  /// The database file itself is not hashed: SQLite's header counters change
  /// when the same data is copied and reopened, e.g. by a restore.
  static Future<String> _contentHash(AppDatabase db, List<int> prefs) async {
    late Digest digest;
    final input = sha256.startChunkedConversion(
      ChunkedConversionSink.withCallback((d) => digest = d.single),
    );
    Object? plain(Object? v) => v is Uint8List ? base64Encode(v) : v;
    final tables = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%' ORDER BY name",
        )
        .get();
    for (final t in tables) {
      final name = t.read<String>('name');
      input.add(utf8.encode('#$name\n'));
      final rows = await db
          .customSelect('SELECT * FROM "$name" ORDER BY rowid')
          .get();
      for (final r in rows) {
        input.add(
          utf8.encode(
            '${jsonEncode([for (final v in r.data.values) plain(v)])}\n',
          ),
        );
      }
    }
    input
      ..add(utf8.encode('#prefs\n'))
      ..add(prefs)
      ..close();
    return digest.toString();
  }

  Map<String, Object> _userPrefs() {
    final s = _prefsStore;
    return {
      for (final k in s.getKeys())
        if (!k.startsWith(kLocalPrefsPrefix) && s.get(k) != null) k: s.get(k)!,
    };
  }

  /// Saves a backup through the system "save as" dialog. Returns null if the
  /// user cancelled.
  Future<Uri?> exportToFile({required bool includePdfs}) async {
    final archive = await create(includePdfs: includePdfs);
    try {
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      return await FilePicker.saveFile(
        fileName:
            'ReadRoot backup ${now.year}-${two(now.month)}-${two(now.day)}.readroot',
        bytes: await archive.file.readAsBytes(),
      );
    } finally {
      await archive.file.delete();
    }
  }

  /// Lets the user pick a backup file and copies it into the scratch folder.
  /// Returns null if the picker was cancelled.
  Future<File?> pickFile() async {
    // Android does not know the .readroot type, so any file can be picked;
    // [inspect] rejects files that are not backups.
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return null;
    final dir = _storage.incomingDir;
    await dir.create(recursive: true);
    final copy = File(
      p.join(dir.path, 'picked-${DateTime.now().microsecondsSinceEpoch}'),
    );
    final sink = copy.openWrite();
    try {
      await sink.addStream(files.first.readAsByteStream());
    } finally {
      await sink.close();
    }
    return copy;
  }

  /// Writes [bytes] (a backup downloaded from the cloud) to the scratch
  /// folder.
  Future<File> saveDownloaded(Uint8List bytes) async {
    final dir = _storage.incomingDir;
    await dir.create(recursive: true);
    final f = File(
      p.join(dir.path, 'cloud-${DateTime.now().microsecondsSinceEpoch}'),
    );
    await f.writeAsBytes(bytes, flush: true);
    return f;
  }

  /// Checks that [file] is a usable backup and describes it. Throws
  /// [BackupFormatException] otherwise.
  Future<BackupInfo> inspect(File file) async {
    final r = await BackupReader.open(file);
    final manifest = r[_manifest];
    final db = r[_database];
    if (manifest == null || db == null || r[_prefs] == null) {
      throw const BackupFormatException('The backup is incomplete.');
    }
    final m = jsonDecode(utf8.decode(await r.readBytes(manifest)));
    if (m is! Map || m['app'] != 'ReadRoot') {
      throw const BackupFormatException('Not a ReadRoot backup file.');
    }
    final staged = File('${file.path}.check.sqlite');
    try {
      await r.copyTo(db, staged);
      final documents = _checkDatabase(staged);
      return BackupInfo(
        createdAt: DateTime.tryParse('${m['createdAt']}')?.toLocal(),
        documents: documents,
        pdfs: r.entries.where((e) => e.name.startsWith('pdfs/')).length,
      );
    } finally {
      if (await staged.exists()) await staged.delete();
    }
  }

  /// Opens [file] as a ReadRoot database and returns its document count.
  static int _checkDatabase(File file) {
    final Database db;
    try {
      db = sqlite3.open(file.path, mode: OpenMode.readOnly);
    } on Object {
      throw const BackupFormatException('The backup database is damaged.');
    }
    try {
      final version = db.select('PRAGMA user_version').first.values.first;
      if (version is! int || version < 1) {
        throw const BackupFormatException('The backup database is damaged.');
      }
      if (version > AppDatabase.kSchemaVersion) {
        throw const BackupFormatException(
          'The backup was made by a newer version of ReadRoot.',
        );
      }
      return db.select('SELECT count(*) AS n FROM documents').first['n'] as int;
    } on SqliteException {
      throw const BackupFormatException('The backup database is damaged.');
    } finally {
      db.close();
    }
  }

  /// Replaces all of this device's data with [file]'s. Must run while the
  /// app is down (see `AppRestart`): the database must be closed, which is
  /// why [storage] and [prefs] are passed in rather than read from a
  /// provider scope that no longer exists. Settings under
  /// [kLocalPrefsPrefix] are kept.
  static Future<void> applyRestore(
    File file, {
    required AppStorage storage,
    required SharedPreferences prefs,
  }) async {
    final r = await BackupReader.open(file);
    await storage.ensureDirs();

    // PDFs and thumbnails first: if anything fails here, the current data is
    // still untouched.
    for (final e in r.entries) {
      final dir = e.name.startsWith('pdfs/')
          ? storage.pdfDir
          : e.name.startsWith('thumbs/')
          ? storage.thumbDir
          : null;
      if (dir == null) continue;
      final name = p.basename(e.name); // never trust paths from a file
      await r.copyTo(e, File(p.join(dir.path, name)));
    }

    final target = storage.databaseFile;
    final staged = File('${target.path}.restore');
    await r.copyTo(r[_database]!, staged);
    _checkDatabase(staged);
    for (final suffix in ['-journal', '-wal', '-shm']) {
      final f = File('${target.path}$suffix');
      if (await f.exists()) await f.delete();
    }
    await staged.rename(target.path);

    final values = decodePrefs(
      jsonDecode(utf8.decode(await r.readBytes(r[_prefs]!)))
          as Map<String, Object?>,
    );
    for (final k in prefs.getKeys().toList()) {
      if (!k.startsWith(kLocalPrefsPrefix)) await prefs.remove(k);
    }
    for (final MapEntry(:key, :value) in values.entries) {
      if (key.startsWith(kLocalPrefsPrefix)) continue;
      switch (value) {
        case final bool v:
          await prefs.setBool(key, v);
        case final int v:
          await prefs.setInt(key, v);
        case final double v:
          await prefs.setDouble(key, v);
        case final String v:
          await prefs.setString(key, v);
        case final List<String> v:
          await prefs.setStringList(key, v);
      }
    }
    debugPrint('Restored ${r.entries.length} backup entries.');
  }
}

final backupServiceProvider = Provider<BackupService>(BackupService.new);
