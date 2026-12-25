import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../library/data/library_providers.dart';
import '../../reader/presentation/reader_screen.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../../vocabulary/domain/review_schedule.dart';
import '../../vocabulary/presentation/grade_row.dart';
import '../data/study_repository.dart';
import '../domain/study_card.dart';
import 'passage_text.dart';

/// Reviews the study cards due today, of one book ([documentId]) or all:
/// recall the answer, reveal it, grade yourself. Cards graded "again" come
/// back before the session ends.
class StudySessionScreen extends ConsumerStatefulWidget {
  const StudySessionScreen({super.key, this.documentId});
  final int? documentId;

  @override
  ConsumerState<StudySessionScreen> createState() => _StudySessionScreenState();
}

class _StudySessionScreenState extends ConsumerState<StudySessionScreen> {
  /// Taken once, when the cards have loaded, so grading does not reshuffle
  /// the session.
  List<StudyCard>? _queue;
  int _total = 0;
  int _done = 0;
  bool _revealed = false;
  bool _grading = false;

  Future<void> _grade(ReviewGrade g) async {
    if (_grading) return;
    _grading = true;
    final c = _queue!.first;
    try {
      final next = await ref
          .read(studyRepositoryProvider)
          .grade(c, g, ref.read(todayProvider));
      if (!mounted) return;
      setState(() {
        _queue!.removeAt(0);
        if (g == ReviewGrade.again) {
          _queue!.add(c.withReview(next));
        } else {
          _done++;
        }
        _revealed = false;
      });
    } finally {
      _grading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(todayProvider);
    if (_queue == null && ref.watch(studyCardsProvider).hasValue) {
      _queue = [
        for (final c in ref.read(dueStudyCardsProvider))
          if (widget.documentId == null || c.documentId == widget.documentId) c,
      ];
      _total = _queue!.length;
    }
    final queue = _queue;
    if (queue == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('مراجعة البطاقات', 'Card review')),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: LinearProgressIndicator(
            value: _total == 0 ? 1 : _done / _total,
          ),
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: queue.isEmpty
                ? _finished(context)
                : _card(context, queue.first, today),
          ),
        ),
      ),
    );
  }

  Widget _finished(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        Icon(
          Icons.spa_outlined,
          size: 56,
          color: Theme.of(context).colorScheme.secondary,
        ),
        const SizedBox(height: 16),
        Text(
          context.t('أنهيت مراجعة اليوم', "Today's review is done"),
          style: text.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          context.t(
            'راجعت ${context.ofCount(_done, _total)}. تعود كل بطاقة قبل أن تنساها.',
            'You reviewed ${context.ofCount(_done, _total)}. Each card comes back before you forget it.',
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        FilledButton.tonal(
          onPressed: () => Navigator.pop(context),
          child: Text(context.t('رجوع', 'Back')),
        ),
      ],
    );
  }

  Widget _card(BuildContext context, StudyCard c, String today) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Column(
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
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  c.documentTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: text.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                PassageText(
                  c.question,
                  textAlign: TextAlign.center,
                  style: text.titleLarge,
                ),
                const SizedBox(height: 24),
                if (!_revealed)
                  Center(
                    child: FilledButton.tonalIcon(
                      onPressed: () => setState(() => _revealed = true),
                      icon: const Icon(Icons.visibility_outlined),
                      label: Text(context.t('إظهار الإجابة', 'Show answer')),
                    ),
                  )
                else ...[
                  const Divider(),
                  const SizedBox(height: 12),
                  PassageText(
                    c.answer,
                    textAlign: TextAlign.center,
                    style: text.titleMedium,
                  ),
                  OpenPageButton(card: c),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        if (_revealed)
          GradeRow(review: c.review, today: today, onGrade: _grade)
        else
          Text(
            context.t(
              'حاول أن تتذكر الإجابة أولاً.',
              'Try to recall the answer first.',
            ),
            textAlign: TextAlign.center,
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
      ],
    );
  }
}

/// Opens the card's page, if its book is still in the library.
class OpenPageButton extends ConsumerWidget {
  const OpenPageButton({super.key, required this.card});
  final StudyCard card;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = card.documentId, page = card.pageIndex;
    final docs = ref.watch(documentsProvider).value ?? const [];
    if (id == null || page == null || !docs.any((d) => d.id == id)) {
      return const SizedBox.shrink();
    }
    return Center(
      child: TextButton.icon(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => ReaderScreen(documentId: id, initialPage: page),
          ),
        ),
        icon: const Icon(Icons.menu_book_outlined),
        label: Text(context.pageLabel(page + 1)),
      ),
    );
  }
}
