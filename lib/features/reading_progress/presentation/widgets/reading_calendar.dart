import 'package:flutter/material.dart';

import '../../../../core/l10n/l10n.dart';
import '../../domain/reading_day.dart';
import '../progress_format.dart';

/// Month grid of reading activity. Weeks start on Saturday in Arabic and on
/// Monday in English. Status is encoded by shape *and* colour: goal met =
/// filled disc, partial = ring, none = plain number.
class ReadingCalendar extends StatelessWidget {
  const ReadingCalendar({
    super.key,
    required this.year,
    required this.month,
    required this.byDay,
    required this.today,
    this.onDayTap,
  });

  final int year, month;
  final Map<String, ReadingDay> byDay;
  final String today;
  final ValueChanged<String>? onDayTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final colors = ProgressColors.of(context);
    // Column order as DateTime.weekday values.
    final order = context.isArabic
        ? const [6, 7, 1, 2, 3, 4, 5]
        : const [1, 2, 3, 4, 5, 6, 7];
    final first = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final lead = order.indexOf(first.weekday);
    final todayIdx = dayIndex(today);
    // 2024-01-01 was a Monday: weekday w is 2024-01-(w).
    String weekdayLabel(int w) {
      final s = context.formatWeekdayShort(DateTime(2024, 1, w));
      return context.isArabic ? s : s.substring(0, 2);
    }

    final cells = <Widget>[
      for (final wd in order)
        Center(
          child: Text(
            weekdayLabel(wd),
            style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            overflow: TextOverflow.clip,
            maxLines: 1,
          ),
        ),
      for (var i = 0; i < lead; i++) const SizedBox.shrink(),
      for (var d = 1; d <= daysInMonth; d++)
        _cell(context, dayKey(DateTime(year, month, d)), d, todayIdx, colors),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
              childAspectRatio: 1.2,
              children: cells,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 18,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            _legend(
              context,
              _Mark.filled(colors.complete),
              context.t('أتممت الهدف', 'Goal met'),
            ),
            _legend(
              context,
              _Mark.ring(colors.partial),
              context.t('قراءة جزئية', 'Some reading'),
            ),
            _legend(
              context,
              _Mark.none(scheme.outlineVariant),
              context.t('لا قراءة', 'No reading'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _cell(
    BuildContext context,
    String key,
    int day,
    int todayIdx,
    ProgressColors colors,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final rec = byDay[key];
    final status = statusOf(rec);
    final future = dayIndex(key) > todayIdx;
    final isToday = dayIndex(key) == todayIdx;

    final (Color? fill, Color? ring, Color fg) = switch (status) {
      DayStatus.complete => (colors.complete, null, Colors.white),
      DayStatus.partial => (null, colors.partial, scheme.onSurface),
      DayStatus.none => (
        null,
        null,
        future
            ? scheme.onSurface.withValues(alpha: 0.3)
            : scheme.onSurfaceVariant,
      ),
    };

    final detail = rec == null
        ? context.t('لا قراءة', 'No reading')
        : '${context.pagesCount(rec.pagesRead)} • ${context.percent(rec.completion)}';

    return Semantics(
      label: '$day: $detail',
      button: onDayTap != null && !future,
      child: Tooltip(
        message: detail,
        child: InkResponse(
          onTap: future || onDayTap == null ? null : () => onDayTap!(key),
          radius: 22,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: fill,
                border: ring != null
                    ? Border.all(color: ring, width: 2.5)
                    : isToday
                    ? Border.all(color: scheme.primary, width: 1.2)
                    : null,
              ),
              child: Text(
                '$day',
                style: TextStyle(
                  color: fg,
                  fontWeight: isToday ? FontWeight.w700 : FontWeight.w400,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _legend(BuildContext context, _Mark mark, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      mark,
      const SizedBox(width: 6),
      Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ],
  );
}

class _Mark extends StatelessWidget {
  const _Mark.filled(this.color) : ring = false, plain = false;
  const _Mark.ring(this.color) : ring = true, plain = false;
  const _Mark.none(this.color) : ring = false, plain = true;
  final Color color;
  final bool ring, plain;

  @override
  Widget build(BuildContext context) => Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: ring || plain ? null : color,
      border: ring
          ? Border.all(color: color, width: 2.5)
          : plain
          ? Border.all(color: color)
          : null,
    ),
  );
}
