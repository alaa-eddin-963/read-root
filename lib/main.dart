import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/app_restart.dart';
import 'core/crash/crash_reports.dart';
import 'core/l10n/l10n.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/app_storage.dart';
import 'features/annotation/data/annotation_providers.dart';
import 'features/backup/data/backup_service.dart';
import 'features/backup/data/cloud_sync.dart';
import 'features/backup/presentation/account_screen.dart';
import 'features/friends/data/friends_providers.dart';
import 'features/friends/data/nudge_push.dart';
import 'features/friends/domain/friend_summary.dart';
import 'features/friends/presentation/friends_screen.dart';
import 'features/library/data/incoming_pdfs.dart';
import 'features/library/presentation/import_flow.dart';
import 'features/library/presentation/library_screen.dart';
import 'features/reader/presentation/reader_screen.dart';
import 'features/reminder/data/daily_reminder.dart';
import 'features/settings/data/app_settings.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Page bitmaps live in the reader's own budgeted cache; the shared image
  // cache only holds small things (library thumbnails, logo).
  PaintingBinding.instance.imageCache
    ..maximumSize = 120
    ..maximumSizeBytes = 48 << 20;
  await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  final prefs = await SharedPreferences.getInstance();
  await pdfrxFlutterInitialize();
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } on Object catch (e) {
    // The app works fully offline; only accounts and cloud backup need it.
    debugPrint('Firebase unavailable: $e');
  }
  final crashes = CrashReports(
    // Not from debug and test builds.
    kReleaseMode ? const FirebaseCrashSink() : null,
  )..listen();
  await crashes.setEnabled(crashReportsAllowed(prefs));
  final storage = AppStorage(await getApplicationDocumentsDirectory());
  await storage.ensureDirs();
  await storage.cleanIncoming();
  runApp(
    AppRestart(
      child: ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          appStorageProvider.overrideWithValue(storage),
          crashReportsProvider.overrideWithValue(crashes),
        ],
        child: const ReadRootApp(),
      ),
    ),
  );
}

class ReadRootApp extends ConsumerStatefulWidget {
  const ReadRootApp({super.key, this.home});

  /// Overridable for tests.
  final Widget? home;

  @override
  ConsumerState<ReadRootApp> createState() => _ReadRootAppState();
}

class _ReadRootAppState extends ConsumerState<ReadRootApp> {
  late final AppLifecycleListener _lifecycle;
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _navigator = GlobalKey<NavigatorState>();

  /// Nudges already announced this session (each sending once).
  final _announced = <String>{};

  StreamSubscription<void>? _nudgeTaps;
  StreamSubscription<void>? _pdfArrivals;
  bool _receivingPdfs = false;
  bool _morePdfs = false;

  /// The paused cloud backup was already announced this session.
  bool _conflictAnnounced = false;

