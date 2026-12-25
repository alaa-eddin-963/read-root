import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../settings/data/app_settings.dart';
import 'account_service.dart';
import 'backup_service.dart';
import 'cloud_backup_store.dart';

/// Keeps this device's data backed up to the signed-in user's cloud copy.
///
/// A device uploads only once it is *linked* to the account: after its first
/// backup, after restoring the cloud copy, or when the user chose to replace
/// the cloud copy. A new device signing in must never overwrite the user's
/// cloud backup with its empty library before they had the chance to
/// restore it.
///
/// Several devices can be linked to one account. A device only replaces the
/// cloud copy it last uploaded or restored itself; if another device has
/// saved a different one since, uploading stops ([hasConflict]) until the
/// user chooses which data to keep.
class CloudSync {
  CloudSync(this._ref);
  final Ref _ref;

  // Device-local settings (kLocalPrefsPrefix): not part of any backup.
  static const _linkedKey = 'cloud.linkedUid';
  static const _hashKey = 'cloud.lastHash';
  static const _atKey = 'cloud.lastAt';
  static const _autoKey = 'cloud.auto';
  static const _conflictKey = 'cloud.conflict';

  /// Hash of an upload that was started but not confirmed (the app may be
  /// killed, or the connection lost, just after the cloud accepted it).
  static const _pendingKey = 'cloud.pendingHash';

  /// Automatic backups run at most this often.
  static const minInterval = Duration(minutes: 5);

  bool _running = false;
  DateTime _lastAttempt = DateTime(0);

  SharedPreferences get _prefs => _ref.read(sharedPrefsProvider);
  AccountService get _accounts => _ref.read(accountServiceProvider);
  CloudBackupStore get _store => _ref.read(cloudBackupStoreProvider);
  BackupService get _backups => _ref.read(backupServiceProvider);

  bool get autoBackup => _prefs.getBool(_autoKey) ?? true;
  Future<void> setAutoBackup(bool on) => _prefs.setBool(_autoKey, on);

  DateTime? get lastBackupAt {
    final ms = _prefs.getInt(_atKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  bool isLinked(Account a) => _prefs.getString(_linkedKey) == a.uid;

  /// Another device replaced the cloud copy; backups wait for the user.
  bool get hasConflict => _prefs.getBool(_conflictKey) ?? false;

  Future<CloudBackupInfo?> cloudInfo(Account a) => _store.info(a.uid);

  /// Uses this device's data for [a]: links it and uploads right away.
  /// [replaceCloud]: the user chose to replace the account's cloud copy.
  Future<void> linkAndBackup(Account a, {bool replaceCloud = false}) async {
    await _prefs.setString(_linkedKey, a.uid);
    await backupNow(force: true, replaceCloud: replaceCloud);
  }

  /// Forgets the link (signing out): this device stops uploading.
  Future<void> unlink() async {
    for (final k in [_linkedKey, _hashKey, _atKey, _pendingKey, _conflictKey]) {
      await _prefs.remove(k);
    }
  }

  /// Uploads this device's data unless nothing changed since the last
  /// upload ([force] uploads anyway). Returns whether it uploaded. Throws
  /// [CloudBackupException] on network or permission errors, and
  /// [CloudConflictException] when another device has replaced the cloud
  /// copy, unless the user agreed to that ([replaceCloud]).
  Future<bool> backupNow({
    bool force = false,
    bool replaceCloud = false,
  }) async {
    final a = _accounts.current;
    if (a == null || !isLinked(a) || _running) return false;
    _running = true;
    _lastAttempt = DateTime.now();
    BackupArchive? archive;
    try {
      archive = await _backups.create(includePdfs: false);
      if (!force && archive.contentHash == _prefs.getString(_hashKey)) {
        return false;
      }
      final cloud = await _store.info(a.uid);
      if (cloud != null && !replaceCloud) {
        final ours = {
          _prefs.getString(_hashKey),
          _prefs.getString(_pendingKey),
          archive.contentHash,
        };
        if (!ours.contains(cloud.contentHash)) {
          throw const CloudConflictException();
        }
        // Remembered before the pending hash is replaced below.
        await _prefs.setString(_hashKey, cloud.contentHash);
      }
      await _prefs.setString(_pendingKey, archive.contentHash);
      await _store.upload(
        a.uid,
        await archive.file.readAsBytes(),
        archive.contentHash,
        replacing: cloud?.contentHash,
      );
      await _prefs.setString(_hashKey, archive.contentHash);
      await _prefs.setInt(_atKey, DateTime.now().millisecondsSinceEpoch);
      await _prefs.remove(_pendingKey);
      await _prefs.remove(_conflictKey);
      return true;
    } on CloudConflictException {
      await _prefs.setBool(_conflictKey, true);
      rethrow;
    } finally {
      _running = false;
      if (archive != null && await archive.file.exists()) {
        await archive.file.delete();
      }
    }
  }

  /// Automatic backup (the app went to the background): silent, throttled,
  /// only when enabled and linked.
  Future<void> maybeBackup() async {
    if (!autoBackup || _accounts.current == null) return;
    if (DateTime.now().difference(_lastAttempt) < minInterval) return;
    try {
      await backupNow();
    } on Object catch (e) {
      debugPrint('Automatic cloud backup failed: $e');
    }
  }

  /// Downloads [a]'s cloud backup to a local file, for restoring.
  Future<File> download(Account a) async =>
      _backups.saveDownloaded(await _store.download(a.uid));

  /// After restoring [a]'s cloud backup: link this device to it, and remember
  /// that the cloud already holds this data.
  static Future<void> markRestored(
    SharedPreferences prefs,
    Account a,
    String cloudHash,
  ) async {
    await prefs.setString(_linkedKey, a.uid);
    await prefs.setString(_hashKey, cloudHash);
    await prefs.setInt(_atKey, DateTime.now().millisecondsSinceEpoch);
    await prefs.remove(_pendingKey);
    await prefs.remove(_conflictKey);
  }

  /// Deletes [a]'s cloud backup and this device's link to it.
  Future<void> deleteCloudData(Account a) async {
    await _store.deleteAll(a.uid);
    await unlink();
  }
}

final cloudSyncProvider = Provider<CloudSync>(CloudSync.new);
