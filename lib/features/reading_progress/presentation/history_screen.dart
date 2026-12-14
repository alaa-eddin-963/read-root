import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../data/reading_providers.dart';
import '../data/reading_repository.dart';
import '../domain/reading_day.dart';
import 'progress_format.dart';
import 'reports_screen.dart';

/// Reading history by date, newest first; each day expands to the pages
/// read per document.
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key, this.focusDay});

  /// A day to open expanded (from the calendar).
  final String? focusDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = [
      for (final d
          in ref.watch(readingDaysProvider).value ?? const <ReadingDay>[])
        if (d.active || d.readingSeconds > 0) d,
    ].reversed.toList();
    final today = ref.watch(todayProvider);
    final colors = ProgressColors.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(context.t('سجل القراءة', 'Reading history'))),
      body: days.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  context.t(
                    'سيظهر هنا سجل قراءتك يوماً بيوم.',
                    'Your reading will appear here, day by day.',
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                  itemCount: days.length,
                  itemBuilder: (context, i) {
                    final d = days[i];
                    final status = statusOf(d);
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ExpansionTile(
                        initiallyExpanded: d.day == focusDay,
                        shape: const Border(),
                        leading: Icon(
                          switch (status) {
                            DayStatus.complete => Icons.check_circle,
                            DayStatus.partial => Icons.radio_button_unchecked,
                            DayStatus.none => Icons.remove,
                          },
                          color: switch (status) {
                            DayStatus.complete => colors.complete,
                            DayStatus.partial => colors.partial,
                            DayStatus.none => null,
                          },
                          semanticLabel: switch (status) {
                            DayStatus.complete => context.t(
                              'تحقق الهدف',
                              'Goal met',
                            ),
                            DayStatus.partial => context.t('جزئي', 'Partial'),
                            DayStatus.none => context.t('لا صفحات', 'No pages'),
                          },
                        ),
                        title: Text(context.dayTitle(d.day, today: today)),
                        subtitle: Text(
                          '${context.ofCount(d.pagesRead, d.goalPages)} • ${context.readingTime(d.readingSeconds)}',
                        ),
                        childrenPadding: const EdgeInsets.fromLTRB(
                          12,
                          0,
                          12,
                          12,
                        ),
                        children: [_DayDetail(day: d.day)],
                      ),
                    );
                  },
                ),
              ),
            ),
    );
  }
}

class _DayDetail extends ConsumerWidget {
  const _DayDetail({required this.day});
  final String day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(readingRepositoryProvider);
    return FutureBuilder<(List<PageReadEntry>, Map<int, String>)>(
      future: Future.wait([
        repo.pageReadsOn(day),
        repo.currentTitles(),
      ]).then((r) => (r[0] as List<PageReadEntry>, r[1] as Map<int, String>)),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: LinearProgressIndicator(),
          );
        }
        return PagesByDocument(entries: snap.data!.$1, titles: snap.data!.$2);
      },
    );
  }
}
