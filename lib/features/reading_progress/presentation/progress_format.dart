import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../domain/reading_day.dart';

/// Chart / calendar colours for reading progress, validated with the dataviz
/// palette checker against the light (#F6F8FB) and dark (#141C2B) card
/// surfaces: lightness band, chroma floor, CVD separation (worst ΔE 10.5
/// light / 12.6 dark) and ≥3:1 contrast all pass. Status is still never
/// colour-only: "goal met" is a filled disc, "partial" a ring.
class ProgressColors {
  const ProgressColors._(this.complete, this.partial, this.bar);
  final Color complete;
  final Color partial;

  /// The single series colour of the pages-per-day chart.
  final Color bar;

  static ProgressColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const ProgressColors._(
          Color(0xFF1FA88E),
          Color(0xFFBF8020),
          Color(0xFF5C8BE0),
        )
      : const ProgressColors._(
          Color(0xFF00917A),
          Color(0xFFB86E00),
          Color(0xFF2E64C8),
        );
}

extension ProgressText on BuildContext {
  /// "اليوم" / "أمس" / "الخميس 30 أكتوبر".
  String dayTitle(String key, {String? today}) {
    if (today != null) {
      if (key == today) return t('اليوم', 'Today');
      if (key == addDays(today, -1)) return t('أمس', 'Yesterday');
    }
    final d = dayDate(key);
    final local = DateTime(d.year, d.month, d.day);
    return '${formatWeekdayShort(local)} ${formatDayMonth(local)}';
  }

  String daysCount(int n) {
    if (!isArabic) return n == 1 ? '1 day' : '$n days';
    if (n == 1) return 'يوم واحد';
    if (n == 2) return 'يومان';
    if (n >= 3 && n <= 10) return '$n أيام';
    return '$n يوماً';
  }

  String percent(double v) => '${(v * 100).round()}%';

  String readingTime(int seconds) {
    if (seconds <= 0) return '—';
    if (seconds < 60) return t('أقل من دقيقة', 'under a minute');
    return durationLabel(seconds);
  }
}
