import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../friends/data/friends_providers.dart';
import '../../friends/presentation/friends_screen.dart';
import '../../library/data/library_providers.dart';
import '../../library/domain/document.dart';
import '../data/reading_providers.dart';
import '../domain/book_goal.dart';
import '../domain/reading_day.dart';
import '../domain/reading_stats.dart';
import 'goal_sheet.dart';
import 'history_screen.dart';
import 'progress_format.dart';
import 'reports_screen.dart';
import 'widgets/progress_widgets.dart';
import 'widgets/reading_calendar.dart';

/// Reading dashboard: today's ring, streaks, totals, the month calendar and
/// per-book goals.
class ProgressScreen extends ConsumerStatefulWidget {
  const ProgressScreen({super.key});

  @override
  ConsumerState<ProgressScreen> createState() => _ProgressScreenState();
}

class _ProgressScreenState extends ConsumerState<ProgressScreen> {
  DateTime? _month;

  @override
  Widget build(BuildContext context) {
    final days = ref.watch(readingDaysProvider).value ?? const <ReadingDay>[];
    final today = ref.watch(todayProvider);
    final goal = ref.watch(dailyGoalPagesProvider);
    final byDay = indexDays(days);
    final todayRec = byDay[today];
    final read = todayRec?.pagesRead ?? 0;
    final streaks = computeStreaks(days, today);
    final todayDate = dayDate(today);
    final month = _month ?? DateTime(todayDate.year, todayDate.month);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final remaining = (goal - read).clamp(0, goal);
    final waiting = ref.watch(friendsBadgeProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('قراءتي', 'My reading')),
        actions: [
          IconButton(
            tooltip: context.t('تعديل الهدف', 'Edit goal'),
            onPressed: () => showGoalSheet(context),
            icon: const Icon(Icons.flag_outlined),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
            children: [
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Wrap(
                    spacing: 32,
                    runSpacing: 20,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ProgressRing(
                        value: read / goal,
                        size: 156,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$read',
                              style: text.displaySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              context.t('من $goal', 'of $goal'),
                              style: text.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.t('قراءة اليوم', 'Today\'s reading'),
                              style: text.titleLarge,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              remaining == 0
                                  ? context.t(
                                      'أتممت هدف اليوم. أحسنت، وما زال للقراءة متّسع إن شئت.',
                                      'Today\'s goal is done. Well read; there is always room for more.',
                                    )
                                  : context.t(
                                      'بقي ${context.pagesCount(remaining)} لهدف اليوم. خطوة هادئة كل مرة.',
                                      '${context.pagesCount(remaining)} left for today. One calm step at a time.',
                                    ),
                              style: text.bodyLarge,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              context.t(
                                'وقت القراءة اليوم: ${context.readingTime(todayRec?.readingSeconds ?? 0)}',
                                'Reading time today: ${context.readingTime(todayRec?.readingSeconds ?? 0)}',
                              ),
                              style: text.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              StatGrid(
                children: [
                  StatTile(
                    icon: Icons.local_fire_department_outlined,
                    label: context.t('الأيام المتتالية', 'Current streak'),
                    value: context.daysCount(streaks.current),
                  ),
                  StatTile(
                    icon: Icons.emoji_events_outlined,
                    label: context.t('أطول سلسلة', 'Longest streak'),
                    value: context.daysCount(streaks.longest),
                  ),
                  StatTile(
                    icon: Icons.menu_book_outlined,
                    label: context.t('مجموع الصفحات', 'Total pages'),
                    value: '${streaks.totalPages}',
                    caption: context.t(
                      'في ${context.daysCount(streaks.activeDays)}',
                      'over ${context.daysCount(streaks.activeDays)}',
                    ),
                  ),
                  StatTile(
                    icon: Icons.schedule,
                    label: context.t('وقت القراءة', 'Reading time'),
                    value: context.readingTime(streaks.totalSeconds),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const ReportsScreen(),
                      ),
                    ),
                    icon: const Icon(Icons.bar_chart),
                    label: Text(context.t('التقارير', 'Reports')),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const HistoryScreen(),
                      ),
                    ),
                    icon: const Icon(Icons.history),
                    label: Text(context.t('السجل', 'History')),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const FriendsScreen(),
                      ),
                    ),
                    icon: Badge(
                      isLabelVisible: waiting > 0,
                      label: Text('$waiting'),
                      child: const Icon(Icons.group_outlined),
                    ),
                    label: Text(context.t('الأصدقاء', 'Friends')),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              SectionTitle(
                context.formatMonth(month),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: context.t('الشهر السابق', 'Previous month'),
                      onPressed: () => setState(
                        () => _month = DateTime(month.year, month.month - 1),
                      ),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      tooltip: context.t('الشهر التالي', 'Next month'),
                      onPressed:
                          month.year == todayDate.year &&
                              month.month == todayDate.month
                          ? null
                          : () => setState(
                              () => _month = DateTime(
                                month.year,
                                month.month + 1,
                              ),
                            ),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ReadingCalendar(
                    year: month.year,
                    month: month.month,
                    byDay: byDay,
                    today: today,
                    onDayTap: (day) => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => HistoryScreen(focusDay: day),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              _BookGoals(today: today),
            ],
          ),
        ),
      ),
    );
  }
}

class _BookGoals extends ConsumerWidget {
  const _BookGoals({required this.today});
  final String today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final docs =
        ref.watch(documentsProvider).value ?? const <LibraryDocument>[];
    final withGoal = [
      for (final d in docs)
        if (d.targetDate != null) d,
    ];
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(context.t('أهداف الكتب', 'Book goals')),
        if (withGoal.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              context.t(
                'يمكنك تحديد تاريخ لإنهاء أي كتاب من قائمة الكتاب في المكتبة.',
                'You can set a finish-by date for any book from its menu in the library.',
              ),
              style: text.bodyMedium,
            ),
          ),
        for (final d in withGoal)
          Builder(
            builder: (context) {
              final plan = planBookGoal(
                remainingPages: d.remainingPages,
                today: today,
                targetDay: d.targetDate!,
              );
              final target = dayDate(d.targetDate!);
              final when = context.formatDate(
                DateTime(target.year, target.month, target.day),
              );
              final status = plan.finished
                  ? context.t('أنهيت الكتاب. مبارك!', 'Finished. Well done!')
                  : plan.overdue
                  ? context.t(
                      'مضى الموعد ($when). بقي ${context.pagesCount(plan.remainingPages)}؛ لا بأس، اختر موعداً جديداً.',
                      'The date ($when) has passed. ${context.pagesCount(plan.remainingPages)} left; no worries, pick a new date.',
                    )
                  : context.t(
                      '${context.pagesCount(plan.pagesPerDay)} يومياً لإنهائه بحلول $when',
                      '${context.pagesCount(plan.pagesPerDay)} a day to finish by $when',
                    );
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: Icon(
                    plan.finished
                        ? Icons.check_circle_outline
                        : Icons.event_outlined,
                  ),
                  title: Text(
                    d.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(status),
                  trailing: SizedBox(
                    width: 64,
                    child: LinearProgressIndicator(value: d.progress),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
