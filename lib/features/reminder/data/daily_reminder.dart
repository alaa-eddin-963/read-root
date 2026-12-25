import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../../reading_progress/domain/reading_day.dart';
import '../../settings/data/app_settings.dart';
import '../../study/data/study_repository.dart';
import '../../vocabulary/data/vocabulary_repository.dart';
import '../domain/reminder_plan.dart';

typedef ReminderMessage = ({String day, String title, String body});

/// The device side of the reminder (DailyReminder.kt).
abstract interface class ReminderPlatform {
  /// Replaces all planned messages; each is shown at [minutes] after
  /// midnight on its day.
  Future<void> schedule(int minutes, List<ReminderMessage> days);
  Future<void> cancel();

  /// Whether Android lets the reminder be shown.
  Future<bool> allowed();

  /// Asks for that permission, if Android still lets the app ask.
  Future<bool> ask();
  Future<void> openSettings();
}

class AndroidReminderPlatform implements ReminderPlatform {
  const AndroidReminderPlatform();
  static const _channel = MethodChannel('readroot/reminder');

  Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null; // tests and other platforms
    } on PlatformException catch (e) {
      debugPrint('Reminder "$method" failed: $e');
      return null;
    }
  }

  @override
  Future<void> schedule(int minutes, List<ReminderMessage> days) => _call<void>(
    'schedule',
    {
      'minutes': minutes,
      'days': [
        for (final d in days) {'day': d.day, 'title': d.title, 'body': d.body},
      ],
    },
  );

  @override
  Future<void> cancel() => _call<void>('cancel');

  @override
  Future<bool> allowed() async => await _call<bool>('allowed') ?? false;

  @override
  Future<bool> ask() async => await _call<bool>('ask') ?? false;

  @override
  Future<void> openSettings() => _call<void>('openSettings');
}

final reminderPlatformProvider = Provider<ReminderPlatform>(
  (ref) => const AndroidReminderPlatform(),
);

final dailyReminderProvider = Provider<DailyReminder>(DailyReminder.new);

class DailyReminder {
  DailyReminder(this._ref);
  final Ref _ref;
  Future<void> _queue = Future.value();

  /// Plans the coming days again from what is read and due now, in the
  /// language of [context]; removes the reminder when it is off.
  Future<void> sync(BuildContext context) => _queue = _queue
      .then((_) async {
        if (context.mounted) await _sync(context);
      })
      .catchError((Object e) {
        debugPrint('Reminder not updated: $e');
      });

  Future<void> _sync(BuildContext context) async {
    final platform = _ref.read(reminderPlatformProvider);
    if (!_ref.read(settingsProvider).reminder) return platform.cancel();
    final today = dayKey(DateTime.now());
    final days = await _ref.read(readingRepositoryProvider).watchDays().first;
    final words = await _ref
        .read(vocabularyRepositoryProvider)
        .watchAll()
        .first;
    final cards = await _ref.read(studyRepositoryProvider).watchCards().first;
    if (!context.mounted) return;
    // Read after the waits: the latest choice counts.
    final settings = _ref.read(settingsProvider);
    if (!settings.reminder) return platform.cancel();
    final plan = planReminders(
      today: today,
      goalPages: _ref.read(dailyGoalPagesProvider),
      pagesToday: days
          .where((d) => d.day == today)
          .fold(0, (n, d) => n + d.pagesRead),
      dueDays: [
        for (final w in words) w.review.dueDay,
        for (final c in cards) c.review.dueDay,
      ],
    );
    await platform.schedule(settings.reminderMinutes, [
      for (final d in plan) reminderMessage(context, d),
    ]);
  }
}

ReminderMessage reminderMessage(BuildContext context, ReminderDay d) {
  final pages = context.t(
    'بقي لهدف اليوم: ${context.pagesCount(d.pagesLeft)}',
    "Left for today's goal: ${context.pagesCount(d.pagesLeft)}",
  );
  final reviews = context.t(
    'كلمات وبطاقات للمراجعة: ${d.reviews}',
    'Words and cards to review: ${d.reviews}',
  );
  return (
    day: d.day,
    title: d.pagesLeft > 0
        ? context.t('حان وقت القراءة', 'Time to read')
        : context.t('حان وقت المراجعة', 'Time to review'),
    body: [if (d.pagesLeft > 0) pages, if (d.reviews > 0) reviews].join(' • '),
  );
}
