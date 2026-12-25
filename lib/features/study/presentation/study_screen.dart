import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../library/data/library_providers.dart';
import '../../library/domain/document.dart';
import '../data/study_repository.dart';
import '../domain/study_card.dart';
import 'book_review_screen.dart';
import 'passage_text.dart';
import 'study_card_sheet.dart';
import 'study_session_screen.dart';

/// All study cards by book, and today's review.
class StudyScreen extends ConsumerWidget {
  const StudyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(studyCardsProvider).value;
    final due = ref.watch(dueStudyCardsProvider).length;
    final docs = {
      for (final d
          in ref.watch(documentsProvider).value ?? const <LibraryDocument>[])
        d.id: d,
    };
    final books = <int?, List<StudyCard>>{};
    for (final c in loaded ?? const <StudyCard>[]) {
      (books[c.documentId] ??= []).add(c);
    }
    final rows = <Widget>[
      _DueCard(due: due),
      for (final MapEntry(key: id, value: cards) in books.entries) ...[
        _BookHeader(
          title: docs[id]?.title ?? cards.first.documentTitle,
          document: docs[id],
        ),
        for (final c in cards) _CardTile(key: ValueKey(c.id), card: c),
      ],
    ];
    return Scaffold(
      appBar: AppBar(title: Text(context.t('الدراسة', 'Study'))),
      body: loaded == null
          ? const Center(child: CircularProgressIndicator())
          : loaded.isEmpty
          ? const _Empty()
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  itemCount: rows.length,
                  itemBuilder: (_, i) => rows[i],
                ),
              ),
            ),
    );
  }
}

class _DueCard extends StatelessWidget {
  const _DueCard({required this.due});
  final int due;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              due == 0
                  ? context.t(
                      'لا شيء للمراجعة اليوم.',
                      'Nothing to review today.',
                    )
                  : context.t('للمراجعة اليوم: $due', 'Due today: $due'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          FilledButton.icon(
            onPressed: due == 0
                ? null
                : () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const StudySessionScreen(),
                    ),
                  ),
            icon: const Icon(Icons.school_outlined),
            label: Text(context.t('راجع', 'Review')),
          ),
        ],
      ),
    ),
  );
}

class _BookHeader extends StatelessWidget {
  const _BookHeader({required this.title, required this.document});
  final String title;

  /// Null when the book is no longer in the library.
  final LibraryDocument? document;

  @override
  Widget build(BuildContext context) {
    final d = document;
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (d != null)
            TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => BookReviewScreen(document: d),
                ),
              ),
              child: Text(context.t('دراسة الكتاب', 'Study this book')),
            ),
        ],
      ),
    );
  }
}

class _CardTile extends ConsumerWidget {
  const _CardTile({super.key, required this.card});
  final StudyCard card;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
    contentPadding: const EdgeInsetsDirectional.only(start: 8),
    title: PassageText(card.question, maxLines: 3),
    subtitle: PassageText(card.answer, maxLines: 2),
    onTap: () => showEditCardSheet(context, card),
    trailing: IconButton(
      tooltip: context.t('حذف البطاقة', 'Delete card'),
      icon: const Icon(Icons.delete_outline),
      onPressed: () => _delete(context, ref),
    ),
  );

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(studyRepositoryProvider);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.t('حذف هذه البطاقة؟', 'Delete this card?')),
        content: PassageText(card.question, maxLines: 4),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.t('حذف', 'Delete')),
          ),
        ],
      ),
    );
    if (ok == true) await repo.delete(card.id);
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          children: [
            Icon(
              Icons.school_outlined,
              size: 56,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              context.t('تذكّر ما تقرؤه', 'Remember what you read'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              context.t(
                'ظلّل الجمل المهمة أو اكتب ملاحظات عليها، ثم افتح «دراسة هذا الكتاب» من قائمة الكتاب وحوّلها إلى بطاقات. نذكّرك بها على فترات متباعدة.',
                'Highlight important sentences or add notes to them, then open "Study this book" from the book\'s menu and turn them into cards. They come back for review at growing intervals.',
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    ),
  );
}
