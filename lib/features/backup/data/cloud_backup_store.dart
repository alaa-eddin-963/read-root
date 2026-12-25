import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/backup_archive.dart';

/// The cloud copy of a user's backup.
class CloudBackupInfo {
  const CloudBackupInfo({
    required this.createdAt,
    required this.size,
    required this.contentHash,
  });
  final DateTime? createdAt;
  final int size;
  final String contentHash;
}

class CloudBackupException implements Exception {
  const CloudBackupException(this.reason);
  final Object reason;
  @override
  String toString() => 'CloudBackupException($reason)';
}

/// The cloud copy is not the one this device last saw: another device
/// uploaded in between. Nothing was replaced.
class CloudConflictException extends CloudBackupException {
  const CloudConflictException() : super('changed by another device');
}

/// One backup file per user in the cloud (no PDFs).
abstract interface class CloudBackupStore {
  Future<CloudBackupInfo?> info(String uid);

  /// Replaces the cloud copy whose content hash is [replacing] (null: there
  /// is none yet). Throws [CloudConflictException], leaving the cloud copy
  /// alone, if it is a different one by the time the upload finishes.
  Future<void> upload(
    String uid,
    Uint8List data,
    String contentHash, {
    required String? replacing,
  });
  Future<Uint8List> download(String uid);
  Future<void> deleteAll(String uid);
}

/// Firestore layout (works on the free Spark plan: documents hold ≤ 1 MiB,
/// so the file is split):
///
///     users/{uid}/backup/current        {generation, chunks, size, hash, createdAt}
///     users/{uid}/chunks/{gen}_{i}      {data: bytes}
///
/// A new backup writes its chunks under a new generation first and only
/// then points `current` at it, so an interrupted upload never damages the
/// previous backup. `current` is changed in a transaction that checks it
/// still is the backup being replaced, so two devices uploading at once
/// cannot overwrite each other. Old chunks are deleted afterwards.
class FirestoreBackupStore implements CloudBackupStore {
  FirestoreBackupStore([FirebaseFirestore? db]) : _db = db;
  final FirebaseFirestore? _db;

  /// Below the 1 MiB document limit, leaving room for the field name.
  static const chunkSize = 900 * 1024;

  FirebaseFirestore get _fs => _db ?? FirebaseFirestore.instance;
  DocumentReference<Map<String, dynamic>> _current(String uid) =>
      _fs.doc('users/$uid/backup/current');
  DocumentReference<Map<String, dynamic>> _chunk(
    String uid,
    String gen,
    int i,
  ) => _fs.doc('users/$uid/chunks/${gen}_$i');

  @override
  Future<CloudBackupInfo?> info(String uid) => _guard(() async {
    final snap = await _current(
      uid,
    ).get(const GetOptions(source: Source.server));
    final d = snap.data();
    if (d == null) return null;
    return CloudBackupInfo(
      createdAt: (d['createdAt'] as Timestamp?)?.toDate(),
      size: (d['size'] as num?)?.toInt() ?? 0,
      contentHash: d['hash'] as String? ?? '',
    );
  });

  @override
  Future<void> upload(
    String uid,
    Uint8List data,
    String contentHash, {
    required String? replacing,
  }) => _guard(() async {
    final gen = DateTime.now().microsecondsSinceEpoch.toString();
    final chunks = splitChunks(data, chunkSize);
    for (var i = 0; i < chunks.length; i++) {
      await _chunk(uid, gen, i).set({'data': Blob(chunks[i])});
    }
    final meta = {'generation': gen, 'chunks': chunks.length};
    final (replaced, old) = await _fs.runTransaction((tx) async {
      final old = (await tx.get(_current(uid))).data();
      final hash = old == null ? null : old['hash'] as String? ?? '';
      if (hash != replacing) return (false, old);
      tx.set(_current(uid), {
        ...meta,
        'size': data.length,
        'hash': contentHash,
        'createdAt': FieldValue.serverTimestamp(),
      });
      return (true, old);
    });
    if (!replaced) {
      await _deleteChunks(uid, meta);
      throw const CloudConflictException();
    }
    if (old != null) await _deleteChunks(uid, old);
  });

  @override
  Future<Uint8List> download(String uid) => _guard(() async {
    final d = (await _current(
      uid,
    ).get(const GetOptions(source: Source.server))).data();
    if (d == null) throw const CloudBackupException('no backup');
    final gen = d['generation'] as String;
    final n = (d['chunks'] as num).toInt();
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < n; i++) {
      final c = (await _chunk(
        uid,
        gen,
        i,
      ).get(const GetOptions(source: Source.server))).data();
      final bytes = c?['data'];
      if (bytes is! Blob) throw CloudBackupException('chunk $i missing');
      out.add(bytes.bytes);
    }
    final data = out.takeBytes();
    if (data.length != (d['size'] as num).toInt()) {
      throw const CloudBackupException('size mismatch');
    }
    return data;
  });

  @override
  Future<void> deleteAll(String uid) => _guard(() async {
    final d = (await _current(uid).get()).data();
    if (d != null) await _deleteChunks(uid, d);
    // Chunks left behind by interrupted uploads.
    final rest = await _fs.collection('users/$uid/chunks').get();
    for (final doc in rest.docs) {
      await doc.reference.delete();
    }
    await _current(uid).delete();
  });

  Future<void> _deleteChunks(String uid, Map<String, dynamic> meta) async {
    final gen = meta['generation'] as String?;
    final n = (meta['chunks'] as num?)?.toInt() ?? 0;
    if (gen == null) return;
    for (var i = 0; i < n; i++) {
      try {
        await _chunk(uid, gen, i).delete();
      } on FirebaseException catch (e) {
        debugPrint('Could not delete old backup chunk: $e');
      }
    }
  }

  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on CloudBackupException {
      rethrow;
    } on FirebaseException catch (e) {
      throw CloudBackupException(e);
    }
  }
}

final cloudBackupStoreProvider = Provider<CloudBackupStore>(
  (ref) => FirestoreBackupStore(),
);
