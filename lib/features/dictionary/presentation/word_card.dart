import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../../settings/data/app_settings.dart';
import '../../vocabulary/data/translator.dart';
import '../../vocabulary/data/vocabulary_repository.dart';
import '../../vocabulary/data/word_translator.dart';
import '../../vocabulary/domain/saved_word.dart';
import '../../vocabulary/presentation/auto_translation.dart';
import '../../vocabulary/presentation/save_word_sheet.dart';
import '../../vocabulary/presentation/word_context.dart';
import '../data/dictionary.dart';
import '../data/pronunciation.dart';
import '../domain/lemmatizer.dart';

/// The card shown when a word is tapped: translation, English definitions,
/// pronunciation, the sentence from the book, and one-tap save.
Future<void> showWordCard(
  BuildContext context, {
  required String word,
  required WordSource source,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(
      maxWidth: 640,
      maxHeight: MediaQuery.sizeOf(context).height * 0.8,
    ),
    builder: (_) => WordCard(word: word, source: source),
  );
}

class WordCard extends ConsumerStatefulWidget {
  const WordCard({super.key, required this.word, required this.source});
  final String word;
  final WordSource source;

  @override
  ConsumerState<WordCard> createState() => _WordCardState();
}

class _WordCardState extends ConsumerState<WordCard> {
  late final AutoTranslation _auto = AutoTranslation(
    ref.read(wordTranslatorProvider),
    preferredTarget: ref.read(settingsProvider).translateTo,
  );

  Lookup? _lookup;
  bool _dictionaryMissing = false;
  SavedWord? _saved;
  bool _saving = false;
  bool _showAll = false;
  bool _speakFailed = false;

  bool get _english => detectLanguage(widget.word) == 'en';

