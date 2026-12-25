import 'dart:async';

import 'package:firebase_core/firebase_core.dart'
    show Firebase, FirebaseException;
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqlite3/common.dart' show SqliteException;

/// Where reports go.
abstract interface class CrashSink {
  Future<void> setEnabled(bool enabled);
  Future<void> record(String what, StackTrace? stack, {required String where});
}

/// Firebase Crashlytics. It is off in the manifest, so that nothing is
/// collected before the user's choice is known.
class FirebaseCrashSink implements CrashSink {
  const FirebaseCrashSink();

  @override
  Future<void> setEnabled(bool enabled) async {
    if (Firebase.apps.isEmpty) return;
    final crashlytics = FirebaseCrashlytics.instance;
    // Crashes are also noted while it is off, and would be sent later.
    if (!enabled || !crashlytics.isCrashlyticsCollectionEnabled) {
      await crashlytics.deleteUnsentReports();
    }
    await crashlytics.setCrashlyticsCollectionEnabled(enabled);
  }

  @override
  Future<void> record(
    String what,
    StackTrace? stack, {
    required String where,
  }) async {
    if (Firebase.apps.isEmpty) return;
    await FirebaseCrashlytics.instance.recordError(
      what,
      stack,
      reason: where,
      printDetails: false,
    );
  }
}

/// Reports errors nobody caught, if the user allows it.
///
/// Only the kind of error and the place in the code are passed on. The
/// message is not: it can quote a note, a saved word or a file's name.
class CrashReports {
  CrashReports(this._sink);
  final CrashSink? _sink;
  bool _enabled = false;

  /// Reported since the start; an error in a build comes back every frame.
  final _seen = <String>{};
  static const _most = 20;

  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled && _sink != null;
    try {
      await _sink?.setEnabled(enabled);
    } catch (e) {
      debugPrint('Crash reports not switched: $e');
    }
  }

  /// Catches what reaches Flutter or the engine from here on.
  void listen() {
    final before = FlutterError.onError;
    FlutterError.onError = (details) {
      before?.call(details);
      if (details.silent) return;
      record(details.exception, details.stack, where: details.library ?? '');
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      debugPrint('Uncaught: $error\n$stack');
      record(error, stack, where: 'uncaught');
      return true;
    };
  }

  void record(Object error, StackTrace? stack, {required String where}) {
    if (!_enabled || _seen.length >= _most) return;
    final what = describeError(error);
    final frame = '$stack'.split('\n').first;
    if (!_seen.add('$what $frame')) return;
    unawaited(_send(what, stack, where));
  }

  Future<void> _send(String what, StackTrace? stack, String where) async {
    try {
      await _sink!.record(what, stack, where: where);
    } catch (e) {
      debugPrint('Crash report not made: $e'); // must not cause another
    }
  }
}

/// The kind of [error], with its code where it has one, without its message.
String describeError(Object error) => switch (error) {
  SqliteException(:final extendedResultCode) =>
    'SqliteException($extendedResultCode)',
  PlatformException(:final code) => 'PlatformException(${_code(code)})',
  FirebaseException(:final plugin, :final code) =>
    'FirebaseException($plugin/${_code(code)})',
  _ => '${error.runtimeType}',
};

/// Codes are short names; anything else may be a message in the wrong place.
String _code(String code) =>
    RegExp(r'^[\w./-]{1,40}$').hasMatch(code) ? code : '?';

/// Does nothing unless main() provides the real one.
final crashReportsProvider = Provider<CrashReports>(
  (ref) => CrashReports(null),
);
