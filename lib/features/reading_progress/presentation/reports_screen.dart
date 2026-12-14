import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../data/reading_providers.dart';
import '../data/reading_repository.dart';
import '../domain/reading_day.dart';
import '../domain/reading_stats.dart';
import 'progress_format.dart';
import 'widgets/pages_bar_chart.dart';
import 'widgets/progress_widgets.dart';

enum _Period { day, week, month }

/// Day / week / month reports. Each chart can also be read as a table.
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  _Period _period = _Period.week;
  bool _table = false;

  @override
  Widget build(BuildContext context) {
    final days = ref.watch(readingDaysProvider).value ?? const <ReadingDay>[];
    final today = ref.watch(todayProvider);
    final goal = ref.watch(dailyGoalPagesProvider);
    final todayDate = dayDate(today);

    return Scaffold(
      appBar: AppBar(title: Text(context.t('التقارير', 'Reports'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
            children: [
              SegmentedButton<_Period>(
                segments: [
                  ButtonSegment(
                    value: _Period.day,
                    label: Text(context.t('اليوم', 'Day')),
                  ),
                  ButtonSegment(
                    value: _Period.week,
                    label: Text(context.t('الأسبوع', 'Week')),
                  ),
                  ButtonSegment(
                    value: _Period.month,
                    label: Text(context.t('الشهر', 'Month')),
                  ),
                ],
                selected: {_period},
                onSelectionChanged: (v) => setState(() => _period = v.first),
              ),
              const SizedBox(height: 20),
              switch (_period) {
                _Period.day => _DayReport(day: today),
                _Period.week => _periodReport(
                  context,
                  weeklyReport(days, today, goal),
                  context.t('آخر 7 أيام', 'Last 7 days'),
                  (r, i) => context.formatWeekdayShort(_local(r.days[i].day)),
                ),
                _Period.month => _periodReport(
                  context,
                  monthlyReport(
                    days,
                    todayDate.year,
                    todayDate.month,
                    today,
                    goal,
                  ),
                  context.formatMonth(
                    DateTime(todayDate.year, todayDate.month),
                  ),
                  (r, i) {
                    final d = i + 1;
                    return d == 1 || d % 5 == 0 ? '$d' : null;
                  },
                ),
              },
            ],
          ),
        ),
      ),
    );
  }

  static DateTime _local(String key) {
    final d = dayDate(key);
    return DateTime(d.year, d.month, d.day);
  }

  Widget _periodReport(
    BuildContext context,
    PeriodReport r,
    String title,
    String? Function(PeriodReport, int) label,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatGrid(
          children: [
            StatTile(
              label: context.t('الصفحات', 'Pages'),
              value: '${r.totalPages}',
              caption: context.t(
                'بمعدل ${r.averagePages.toStringAsFixed(1)} يومياً',
                '${r.averagePages.toStringAsFixed(1)} a day on average',
              ),
            ),
            StatTile(
              label: context.t('أيام تحقق فيها الهدف', 'Days goal met'),
              value: context.ofCount(r.goalsMet, r.days.length),
            ),
            StatTile(
              label: context.t('أيام القراءة', 'Reading days'),
              value: context.ofCount(r.activeDays, r.days.length),
              caption: context.t(
                'أطول سلسلة: ${context.daysCount(r.longestStreak)}',
                'Longest run: ${context.daysCount(r.longestStreak)}',
              ),
            ),
            StatTile(
              label: context.t('وقت القراءة', 'Reading time'),
              value: context.readingTime(r.totalSeconds),
              caption: r.bestDay == null
                  ? null
                  : context.t(
                      'أفضل يوم: ${context.dayTitle(r.bestDay!.day)}',
                      'Best day: ${context.dayTitle(r.bestDay!.day)}',
                    ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        SectionTitle(
          title,
          trailing: TextButton.icon(
            onPressed: () => setState(() => _table = !_table),
            icon: Icon(_table ? Icons.bar_chart : Icons.table_rows_outlined),
            label: Text(
              _table
                  ? context.t('عرض كمخطط', 'Show chart')
                  : context.t('عرض كجدول', 'Show table'),
            ),
          ),
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _table
                ? _ReportTable(report: r)
                : r.totalPages == 0
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      context.t(
                        'لا توجد قراءة مسجلة في هذه الفترة بعد. كل بداية صغيرة تُحتسب.',
                        'No reading recorded in this period yet. Every small start counts.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                  )
                : PagesBarChart(days: r.days, axisLabel: (i) => label(r, i)),
          ),
        ),
      ],
    );
  }
}

class _ReportTable extends StatelessWidget {
  const _ReportTable({required this.report});
  final PeriodReport report;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columns: [
          DataColumn(label: Text(context.t('اليوم', 'Day'))),
          DataColumn(label: Text(context.t('الصفحات', 'Pages')), numeric: true),
          DataColumn(label: Text(context.t('الهدف', 'Goal')), numeric: true),
          DataColumn(label: Text(context.t('الحالة', 'Status'))),
          DataColumn(label: Text(context.t('الوقت', 'Time'))),
        ],
        rows: [
          for (final d in report.days.reversed)
            DataRow(
              cells: [
                DataCell(Text(context.dayTitle(d.day))),
                DataCell(Text('${d.pages}')),
                DataCell(Text('${d.goalPages}')),
                DataCell(
                  Text(switch (d.status) {
                    DayStatus.complete => context.t('✓ تحقق', '✓ Met'),
                    DayStatus.partial => context.t('◐ جزئي', '◐ Partial'),
                    DayStatus.none => '—',
                  }),
                ),
                DataCell(Text(context.readingTime(d.seconds))),
              ],
            ),
        ],
      ),
    );
  }
}