  @override
  void initState() {
    super.initState();
    // Make sure no finished stroke is lost if Android kills the app while
    // it is in the background.
    void flush() => ref.read(annotationWriteBehindProvider).flush();
    // Leaving the app is also when the cloud backup runs (if signed in,
    // enabled and something changed).
    void leave() {
      flush();
      _planReminder();
      ref.read(cloudSyncProvider).maybeBackup().then((_) {
        // It can finish after the user is already back.
        if (mounted &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) {
          _reportConflict();
        }
      });
      ref.read(friendsPublisherProvider).flush();
    }

    // Keeps the summary friends see up to date while the app runs. Listened
    // to, not just read: a provider nobody listens to is paused, and so
    // are the changes it follows.
    ref.listenManual(friendsPublisherProvider, (_, _) {});
    ref.listenManual(
      nudgesProvider,
      (_, next) => _announceNudges(next.value ?? const []),
    );
    // Registers this device for nudge notifications (and keeps the
    // notification language in step with the app's).
    ref.listenManual(nudgePushProvider, (_, _) {});
    ref.listenManual(
      settingsProvider.select((s) => s.language),
      (_, _) => ref.read(nudgePushProvider).sync(),
    );
    ref.listenManual(
      settingsProvider.select(
        (s) => (s.reminder, s.reminderMinutes, s.goalPages, s.language),
      ),
      // After the frame, so a new language is already in use.
      (_, _) =>
          WidgetsBinding.instance.addPostFrameCallback((_) => _planReminder()),
    );
    ref.listenManual(
      settingsProvider.select((s) => s.crashReports),
      (_, allowed) => ref.read(crashReportsProvider).setEnabled(allowed),
    );
    final push = ref.read(pushMessagingProvider);
    _nudgeTaps = push.nudgeTaps().listen((_) => _openFriends());
    push.launchedFromNudge().then((yes) {
      if (yes) _openFriends();
    }, onError: (Object e) => debugPrint('Launch message unavailable: $e'));

    _lifecycle = AppLifecycleListener(
      onInactive: flush,
      onHide: leave,
      onPause: flush,
      onDetach: flush,
      onResume: _reportConflict,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reportRestore();
      _reportConflict();
      _receivePdfs(); // the app was started with a PDF
      _planReminder();
    });
    _pdfArrivals = ref
        .read(incomingPdfsProvider)
        .arrivals
        .listen((_) => _receivePdfs());
  }

  /// The reminder's texts are written ahead, so they are renewed whenever
  /// the app is left with something read or reviewed.
  void _planReminder() {
    final ctx = mounted ? _navigator.currentContext : null;
    if (ctx != null) ref.read(dailyReminderProvider).sync(ctx);
  }

  /// Imports the PDFs other apps handed over ("Open with", "Share"). A
  /// single one opens right away.
  Future<void> _receivePdfs() async {
    _morePdfs = true;
    if (_receivingPdfs) return; // the loop below picks them up
    _receivingPdfs = true;
    try {
      while (_morePdfs && mounted) {
        final ctx = _navigator.currentContext;
        if (ctx == null) return;
        _morePdfs = false;
        final files = await ref.read(incomingPdfsProvider).take();
        if (files.isEmpty) continue;
        if (!ctx.mounted) return;
        await importPdfs(ctx, ref, files, openNew: true, onOpen: _openBook);
      }
    } finally {
      _receivingPdfs = false;
    }
  }

  void _openBook(int id) {
    final nav = _navigator.currentState;
    if (nav == null) return;
    // Leave the current book and pages, so readers don't pile up. An open
    // sheet or dialog may hold unsaved text: then open on top of it.
    Route<void>? top;
    nav.popUntil((r) {
      top = r;
      return true;
    });
    if (top is! PopupRoute) nav.popUntil((r) => r.isFirst);
    nav.push(
      MaterialPageRoute<void>(builder: (_) => ReaderScreen(documentId: id)),
    );
  }

  /// Automatic backups run silently, so say when they are paused because
  /// another device replaced the cloud copy.
  void _reportConflict() {
    if (!ref.read(cloudSyncProvider).hasConflict) {
      _conflictAnnounced = false;
      return;
    }
    final messenger = _messenger.currentState;
    if (_conflictAnnounced || messenger == null) return;
    _conflictAnnounced = true;
    final ctx = messenger.context;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          ctx.t(
            'توقف النسخ السحابي: حفظ جهاز آخر نسخة مختلفة.',
            'Cloud backup is paused: another device saved a different backup.',
          ),
        ),
        duration: const Duration(seconds: 10),
        action: SnackBarAction(
          label: ctx.t('اختيار', 'Choose'),
          onPressed: () => _navigator.currentState?.push(
            MaterialPageRoute<void>(builder: (_) => const AccountScreen()),
          ),
        ),
      ),
    );
  }

  /// After a restore the app restarts; say how it went.
  void _reportRestore() {
    final ok = restoreOutcome.value;
    final messenger = _messenger.currentState;
    if (ok == null || messenger == null) return;
    restoreOutcome.value = null;
    final ctx = messenger.context;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? ctx.t('اكتملت الاستعادة.', 'Restore complete.')
              : ctx.t(
                  'تعذّرت الاستعادة. بقيت بياناتك كما كانت.',
                  'The restore failed. Your data was left as it was.',
                ),
        ),
      ),
    );
  }

  /// A friend's nudge arrived (or was waiting when the app opened).
  void _announceNudges(List<Nudge> nudges) {
    final fresh = [
      for (final n in nudges)
        if (!n.seen && n.sentAt != null && _announced.add(n.key)) n,
    ];
    final messenger = _messenger.currentState;
    if (fresh.isEmpty || messenger == null) return;
    final ctx = messenger.context;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          fresh.length == 1
              ? nudgeMessage(ctx, fresh.single)
              : ctx.t(
                  'لديك ${fresh.length} رسائل من أصدقائك.',
                  'You have ${fresh.length} messages from your friends.',
                ),
        ),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: ctx.t('عرض', 'View'),
          onPressed: _openFriends,
        ),
      ),
    );
  }

  /// A nudge notification was tapped, or "View" on the in-app message.
  void _openFriends() {
    final nav = _navigator.currentState;
    if (nav == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openFriends());
      return;
    }
    // The tap already said it: no in-app message for the same nudges.
    for (final n in ref.read(unseenNudgesProvider)) {
      _announced.add(n.key);
    }
    _messenger.currentState?.hideCurrentSnackBar();
    nav.push(MaterialPageRoute<void>(builder: (_) => const FriendsScreen()));
  }

  @override
  void dispose() {
    _nudgeTaps?.cancel();
    _pdfArrivals?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));
    final language = ref.watch(settingsProvider.select((s) => s.language));
    return MaterialApp(
      title: 'ReadRoot',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messenger,
      navigatorKey: _navigator,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      locale: language == AppLanguage.system ? null : Locale(language.name),
      supportedLocales: const [Locale('ar'), Locale('en')],
      // Device language: Arabic for any Arabic locale, English otherwise.
      localeResolutionCallback: (device, _) => device?.languageCode == 'ar'
          ? const Locale('ar')
          : const Locale('en'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: widget.home ?? const LibraryScreen(),
    );
  }
}
