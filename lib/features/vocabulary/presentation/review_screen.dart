import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../../reading_progress/presentation/progress_format.dart';
import '../data/vocabulary_repository.dart';
import '../domain/review_schedule.dart';
import '../domain/saved_word.dart';
import 'word_context.dart';

/// Flashcards for today's due words. Front: the word and its sentence.
/// Reveal: meaning and note. Grade: again (repeated later in this session
/// and tomorrow), good, easy.
class ReviewScreen extends ConsumerStatefulWidget {
  const ReviewScreen({super.key});

  @override
  ConsumerState<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends ConsumerState<ReviewScreen> {
  /// Taken once, when the saved words have loaded; the session then works
  /// on its own copy so grading doesn't reshuffle it.
  List<SavedWord> _queue = const [];
  int _total = 0;
  bool _started = false;
  int _done = 0;
  bool _revealed = false;

  Future<void> _grade(ReviewGrade g) async {
    final w = _queue.removeAt(0);
    final next = await ref
        .read(vocabularyRepositoryProvider)
        .grade(w, g, ref.read(todayProvider));
    if (!mounted) return;
    setState(() {
      if (g == ReviewGrade.again) {
        // Once more before the session ends, with its updated schedule.
        _queue.add(w.withReview(next));
      } else {
        _done++;
      }
      _revealed = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final today = ref.watch(todayProvider);
    final loaded = ref.watch(savedWordsProvider).hasValue;
    if (!_started && loaded) {
      _started = true;
      _queue = [...ref.read(dueWordsProvider)];
      _total = _queue.length;
    }
    if (!_started) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('مراجعة الكلمات', 'Word review')),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: LinearProgressIndicator(
            value: _total == 0 ? 1 : _done / _total,
          ),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: _queue.isEmpty
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.spa_outlined,
                        size: 56,
                        color: scheme.secondary,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        context.t(
                          'أنهيت مراجعة اليوم',
                          'Today\'s review is done',
                        ),
                        style: text.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.t(
                          'راجعت ${context.ofCount(_done, _total)}. تعود الكلمات في موعدها.',
                          'You reviewed ${context.ofCount(_done, _total)}. Words come back when they are due.',
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      FilledButton.tonal(
                        onPressed: () => Navigator.pop(context),
                        child: Text(context.t('رجوع', 'Back')),
                      ),
                    ],
                  )
                : _card(context, _queue.first, today),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, SavedWord w, String today) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    String days(ReviewGrade g) =>
        context.daysCount(previewInterval(w.review, g, today));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.ofCount(_done + 1, _total),
          textAlign: TextAlign.center,
          style: text.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: [
                Text(
                  w.word,
                  textAlign: TextAlign.center,
                  style: text.displaySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (w.context.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  WordInContext(sentence: w.context, word: w.word, maxLines: 5),
                ],
                const SizedBox(height: 24),
                AnimatedCrossFade(
                  duration: const Duration(milliseconds: 220),
                  crossFadeState: _revealed
                      ? CrossFadeState.showSecond
                      : CrossFadeState.showFirst,
                  firstChild: Center(
                    child: FilledButton.tonalIcon(
                      onPressed: () => setState(() => _revealed = true),
                      icon: const Icon(Icons.visibility_outlined),
                      label: Text(context.t('إظهار المعنى', 'Show meaning')),
                    ),
                  ),
                  secondChild: Column(
                    children: [
                      const Divider(),
                      const SizedBox(height: 8),
                      Text(
                        w.meaning.isEmpty
                            ? context.t('لم يُكتب معنى', 'No meaning written')
                            : w.meaning,
                        textAlign: TextAlign.center,
                        style: text.headlineSmall,
                      ),
                      if (w.definition.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          w.definition,
                          textAlign: TextAlign.center,
                          textDirection: TextDirection.ltr,
                          style: text.bodyLarge,
                        ),
                      ],
                      if (w.note.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          w.note,
                          textAlign: TextAlign.center,
                          style: text.bodyMedium,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        if (_revealed)
          Row(
            children: [
              for (final (g, label, icon) in [
                (
                  ReviewGrade.again,
                  context.t('مرة أخرى', 'Again'),
                  Icons.replay,
                ),
                (ReviewGrade.good, context.t('عرفتها', 'Knew it'), Icons.check),
                (ReviewGrade.easy, context.t('سهلة', 'Easy'), Icons.done_all),
              ]) ...[
                Expanded(
                  child: _GradeButton(
                    label: label,
                    sub: days(g),
                    icon: icon,
                    primary: g == ReviewGrade.good,
                    onPressed: () => _grade(g),
                  ),
                ),
                if (g != ReviewGrade.easy) const SizedBox(width: 10),
              ],
            ],
          ),
      ],
    );
  }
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
    final child = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        children: [
          Icon(icon),
          const SizedBox(height: 4),
          Text(label),
          Text(sub, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
    return primary
        ? FilledButton(onPressed: onPressed, child: child)
        : OutlinedButton(onPressed: onPressed, child: child);
  }
}
