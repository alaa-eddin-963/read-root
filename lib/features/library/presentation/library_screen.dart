import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/utils/app_storage.dart';
import '../../reader/presentation/reader_screen.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../../reading_progress/domain/reading_day.dart';
import '../../reading_progress/presentation/progress_screen.dart';
import '../../reading_progress/presentation/widgets/today_goal_card.dart';
import '../../search/presentation/search_screen.dart';
import '../../settings/data/app_settings.dart';
import '../../settings/presentation/settings_screen.dart';
import '../data/collections_repository.dart';
import '../data/document_repository.dart';
import '../data/library_providers.dart';
import '../domain/document.dart';
import '../domain/library_filter.dart';
import '../../study/data/study_repository.dart';
import '../../study/presentation/book_review_screen.dart';
import '../../study/presentation/study_screen.dart';
import '../../vocabulary/data/vocabulary_repository.dart';
import '../../vocabulary/presentation/vocabulary_screen.dart';
import 'collections_sheet.dart';
import 'import_flow.dart';
import 'library_filter_bar.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _search = TextEditingController();
  String _query = '';
  LibraryFilter _filter = const StatusFilter(BookStatus.all);
  bool _importing = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(int id) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(documentId: id)));

  void _searchEverything() => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => SearchScreen(query: _query)));

  Future<void> _import() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      await pickAndImport(
        context,
        ref,
        onOpen: (id) {
          // A filter could hide the new book on the way back.
          setState(() => _filter = const StatusFilter(BookStatus.all));
          _open(id);
        },
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final docsAsync = ref.watch(documentsProvider);
    final sort = ref.watch(settingsProvider.select((s) => s.librarySort));
    final scheme = Theme.of(context).colorScheme;
    final docs = docsAsync.value;
    final collections =
        ref.watch(collectionsProvider).value ?? const <BookCollection>[];
    final finished = ref.watch(finishedBooksProvider).value ?? const <int>{};
    // A deleted collection shows all books again.
    final filter = switch (_filter) {
      CollectionFilter(:final id) when !collections.any((c) => c.id == id) =>
        const StatusFilter(BookStatus.all),
      final f => f,
    };
    final visible = docs == null
        ? const <LibraryDocument>[]
        : sortDocuments(
            filterDocuments(docs, filter, finished, collections),
            sort,
            query: _query,
          );

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: Row(
          children: [
            // Phones need the room for the buttons.
            if (MediaQuery.sizeOf(context).width >= 480) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/icons/app_logo.png',
                  width: 32,
                  height: 32,
                ),
              ),
              const SizedBox(width: 12),
            ],
            Flexible(
              child: Text(
                context.t('مكتبتي', 'My library'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: context.t('البحث في كل شيء', 'Search everything'),
            onPressed: _searchEverything,
            icon: const Icon(Icons.manage_search),
          ),
          Consumer(
            builder: (context, ref, _) {
              final due = ref.watch(dueWordsProvider).length;
              return IconButton(
                tooltip: context.t('كلماتي', 'My words'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const VocabularyScreen(),
                  ),
                ),
                icon: Badge(
                  isLabelVisible: due > 0,
                  label: Text('$due'),
                  child: const Icon(Icons.translate),
                ),
              );
            },
          ),
          Consumer(
            builder: (context, ref, _) {
              final due = ref.watch(dueStudyCardsProvider).length;
              return IconButton(
                tooltip: context.t('الدراسة', 'Study'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const StudyScreen()),
                ),
                icon: Badge(
                  isLabelVisible: due > 0,
                  label: Text('$due'),
                  child: const Icon(Icons.school_outlined),
                ),
              );
            },
          ),
          IconButton(
            tooltip: context.t('قراءتي', 'My reading'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const ProgressScreen()),
            ),
            icon: const Icon(Icons.insights_outlined),
          ),
          IconButton(
            tooltip: context.t('الإعدادات', 'Settings'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _importing ? null : _import,
        icon: _importing
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.add),
        label: Text(context.t('استيراد PDF', 'Import PDF')),
      ),
      body: docsAsync.hasError
          ? Center(child: Text('${docsAsync.error}'))
          : docs == null
          ? const Center(child: CircularProgressIndicator())
          : docs.isEmpty
          ? _EmptyLibrary(onImport: _import)
          : CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: LayoutBuilder(
                      builder: (context, c) {
                        final searchBox = TextField(
                          controller: _search,
                          onChanged: (v) => setState(() => _query = v),
                          decoration: InputDecoration(
                            hintText: context.t(
                              'ابحث بالعنوان',
                              'Search by title',
                            ),
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: context.t('مسح', 'Clear'),
                                    icon: const Icon(Icons.close),
                                    onPressed: () => setState(() {
                                      _search.clear();
                                      _query = '';
                                    }),
                                  ),
                          ),
                        );
                        final sortMenu = _SortMenu(
                          sort: sort,
                          onChanged: (v) {
                            final s = ref.read(settingsProvider);
                            ref
                                .read(settingsProvider.notifier)
                                .update(s.copyWith(librarySort: v));
                          },
                        );
                        if (c.maxWidth >= 860) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              const SizedBox(
                                width: 380,
                                child: TodayGoalCard(),
                              ),
                              const SizedBox(width: 20),
                              Expanded(child: searchBox),
                              const SizedBox(width: 8),
                              sortMenu,
                            ],
                          );
                        }
                        return Column(
                          children: [
                            const TodayGoalCard(),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(child: searchBox),
                                const SizedBox(width: 8),
                                sortMenu,
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: LibraryFilterBar(
                    filter: filter,
                    collections: collections,
                    onChanged: (f) => setState(() => _filter = f),
                  ),
                ),
                if (_query.trim().isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: _searchEverything,
                          icon: const Icon(Icons.manage_search),
                          label: Text(
                            context.t(
                              'ابحث أيضاً داخل الكتب والملاحظات والكلمات',
                              'Search inside books, notes and words too',
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (visible.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(32, 32, 32, 100),
                        child: Text(
                          _query.trim().isNotEmpty
                              ? context.t(
                                  'لا توجد نتائج لـ «$_query»',
                                  'No results for "$_query"',
                                )
                              : _emptyFilter(context, filter),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 220,
                            mainAxisSpacing: 20,
                            crossAxisSpacing: 20,
                            childAspectRatio: 0.56,
                          ),
                      delegate: SliverChildBuilderDelegate(
                        (context, i) => DocumentCard(
                          key: ValueKey(visible[i].id),
                          document: visible[i],
                          onOpen: () => _open(visible[i].id),
                        ),
                        childCount: visible.length,
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

String _emptyFilter(BuildContext context, LibraryFilter f) => switch (f) {
  CollectionFilter() => context.t(
    'لا كتب في هذه المجموعة بعد. أضفها من قائمة خيارات الكتاب.',
    "No books in this collection yet. Add them from a book's options menu.",
  ),
  StatusFilter(status: BookStatus.finished) => context.t(
    'لا كتب منتهية بعد. اختر «أنهيت هذا الكتاب» من قائمة خيارات الكتاب.',
    'No finished books yet. Choose "Mark as finished" in a book\'s options menu.',
  ),
  StatusFilter() => context.t('لا كتب هنا.', 'No books here.'),
};

class _SortMenu extends StatelessWidget {
  const _SortMenu({required this.sort, required this.onChanged});
  final LibrarySort sort;
  final ValueChanged<LibrarySort> onChanged;

  @override
  Widget build(BuildContext context) {
    String label(LibrarySort s) => switch (s) {
      LibrarySort.recent => context.t('الأحدث فتحاً', 'Recently opened'),
      LibrarySort.title => context.t('العنوان', 'Title'),
      LibrarySort.progress => context.t('نسبة التقدم', 'Progress'),
    };
    return PopupMenuButton<LibrarySort>(
      tooltip: context.t('ترتيب', 'Sort'),
      initialValue: sort,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final s in LibrarySort.values)
          CheckedPopupMenuItem(
            value: s,
            checked: s == sort,
            child: Text(label(s)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.sort),
            const SizedBox(width: 6),
            Text(label(sort)),
          ],
        ),
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onImport});
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: Image.asset(
                  'assets/icons/app_logo.png',
                  width: 120,
                  height: 120,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                context.t('ابدأ مكتبتك', 'Start your library'),
                style: text.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                context.t(
                  'استورد ملف PDF واكتب عليه بقلم S Pen كما تكتب على الورق. يبقى الملف الأصلي كما هو دائماً.',
                  'Import a PDF and write on it with the S Pen as you would on paper. The original file always stays untouched.',
                ),
                textAlign: TextAlign.center,
                style: text.bodyLarge,
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: onImport,
                icon: const Icon(Icons.file_open_outlined),
                label: Text(context.t('اختر ملف PDF', 'Choose a PDF')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _CardAction { open, study, finished, collections, rename, goal, delete }

class DocumentCard extends ConsumerWidget {
  const DocumentCard({super.key, required this.document, required this.onOpen});
  final LibraryDocument document;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = document;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    // Rebuild when this document's thumbnail file is written.
    final thumbVersion = ref.watch(
      thumbnailUpdatesProvider.select(
        (v) => v.value == d.contentHash ? v.hashCode : 0,
      ),
    );
    final thumb = ref.watch(appStorageProvider).thumbnailFor(d.contentHash);
    final opened = d.lastOpenedAt;
    final finished = ref.watch(
      finishedBooksProvider.select((v) => v.value?.contains(d.id) ?? false),
    );

    return Semantics(
      button: true,
      label: d.title,
      child: Card(
        margin: EdgeInsets.zero,
        child: InkWell(
          onTap: onOpen,
          onLongPress: () => _menu(context, ref),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  color: scheme.surfaceContainerHighest,
                  padding: const EdgeInsets.all(10),
                  child: _Thumbnail(
                    key: ValueKey('${d.contentHash}-$thumbVersion'),
                    file: thumb,
                    encrypted: d.encrypted,
                  ),
                ),
              ),
              LinearProgressIndicator(value: d.progress, minHeight: 3),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 2, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            d.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          if (finished)
                            Row(
                              children: [
                                Icon(
                                  Icons.check_circle,
                                  size: 14,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    context.t('منتهٍ', 'Finished'),
                                    overflow: TextOverflow.ellipsis,
                                    style: text.bodySmall?.copyWith(
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                              ],
                            )
                          else
                            Text(
                              context.ofCount(d.lastPage + 1, d.pageCount),
                              style: text.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          Text(
                            opened == null
                                ? context.t('لم يُفتح بعد', 'Not opened yet')
                                : context.relativeTime(opened, DateTime.now()),
                            style: text.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: context.t('خيارات', 'Options'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _menu(context, ref),
                      icon: const Icon(Icons.more_vert),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, WidgetRef ref) async {
    final study = ref.read(studyRepositoryProvider);
    final finished =
        ref.read(finishedBooksProvider).value?.contains(document.id) ?? false;
    final action = await showModalBottomSheet<_CardAction>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (ctx) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                document.title,
                style: Theme.of(ctx).textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${ctx.pagesCount(document.pageCount)} • ${(document.fileSize / (1024 * 1024)).toStringAsFixed(1)} MB',
              ),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.auto_stories_outlined),
              title: Text(ctx.t('متابعة القراءة', 'Continue reading')),
              onTap: () => Navigator.pop(ctx, _CardAction.open),
            ),
            ListTile(
              leading: const Icon(Icons.school_outlined),
              title: Text(ctx.t('دراسة هذا الكتاب', 'Study this book')),
              onTap: () => Navigator.pop(ctx, _CardAction.study),
            ),
            ListTile(
              leading: Icon(
                finished ? Icons.remove_done : Icons.check_circle_outline,
              ),
              title: Text(
                finished
                    ? ctx.t('لم أنهِ هذا الكتاب', 'Mark as not finished')
                    : ctx.t('أنهيت هذا الكتاب', 'Mark as finished'),
              ),
              onTap: () => Navigator.pop(ctx, _CardAction.finished),
            ),
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(ctx.t('المجموعات', 'Collections')),
              onTap: () => Navigator.pop(ctx, _CardAction.collections),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(ctx.t('إعادة التسمية', 'Rename')),
              onTap: () => Navigator.pop(ctx, _CardAction.rename),
            ),
            ListTile(
              leading: const Icon(Icons.event_outlined),
              title: Text(ctx.t('هدف إنهاء الكتاب', 'Finish-by goal')),
              subtitle: document.targetDate == null
                  ? null
                  : Text(_dateLabel(ctx, document.targetDate!)),
              onTap: () => Navigator.pop(ctx, _CardAction.goal),
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: Theme.of(ctx).colorScheme.error,
              ),
              title: Text(ctx.t('حذف', 'Delete')),
              onTap: () => Navigator.pop(ctx, _CardAction.delete),
            ),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    final repo = ref.read(documentRepositoryProvider);
    switch (action) {
      case _CardAction.open:
        onOpen();
      case _CardAction.study:
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => BookReviewScreen(document: document),
          ),
        );
      case _CardAction.finished:
        await study.setFinished(document.id, !finished);
      case _CardAction.collections:
        await showCollectionsSheet(context, document);
      case _CardAction.rename:
        final title = await _renameDialog(context, document.title);
        if (title != null) await repo.rename(document.id, title);
      case _CardAction.goal:
        await _goalDialog(context, ref);
      case _CardAction.delete:
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              ctx.t('حذف «${document.title}»؟', 'Delete "${document.title}"?'),
            ),
            content: Text(
              ctx.t(
                'سيُحذف الملف من مكتبة التطبيق مع كل الكتابة والملاحظات والعلامات عليه وملخصك له. لا يمكن التراجع. ملفك الأصلي على الجهاز لا يتأثر، وتبقى بطاقات الدراسة وسجل قراءتك.',
                'The file is removed from the app with all its ink, notes, bookmarks and your summary. This cannot be undone. Your original file on the device is not affected, and your study cards and reading history are kept.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(ctx.t('إلغاء', 'Cancel')),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(ctx.t('حذف', 'Delete')),
              ),
            ],
          ),
        );
        if (ok == true) await repo.delete(document);
    }
  }

  static String _dateLabel(BuildContext context, String day) {
    final d = dayDate(day);
    return context.formatDate(DateTime(d.year, d.month, d.day));
  }

  Future<void> _goalDialog(BuildContext context, WidgetRef ref) async {
    final today = dayDate(ref.read(todayProvider));
    final initial = document.targetDate == null
        ? DateTime(today.year, today.month + 1, today.day)
        : dayDate(document.targetDate!);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(today.year + 5),
      helpText: context.t('أنهِ الكتاب بحلول', 'Finish the book by'),
      cancelText: document.targetDate == null
          ? context.t('إلغاء', 'Cancel')
          : context.t('إزالة الهدف', 'Remove goal'),
    );
    final repo = ref.read(documentRepositoryProvider);
    if (picked == null) {
      if (document.targetDate != null) {
        await repo.setTargetDate(document.id, null);
      }
      return;
    }
    await repo.setTargetDate(document.id, dayKey(picked));
  }

  static Future<String?> _renameDialog(BuildContext context, String current) {
    final ctl = TextEditingController(text: current);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.t('إعادة التسمية', 'Rename')),
        content: TextField(
          controller: ctl,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(ctx, v),
          decoration: InputDecoration(
            helperText: ctx.t(
              'يتغير الاسم المعروض فقط؛ الملف وكتابتك كما هي.',
              'Only the display name changes; the file and your ink stay.',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: Text(ctx.t('حفظ', 'Save')),
          ),
        ],
      ),
    ).whenComplete(ctl.dispose);
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({super.key, required this.file, required this.encrypted});
  final File file;
  final bool encrypted;

  @override
  Widget build(BuildContext context) {
    final placeholder = Center(
      child: Icon(
        encrypted ? Icons.lock_outline : Icons.picture_as_pdf_outlined,
        size: 40,
        color: Theme.of(context).colorScheme.outline,
      ),
    );
    if (!file.existsSync()) return placeholder;
    return DecoratedBox(
      decoration: const BoxDecoration(
        boxShadow: [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Image.file(
        file,
        fit: BoxFit.contain,
        cacheWidth: 360,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }
}
