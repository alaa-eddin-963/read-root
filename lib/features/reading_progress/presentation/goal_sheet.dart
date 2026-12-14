import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../settings/data/app_settings.dart';

const kGoalPresets = [1, 2, 5, 10, 20];

/// Chooses the daily goal in pages. Changing it only affects today and
/// later days: each past day keeps the goal it had (stored per day).
Future<void> showGoalSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  constraints: const BoxConstraints(maxWidth: 560),
  builder: (_) => const _GoalSheet(),
);

class _GoalSheet extends ConsumerStatefulWidget {
  const _GoalSheet();

  @override
  ConsumerState<_GoalSheet> createState() => _GoalSheetState();
}

class _GoalSheetState extends ConsumerState<_GoalSheet> {
  late int _goal = ref.read(settingsProvider).goalPages;
  late final _custom = TextEditingController(
    text: kGoalPresets.contains(_goal) ? '' : '$_goal',
  );

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  void _save() {
    final s = ref.read(settingsProvider);
    ref
        .read(settingsProvider.notifier)
        .update(s.copyWith(goalPages: _goal.clamp(1, 999)));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.t('الهدف اليومي', 'Daily goal'), style: text.titleLarge),
          const SizedBox(height: 4),
          Text(
            context.t(
              'عدد الصفحات التي تودّ قراءتها كل يوم، من أي كتاب.',
              'Pages you would like to read each day, from any book.',
            ),
            style: text.bodyMedium,
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final p in kGoalPresets)
                ChoiceChip(
                  label: Text(context.pagesCount(p)),
                  selected: _goal == p,
                  onSelected: (_) => setState(() {
                    _goal = p;
                    _custom.clear();
                  }),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _custom,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ],
            decoration: InputDecoration(
              labelText: context.t('عدد مخصص', 'Custom number'),
              suffixText: context.t('صفحة', 'pages'),
            ),
            onChanged: (v) {
              final n = int.tryParse(v);
              if (n != null && n > 0) setState(() => _goal = n);
            },
          ),
          const SizedBox(height: 12),
          Text(
            context.t(
              'تغيير الهدف لا يغيّر سجل الأيام السابقة.',
              'Changing the goal does not rewrite past days.',
            ),
            style: text.bodySmall,
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _save,
              child: Text(
                context.t(
                  'حفظ: ${context.pagesCount(_goal)} يومياً',
                  'Save: ${context.pagesCount(_goal)} a day',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