/// Today: pages read per document.
class _DayReport extends ConsumerWidget {
  const _DayReport({required this.day});
  final String day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(readingRepositoryProvider);
    final days = ref.watch(readingDaysProvider).value ?? const <ReadingDay>[];
    final rec = indexDays(days)[day];
    final int goal = rec?.goalPages ?? ref.watch(dailyGoalPagesProvider);
    return StreamBuilder<List<PageReadEntry>>(
      stream: repo.watchPageReadsOn(day),
      builder: (context, snap) {
        final entries = snap.data ?? const <PageReadEntry>[];
        return FutureBuilder<Map<int, String>>(
          future: repo.currentTitles(),
          builder: (context, titles) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StatGrid(
                children: [
                  StatTile(
                    label: context.t('صفحات اليوم', 'Pages today'),
                    value: context.ofCount(rec?.pagesRead ?? 0, goal),
                  ),
                  StatTile(
                    label: context.t('وقت القراءة', 'Reading time'),
                    value: context.readingTime(rec?.readingSeconds ?? 0),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              SectionTitle(context.t('حسب الكتاب', 'By book')),
              PagesByDocument(
                entries: entries,
                titles: titles.data ?? const {},
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Groups page reads by document: title, count and the page numbers.
class PagesByDocument extends StatelessWidget {
  const PagesByDocument({
    super.key,
    required this.entries,
    required this.titles,
  });
  final List<PageReadEntry> entries;
  final Map<int, String> titles;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          context.t('لم تُحتسب صفحات بعد.', 'No pages counted yet.'),
          textAlign: TextAlign.center,
        ),
      );
    }
    final byDoc = <int, List<PageReadEntry>>{};
    for (final e in entries) {
      (byDoc[e.documentId] ??= []).add(e);
    }
    return Column(
      children: [
        for (final MapEntry(key: id, value: list) in byDoc.entries)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: Text(
                titles[id] ??
                    (list.first.documentTitle.isEmpty
                        ? context.t('كتاب محذوف', 'Deleted book')
                        : list.first.documentTitle),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                context.t('الصفحات: ', 'Pages: ') +
                    ([
                      for (final e in list) e.pageIndex + 1,
                    ]..sort()).join('، '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Text(
                context.pagesCount(list.length),
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
          ),
      ],
    );
  }
}