  /// What is saved, translated and spoken: the base form when known.
  String get _headword {
    final l = _lookup;
    if (l != null && l.found) return l.lemma;
    return widget.word.trim();
  }

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (_english) {
      final dict = await ref.read(englishDictionaryProvider.future);
      if (!mounted) return;
      setState(() {
        _dictionaryMissing = dict == null;
        _lookup = dict?.lookup(widget.word);
      });
    }
    final repo = ref.read(vocabularyRepositoryProvider);
    final saved =
        await repo.find(_headword) ??
        (_headword == widget.word ? null : await repo.find(widget.word));
    if (!mounted) return;
    setState(() => _saved = saved);
    if (saved != null && saved.meaning.isNotEmpty) return;
    if (ref.read(settingsProvider).autoTranslate) await _auto.run(_headword);
  }

  @override
  void dispose() {
    _auto.dispose();
    super.dispose();
  }

  Future<void> _speak() async {
    final ok = await ref.read(pronouncerProvider).speak(_headword);
    if (mounted && !ok) setState(() => _speakFailed = true);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final repo = ref.read(vocabularyRepositoryProvider);
    final id = await repo.save(
      word: _headword,
      meaning: _auto.result ?? '',
      definition: _lookup?.summary() ?? '',
      context: widget.source.context,
      documentId: widget.source.documentId,
      documentTitle: widget.source.documentTitle,
      pageIndex: widget.source.pageIndex,
      today: ref.read(todayProvider),
    );
    final saved = await repo.find(_headword);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = saved?.id == id ? saved : _saved;
    });
  }

  Future<void> _edit() async {
    final saved = _saved;
    Navigator.pop(context);
    await showSaveWordSheet(
      context,
      word: _headword,
      existing: saved,
      definition: _lookup?.summary() ?? '',
      source: widget.source,
    );
  }

  Future<void> _google() => const Translator().translate(
    _headword,
    target: targetLanguageFor(
      _headword,
      ref.read(settingsProvider).translateTo,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final lookup = _lookup;
    final saved = _saved;
    final inflected =
        lookup != null &&
        lookup.found &&
        lookup.lemma != cleanWord(widget.word);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // --- headword ------------------------------------------------
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _headword,
                        style: text.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (inflected)
                        Text(
                          context.t(
                            'من: ${widget.word.trim()}',
                            'from: ${widget.word.trim()}',
                          ),
                          style: text.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: _speakFailed
                      ? context.t(
                          'لا يوجد صوت مثبت لهذه اللغة',
                          'No voice installed for this language',
                        )
                      : context.t('نطق', 'Pronounce'),
                  onPressed: _speak,
                  icon: Icon(
                    _speakFailed
                        ? Icons.volume_off_outlined
                        : Icons.volume_up_outlined,
                  ),
                ),
                IconButton(
                  tooltip: saved != null
                      ? context.t('محفوظة: تعديل', 'Saved: edit')
                      : context.t('حفظ الكلمة', 'Save word'),
                  onPressed: _saving ? null : (saved != null ? _edit : _save),
                  icon: Icon(
                    saved != null ? Icons.star : Icons.star_border,
                    color: saved != null ? scheme.secondary : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // --- translation ----------------------------------------
                    ListenableBuilder(
                      listenable: _auto,
                      builder: (context, _) {
                        final meaning = saved?.meaning.isNotEmpty == true
                            ? saved!.meaning
                            : _auto.result;
                        if (meaning != null &&
                            (saved?.meaning.isNotEmpty == true ||
                                _auto.status == AutoStatus.done)) {
                          return Text(
                            meaning,
                            textDirection: detectLanguage(meaning) == 'ar'
                                ? TextDirection.rtl
                                : TextDirection.ltr,
                            style: text.titleLarge?.copyWith(
                              color: scheme.secondary,
                              fontWeight: FontWeight.w600,
                            ),
                          );
                        }
                        return TranslationStatusLine(controller: _auto);
                      },
                    ),
                    const SizedBox(height: 12),
                    // --- definitions -----------------------------------------
                    if (_english) ..._definitions(context, lookup),
                    // --- sentence ---------------------------------------------
                    if (widget.source.context.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      WordInContext(
                        sentence: widget.source.context,
                        word: widget.word,
                      ),
                      ListenableBuilder(
                        listenable: _auto,
                        builder: (context, _) => SentenceTranslation(
                          sentence: widget.source.context,
                          controller: _auto,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            // --- actions ---------------------------------------------------
            Row(
              children: [
                TextButton.icon(
                  onPressed: _google,
                  icon: const Icon(Icons.g_translate, size: 18),
                  label: const Text('Google'),
                ),
                const Spacer(),
                if (saved != null) ...[
                  TextButton.icon(
                    onPressed: _edit,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(context.t('تعديل', 'Edit')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: null,
                    icon: const Icon(Icons.check),
                    label: Text(context.t('محفوظة', 'Saved')),
                  ),
                ] else
                  ListenableBuilder(
                    listenable: _auto,
                    builder: (context, _) => FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: const Icon(Icons.star_border),
                      label: Text(context.t('حفظ الكلمة', 'Save word')),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _definitions(BuildContext context, Lookup? lookup) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    if (_dictionaryMissing) {
      return [
        Text(
          context.t('القاموس غير متاح.', 'The dictionary is not available.'),
          style: text.bodySmall,
        ),
      ];
    }
    if (lookup == null) {
      return [const LinearProgressIndicator()];
    }
    if (!lookup.found) {
      return [
        Text(
          context.t(
            'غير موجودة في القاموس دون اتصال (قد تكون اسماً علماً أو مصطلحاً).',
            'Not in the offline dictionary (it may be a name or a term).',
          ),
          style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ];
    }
    final perPos = _showAll ? 99 : 2;
    final total = lookup.entries.fold(0, (n, e) => n + e.senses.length);
    final shown = lookup.entries.fold(
      0,
      (n, e) => n + e.senses.length.clamp(0, perPos),
    );
    return [
      for (final e in lookup.entries) ...[
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(_posLabel(context, e.pos), style: text.labelMedium),
              ),
              if (e.lemma != lookup.lemma) ...[
                const SizedBox(width: 8),
                Text(e.lemma, style: text.labelLarge),
              ],
            ],
          ),
        ),
        for (final (i, s) in e.senses.take(perPos).indexed)
          Directionality(
            textDirection: TextDirection.ltr,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 22,
                    child: Text('${i + 1}.', style: text.bodyMedium),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.definition, style: text.bodyLarge),
                        if (s.examples.isNotEmpty)
                          Text(
                            '“${s.examples.first}”',
                            style: text.bodyMedium?.copyWith(
                              fontStyle: FontStyle.italic,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        if (s.synonyms.isNotEmpty)
                          Text(
                            '≈ ${s.synonyms.join(', ')}',
                            style: text.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
      if (total > shown || _showAll)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () => setState(() => _showAll = !_showAll),
            child: Text(
              _showAll
                  ? context.t('معانٍ أقل', 'Fewer meanings')
                  : context.t('كل المعاني ($total)', 'All meanings ($total)'),
            ),
          ),
        ),
    ];
  }

  static String _posLabel(BuildContext context, Pos p) => switch (p) {
    Pos.n => context.t('اسم', 'noun'),
    Pos.v => context.t('فعل', 'verb'),
    Pos.a => context.t('صفة', 'adjective'),
    Pos.r => context.t('ظرف', 'adverb'),
  };
}
