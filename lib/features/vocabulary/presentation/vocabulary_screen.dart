import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/utils/text_fold.dart';
import '../../reader/presentation/reader_screen.dart';
import '../data/vocabulary_repository.dart';
import '../domain/saved_word.dart';
import 'review_screen.dart';
import 'save_word_sheet.dart';
import 'word_context.dart';

/// All saved words: search, filter to due words, edit, open where a word was
/// met, export as CSV, start a flashcard review.
class VocabularyScreen extends ConsumerStatefulWidget {
  const VocabularyScreen({super.key});

  @override
  ConsumerState<VocabularyScreen> createState() => _VocabularyScreenState();
}

class _VocabularyScreenState extends ConsumerState<VocabularyScreen> {
  final _search = TextEditingController();
  String _query = '';
  bool _dueOnly = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _export(List<SavedWord> words) async {
    final bytes = Uint8List.fromList(utf8.encode(wordsToCsv(words)));
    try {
      final saved = await FilePicker.saveFile(
        fileName: 'ReadRoot words.csv',
        bytes: bytes,
        mimeType: 'text/csv',
      );
      if (saved != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.t('تم حفظ القائمة.', 'List saved.'))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.t('تعذر الحفظ: $e', 'Could not save: $e')),
          ),
        );
      }
    }
  }

  void _openPage(SavedWord w) {
    final doc = w.documentId;
    if (doc == null) return;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(documentId: doc, initialPage: w.pageIndex),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(savedWordsProvider).value;
    final due = ref.watch(dueWordsProvider);
    final dueIds = {for (final w in due) w.id};
    final q = FoldedText(_query.trim()).text;
    final shown = [
      for (final w in all ?? const <SavedWord>[])
        if ((!_dueOnly || dueIds.contains(w.id)) &&
            (q.isEmpty ||
                w.normalized.contains(q) ||
                FoldedText(w.meaning).text.contains(q) ||
                FoldedText(w.definition).text.contains(q)))
          w,
    ];
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('كلماتي', 'My words')),
        actions: [
          IconButton(
            tooltip: context.t('تصدير CSV', 'Export CSV'),
            onPressed: (all == null || all.isEmpty) ? null : () => _export(all),
            icon: const Icon(Icons.file_download_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: due.isEmpty
            ? null
            : () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const ReviewScreen()),
              ),
        backgroundColor: due.isEmpty ? scheme.surfaceContainerHighest : null,
        icon: const Icon(Icons.style_outlined),
        label: Text(
          due.isEmpty
              ? context.t('لا مراجعة اليوم', 'Nothing to review')
              : context.t('مراجعة (${due.length})', 'Review (${due.length})'),
        ),
      ),
      body: all == null
          ? const Center(child: CircularProgressIndicator())
          : all.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.translate, size: 56, color: scheme.outline),
                      const SizedBox(height: 16),
                      Text(
                        context.t('لا كلمات محفوظة بعد', 'No saved words yet'),
                        style: text.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.t(
                          'في القارئ اختر أداة «حفظ كلمة» ثم المس أي كلمة لحفظها مع معناها والجملة التي وردت فيها.',
                          'In the reader, choose the "Save a word" tool and tap any word to keep it with its meaning and sentence.',
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _search,
                              onChanged: (v) => setState(() => _query = v),
                              decoration: InputDecoration(
                                hintText: context.t(
                                  'ابحث في الكلمات والمعاني',
                                  'Search words and meanings',
                                ),
                                prefixIcon: const Icon(Icons.search),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          FilterChip(
                            label: Text(
                              context.t(
                                'للمراجعة (${due.length})',
                                'Due (${due.length})',
                              ),
                            ),
                            selected: _dueOnly,
                            onSelected: (v) => setState(() => _dueOnly = v),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          context.t(
                            shown.length == 1
                                ? 'كلمة واحدة'
                                : '${shown.length} كلمة',
                            shown.length == 1
                                ? '1 word'
                                : '${shown.length} words',
                          ),
                          style: text.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                        itemCount: shown.length,
                        itemBuilder: (context, i) {
                          final w = shown[i];
                          return _WordCard(
                            word: w,
                            due: dueIds.contains(w.id),
                            onTap: () => showSaveWordSheet(
                              context,
                              word: w.word,
                              existing: w,
                              onOpenPage: w.documentId == null
                                  ? null
                                  : () => _openPage(w),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _WordCard extends StatelessWidget {
  const _WordCard({required this.word, required this.due, required this.onTap});
  final SavedWord word;
  final bool due;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final w = word;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    w.word,
                    style: text.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      w.meaning.isEmpty
                          ? context.t('بلا معنى بعد', 'no meaning yet')
                          : w.meaning,
                      style: text.titleMedium?.copyWith(
                        color: w.meaning.isEmpty
                            ? scheme.outline
                            : scheme.onSurface,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (due)
                    Tooltip(
                      message: context.t('للمراجعة اليوم', 'Due today'),
                      child: Icon(
                        Icons.schedule,
                        size: 18,
                        color: scheme.secondary,
                      ),
                    ),
                ],
              ),
              if (w.definition.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  w.definition.split('\n').first,
                  textDirection: TextDirection.ltr,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium,
                ),
              ],
              if (w.context.isNotEmpty) ...[
                const SizedBox(height: 6),
                WordInContext(sentence: w.context, word: w.word, maxLines: 2),
              ],
              if (w.documentTitle.isNotEmpty || w.pageIndex != null) ...[
                const SizedBox(height: 6),
                Text(
                  [
                    if (w.documentTitle.isNotEmpty) w.documentTitle,
                    if (w.pageIndex != null)
                      context.pageLabel(w.pageIndex! + 1),
                  ].join(' • '),
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
