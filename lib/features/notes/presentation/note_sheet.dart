import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../annotation/domain/ink_input.dart';
import '../../annotation/presentation/handwriting_sheet.dart';
import '../data/notes_repository.dart';
import '../../study/presentation/study_card_sheet.dart';
import '../domain/note.dart';
import 'note_ink_canvas.dart';

/// Opens [note] for writing and saves it when the card closes. A new note
/// ([isNew]) left empty is not kept.
Future<void> showNoteSheet(
  BuildContext context,
  Note note, {
  bool isNew = false,
  required String bookTitle,
}) async {
  final repo = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(notesRepositoryProvider);
  final draft = _Draft(note);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 760),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.9,
      child: _NoteSheet(draft: draft, isNew: isNew, bookTitle: bookTitle),
    ),
  );
  if (draft.deleted) {
    if (!isNew) await repo.delete(note.id);
    return;
  }
  final n = draft.note;
  if (isNew && n.isEmpty) return;
  if (isNew || draft.changed) {
    await repo.save(n.copyWith(updatedAt: DateTime.now()));
  }
}

/// What the card is editing; read back once it closes.
class _Draft {
  _Draft(this.note);
  Note note;
  bool changed = false;
  bool deleted = false;
}

final _arabic = RegExp(r'[؀-ۿ]');

TextDirection _directionOf(String s) =>
    _arabic.hasMatch(s) ? TextDirection.rtl : TextDirection.ltr;

class _NoteSheet extends ConsumerStatefulWidget {
  const _NoteSheet({
    required this.draft,
    required this.isNew,
    required this.bookTitle,
  });
  final _Draft draft;
  final bool isNew;
  final String bookTitle;

  @override
  ConsumerState<_NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends ConsumerState<_NoteSheet> {
  late final _body = TextEditingController(text: widget.draft.note.body);
  late final _ink = NoteInkController(widget.draft.note.ink);

  Note get _note => widget.draft.note;

  @override
  void initState() {
    super.initState();
    _body.addListener(_sync);
    _ink.addListener(_sync);
  }

  @override
  void dispose() {
    _body.dispose();
    _ink.dispose();
    super.dispose();
  }

  void _sync() {
    final d = widget.draft;
    final body = _body.text;
    final ink = _ink.strokes;
    if (body == d.note.body && identical(ink, d.note.ink)) return;
    d
      ..note = d.note.copyWith(body: body, ink: ink)
      ..changed = true;
  }

  void _setColor(int c) {
    setState(() {
      widget.draft
        ..note = _note.copyWith(color: c)
        ..changed = true;
    });
  }

  Future<void> _convert() async {
    final ink = inkFromStrokes(_ink.strokes, 1);
    if (ink.isEmpty) return;
    final text = await showHandwritingSheet(
      context,
      ink: ink,
      actionLabel: context.t('أضف إلى الملاحظة', 'Add to note'),
      actionIcon: Icons.note_add_outlined,
    );
    if (text == null || !mounted) return;
    final current = _body.text.trimRight();
    _body.text = current.isEmpty ? text : '$current\n$text';
  }

  /// A card from the passage, or from the typed note on pages without text.
  Future<void> _makeCard() async {
    final messenger = ScaffoldMessenger.of(context);
    final added = context.t('أُضيفت بطاقة الدراسة.', 'Study card added.');
    final saved = await showNewCardSheet(
      context,
      source: (
        documentId: _note.documentId,
        title: widget.bookTitle,
        page: _note.pageIndex,
      ),
      passage: _note.quote.isEmpty ? _note.body.trim() : _note.quote,
    );
    if (saved) messenger.showSnackBar(SnackBar(content: Text(added)));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.t('حذف هذه الملاحظة؟', 'Delete this note?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.t('حذف', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    widget.draft.deleted = true;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = Color(_note.color);
    final insets = MediaQuery.viewInsetsOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + insets.bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                widget.isNew
                    ? context.t('ملاحظة جديدة', 'New note')
                    : context.t('ملاحظة', 'Note'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(width: 16),
              for (final c in kNoteColors)
                _ColorDot(
                  color: Color(c),
                  selected: c == _note.color,
                  onTap: () => _setColor(c),
                ),
              const Spacer(),
              if (!widget.isNew)
                IconButton(
                  tooltip: context.t('حذف الملاحظة', 'Delete note'),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _delete,
                ),
              const SizedBox(width: 4),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: Text(context.t('تم', 'Done')),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _Quote(note: _note, color: color),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: context.t('اصنع بطاقة دراسة', 'Make a study card'),
                icon: const Icon(Icons.add_card),
                onPressed: _makeCard,
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _body,
            minLines: 1,
            maxLines: 5,
            textDirection: _body.text.trim().isEmpty
                ? null
                : _directionOf(_body.text),
            onChanged: (_) => setState(() {}), // direction follows the text
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              isDense: true,
              hintText: context.t(
                'اكتب ملاحظتك هنا، أو بالقلم في الأسفل',
                'Type your note here, or write below with the pen',
              ),
            ),
          ),
          const SizedBox(height: 8),
          ListenableBuilder(
            listenable: _ink,
            builder: (context, _) => Row(
              children: [
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: false,
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: context.t('قلم', 'Pen'),
                    ),
                    ButtonSegment(
                      value: true,
                      icon: const Icon(Icons.auto_fix_normal_outlined),
                      tooltip: context.t('ممحاة', 'Eraser'),
                    ),
                  ],
                  selected: {_ink.eraser},
                  onSelectionChanged: (v) => _ink.eraser = v.first,
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: context.t('تراجع', 'Undo'),
                  icon: const Icon(Icons.undo),
                  onPressed: _ink.canUndo ? _ink.undo : null,
                ),
                IconButton(
                  tooltip: context.t('إعادة', 'Redo'),
                  icon: const Icon(Icons.redo),
                  onPressed: _ink.canRedo ? _ink.redo : null,
                ),
                IconButton(
                  tooltip: context.t('مسح الكتابة', 'Clear writing'),
                  icon: const Icon(Icons.layers_clear_outlined),
                  onPressed: _ink.strokes.isEmpty ? null : _ink.clear,
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _ink.strokes.isEmpty ? null : _convert,
                  icon: const Icon(Icons.text_fields),
                  label: Text(context.t('تحويل إلى نص', 'Convert to text')),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(12),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: NoteInkCanvas(controller: _ink),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The passage the note is about.
class _Quote extends StatelessWidget {
  const _Quote({required this.note, required this.color});
  final Note note;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final page = context.pageLabel(note.pageIndex + 1);
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        border: BorderDirectional(start: BorderSide(color: color, width: 4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (note.quote.isNotEmpty)
            Text(
              note.quote,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              textDirection: _directionOf(note.quote),
              style: theme.textTheme.bodyLarge?.copyWith(
                fontStyle: FontStyle.italic,
              ),
            ),
          Text(
            note.quote.isEmpty
                ? context.t('منطقة محددة · $page', 'Marked area · $page')
                : page,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.color,
    required this.selected,
    required this.onTap,
  });
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkResponse(
    onTap: onTap,
    radius: 20,
    child: Padding(
      padding: const EdgeInsets.all(5),
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: selected
              ? Border.all(
                  color: Theme.of(context).colorScheme.onSurface,
                  width: 2.5,
                )
              : null,
        ),
      ),
    ),
  );
}
