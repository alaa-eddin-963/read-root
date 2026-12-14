import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/l10n/l10n.dart';
import '../../bookmarks/bookmark_providers.dart';
import '../../../core/database/database_provider.dart';
import '../../export/annotation_backup.dart';
import '../../export/export_service.dart';
import '../../export/notes_appendix.dart';
import '../../library/domain/document.dart';
import '../../notes/data/notes_repository.dart';
import '../../notes/domain/note.dart';
import '../../notes/presentation/note_ink_canvas.dart';
import '../../pdf/page_render_cache.dart';
import '../../settings/data/app_settings.dart';

// -------------------------------------------------------------------------
// go to page

Future<int?> showGoToPageDialog(
  BuildContext context,
  int current,
  int pageCount,
) {
  final ctl = TextEditingController(text: '${current + 1}');
  String? error;
  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void submit() {
          final n = int.tryParse(ctl.text.trim());
          if (n == null || n < 1 || n > pageCount) {
            setState(
              () => error = ctx.t(
                'أدخل رقماً بين 1 و $pageCount',
                'Enter a number from 1 to $pageCount',
              ),
            );
            return;
          }
          Navigator.pop(ctx, n - 1);
        }

        return AlertDialog(
          title: Text(ctx.t('الانتقال إلى صفحة', 'Go to page')),
          content: TextField(
            controller: ctl,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(
              helperText: ctx.ofCount(current + 1, pageCount),
              errorText: error,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(ctx.t('إلغاء', 'Cancel')),
            ),
            FilledButton(onPressed: submit, child: Text(ctx.t('انتقال', 'Go'))),
          ],
        );
      },
    ),
  ).whenComplete(ctl.dispose);
}

// -------------------------------------------------------------------------
// contents (outline) and bookmarks

/// Returns the zero-based page the user picked, or null.
Future<int?> showContentsSheet(
  BuildContext context, {
  required PdfDocument pdf,
  required int documentId,
  required int currentPage,
}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 720),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.75,
      child: _ContentsSheet(pdf: pdf, documentId: documentId),
    ),
  );
}

class _ContentsSheet extends ConsumerStatefulWidget {
  const _ContentsSheet({required this.pdf, required this.documentId});
  final PdfDocument pdf;
  final int documentId;

  @override
  ConsumerState<_ContentsSheet> createState() => _ContentsSheetState();
}

class _ContentsSheetState extends ConsumerState<_ContentsSheet> {
  late final Future<List<(int, PdfOutlineNode)>> _outline = widget.pdf
      .loadOutline()
      .then(_flatten);

