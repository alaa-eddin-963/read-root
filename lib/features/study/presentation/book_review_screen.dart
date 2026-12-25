import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../../core/l10n/l10n.dart';
import '../../library/domain/document.dart';
import '../../notes/data/notes_repository.dart';
import '../../notes/domain/note.dart';
import '../../notes/presentation/note_ink_canvas.dart';
import '../../pdf/password_dialog.dart';
import '../../reader/presentation/reader_screen.dart';
import '../../vocabulary/data/vocabulary_repository.dart';
import '../data/book_highlights.dart';
import '../data/study_repository.dart';
import 'passage_text.dart';
import 'study_card_sheet.dart';
import 'study_session_screen.dart';

/// Everything worth remembering from one book: a summary written from
/// memory, its study cards, highlights, notes and saved words. Highlights
/// and notes can be turned into cards here.
///
/// Opened from the reader, [pdf] is the reader's document, and picking a
/// page pops with its index instead of opening a second reader.
class BookReviewScreen extends ConsumerStatefulWidget {
  const BookReviewScreen({super.key, required this.document, this.pdf});
  final LibraryDocument document;
  final PdfDocument? pdf;

  @override
  ConsumerState<BookReviewScreen> createState() => _BookReviewScreenState();
}

class _BookReviewScreenState extends ConsumerState<BookReviewScreen> {
  final _summary = TextEditingController();
  late final StudyRepository _repo = ref.read(studyRepositoryProvider);
  Timer? _saveTimer;
  String? _saved; // null until loaded
  BookHighlights? _highlights;

  /// Passages turned into cards since the screen opened.
  final _made = <String>{};

  LibraryDocument get _doc => widget.document;

  @override
  void initState() {
    super.initState();
    _loadSummary();
    _loadHighlights();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _save();
    _summary.dispose();
    super.dispose();
  }

  Future<void> _loadSummary() async {
    final text = (await _repo.review(_doc.id))?.summary ?? '';
    if (!mounted) return;
    setState(() {
      _summary.text = text;
      _saved = text;
    });
  }

