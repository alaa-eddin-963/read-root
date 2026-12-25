import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/crash/crash_reports.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/features/settings/presentation/settings_screen.dart';
import 'package:read_root/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

class FakeSink implements CrashSink {
  final sent = <({String what, String where})>[];
  final switched = <bool>[];
  bool fails = false;

  @override
  Future<void> setEnabled(bool enabled) async => switched.add(enabled);

  @override
  Future<void> record(
    String what,
    StackTrace? stack, {
    required String where,
  }) async {
    if (fails) throw StateError('no');
    sent.add((what: what, where: where));
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeSink sink;
  late CrashReports crashes;
  setUp(() {
    sink = FakeSink();
    crashes = CrashReports(sink);
  });

  test('what the user wrote is never part of a report', () async {
    await crashes.setEnabled(true);
    final db = sqlite3.openInMemory()
      ..execute('CREATE TABLE n (t TEXT UNIQUE)');
    addTearDown(db.close);
    final errors = <Object>[
      const FormatException('my secret note', 'my secret note'),
      StateError('my secret note'),
      PlatformException(code: 'failed', message: 'my secret note'),
      PlatformException(code: 'my secret note'),
    ];
    try {
      db
        ..execute('INSERT INTO n VALUES (?)', ['my secret note'])
        ..execute('INSERT INTO n VALUES (?)', ['my secret note']);
    } catch (e) {
      expect('$e', contains('secret'), reason: 'why messages are left out');
      errors.add(e);
    }
    for (final e in errors) {
      crashes.record(e, StackTrace.current, where: 'test');
    }
    expect(sink.sent.map((s) => s.what), [
      'FormatException',
      'StateError',
      'PlatformException(failed)',
      'PlatformException(?)',
      'SqliteException(2067)',
    ]);
  });

  test('nothing is sent while it is off, or without a sink', () async {
    crashes.record(StateError('a'), null, where: '');
    await crashes.setEnabled(true);
    crashes.record(StateError('b'), null, where: '');
    await crashes.setEnabled(false);
    crashes.record(ArgumentError('c'), null, where: '');
    expect(sink.sent, hasLength(1));
    expect(sink.switched, [true, false]);

    final none = CrashReports(null);
    await none.setEnabled(true);
    none.record(StateError('d'), null, where: '');
  });

  test('an error that keeps coming is sent once; there is a limit; a failing '
      'sink causes no further error', () async {
    await crashes.setEnabled(true);
    final stack = StackTrace.current;
    for (var i = 0; i < 50; i++) {
      crashes.record(StateError('x'), stack, where: '');
    }
    expect(sink.sent, hasLength(1));
    for (var i = 0; i < 50; i++) {
      crashes.record(
        StateError('x'),
        StackTrace.fromString('#0 f$i'),
        where: '',
      );
    }
    expect(sink.sent, hasLength(20));

    sink.fails = true;
    final other = CrashReports(sink);
    await other.setEnabled(true);
    other.record(StateError('y'), null, where: '');
    await Future<void>.delayed(Duration.zero);
  });

  test(
    "Flutter's and other uncaught errors are caught, and still shown",
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final flutter = FlutterError.onError;
      final platform = PlatformDispatcher.instance.onError;
      final shown = <Object>[];
      FlutterError.onError = (d) => shown.add(d.exception);
      try {
        await crashes.setEnabled(true);
        crashes.listen();
        FlutterError.onError!(
          FlutterErrorDetails(
            exception: StateError('a'),
            library: 'widgets library',
          ),
        );
        FlutterError.onError!(
          FlutterErrorDetails(exception: ArgumentError('b'), silent: true),
        );
        final handled = PlatformDispatcher.instance.onError!(
          UnsupportedError('c'),
          StackTrace.empty,
        );
        expect(handled, isTrue);
        expect(shown, hasLength(2));
        expect(sink.sent, [
          (what: 'StateError', where: 'widgets library'),
          (what: 'UnsupportedError', where: 'uncaught'),
        ]);
      } finally {
        FlutterError.onError = flutter;
        PlatformDispatcher.instance.onError = platform;
      }
    },
  );

  testWidgets('on by default; the switch in Settings stops it at once and is '
      'kept', (tester) async {
    tester.view.physicalSize = const Size(1280, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'language': AppLanguage.en.index});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dir = Directory.systemTemp.createTempSync('crash');
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(crashReportsAllowed(prefs), isTrue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
          appStorageProvider.overrideWithValue(AppStorage(dir)),
          crashReportsProvider.overrideWithValue(crashes),
        ],
        child: const ReadRootApp(home: SettingsScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Send crash reports'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(sink.switched, [false]);
    expect(crashReportsAllowed(prefs), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
