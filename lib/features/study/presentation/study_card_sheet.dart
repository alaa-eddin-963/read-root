import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../data/study_repository.dart';
import '../domain/cloze.dart';
import '../domain/study_card.dart';
import 'passage_text.dart';

/// Makes a card from [passage] of a book. Returns whether it was saved.
Future<bool> showNewCardSheet(
  BuildContext context, {
  required CardSource source,
  required String passage,
}) => _show(context, _CardSheet(source: source, passage: passage));

/// Edits [card]; its review schedule is kept.
Future<bool> showEditCardSheet(BuildContext context, StudyCard card) =>
    _show(context, _CardSheet(card: card));

Future<bool> _show(BuildContext context, Widget sheet) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (_) => sheet,
    ) ??
    false;

class _CardSheet extends ConsumerStatefulWidget {
  const _CardSheet({this.card, this.source, this.passage = ''});
  final StudyCard? card;
  final CardSource? source;
  final String passage;

  @override
  ConsumerState<_CardSheet> createState() => _CardSheetState();
}

class _CardSheetState extends ConsumerState<_CardSheet> {
  /// Longer passages would fill the sheet with words to tap.
  static const _maxWords = 120;

  late final _question = TextEditingController(text: widget.card?.question);
  late final _answer = TextEditingController(
    text: widget.card?.answer ?? widget.passage,
  );
  late final _words = clozeWords(widget.passage);
  final _hidden = <int>{};
  bool _hideWords = false;
  bool _saving = false;

  bool get _canHide => _words.length > 1 && _words.length <= _maxWords;

  @override
  void dispose() {
    _question.dispose();
    _answer.dispose();
    super.dispose();
  }

  ({String question, String answer}) get _result => _hideWords
      ? makeCloze(_words, _hidden)
      : (question: _question.text.trim(), answer: _answer.text.trim());

  bool get _complete {
    final r = _result;
    return r.question.isNotEmpty && r.answer.isNotEmpty;
  }

  Future<void> _save() async {
    if (_saving || !_complete) return;
    setState(() => _saving = true);
    final repo = ref.read(studyRepositoryProvider);
    final r = _result;
    final card = widget.card;
    if (card != null) {
      await repo.edit(card.id, question: r.question, answer: r.answer);
    } else {
      await repo.add(
        question: r.question,
        answer: r.answer,
        source: widget.source!,
        today: ref.read(todayProvider),
      );
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final insets = MediaQuery.viewInsetsOf(context);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + insets.bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.card == null
                ? context.t('بطاقة دراسة جديدة', 'New study card')
                : context.t('تعديل البطاقة', 'Edit card'),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          if (_canHide) ...[
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: false,
                  icon: const Icon(Icons.help_outline),
                  label: Text(context.t('سؤال', 'Question')),
                ),
                ButtonSegment(
                  value: true,
                  icon: const Icon(Icons.visibility_off_outlined),
                  label: Text(context.t('إخفاء كلمات', 'Hide words')),
                ),
              ],
              selected: {_hideWords},
              onSelectionChanged: (v) => setState(() => _hideWords = v.first),
            ),
            const SizedBox(height: 16),
          ],
          if (_hideWords) ..._gaps(context) else ..._fields(context),
          const SizedBox(height: 16),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton(
              onPressed: _complete && !_saving ? _save : null,
              child: Text(context.t('حفظ البطاقة', 'Save card')),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _fields(BuildContext context) => [
    TextField(
      controller: _question,
      autofocus: widget.card == null,
      minLines: 1,
      maxLines: 4,
      textDirection: _question.text.trim().isEmpty
          ? null
          : textDirectionOf(_question.text),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        border: const OutlineInputBorder(),
        labelText: context.t('السؤال', 'Question'),
        hintText: context.t(
          'مثال: لماذا…؟ ما الفرق بين…؟',
          'For example: Why…? What is the difference between…?',
        ),
      ),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _answer,
      minLines: 2,
      maxLines: 8,
      textDirection: _answer.text.trim().isEmpty
          ? null
          : textDirectionOf(_answer.text),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        border: const OutlineInputBorder(),
        labelText: context.t('الإجابة', 'Answer'),
      ),
    ),
  ];

  List<Widget> _gaps(BuildContext context) => [
    Text(
      context.t(
        'المس الكلمات التي تريد أن تتذكرها.',
        'Tap the words you want to remember.',
      ),
    ),
    const SizedBox(height: 12),
    Directionality(
      textDirection: textDirectionOf(widget.passage),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (var i = 0; i < _words.length; i++)
            _WordChip(
              word: _words[i],
              hidden: _hidden.contains(i),
              onTap: () => setState(() {
                if (!_hidden.remove(i)) _hidden.add(i);
              }),
            ),
        ],
      ),
    ),
  ];
}

class _WordChip extends StatelessWidget {
  const _WordChip({
    required this.word,
    required this.hidden,
    required this.onTap,
  });
  final String word;
  final bool hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: hidden,
      child: Material(
        color: hidden ? scheme.primary : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Text(
              word,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: hidden ? scheme.onPrimary : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
