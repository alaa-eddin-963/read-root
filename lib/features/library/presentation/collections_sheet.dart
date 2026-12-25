import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../data/collections_repository.dart';
import '../domain/document.dart';
import '../domain/library_filter.dart';

/// Chooses the collections [document] is in; changes apply at once.
Future<void> showCollectionsSheet(
  BuildContext context,
  LibraryDocument document,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 520),
  builder: (_) => _CollectionsSheet(document: document),
);

class _CollectionsSheet extends ConsumerWidget {
  const _CollectionsSheet({required this.document});
  final LibraryDocument document;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(collectionsRepositoryProvider);
    final collections =
        ref.watch(collectionsProvider).value ?? const <BookCollection>[];
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(
              context.t('المجموعات', 'Collections'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            subtitle: Text(
              document.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          for (final c in collections)
            CheckboxListTile(
              value: c.bookIds.contains(document.id),
              title: Text(c.name),
              onChanged: (v) => repo.setMember(c.id, document.id, v ?? false),
            ),
          ListTile(
            leading: const Icon(Icons.add),
            title: Text(context.t('مجموعة جديدة', 'New collection')),
            onTap: () async {
              final id = await newCollectionDialog(context, repo);
              if (id != null) await repo.setMember(id, document.id, true);
            },
          ),
        ],
      ),
    );
  }
}

/// Asks for a name; returns the new collection's id.
Future<int?> newCollectionDialog(
  BuildContext context,
  CollectionsRepository repo,
) async {
  int? id;
  await showDialog<void>(
    context: context,
    builder: (ctx) => _NameDialog(
      title: ctx.t('مجموعة جديدة', 'New collection'),
      save: (name) async => (id = await repo.create(name)) != null,
    ),
  );
  return id;
}

Future<void> renameCollectionDialog(
  BuildContext context,
  CollectionsRepository repo,
  BookCollection collection,
) => showDialog<void>(
  context: context,
  builder: (ctx) => _NameDialog(
    title: ctx.t('إعادة تسمية المجموعة', 'Rename collection'),
    initial: collection.name,
    save: (name) => repo.rename(collection.id, name),
  ),
);

Future<void> deleteCollectionDialog(
  BuildContext context,
  CollectionsRepository repo,
  BookCollection collection,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        ctx.t('حذف «${collection.name}»؟', 'Delete "${collection.name}"?'),
      ),
      content: Text(
        ctx.t(
          'تُحذف المجموعة فقط، وتبقى كتبها في المكتبة.',
          'Only the collection is deleted. Its books stay in your library.',
        ),
      ),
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
  if (ok == true) await repo.delete(collection.id);
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.save,
    this.initial = '',
  });
  final String title, initial;

  /// Returns false when the name cannot be used.
  final Future<bool> Function(String name) save;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);
  bool _taken = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _name.text.trim().isEmpty) return;
    _saving = true;
    final ok = await widget.save(_name.text);
    _saving = false;
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _taken = true);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _name,
      autofocus: true,
      maxLength: 40,
      onChanged: (_) => setState(() => _taken = false),
      onSubmitted: (_) => _save(),
      decoration: InputDecoration(
        labelText: context.t('الاسم', 'Name'),
        errorText: _taken
            ? context.t('هذا الاسم مستخدم.', 'This name is already used.')
            : null,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.t('إلغاء', 'Cancel')),
      ),
      FilledButton(
        onPressed: _name.text.trim().isEmpty ? null : _save,
        child: Text(context.t('حفظ', 'Save')),
      ),
    ],
  );
}
