import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

/// A small database file beside the app's own, for things that can be made
/// again from the PDFs: when it is damaged, or [version] was raised, it is
/// simply started over. [schema] drops and creates its tables.
class SideDatabase {
  SideDatabase(this.file, {required this.version, required this.schema});
  final File file;
  final int version;
  final String schema;

  Database? _opened;

  Database get db => _opened ??= _open();

  /// Whether there is anything to read, without creating the file.
  bool get exists => _opened != null || file.existsSync();

  Database _open() {
    try {
      return _openFile();
    } on SqliteException catch (e) {
      debugPrint('Starting ${file.path} over: $e');
      for (final suffix in ['', '-wal', '-shm']) {
        final f = File('${file.path}$suffix');
        if (f.existsSync()) f.deleteSync();
      }
      return _openFile();
    }
  }

  Database _openFile() {
    file.parent.createSync(recursive: true);
    final db = sqlite3.open(file.path);
    try {
      db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA synchronous = NORMAL');
      if (db.userVersion != version) {
        db.execute(schema);
        db.userVersion = version;
      }
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  void close() {
    _opened?.close();
    _opened = null;
  }
}
