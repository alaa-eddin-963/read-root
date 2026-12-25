import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' show NoteText;
import '../../../core/database/database_provider.dart';
import '../../../core/l10n/l10n.dart';
import '../../library/data/library_providers.dart';
import '../../library/domain/document.dart';
import '../../reader/presentation/reader_screen.dart';
import '../../study/presentation/passage_text.dart';
import '../../vocabulary/data/vocabulary_repository.dart';
import '../../vocabulary/domain/saved_word.dart';
import '../../vocabulary/presentation/save_word_sheet.dart';
import '../data/text_index.dart';
import '../data/text_indexer.dart';
import '../domain/snippet.dart';

final _noteTextsProvider = StreamProvider.autoDispose<List<NoteText>>(
  (ref) => ref.watch(databaseProvider).watchNoteTexts(),
);

/// One search over book titles, notes, saved words and the text of the
/// books.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.query = ''});
  final String query;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  /// One letter would match almost every page.
  static const _minLength = 2;

  late final _text = TextEditingController(text: widget.query);
  Timer? _typing;
  int _generation = 0;

  /// What [_hits] are for; empty before the first search.
  String _query = '';
  List<BookTextHits>? _hits; // null while searching

  /// More pages of the books where "Show more" was tapped.
  final _expanded = <String, List<PageHit>>{};

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _changed(String _) {
    setState(() {}); // the clear button
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 300), _search);
  }

  /// Searches the books' text. [again] keeps the shown results until the
  /// new ones arrive.
  Future<void> _search({bool again = false}) async {
    _typing?.cancel();
    final generation = ++_generation;
    final query = _text.text.trim();
    final search = query.length >= _minLength;
    setState(() {
      _query = search ? query : '';
      if (!again) {
        _hits = search ? null : const [];
        _expanded.clear();
      }
    });
    if (!search) return;
    List<BookTextHits> found;
    try {
      found = await ref.read(textIndexProvider).search(query);
    } catch (e) {
      debugPrint('Text search failed: $e');
      found = const [];
    }
    if (mounted && generation == _generation) setState(() => _hits = found);
  }

  Future<void> _showMore(String hash) async {
    final generation = _generation;
    final pages = await ref.read(textIndexProvider).pagesOf(hash, _query);
    if (mounted && generation == _generation) {
      setState(() => _expanded[hash] = pages);
    }
  }

  void _open(int documentId, int? page, {String? search}) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => ReaderScreen(
        documentId: documentId,
        initialPage: page,
        initialSearch: search,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    ref.listen(textIndexerProvider.select((s) => s.revision), (_, _) {
      if (_query.isNotEmpty) _search(again: true);
    });
    final indexing = ref.watch(textIndexerProvider);
    final docs = {
      for (final d
          in ref.watch(documentsProvider).value ?? const <LibraryDocument>[])
        d.id: d,
    };
    final notes = ref.watch(_noteTextsProvider).value ?? const <NoteText>[];
    final words = ref.watch(savedWordsProvider).value ?? const <SavedWord>[];

    final sections = _query.isEmpty
        ? const <Widget>[]
        : [
            ..._titles(docs.values),
            ..._notes(notes, docs),
            ..._words(words, docs),
            ..._texts(docs.values),
          ];
    final searching = _query.isNotEmpty && _hits == null;
    final status = _IndexingStatus(state: indexing);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsetsDirectional.only(end: 16),
          child: TextField(
            controller: _text,
            autofocus: widget.query.trim().isEmpty,
            textInputAction: TextInputAction.search,
            onChanged: _changed,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              isDense: true,
              hintText: context.t(
                'ابحث في الكتب والملاحظات والكلمات',
                'Search books, notes and words',
              ),
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _text.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: context.t('مسح', 'Clear'),
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _text.clear();
                        _search();
                      },
                    ),
            ),
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: searching
              ? const LinearProgressIndicator(minHeight: 4)
              : const SizedBox(height: 4),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView.builder(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            itemCount: sections.isEmpty ? 2 : sections.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) return status;
              if (sections.isNotEmpty) return sections[i - 1];
              if (searching) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Text(
                  _query.isEmpty
                      ? context.t(
                          'اكتب كلمة أو جملة، بحرفين على الأقل.',
                          'Type a word or a phrase, at least two letters.',
                        )
                      : context.t(
                          'لا توجد نتائج لـ «$_query»',
                          'No results for "$_query"',
                        ),
                  textAlign: TextAlign.center,
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _header(String title, int count) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 4),
    child: Text(
      '$title ($count)',
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
  );

  List<Widget> _titles(Iterable<LibraryDocument> docs) {
    final found = [
      for (final d in docs)
        if (snippetOf(d.title, _query, before: 500, after: 500) case final s?)
          (d, s),
    ];
    if (found.isEmpty) return const [];
    return [
      _header(context.t('عناوين الكتب', 'Book titles'), found.length),
      for (final (d, s) in found)
        ListTile(
          leading: const Icon(Icons.menu_book_outlined),
          title: _SnippetText(s),
          onTap: () => _open(d.id, null),
        ),
    ];
  }

  List<Widget> _notes(List<NoteText> notes, Map<int, LibraryDocument> docs) {
    final found = [
      for (final n in notes)
        if (snippetOf(n.body, _query) ?? snippetOf(n.quote, _query)
            case final s?)
          (n, s),
    ];
    if (found.isEmpty) return const [];
    return [
      _header(context.t('الملاحظات', 'Notes'), found.length),
      for (final (n, s) in found)
        ListTile(
          leading: const Icon(Icons.sticky_note_2_outlined),
          title: _SnippetText(s),
          subtitle: _place(docs[n.documentId]?.title ?? '', n.page),
          onTap: () => _open(n.documentId, n.page),
        ),
    ];
  }

  List<Widget> _words(List<SavedWord> words, Map<int, LibraryDocument> docs) {
    final found = [
      for (final w in words)
        if ([
              w.word,
              w.meaning,
              w.note,
              w.definition,
              w.context,
            ].map((t) => snippetOf(t, _query)).nonNulls.firstOrNull
            case final s?)
          (w, s),
    ];
    if (found.isEmpty) return const [];
    return [
      _header(context.t('كلماتي', 'My words'), found.length),
      for (final (w, s) in found)
        ListTile(
          leading: const Icon(Icons.translate),
          title: Text(w.meaning.isEmpty ? w.word : '${w.word} — ${w.meaning}'),
          subtitle: _SnippetText(s),
          onTap: () => showSaveWordSheet(
            context,
            word: w.word,
            existing: w,
            onOpenPage: docs.containsKey(w.documentId)
                ? () => _open(w.documentId!, w.pageIndex)
                : null,
          ),
        ),
    ];
  }

  List<Widget> _texts(Iterable<LibraryDocument> docs) {
    final byHash = {for (final d in docs) d.contentHash: d};
    final found = [
      for (final h in _hits ?? const <BookTextHits>[])
        if (byHash[h.contentHash] case final d?) (d, h),
    ]..sort((a, b) => b.$2.pageCount.compareTo(a.$2.pageCount));
    if (found.isEmpty) return const [];
    return [
      _header(context.t('داخل الكتب', 'Inside books'), found.length),
      for (final (d, h) in found) ...[
        ListTile(
          title: Text(
            d.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          trailing: Text(context.pagesCount(h.pageCount)),
        ),
        for (final p in _expanded[h.contentHash] ?? h.pages)
          ListTile(
            leading: const Icon(Icons.article_outlined),
            title: _SnippetText(p.snippet),
            subtitle: Text(context.pageLabel(p.page + 1)),
            onTap: () => _open(d.id, p.page, search: _query),
          ),
        if (h.pageCount > h.pages.length &&
            !_expanded.containsKey(h.contentHash))
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => _showMore(h.contentHash),
              child: Text(context.t('عرض المزيد', 'Show more')),
            ),
          ),
        if (_expanded[h.contentHash] case final shown?
            when h.pageCount > shown.length)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              context.t(
                'تظهر أول ${shown.length} صفحة. افتح أي نتيجة للتنقل بين الباقي داخل الكتاب.',
                'The first ${shown.length} pages are shown. Open any result to step through the rest inside the book.',
              ),
            ),
          ),
      ],
    ];
  }

  Widget _place(String title, int page) => Text(
    title.isEmpty
        ? context.pageLabel(page + 1)
        : '$title • ${context.pageLabel(page + 1)}',
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}

