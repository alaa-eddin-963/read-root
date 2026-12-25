import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../core/utils/app_storage.dart';
import '../../../core/utils/text_fold.dart';
import '../domain/snippet.dart';

typedef PageHit = ({int page, Snippet snippet});

/// Hits in one book's text.
class BookTextHits {
  const BookTextHits({
    required this.contentHash,
    required this.pageCount,
    required this.pages,
  });
  final String contentHash;

  /// Pages with a match; [pages] holds the first [kFirstPages] of them.
  final int pageCount;
  final List<PageHit> pages;
}

const kFirstPages = 3;
const kMaxPagesPerBook = 50;

/// The text of the books' pages, read from the PDFs once and kept in a file
/// of its own. Books are known by their content hash. Everything in it can
/// be rebuilt from the PDFs, so any problem with the file just empties it.
class TextIndex {
  TextIndex(this.file);
  final File file;

  /// Raise to make every book be read again.
  static const _version = 1;

  Database? _opened;

  Database get _db => _opened ??= _open();

  Database _open() {
    try {
      return _openFile();
    } on SqliteException catch (e) {
      debugPrint('Starting the text index over: $e');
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
      if (db.userVersion != _version) {
        db.execute('''
          DROP TABLE IF EXISTS books;
          DROP TABLE IF EXISTS pages;
          CREATE TABLE books (hash TEXT PRIMARY KEY, done INTEGER NOT NULL);
          -- folded comes before body, so that a search does not read body.
          CREATE TABLE pages (hash TEXT NOT NULL, page INTEGER NOT NULL,
            folded TEXT NOT NULL, body TEXT NOT NULL,
            PRIMARY KEY (hash, page));
        ''');
        db.userVersion = _version;
      }
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// How many pages of [hash] have been read, from the first.
  int pagesDone(String hash) {
    final r = _db.select('SELECT done FROM books WHERE hash = ?', [hash]);
    return r.isEmpty ? 0 : r.first['done'] as int;
  }

  /// Adds the text of the pages from [from] on; empty ones are only counted.
  void addPages(String hash, int from, List<String> texts) {
    final db = _db;
    db.execute('BEGIN');
    try {
      for (final (i, text) in texts.indexed) {
        final folded = FoldedText(text, collapseSpaces: true).text.trim();
        if (folded.isEmpty) continue;
        db.execute('INSERT OR REPLACE INTO pages VALUES (?, ?, ?, ?)', [
          hash,
          from + i,
          folded,
          text,
        ]);
      }
      db.execute('INSERT OR REPLACE INTO books VALUES (?, ?)', [
        hash,
        from + texts.length,
      ]);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  void remove(String hash) {
    if (_opened == null && !file.existsSync()) return;
    try {
      _db.execute('DELETE FROM pages WHERE hash = ?', [hash]);
      _db.execute('DELETE FROM books WHERE hash = ?', [hash]);
    } on SqliteException catch (e) {
      debugPrint('Could not remove the text of $hash: $e');
    }
  }

  /// Forgets books that are not among [hashes].
  void keepOnly(Set<String> hashes) {
    for (final r in _db.select('SELECT hash FROM books')) {
      final hash = r['hash'] as String;
      if (!hashes.contains(hash)) remove(hash);
    }
  }

  /// Every book with a page that contains [query]. Runs off the UI thread.
  Future<List<BookTextHits>> search(String query) {
    _db; // create it first: the search only reads
    final path = file.path;
    return Isolate.run(() => _search(path, query));
  }

  /// The first [kMaxPagesPerBook] pages of one book that contain [query].
  Future<List<PageHit>> pagesOf(String hash, String query) {
    _db;
    final path = file.path;
    return Isolate.run(() => _pagesOf(path, hash, query));
  }

  void close() {
    _opened?.close();
    _opened = null;
  }
}

T _reading<T>(String path, T Function(Database db) read) {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  try {
    db.execute('PRAGMA busy_timeout = 3000');
    return read(db);
  } finally {
    db.close();
  }
}

String _folded(String query) =>
    FoldedText(query.trim(), collapseSpaces: true).text;

List<BookTextHits> _search(String path, String query) {
  final q = _folded(query);
  if (q.isEmpty) return const [];
  return _reading(path, (db) {
    final pages = <String, List<int>>{};
    for (final r in db.select(
      'SELECT hash, page FROM pages WHERE instr(folded, ?) > 0',
      [q],
    )) {
      (pages[r['hash'] as String] ??= []).add(r['page'] as int);
    }
    return [
      for (final MapEntry(key: hash, value: found) in pages.entries)
        BookTextHits(
          contentHash: hash,
          pageCount: found.length,
          pages: _snippets(db, hash, query, (found..sort()).take(kFirstPages)),
        ),
    ];
  });
}

List<PageHit> _pagesOf(String path, String hash, String query) => _reading(
  path,
  (db) => _snippets(db, hash, query, [
    for (final r in db.select(
      'SELECT page FROM pages WHERE hash = ? AND instr(folded, ?) > 0 '
      'ORDER BY page LIMIT $kMaxPagesPerBook',
      [hash, _folded(query)],
    ))
      r['page'] as int,
  ]),
);

List<PageHit> _snippets(
  Database db,
  String hash,
  String query,
  Iterable<int> pages,
) {
  final body = db.prepare('SELECT body FROM pages WHERE hash = ? AND page = ?');
  try {
    return [
      for (final page in pages)
        if (body.select([hash, page]) case final rows when rows.isNotEmpty)
          if (snippetOf(rows.first['body'] as String, query)
              case final snippet?)
            (page: page, snippet: snippet),
    ];
  } finally {
    body.close();
  }
}

final textIndexProvider = Provider<TextIndex>((ref) {
  final index = TextIndex(ref.watch(appStorageProvider).textIndexFile);
  ref.onDispose(index.close);
  return index;
});
