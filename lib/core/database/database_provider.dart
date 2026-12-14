import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_database.dart';

final _closing = <Future<void>>{};

/// Completes once every database of a disposed provider scope is closed,
/// so its file can be replaced (restore from a backup).
Future<void> databasesClosed() => Future.wait(_closing.toList());

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(() {
    final closed = db.close().catchError(
      (Object e) => debugPrint('Database close failed: $e'),
    );
    _closing.add(closed);
    closed.whenComplete(() => _closing.remove(closed));
  });
  return db;
});
