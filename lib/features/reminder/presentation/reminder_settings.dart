import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../settings/data/app_settings.dart';
import '../data/daily_reminder.dart';

/// The daily reminder's switch and time, for the settings screen. Turning
/// it on asks for Android's permission; without it, says how to give it.
class ReminderSettings extends ConsumerStatefulWidget {
  const ReminderSettings({super.key});

  @override
  ConsumerState<ReminderSettings> createState() => _ReminderSettingsState();
}

class _ReminderSettingsState extends ConsumerState<ReminderSettings> {
  late final AppLifecycleListener _lifecycle;
  bool _allowed = true; // until checked

  @override
  void initState() {
    super.initState();
    // Back from Android's settings.
    _lifecycle = AppLifecycleListener(onResume: _check);
    _check();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (!ref.read(settingsProvider).reminder) return;
    final allowed = await ref.read(reminderPlatformProvider).allowed();
    if (mounted) setState(() => _allowed = allowed);
  }

  void _update(AppSettings Function(AppSettings s) change) => ref
      .read(settingsProvider.notifier)
      .update(change(ref.read(settingsProvider)));

  Future<void> _toggle(bool on) async {
    _update((s) => s.copyWith(reminder: on));
    if (!on) return;
    final allowed = await ref.read(reminderPlatformProvider).ask();
    if (mounted) setState(() => _allowed = allowed);
  }

  Future<void> _pickTime(TimeOfDay current) async {
    final t = await showTimePicker(context: context, initialTime: current);
    if (t == null || !mounted) return;
    _update((s) => s.copyWith(reminderMinutes: t.hour * 60 + t.minute));
  }

  @override
  Widget build(BuildContext context) {
    final (on, minutes) = ref.watch(
      settingsProvider.select((s) => (s.reminder, s.reminderMinutes)),
    );
    final time = TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.notifications_outlined),
          title: Text(context.t('تذكير يومي', 'Daily reminder')),
          subtitle: Text(
            context.t(
              'بما بقي من هدفك وما حان وقت مراجعته. لا يصل إذا أنهيت الاثنين.',
              'What is left of your goal and what is due for review. None when both are done.',
            ),
          ),
          value: on,
          onChanged: _toggle,
        ),
        if (on)
          ListTile(
            leading: const Icon(Icons.schedule),
            title: Text(context.t('وقت التذكير', 'Reminder time')),
            subtitle: Text(time.format(context)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _pickTime(time),
          ),
        if (on && !_allowed)
          ListTile(
            leading: Icon(
              Icons.notifications_off_outlined,
              color: scheme.error,
            ),
            title: Text(
              context.t(
                'إشعارات التطبيق متوقفة في إعدادات أندرويد، فلن يصل التذكير.',
                "The app's notifications are off in Android's settings, so the reminder cannot appear.",
              ),
            ),
            subtitle: Text(context.t('المس لتفعيلها', 'Tap to turn them on')),
            onTap: () => ref.read(reminderPlatformProvider).openSettings(),
          ),
      ],
    );
  }
}
