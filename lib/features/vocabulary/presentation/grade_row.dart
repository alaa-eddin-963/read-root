import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../../reading_progress/presentation/progress_format.dart';
import '../domain/review_schedule.dart';

/// Again / Knew it / Easy, each with the time until the card comes back.
class GradeRow extends StatelessWidget {
  const GradeRow({
    super.key,
    required this.review,
    required this.today,
    required this.onGrade,
  });
  final ReviewState review;
  final String today;
  final ValueChanged<ReviewGrade> onGrade;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final (g, label, icon) in [
        (ReviewGrade.again, context.t('مرة أخرى', 'Again'), Icons.replay),
        (ReviewGrade.good, context.t('عرفتها', 'Knew it'), Icons.check),
        (ReviewGrade.easy, context.t('سهلة', 'Easy'), Icons.done_all),
      ]) ...[
        Expanded(
          child: _GradeButton(
            label: label,
            sub: context.daysCount(previewInterval(review, g, today)),
            icon: icon,
            primary: g == ReviewGrade.good,
            onPressed: () => onGrade(g),
          ),
        ),
        if (g != ReviewGrade.easy) const SizedBox(width: 10),
      ],
    ],
  );
}

class _GradeButton extends StatelessWidget {
  const _GradeButton({
    required this.label,
    required this.sub,
    required this.icon,
    required this.primary,
    required this.onPressed,
  });
  final String label, sub;
  final IconData icon;
  final bool primary;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final child = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        children: [
          Icon(icon),
          const SizedBox(height: 4),
          Text(label),
          Text(
            sub,
            style: theme.textTheme.labelSmall?.copyWith(
              color: primary ? theme.colorScheme.onPrimary : null,
            ),
          ),
        ],
      ),
    );
    return primary
        ? FilledButton(onPressed: onPressed, child: child)
        : OutlinedButton(onPressed: onPressed, child: child);
  }
}