/// Progress of reading the books, and which ones cannot be searched.
class _IndexingStatus extends StatelessWidget {
  const _IndexingStatus({required this.state});
  final IndexingState state;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final reading = state.running && state.pagesTotal > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (reading) ...[
          const SizedBox(height: 8),
          Text(
            context.t(
              'نجهّز نص كتبك للبحث (مرة واحدة لكل كتاب). النتائج تكتمل تباعاً.',
              'Preparing the text of your books (once per book). More results appear as it goes.',
            ),
            style: style,
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: state.progress),
        ],
        if (state.locked > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              context.t(
                'كتب محمية بكلمة مرور لا يشملها البحث: ${state.locked}',
                'Password-protected books not searched: ${state.locked}',
              ),
              style: style,
            ),
          ),
        if (state.unreadable > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              context.t(
                'كتب ملفها غير موجود أو تالف: ${state.unreadable}',
                'Books with a missing or damaged file: ${state.unreadable}',
              ),
              style: style,
            ),
          ),
      ],
    );
  }
}

/// A snippet in its own direction, with the matches marked.
class _SnippetText extends StatelessWidget {
  const _SnippetText(this.snippet);
  final Snippet snippet;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mark = TextStyle(
      fontWeight: FontWeight.w700,
      color: scheme.onSecondaryContainer,
      backgroundColor: scheme.secondaryContainer,
    );
    final t = snippet.text;
    var at = 0;
    return Text.rich(
      TextSpan(
        children: [
          for (final (s, e) in snippet.matches) ...[
            TextSpan(text: t.substring(at, s)),
            TextSpan(text: t.substring(s, at = e), style: mark),
          ],
          TextSpan(text: t.substring(at)),
        ],
      ),
      textDirection: textDirectionOf(t),
      maxLines: 4,
      overflow: TextOverflow.ellipsis,
    );
  }
}
