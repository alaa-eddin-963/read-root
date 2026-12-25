import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../core/utils/app_storage.dart';
import '../../../core/utils/side_database.dart';
import '../../pdf/page_text_cache.dart';
import '../domain/ocr_text.dart';

/// The words read from scanned pages, kept so that each page is read once.
/// Books are known by their content hash. It is in no backup: the pages can
/// be read again.
class OcrStore {
  OcrStore(File file)
    : _side = SideDatabase(
        file,
        version: 1,
        schema: '''
          DROP TABLE IF EXISTS books;
          DROP TABLE IF EXISTS pages;
          CREATE TABLE books (hash TEXT PRIMARY KEY);
          CREATE TABLE pages (hash TEXT NOT NULL, page INTEGER NOT NULL,
            words TEXT NOT NULL, PRIMARY KEY (hash, page));
        ''',
      );
  final SideDatabase _side;

  /// The text read from [page], null if it has not been read.
  PageText? page(String hash, int page) => _guard<PageText?>(() {
    if (!_side.exists) return null;
    final rows = _side.db.select(
      'SELECT words FROM pages WHERE hash = ? AND page = ?',
      [hash, page],
    );
    if (rows.isEmpty) return null;
    return pageTextOf([
      for (final w in jsonDecode(rows.first['words'] as String) as List)
        OcrWord(
          (w as List)[0] as String,
          Rect.fromLTRB(_d(w[1]), _d(w[2]), _d(w[3]), _d(w[4])),
          startsLine: w[5] == 1,
        ),
    ]);
  });

  static double _d(Object? v) => (v! as num) / 10000;
  static int _i(double v) => (v * 10000).round();

  void put(String hash, int page, List<OcrWord> words) => _guard(
    () => _side.db.execute('INSERT OR REPLACE INTO pages VALUES (?, ?, ?)', [
      hash,
      page,
      jsonEncode([
        for (final OcrWord(:text, box: b, :startsLine) in words)
          [
            text,
            _i(b.left),
            _i(b.top),
            _i(b.right),
            _i(b.bottom),
            startsLine ? 1 : 0,
          ],
      ]),
    ]),
  );

  /// Whether all pages of [hash] are to be read, not only those visited.
  bool isWhole(String hash) =>
      _guard(
        () =>
            _side.exists &&
            _side.db.select('SELECT 1 FROM books WHERE hash = ?', [
              hash,
            ]).isNotEmpty,
      ) ??
      false;

  void setWhole(String hash, bool whole) => _guard(
    () => _side.db.execute(
      whole
          ? 'INSERT OR REPLACE INTO books VALUES (?)'
          : 'DELETE FROM books WHERE hash = ?',
      [hash],
    ),
  );

  void remove(String hash) => _guard(() {
    if (!_side.exists) return;
    _side.db.execute('DELETE FROM pages WHERE hash = ?', [hash]);
    _side.db.execute('DELETE FROM books WHERE hash = ?', [hash]);
  });

  /// A problem with the file (a full disk) only costs reading pages again.
  T? _guard<T>(T Function() use) {
    try {
      return use();
    } on SqliteException catch (e) {
      debugPrint('Text of scanned pages unavailable: $e');
      return null;
    }
  }

  void close() => _side.close();
}

final ocrStoreProvider = Provider<OcrStore>((ref) {
  final store = OcrStore(ref.watch(appStorageProvider).ocrFile);
  ref.onDispose(store.close);
  return store;
});