  static List<(int, PdfOutlineNode)> _flatten(List<PdfOutlineNode> nodes) {
    final out = <(int, PdfOutlineNode)>[];
    void walk(List<PdfOutlineNode> list, int depth) {
      for (final n in list) {
        out.add((depth, n));
        walk(n.children, depth + 1);
      }
    }

    walk(nodes, 0);
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final bookmarks = ref.watch(bookmarksProvider(widget.documentId));
    final notes = ref.watch(documentNotesProvider(widget.documentId));
    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          TabBar(
            tabs: [
              Tab(text: context.t('المحتويات', 'Contents')),
              Tab(text: context.t('العلامات', 'Bookmarks')),
              Tab(text: context.t('الملاحظات', 'Notes')),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                FutureBuilder(
                  future: _outline,
                  builder: (context, snap) {
                    if (!snap.hasData) {
                      return snap.hasError
                          ? _Empty(
                              context.t(
                                'تعذر قراءة الفهرس',
                                'Could not read the outline',
                              ),
                            )
                          : const Center(child: CircularProgressIndicator());
                    }
                    final items = snap.data!;
                    if (items.isEmpty) {
                      return _Empty(
                        context.t(
                          'لا يحتوي هذا الملف على فهرس.',
                          'This PDF has no table of contents.',
                        ),
                      );
                    }
                    return ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (context, i) {
                        final (depth, node) = items[i];
                        final page = node.dest?.pageNumber;
                        return ListTile(
                          contentPadding: EdgeInsetsDirectional.only(
                            start: 20.0 + depth * 20,
                            end: 20,
                          ),
                          title: Text(
                            node.title.trim().isEmpty ? '—' : node.title.trim(),
                            style: depth == 0
                                ? const TextStyle(fontWeight: FontWeight.w600)
                                : null,
                          ),
                          trailing: page == null ? null : Text('$page'),
                          enabled: page != null,
                          onTap: page == null
                              ? null
                              : () => Navigator.pop(context, page - 1),
                        );
                      },
                    );
                  },
                ),
                switch (bookmarks.value) {
                  null => const Center(child: CircularProgressIndicator()),
                  final list when list.isEmpty => _Empty(
                    context.t(
                      'لا توجد علامات بعد. استخدم زر العلامة في الشريط العلوي.',
                      'No bookmarks yet. Use the bookmark button in the top bar.',
                    ),
                  ),
                  final list => ListView(
                    children: [
                      for (final b in list)
                        ListTile(
                          leading: const Icon(Icons.bookmark_outline),
                          title: Text(
                            b.title.isEmpty
                                ? context.pageLabel(b.pageIndex + 1)
                                : b.title,
                          ),
                          subtitle: Text(context.formatDate(b.createdAt)),
                          onTap: () => Navigator.pop(context, b.pageIndex),
                          trailing: IconButton(
                            tooltip: context.t(
                              'حذف العلامة',
                              'Delete bookmark',
                            ),
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => ref
                                .read(databaseProvider)
                                .removeBookmark(widget.documentId, b.pageIndex),
                          ),
                        ),
                    ],
                  ),
                },
                switch (notes.value) {
                  null => const Center(child: CircularProgressIndicator()),
                  final list when list.isEmpty => _Empty(
                    context.t(
                      'لا توجد ملاحظات بعد. اختر أداة الملاحظة ثم مرّر القلم على جملة أو كلمة.',
                      'No notes yet. Pick the note tool, then run the pen over a sentence or word.',
                    ),
                  ),
                  final list => ListView.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) => _NoteTile(
                      note: list[i],
                      onTap: () => Navigator.pop(context, list[i].pageIndex),
                    ),
                  ),
                },
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One note in the Notes list: the passage, then the note (its text, or a
/// preview of the handwriting).
class _NoteTile extends StatelessWidget {
  const _NoteTile({required this.note, required this.onTap});
  final Note note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = Color(note.color);
    final body = note.body.trim();
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 4,
              height: 44,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    note.quote.isEmpty
                        ? context.t('منطقة محددة', 'Marked area')
                        : note.quote,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontStyle: FontStyle.italic,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (body.isNotEmpty)
                    Text(
                      body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge,
                    ),
                  if (note.ink.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: NoteInkThumbnail(
                        ink: note.ink,
                        size: const Size(160, 56),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text('${note.pageIndex + 1}', style: theme.textTheme.labelLarge),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

// -------------------------------------------------------------------------
// display options

Future<void> showDisplaySheet(
  BuildContext context, {
  required ReadingMode mode,
  required PageDirection direction,
  required ValueChanged<ReadingMode> onMode,
  required ValueChanged<PageDirection> onDirection,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => _DisplaySheet(
      mode: mode,
      direction: direction,
      onMode: onMode,
      onDirection: onDirection,
    ),
  );
}

class _DisplaySheet extends ConsumerStatefulWidget {
  const _DisplaySheet({
    required this.mode,
    required this.direction,
    required this.onMode,
    required this.onDirection,
  });
  final ReadingMode mode;
  final PageDirection direction;
  final ValueChanged<ReadingMode> onMode;
  final ValueChanged<PageDirection> onDirection;

  @override
  ConsumerState<_DisplaySheet> createState() => _DisplaySheetState();
}

class _DisplaySheetState extends ConsumerState<_DisplaySheet> {
  late ReadingMode _mode = widget.mode;
  late PageDirection _dir = widget.direction;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    Widget section(String title, Widget child) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: child),
        ],
      ),
    );
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            section(
              context.t('وضع القراءة (لهذا الملف)', 'Reading mode (this file)'),
              SegmentedButton<ReadingMode>(
                segments: [
                  ButtonSegment(
                    value: ReadingMode.page,
                    icon: const Icon(Icons.auto_stories_outlined),
                    label: Text(context.t('صفحة صفحة', 'Page by page')),
                  ),
                  ButtonSegment(
                    value: ReadingMode.continuous,
                    icon: const Icon(Icons.view_day_outlined),
                    label: Text(context.t('تمرير متصل', 'Continuous')),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (v) {
                  setState(() => _mode = v.first);
                  widget.onMode(v.first);
                },
              ),
            ),
            section(
              context.t(
                'اتجاه الصفحات (لهذا الملف)',
                'Page direction (this file)',
              ),
              SegmentedButton<PageDirection>(
                segments: [
                  ButtonSegment(
                    value: PageDirection.rtl,
                    icon: const Icon(Icons.format_textdirection_r_to_l),
                    label: Text(context.t('من اليمين (عربي)', 'Right to left')),
                  ),
                  ButtonSegment(
                    value: PageDirection.ltr,
                    icon: const Icon(Icons.format_textdirection_l_to_r),
                    label: Text(context.t('من اليسار', 'Left to right')),
                  ),
                ],
                selected: {_dir},
                onSelectionChanged: (v) {
                  setState(() => _dir = v.first);
                  widget.onDirection(v.first);
                },
              ),
            ),
            section(
              context.t('الملاءمة', 'Fit'),
              SegmentedButton<PageFitMode>(
                segments: [
                  ButtonSegment(
                    value: PageFitMode.page,
                    icon: const Icon(Icons.crop_portrait),
                    label: Text(context.t('الصفحة كاملة', 'Whole page')),
                  ),
                  ButtonSegment(
                    value: PageFitMode.width,
                    icon: const Icon(Icons.width_full_outlined),
                    label: Text(context.t('عرض الصفحة', 'Page width')),
                  ),
                ],
                selected: {s.fitMode},
                onSelectionChanged: (v) =>
                    n.update(s.copyWith(fitMode: v.first)),
              ),
            ),
            if (_mode == ReadingMode.page)
              section(
                context.t('تأثير قلب الصفحة', 'Page turn effect'),
                SegmentedButton<PageTransitionStyle>(
                  segments: [
                    ButtonSegment(
                      value: PageTransitionStyle.stack,
                      label: Text(context.t('كتاب', 'Book')),
                    ),
                    ButtonSegment(
                      value: PageTransitionStyle.slide,
                      label: Text(context.t('انزلاق', 'Slide')),
                    ),
                  ],
                  selected: {s.pageTransition},
                  onSelectionChanged: (v) =>
                      n.update(s.copyWith(pageTransition: v.first)),
                ),
              ),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(context.t('الكتابة بالإصبع', 'Draw with finger')),
              subtitle: Text(
                context.t(
                  'بإصبعين للتكبير والتحريك',
                  'Two fingers still zoom and pan',
                ),
              ),
              value: s.allowFingerDrawing,
              onChanged: (v) => n.update(s.copyWith(allowFingerDrawing: v)),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

// -------------------------------------------------------------------------
// thumbnail strip

class ThumbnailStrip extends StatefulWidget {
  const ThumbnailStrip({
    super.key,
    required this.cache,
    required this.current,
    required this.rtl,
    required this.onSelect,
  });

  final PageRenderCache cache;
  final int current;

  /// RTL documents list their pages right-to-left.
  final bool rtl;
  final ValueChanged<int> onSelect;

  @override
  State<ThumbnailStrip> createState() => _ThumbnailStripState();
}

class _ThumbnailStripState extends State<ThumbnailStrip> {
  static const double _h = 112, _gap = 10;
  final _scroll = ScrollController();

  double _itemWidth(int i) => _h * widget.cache.aspectOf(i) + _gap;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(jump: true));
  }

  @override
  void didUpdateWidget(ThumbnailStrip old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current) _reveal();
  }

  void _reveal({bool jump = false}) {
    if (!_scroll.hasClients) return;
    var x = 0.0;
    for (var i = 0; i < widget.current; i++) {
      x += _itemWidth(i);
    }
    final target =
        (x -
                _scroll.position.viewportDimension / 2 +
                _itemWidth(widget.current) / 2)
            .clamp(0.0, _scroll.position.maxScrollExtent);
    if (jump) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface.withValues(alpha: 0.96),
      child: SizedBox(
        height: _h + 36,
        child: Directionality(
          textDirection: widget.rtl ? TextDirection.rtl : TextDirection.ltr,
          child: ListView.builder(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            itemCount: widget.cache.pageCount,
            itemBuilder: (context, i) {
              final selected = i == widget.current;
              return Padding(
                padding: const EdgeInsetsDirectional.only(end: _gap),
                child: GestureDetector(
                  onTap: () => widget.onSelect(i),
                  child: Column(
                    children: [
                      Container(
                        height: _h,
                        width: _h * widget.cache.aspectOf(i),
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: selected
                                ? scheme.primary
                                : scheme.outlineVariant,
                            width: selected ? 2.5 : 1,
                          ),
                        ),
                        child: PageThumbnail(cache: widget.cache, page: i),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${i + 1}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontWeight: selected ? FontWeight.bold : null,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A small render of one page through the shared cache.
class PageThumbnail extends StatefulWidget {
  const PageThumbnail({super.key, required this.cache, required this.page});
  final PageRenderCache cache;
  final int page;

  @override
  State<PageThumbnail> createState() => _PageThumbnailState();
}

class _PageThumbnailState extends State<PageThumbnail> {
  ui.Image? _img;

  @override
  void initState() {
    super.initState();
    // Small fixed size: thumbnails of hundreds of pages stay within a few MB.
    widget.cache.get(widget.page, 256).then((img) {
      if (!mounted) {
        img?.dispose();
        return;
      }
      setState(() => _img = img);
    });
  }

  @override
  void dispose() {
    _img?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _img == null
      ? const ColoredBox(color: Colors.white)
      : RawImage(image: _img, fit: BoxFit.fill);
}

// -------------------------------------------------------------------------
// export / backup UI

void _snack(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Future<void> exportAnnotatedPdf(
  BuildContext context,
  WidgetRef ref,
  LibraryDocument doc, {
  String? password,
}) async {
  final progress = ValueNotifier<double?>(null);
  final nav = Navigator.of(context);
  final labels = NotesExportLabels(
    title: context.t('الملاحظات', 'Notes'),
    page: context.pageLabel,
    markedArea: context.t('منطقة محددة', 'Marked area'),
    seeHandwriting: (p) => context.t(
      'ملاحظة مكتوبة بخط اليد: انظر الصفحة $p',
      'Handwritten note: see page $p',
    ),
  );
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(ctx.t('جارٍ تجهيز النسخة…', 'Preparing the copy…')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder<double?>(
                valueListenable: progress,
                builder: (_, v, _) => LinearProgressIndicator(value: v),
              ),
              const SizedBox(height: 16),
              Text(
                ctx.t(
                  'تُضاف الكتابة كخطوط متجهة (Vector) إلى نسخة جديدة، والملاحظات كتعليقات بجانب النص وفي صفحات «الملاحظات» في آخرها؛ الملف الأصلي لا يتغير.',
                  'Ink is added as vector paths to a new copy, and notes as comments beside the text and on "Notes" pages at the end; the original file is not changed.',
                ),
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Uri? saved;
  Object? error;
  try {
    saved = await ref
        .read(exportServiceProvider)
        .exportAnnotatedPdf(
          doc,
          labels: labels,
          password: password,
          onProgress: (d, t) => progress.value = t == 0 ? null : d / t,
        );
  } catch (e) {
    error = e;
  } finally {
    nav.pop();
    progress.dispose();
  }
  if (!context.mounted) return;
  if (error != null) {
    _snack(context, context.t('تعذر التصدير: $error', 'Export failed: $error'));
  } else if (saved != null) {
    _snack(context, context.t('تم حفظ النسخة.', 'Copy saved.'));
  }
}

Future<void> exportBackup(
  BuildContext context,
  WidgetRef ref,
  LibraryDocument doc,
) async {
  try {
    final saved = await ref.read(exportServiceProvider).exportBackup(doc);
    if (saved != null && context.mounted) {
      _snack(context, context.t('تم حفظ النسخة الاحتياطية.', 'Backup saved.'));
    }
  } catch (e) {
    if (context.mounted) {
      _snack(context, context.t('تعذر الحفظ: $e', 'Could not save: $e'));
    }
  }
}

Future<void> restoreBackup(
  BuildContext context,
  WidgetRef ref,
  LibraryDocument doc,
) async {
  final svc = ref.read(exportServiceProvider);
  final AnnotationBackup? backup;
  try {
    backup = await svc.pickBackup();
  } on FormatException {
    if (context.mounted) {
      _snack(
        context,
        context.t(
          'هذا الملف ليس نسخة احتياطية صالحة من ReadRoot.',
          'This is not a valid ReadRoot backup.',
        ),
      );
    }
    return;
  }
  if (backup == null || !context.mounted) return;
  final title = backup.title;
  var result = await svc.restore(doc, backup);
  if (result.outcome == RestoreOutcome.otherDocument) {
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.t('نسخة لملف آخر', 'Backup of another file')),
        content: Text(
          ctx.t(
            'هذه النسخة الاحتياطية تخص «$title» وليس هذا الملف. قد لا تتطابق مواضع الكتابة. هل تريد الاستعادة على أي حال؟',
            'This backup belongs to "$title", not this file. Ink positions may not match. Restore anyway?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.t('استعادة', 'Restore')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    result = await svc.restore(doc, backup, force: true);
  }
  if (context.mounted) {
    _snack(
      context,
      context.t(
        'تمت استعادة ${result.strokes} خط.',
        'Restored ${result.strokes} strokes.',
      ),
    );
  }
}
