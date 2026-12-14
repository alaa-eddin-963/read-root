import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../../settings/data/app_settings.dart';
import '../data/translator.dart';
import '../data/vocabulary_repository.dart';
import '../data/word_translator.dart';
import '../domain/saved_word.dart';
import 'auto_translation.dart';
import 'word_context.dart';

/// Where a word is being saved from.
class WordSource {
  const WordSource({
    this.documentId,
    this.documentTitle = '',
    this.pageIndex,
    this.context = '',
  });
  final int? documentId;
  final String documentTitle;
  final int? pageIndex;
  final String context;
}

/// Full form for a word: edit a saved word, or type one (a scanned page
/// without text). Returns true if something was saved or deleted.
Future<bool?> showSaveWordSheet(
  BuildContext context, {
  required String word,
  WordSource source = const WordSource(),
  SavedWord? existing,
  String definition = '',
  VoidCallback? onOpenPage,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => _SaveWordSheet(
      word: word,
      source: source,
      existing: existing,
      definition: definition,
      onOpenPage: onOpenPage,
    ),
  );
}

class _SaveWordSheet extends ConsumerStatefulWidget {
  const _SaveWordSheet({
    required this.word,
    required this.source,
    required this.existing,
    required this.definition,
    required this.onOpenPage,
  });
  final String word;
  final WordSource source;
  final SavedWord? existing;
  final String definition;
  final VoidCallback? onOpenPage;

  @override
  ConsumerState<_SaveWordSheet> createState() => _SaveWordSheetState();
}

