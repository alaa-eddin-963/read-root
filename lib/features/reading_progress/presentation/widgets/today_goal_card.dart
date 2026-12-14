import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/l10n.dart';
import '../../data/reading_providers.dart';
import '../../domain/reading_stats.dart';
import '../progress_format.dart';
import '../progress_screen.dart';
import 'progress_widgets.dart';

/// Library summary of today's reading; opens the dashboard.
class TodayGoalCard extends ConsumerWidget {
  const TodayGoalCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = ref.watch(readingDaysProvider).value ?? const [];
    final today = ref.watch(todayProvider);
    final goal = ref.watch(dailyGoalPagesProvider);
    final read = indexDays(days)[today]?.pagesRead ?? 0;
    final streak = computeStreaks(days, today).current;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const ProgressScreen())),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              ProgressRing(
                value: read / goal,
                size: 60,
                stroke: 6,
                child: Text('$read', style: text.titleMedium),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.t('قراءة اليوم', 'Today\'s reading'),
                      style: text.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      read >= goal
                          ? context.t(
                              'أتممت الهدف • ${context.ofCount(read, goal)}',
                              'Goal met • ${context.ofCount(read, goal)}',
                            )
                          : context.t(
                              '${context.ofCount(read, goal)} صفحات',
                              '${context.ofCount(read, goal)} pages',
                            ),
                      style: text.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (streak > 0)
                      Text(
                        context.t(
                          '${context.daysCount(streak)} متتالية',
                          '${context.daysCount(streak)} in a row',
                        ),
                        style: text.bodySmall?.copyWith(
                          color: scheme.secondary,
                        ),
                      ),
                  ],
                ),
              ),
              Icon(
                Directionality.of(context) == TextDirection.rtl
                    ? Icons.chevron_left
                    : Icons.chevron_right,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
