import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../domain/annotation_history.dart';
import '../domain/stroke.dart';
import '../domain/stroke_codec.dart';

/// Identifies one page of one document.
typedef PageKey = ({int doc, int page});

class AnnotationRepository {
  AnnotationRepository(this._db);
  final AppDatabase _db;

  /// Loads all strokes of one page. Rows with corrupt point data are
  /// skipped (and reported in debug builds) rather than failing the page.
  Future<List<Stroke>> load(PageKey key) async {
    final rows = await _db.annotationsForPage(key.doc, key.page);
    return [for (final r in rows) ?decodeRow(r)];
  }

  /// All strokes of a document grouped by page (for export).
  Future<Map<int, List<Stroke>>> loadDocument(int documentId) async {
    final rows = await _db.annotationsForDocument(documentId);
    final out = <int, List<Stroke>>{};
    for (final r in rows) {
      final s = decodeRow(r);
      if (s != null) (out[r.pageIndex] ??= []).add(s);
    }
    return out;
  }

  static Stroke? decodeRow(Annotation r) {
    try {
      if (r.type < 0 || r.type >= StrokeType.values.length) {
        throw FormatException('Unknown stroke type ${r.type}');
      }
      return Stroke(
        id: r.id,
        type: StrokeType.values[r.type],
        color: r.color,
        width: r.strokeWidth,
        points: StrokeCodec.decode(r.pointsData),
        createdAt: r.createdAt,
        updatedAt: r.updatedAt,
        seq: r.seq,
      );
    } on FormatException catch (e) {
      debugPrint('Skipping corrupt annotation ${r.id}: $e');
      return null;
    }
  }

  Future<void> write(List<PendingStroke> upserts, List<String> deleteIds) {
    return _db.applyAnnotationChanges(
      upserts: [
        for (final u in upserts)
          AnnotationsCompanion.insert(
            id: u.stroke.id,
            documentId: u.key.doc,
            pageIndex: u.key.page,
            type: u.stroke.type.index,
            color: u.stroke.color,
            strokeWidth: u.stroke.width,
            seq: u.stroke.seq,
            createdAt: u.stroke.createdAt,
            updatedAt: u.stroke.updatedAt,
            pointsData: StrokeCodec.encode(u.stroke.points),
          ),
      ],
      deleteIds: deleteIds,
    );
  }
}

class PendingStroke {
  const PendingStroke(this.key, this.stroke);
  final PageKey key;
  final Stroke stroke;
}

/// Collects stroke changes and writes them to storage in batches, so pointer
/// handling never waits on SQLite. Only *completed* edits are enqueued
/// (finished stroke, finished eraser drag, finished lasso move); changes to
/// the same stroke id are coalesced, and each flush is one transaction.
class AnnotationWriteBehind {
  AnnotationWriteBehind(
    this._repo, {
    this.delay = const Duration(milliseconds: 400),
  });

  final AnnotationRepository _repo;
  final Duration delay;

  // id -> pending upsert, or null for a pending delete.
  final Map<String, PendingStroke?> _pending = {};
  Timer? _timer;
  Future<void> _inFlight = Future.value();

  bool get hasPending => _pending.isNotEmpty;
  int get pendingCount => _pending.length;

  void enqueue(PageKey key, StrokeChange change) {
    if (change.upserts.isEmpty && change.deleteIds.isEmpty) return;
    for (final s in change.upserts) {
      _pending[s.id] = PendingStroke(key, s);
    }
    for (final id in change.deleteIds) {
      _pending[id] = null;
    }
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(flush()));
  }

  /// Writes everything queued so far. Safe to call at any time (app pause,
  /// page change, leaving the reader, tests); flushes are serialised.
  Future<void> flush() {
    _timer?.cancel();
    if (_pending.isEmpty) return _inFlight;
    final upserts = <PendingStroke>[];
    final deletes = <String>[];
    _pending.forEach((id, v) {
      if (v == null) {
        deletes.add(id);
      } else {
        upserts.add(v);
      }
    });
    _pending.clear();
    _inFlight = _inFlight.then((_) => _repo.write(upserts, deletes)).catchError(
      (Object e, StackTrace st) {
        // Put the work back (unless superseded meanwhile) so the next flush
        // retries it.
        for (final u in upserts) {
          _pending.putIfAbsent(u.stroke.id, () => u);
        }
        for (final id in deletes) {
          _pending.putIfAbsent(id, () => null);
        }
        debugPrint('Annotation write failed: $e');
      },
    );
    return _inFlight;
  }

  void dispose() => _timer?.cancel();
}