class _SaveWordSheetState extends ConsumerState<_SaveWordSheet>
    with WidgetsBindingObserver {
  late final _word = TextEditingController(
    text: widget.existing?.word ?? widget.word,
  );
  late final _meaning = TextEditingController(
    text: widget.existing?.meaning ?? '',
  );
  late final _definition = TextEditingController(
    text: widget.existing?.definition.isNotEmpty == true
        ? widget.existing!.definition
        : widget.definition,
  );
  late final _note = TextEditingController(text: widget.existing?.note ?? '');
  late final AutoTranslation _auto = AutoTranslation(
    ref.read(wordTranslatorProvider),
    preferredTarget: ref.read(settingsProvider).translateTo,
  )..addListener(_onTranslated);

  SavedWord? _existing;

  /// The last meaning filled in automatically; while the field still holds
  /// it (the user has not typed their own), it may be replaced.
  String? _autoMeaning;
  Timer? _retranslate;

  // Google Translate round trip: offer the clipboard only if it changed
  // while the user was there.
  String? _clipboardBefore;
  bool _awayAtGoogle = false;
  String? _clipboardSuggestion;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _existing = widget.existing;
    _word.addListener(_onWordEdited);
    _start();
  }

  Future<void> _start() async {
    if (_existing == null && widget.word.isNotEmpty) {
      final found = await ref
          .read(vocabularyRepositoryProvider)
          .find(widget.word);
      if (!mounted) return;
      if (found != null) {
        setState(() {
          _existing = found;
          _word.text = found.word;
          _meaning.text = found.meaning;
          if (found.definition.isNotEmpty) _definition.text = found.definition;
          _note.text = found.note;
        });
      }
    }
    if (_meaning.text.trim().isEmpty &&
        _word.text.trim().isNotEmpty &&
        ref.read(settingsProvider).autoTranslate) {
      await _auto.run(_word.text);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retranslate?.cancel();
    _word.removeListener(_onWordEdited);
    _auto.dispose();
    _word.dispose();
    _meaning.dispose();
    _definition.dispose();
    _note.dispose();
    super.dispose();
  }

  bool get _meaningIsAuto {
    final m = _meaning.text.trim();
    return m.isEmpty || m == _autoMeaning;
  }

  void _onTranslated() {
    if (!mounted) return;
    setState(() {
      final r = _auto.result;
      if (_auto.status == AutoStatus.done &&
          r != null &&
          r.isNotEmpty &&
          _auto.text == _word.text.trim() &&
          _meaningIsAuto) {
        _meaning.text = r;
        _autoMeaning = r;
      }
    });
  }

  void _onWordEdited() {
    _retranslate?.cancel();
    if (!ref.read(settingsProvider).autoTranslate || !_meaningIsAuto) return;
    _retranslate = Timer(
      const Duration(milliseconds: 700),
      () => _auto.run(_word.text),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awayAtGoogle) {
      _awayAtGoogle = false;
      _checkClipboard();
    }
  }

  Future<void> _checkClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted || text.isEmpty || text.length > 200) return;
    if (text == _clipboardBefore || text == _word.text.trim()) return;
    if (text == _meaning.text.trim()) return;
    setState(() => _clipboardSuggestion = text);
  }

  Future<void> _openGoogle() async {
    final w = _word.text.trim();
    if (w.isEmpty) return;
    _clipboardBefore = (await Clipboard.getData(
      Clipboard.kTextPlain,
    ))?.text?.trim();
    _awayAtGoogle = true;
    final r = await const Translator().translate(
      w,
      target: targetLanguageFor(w, ref.read(settingsProvider).translateTo),
    );
    if (!mounted) return;
    final returned = r.text?.trim() ?? '';
    if (returned.isNotEmpty && returned != w) {
      // Google Translate handed the translation back: use it directly.
      _awayAtGoogle = false;
      setState(() {
        _meaning.text = returned;
        _clipboardSuggestion = null;
      });
    } else if (r.result == TranslateResult.none) {
      _awayAtGoogle = false;
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    setState(() {
      _meaning.text = text;
      _clipboardSuggestion = null;
    });
  }

  Future<void> _save() async {
    final w = _word.text.trim();
    if (w.isEmpty) return;
    final repo = ref.read(vocabularyRepositoryProvider);
    final existing = _existing;
    if (existing != null) {
      await repo.update(
        existing.id,
        word: w,
        meaning: _meaning.text,
        definition: _definition.text,
        note: _note.text,
      );
    } else {
      await repo.save(
        word: w,
        meaning: _meaning.text,
        definition: _definition.text,
        note: _note.text,
        context: widget.source.context,
        documentId: widget.source.documentId,
        documentTitle: widget.source.documentTitle,
        pageIndex: widget.source.pageIndex,
        today: ref.read(todayProvider),
      );
    }
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final existing = _existing;
    if (existing == null) return;
    await ref.read(vocabularyRepositoryProvider).delete(existing.id);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final existing = _existing;
    final sentence = existing?.context.isNotEmpty == true
        ? existing!.context
        : widget.source.context;
    final page = existing?.pageIndex ?? widget.source.pageIndex;
    final book = existing?.documentTitle.isNotEmpty == true
        ? existing!.documentTitle
        : widget.source.documentTitle;
    final suggestion = _clipboardSuggestion;
    final auto = _autoMeaning != null && _meaning.text.trim() == _autoMeaning;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  existing != null
                      ? Icons.bookmark_added
                      : Icons.bookmark_add_outlined,
                  color: scheme.secondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    existing != null
                        ? context.t('كلمة محفوظة', 'Saved word')
                        : context.t('حفظ كلمة', 'Save a word'),
                    style: text.titleLarge,
                  ),
                ),
                if (existing != null)
                  IconButton(
                    tooltip: context.t('حذف الكلمة', 'Delete word'),
                    onPressed: _delete,
                    icon: Icon(Icons.delete_outline, color: scheme.error),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _word,
              autofocus: widget.word.isEmpty && existing == null,
              style: text.headlineSmall,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: context.t('الكلمة', 'Word'),
                helperText: widget.word.isEmpty && existing == null
                    ? context.t(
                        'لم يُعثر على نص في هذا الموضع (صفحة ممسوحة؟)؛ اكتب الكلمة.',
                        'No text found here (scanned page?); type the word.',
                      )
                    : null,
              ),
            ),
            if (sentence.isNotEmpty) ...[
              const SizedBox(height: 12),
              WordInContext(sentence: sentence, word: _word.text),
              ListenableBuilder(
                listenable: _auto,
                builder: (context, _) => SentenceTranslation(
                  sentence: sentence,
                  controller: _auto,
                  onKeep: (t) => setState(() {
                    _note.text = _note.text.trim().isEmpty
                        ? t
                        : '${_note.text.trim()}\n$t';
                  }),
                ),
              ),
            ],
            if (book.isNotEmpty || page != null) ...[
              const SizedBox(height: 6),
              Text(
                [
                  if (book.isNotEmpty) book,
                  if (page != null) context.pageLabel(page + 1),
                ].join(' • '),
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _meaning,
              maxLines: 3,
              minLines: 1,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: context.t('المعنى', 'Meaning'),
                helperText: auto
                    ? context.t(
                        'ترجمة تلقائية على الجهاز',
                        'Automatic translation (on device)',
                      )
                    : null,
                suffixIcon: IconButton(
                  tooltip: context.t('لصق', 'Paste'),
                  onPressed: _paste,
                  icon: const Icon(Icons.content_paste),
                ),
              ),
            ),
            const SizedBox(height: 6),
            ListenableBuilder(
              listenable: _auto,
              builder: (context, _) => TranslationStatusLine(
                controller: _auto,
                trailing: TextButton.icon(
                  onPressed: _openGoogle,
                  icon: const Icon(Icons.g_translate, size: 18),
                  label: const Text('Google Translate'),
                ),
              ),
            ),
            if (suggestion != null) ...[
              const SizedBox(height: 6),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ActionChip(
                  avatar: const Icon(Icons.content_paste, size: 18),
                  label: Text(
                    context.t(
                      'من Google Translate: «$suggestion»',
                      'From Google Translate: "$suggestion"',
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: () => setState(() {
                    _meaning.text = suggestion;
                    _clipboardSuggestion = null;
                  }),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _definition,
              maxLines: 4,
              minLines: 1,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: context.t(
                  'التعريف (إنجليزي)',
                  'Definition (English)',
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              maxLines: 3,
              minLines: 1,
              decoration: InputDecoration(
                labelText: context.t('ملاحظة (اختياري)', 'Note (optional)'),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                if (widget.onOpenPage != null && page != null)
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onOpenPage!();
                    },
                    icon: const Icon(Icons.menu_book_outlined),
                    label: Text(context.t('فتح الصفحة', 'Open page')),
                  ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(context.t('إلغاء', 'Cancel')),
                ),
                const SizedBox(width: 8),
                ListenableBuilder(
                  listenable: _word,
                  builder: (context, _) => FilledButton.icon(
                    onPressed: _word.text.trim().isEmpty ? null : _save,
                    icon: const Icon(Icons.check),
                    label: Text(context.t('حفظ', 'Save')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
