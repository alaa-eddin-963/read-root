import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../backup/data/account_service.dart';
import '../../settings/data/app_settings.dart';
import 'friends_providers.dart';
import 'friends_store.dart';

/// Push notifications for nudges.
///
/// A nudge is a Firestore document (`nudges/{from_to}`). The `pushNudge`
/// Cloud Function (functions/index.js) sees it written and sends a
/// notification to every device registered under the recipient's profile.
/// Android shows it when the app is in the background or closed; while the
/// app is open the live nudges stream shows the in-app message instead, so
/// nothing is shown twice.

/// The device side of Firebase Cloud Messaging, behind an interface so
/// tests (and builds without Firebase) need no platform channel.
abstract interface class PushMessaging {
  /// Whether notifications may be shown. [ask] shows the system prompt
  /// (Android 13+) unless the reader has already answered it for good.
  Future<bool> permitted({required bool ask});

  /// This install's push token, or null if there is none (offline).
  Future<String?> token();
  Stream<String> tokenRefreshes();

  /// Invalidates the token: pushes to it fail from now on.
  Future<void> deleteToken();

  /// The app was launched by tapping a nudge notification.
  Future<bool> launchedFromNudge();

  /// Taps on a nudge notification that brought the app back.
  Stream<void> nudgeTaps();
}

/// Uses FCM registration tokens. firebase_messaging 17 deprecates them in
/// favour of Firebase Installation IDs (register() / onRegistered), but
/// tokens still work with FCM and firebase-admin, and getToken() answers
/// every time, where onRegistered is an event that may not fire again on a
/// later launch. Move to FIDs once that is confirmed on a device (the
/// function would send with `fid` instead of `token`).
// ignore_for_file: deprecated_member_use
class FirebasePushMessaging implements PushMessaging {
  bool get _available {
    try {
      return Firebase.apps.isNotEmpty;
    } on Object {
      return false; // tests and builds without Firebase
    }
  }

  FirebaseMessaging get _fm => FirebaseMessaging.instance;

  static bool _isNudge(RemoteMessage? m) => m?.data['type'] == 'nudge';

  @override
  Future<bool> permitted({required bool ask}) async {
    if (!_available) return false;
    final s = ask
        ? await _fm.requestPermission()
        : await _fm.getNotificationSettings();
    return s.authorizationStatus == AuthorizationStatus.authorized ||
        s.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> token() async => _available ? _fm.getToken() : null;

  @override
  Stream<String> tokenRefreshes() =>
      _available ? _fm.onTokenRefresh : const Stream.empty();

  @override
  Future<void> deleteToken() async {
    if (_available) await _fm.deleteToken();
  }

  @override
  Future<bool> launchedFromNudge() async =>
      _available && _isNudge(await _fm.getInitialMessage());

  @override
  Stream<void> nudgeTaps() => _available
      ? FirebaseMessaging.onMessageOpenedApp.where(_isNudge)
      : const Stream.empty();
}

final pushMessagingProvider = Provider<PushMessaging>(
  (ref) => FirebasePushMessaging(),
);

/// Keeps this device registered for nudge notifications while the reader
/// is signed in, has set up friends and has notifications on; removes it
/// otherwise.
final nudgePushProvider = Provider<NudgePush>((ref) {
  final p = NudgePush(ref);
  ref.listen(accountProvider, (_, _) => p.sync());
  ref.listen(friendsProfileProvider, (_, _) => p.sync());
  final sub = ref
      .read(pushMessagingProvider)
      .tokenRefreshes()
      .listen((_) => p.sync());
  ref.onDispose(sub.cancel);
  return p;
});

class NudgePush {
  NudgePush(this._ref);
  final Ref _ref;

  PushMessaging get _push => _ref.read(pushMessagingProvider);
  FriendsStore get _store => _ref.read(friendsStoreProvider);

  /// What this device last wrote this session, so an unchanged state
  /// costs no write. Null after a failure, so the next sync retries.
  String? _done;

  /// The token registered this session, removed when it changes.
  ({String uid, String token})? _registered;

  Future<void> _queue = Future.value();

  /// Registers or removes this device to match the current state. [ask]
  /// shows the permission prompt; only do that where the reader can see
  /// why (the Friends screen, turning notifications on).
  Future<void> sync({bool ask = false}) => _enqueue(() => _sync(ask));

  /// Signing out: stop pushes to this device for the account that is
  /// leaving. Must run while still signed in (the rules need the uid).
  Future<void> beforeSignOut() => _enqueue(() async {
    final uid = _ref.read(accountServiceProvider).current?.uid;
    final token = _registered?.token;
    if (uid != null && token != null) {
      try {
        await _store.unregisterDevice(uid, token);
      } on FriendsException catch (e) {
        debugPrint('Push device not removed: $e');
      }
    }
    // Even if the document stays (offline), the token is dead: the
    // function removes it the first time a push to it fails.
    try {
      await _push.deleteToken();
    } on Object catch (e) {
      debugPrint('Push token not deleted: $e');
    }
    _registered = null;
    _done = null;
  });

  Future<void> _enqueue(Future<void> Function() body) =>
      _queue = _queue.then((_) => body()).catchError((Object e) {
        _done = null;
        debugPrint('Nudge notifications not updated: $e');
      });

  Future<void> _sync(bool ask) async {
    final uid = _ref.read(accountServiceProvider).current?.uid;
    final profile = _ref.read(friendsProfileProvider).value;
    if (uid == null || profile == null) {
      // Signed out (beforeSignOut cleaned up) or friends not set up.
      _registered = null;
      _done = null;
      return;
    }
    if (_registered != null && _registered!.uid != uid) _registered = null;

    if (!profile.notify) {
      if (_done == 'off:$uid') return;
      // Also covers a token registered in an earlier session.
      final token = _registered?.token ?? await _push.token();
      if (token != null) await _store.unregisterDevice(uid, token);
      _registered = null;
      _done = 'off:$uid';
      return;
    }

    if (!await _push.permitted(ask: ask)) return;
    final token = await _push.token();
    if (token == null) return;
    final lang = _language();
    final key = '$uid|$token|$lang';
    if (_done == key) return;
    await _store.registerDevice(uid, token, lang);
    final old = _registered;
    if (old != null && old.token != token) {
      await _store.unregisterDevice(uid, old.token);
    }
    _registered = (uid: uid, token: token);
    _done = key;
  }

  /// The app's language, which the notification text is written in.
  String _language() => switch (_ref.read(settingsProvider).language) {
    AppLanguage.ar => 'ar',
    AppLanguage.en => 'en',
    AppLanguage.system =>
      PlatformDispatcher.instance.locale.languageCode == 'ar' ? 'ar' : 'en',
  };
}