  /// Saved while typing and on leaving; there is no save button to forget.
  void _summaryChanged(String _) {
    setState(() {}); // direction follows the text
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), _save);
  }

  void _save() {
    final text = _summary.text;
    if (_saved == null || text == _saved) return;
    _saved = text;
    unawaited(_repo.saveSummary(_doc.id, text));
  }

  Future<void> _loadHighlights({bool askPassword = false}) async {
    final found = await loadBookHighlights(
      ref,
      _doc,
      open: widget.pdf,
      prompt: askPassword
          ? (attempt) async => mounted
                ? showPasswordDialog(
                    context,
                    fileName: _doc.title,
                    attempt: attempt,
                  )
                : null
          : null,
    );
    if (mounted) setState(() => _highlights = found);
  }

  void _openPage(int page) {
    if (widget.pdf != null) {
      Navigator.pop(context, page);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(documentId: _doc.id, initialPage: page),
      ),
    );
  }

  Future<void> _makeCard(String key, int page, String passage) async {
    final saved = await showNewCardSheet(
      context,
      source: (documentId: _doc.id, title: _doc.title, page: page),
      passage: passage,
    );
    if (saved && mounted) setState(() => _made.add(key));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final finishedAt = ref.watch(bookReviewProvider(_doc.id)).value?.finishedAt;
    final notes =
        ref.watch(documentNotesProvider(_doc.id)).value ?? const <Note>[];
    final words = [
      for (final w in ref.watch(savedWordsProvider).value ?? const [])
        if (w.documentId == _doc.id) w,
    ];

    Widget title(String s) => Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 8),
      child: Text(
        s,
        style: theme.textTheme.titleMedium?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text(context.t('دراسة الكتاب', 'Study this book'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
            children: [
              PassageText(_doc.title, style: theme.textTheme.headlineSmall),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  context.t('أنهيت هذا الكتاب', 'I finished this book'),
                ),
                subtitle: finishedAt == null
                    ? null
                    : Text(context.formatDate(finishedAt)),
                value: finishedAt != null,
                onChanged: (v) => _repo.setFinished(_doc.id, v),
              ),
              title(context.t('ملخص من ذاكرتك', 'Summary from memory')),
              TextField(
                controller: _summary,
                enabled: _saved != null,
                minLines: 4,
                maxLines: 14,
                onChanged: _summaryChanged,
                textDirection: _summary.text.trim().isEmpty
                    ? null
                    : textDirectionOf(_summary.text),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  hintMaxLines: 4,
                  hintText: context.t(
                    'اكتب بكلماتك قبل أن تنظر في الأسفل: ما أهم الأفكار؟ ماذا ستستخدم؟',
                    'Write in your own words before looking below: what were the main ideas? What will you use?',
                  ),
                ),
              ),
              title(context.t('بطاقات الدراسة', 'Study cards')),
              _CardsSummary(documentId: _doc.id),
              title(context.t('ما ظلّلته', 'Highlights')),
              ..._highlightTiles(context),
              if (notes.isNotEmpty) ...[
                title(context.t('ملاحظاتك', 'Your notes')),
                for (final n in notes)
                  _PassageTile(
                    page: n.pageIndex,
                    made: _made.contains('n${n.id}'),
                    onOpen: () => _openPage(n.pageIndex),
                    onMakeCard: () => _makeCard(
                      'n${n.id}',
                      n.pageIndex,
                      n.quote.isEmpty ? n.body : n.quote,
                    ),
                    child: _NoteText(note: n),
                  ),
              ],
              if (words.isNotEmpty) ...[
                title(context.t('كلمات من هذا الكتاب', 'Words from this book')),
                for (final w in words)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            w.word,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Expanded(child: Text(w.meaning)),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _highlightTiles(BuildContext context) {
    final h = _highlights;
    if (h == null) {
      return const [
        Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    switch (h.state) {
      case HighlightsState.locked:
        return [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: () => _loadHighlights(askPassword: true),
              icon: const Icon(Icons.lock_open_outlined),
              label: Text(
                context.t(
                  'أدخل كلمة المرور لعرضها',
                  'Enter the password to show them',
                ),
              ),
            ),
          ),
        ];
      case HighlightsState.unavailable:
        return [
          Text(
            context.t(
              'تعذرت قراءة ملف PDF. افتح الكتاب من المكتبة لاختيار الملف من جديد.',
              'The PDF could not be read. Open the book from the library to find its file again.',
            ),
          ),
        ];
      case HighlightsState.ready:
        if (h.passages.isEmpty) {
          return [
            Text(
              context.t(
                'ظلّل الجمل المهمة وأنت تقرأ لتظهر هنا. الصفحات المصوّرة بلا نص لا تظهر.',
                'Highlight important sentences while reading and they appear here. Scanned pages without text do not.',
              ),
            ),
          ];
        }
        return [
          for (final (i, p) in h.passages.indexed)
            _PassageTile(
              page: p.page,
              made: _made.contains('h$i'),
              onOpen: () => _openPage(p.page),
              onMakeCard: () => _makeCard('h$i', p.page, p.text),
              child: PassageText(p.text),
            ),
        ];
    }
  }
}

/// How many cards the book has, and the way to today's review.
class _CardsSummary extends ConsumerWidget {
  const _CardsSummary({required this.documentId});
  final int documentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = [
      for (final c in ref.watch(studyCardsProvider).value ?? const [])
        if (c.documentId == documentId) c,
    ];
    final due = ref
        .watch(dueStudyCardsProvider)
        .where((c) => c.documentId == documentId)
        .length;
    if (all.isEmpty) {
      return Text(
        context.t(
          'لا بطاقات بعد. حوّل أهم الجمل في الأسفل إلى بطاقات، ثم راجعها هنا.',
          'No cards yet. Turn the key sentences below into cards, then review them here.',
        ),
      );
    }
    return Row(
      children: [
        Expanded(
          child: Text(
            context.t(
              'البطاقات: ${all.length} · للمراجعة اليوم: $due',
              'Cards: ${all.length} · Due today: $due',
            ),
          ),
        ),
        const SizedBox(width: 12),
        FilledButton.icon(
          onPressed: due == 0
              ? null
              : () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => StudySessionScreen(documentId: documentId),
                  ),
                ),
          icon: const Icon(Icons.school_outlined),
          label: Text(context.t('راجع', 'Review')),
        ),
      ],
    );
  }
}

class _PassageTile extends StatelessWidget {
  const _PassageTile({
    required this.page,
    required this.made,
    required this.onOpen,
    required this.onMakeCard,
    required this.child,
  });
  final int page;
  final bool made;
  final VoidCallback onOpen, onMakeCard;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          child,
          Row(
            children: [
              TextButton(
                onPressed: onOpen,
                child: Text(context.pageLabel(page + 1)),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: onMakeCard,
                icon: Icon(made ? Icons.check : Icons.add_card),
                label: Text(
                  made
                      ? context.t('أُضيفت بطاقة', 'Card added')
                      : context.t('اصنع بطاقة', 'Make a card'),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _NoteText extends StatelessWidget {
  const _NoteText({required this.note});
  final Note note;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (note.quote.isNotEmpty)
        PassageText(
          note.quote,
          style: const TextStyle(fontStyle: FontStyle.italic),
        ),
      if (note.body.isNotEmpty) ...[
        if (note.quote.isNotEmpty) const SizedBox(height: 6),
        PassageText(note.body),
      ],
      if (note.ink.isNotEmpty) ...[
        const SizedBox(height: 6),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: NoteInkThumbnail(ink: note.ink, size: const Size(200, 72)),
        ),
      ],
    ],
  );
}
