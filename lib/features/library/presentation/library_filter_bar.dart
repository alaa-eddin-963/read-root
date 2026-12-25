import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../data/collections_repository.dart';
import '../domain/library_filter.dart';
import 'collections_sheet.dart';

/// One row of filters above the books: reading status, then collections.
class LibraryFilterBar extends ConsumerWidget {
  const LibraryFilterBar({
    super.key,
    required this.filter,
    required this.collections,
    required this.onChanged,
  });
  final LibraryFilter filter;
  final List<BookCollection> collections;
  final ValueChanged<LibraryFilter> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(collectionsRepositoryProvider);
    final selected = filter;
    Widget gap(Widget child) => Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: child,
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Row(
        children: [
          for (final s in BookStatus.values)
            gap(
              ChoiceChip(
                label: Text(switch (s) {
                  BookStatus.all => context.t('الكل', 'All'),
                  BookStatus.reading => context.t('أقرؤها', 'Reading'),
                  BookStatus.notStarted => context.t('لم تبدأ', 'Not started'),
                  BookStatus.finished => context.t('منتهية', 'Finished'),
                }),
                selected: selected is StatusFilter && selected.status == s,
                onSelected: (_) => onChanged(StatusFilter(s)),
              ),
            ),
          for (final c in collections) ...[
            gap(
              ChoiceChip(
                avatar: const Icon(Icons.folder_outlined),
                showCheckmark: false,
                label: Text('${c.name} (${c.bookIds.length})'),
                selected: selected is CollectionFilter && selected.id == c.id,
                onSelected: (_) => onChanged(CollectionFilter(c.id)),
              ),
            ),
            if (selected is CollectionFilter && selected.id == c.id)
              gap(
                PopupMenuButton<VoidCallback>(
                  tooltip: context.t('خيارات المجموعة', 'Collection options'),
                  onSelected: (run) => run(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: () => renameCollectionDialog(context, repo, c),
                      child: Text(context.t('إعادة التسمية', 'Rename')),
                    ),
                    PopupMenuItem(
                      value: () => deleteCollectionDialog(context, repo, c),
                      child: Text(context.t('حذف', 'Delete')),
                    ),
                  ],
                ),
              ),
          ],
          ActionChip(
            avatar: const Icon(Icons.add),
            label: Text(context.t('مجموعة جديدة', 'New collection')),
            onPressed: () async {
              final id = await newCollectionDialog(context, repo);
              if (id != null && context.mounted) {
                onChanged(CollectionFilter(id));
              }
            },
          ),
        ],
      ),
    );
  }
}
