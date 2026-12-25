import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show Drag;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/page_transform.dart';
import '../../annotation/data/annotation_providers.dart';
import '../../annotation/data/annotation_repository.dart';
import '../../annotation/domain/ink_input.dart';
import '../../annotation/input/pointer_policy_provider.dart';
import '../../annotation/presentation/annotation_layer.dart';
import '../../annotation/presentation/annotation_toolbar.dart';
import '../../annotation/presentation/handwriting_sheet.dart';
import '../../annotation/presentation/tool_state.dart';
import '../../library/data/library_providers.dart';
import '../../notes/domain/note.dart';
import '../../notes/presentation/note_sheet.dart';
import '../../notes/presentation/notes_layer.dart';
import '../../library/domain/document.dart';
import '../../pdf/page_render_cache.dart';
import '../../ocr/data/book_ocr.dart';
import '../../ocr/data/ocr_engine.dart';
import '../../ocr/data/ocr_store.dart';
import '../../pdf/page_text_cache.dart';
import '../../search/data/text_index.dart';
import '../../pdf/pdf_page_layer.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../../reading_progress/domain/reading_tracker.dart';
import '../../settings/data/app_settings.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../study/data/study_repository.dart';
import '../../study/presentation/book_review_screen.dart';
import '../../dictionary/data/dictionary.dart';
import '../../dictionary/presentation/word_card.dart';
import '../../vocabulary/domain/word_finder.dart';
import '../../vocabulary/presentation/save_word_sheet.dart';
import '../../vocabulary/presentation/saved_words_layer.dart';
import '../search/text_search.dart';
import 'continuous_view.dart';
import 'reader_bars.dart';
import 'reader_panels.dart';
import 'search_highlight_layer.dart';
import 'zoomable_page.dart';

/// The reader for one open document: page mode (horizontal swipe, LTR or
/// RTL) or continuous mode (vertical scroll), with the annotation layer on
/// every page.
class ReaderView extends ConsumerStatefulWidget {
  const ReaderView({
    super.key,
    required this.initialDocument,
    required this.pdf,
    required this.cache,
    this.password,
    this.initialSearch,
  });

  final LibraryDocument initialDocument;
  final PdfDocument pdf;
  final PageRenderCache cache;
  final String? password;
  final String? initialSearch;

  @override
  ConsumerState<ReaderView> createState() => _ReaderViewState();
}

class _ReaderViewState extends ConsumerState<ReaderView>
    implements PageSwipeHandler {
  late LibraryDocument _doc = widget.initialDocument;
  late final List<double> _aspects = [
    for (var i = 0; i < widget.pdf.pages.length; i++) widget.cache.aspectOf(i),
  ];
  int get _pageCount => _aspects.length;

  /// Current page (zero-based). A notifier rather than state so that turning
  /// a page only rebuilds the bars, never the page views mid-animation.
  late final _current = ValueNotifier<int>(
    _doc.lastPage.clamp(0, _pageCount - 1),
  );
  int get _page => _current.value;

  late PageController _pages = PageController(initialPage: _page);
  final _continuous = ContinuousController();
  final _zoomControllers = <int, ZoomablePageController>{};
  Drag? _swipe;
  late final PageTextCache _texts = PageTextCache(widget.pdf);
  late final PdfSearchController _search = PdfSearchController(
    widget.pdf,
    texts: _texts,
  );
  late final BookOcr _ocr;
  late final AppLifecycleListener _lifecycle;
  final _picked = ValueNotifier<PickedWord?>(null);
  late final AnnotationWriteBehind _writeBehind;
  late final ReadingTracker _tracker;
  int _savedPage = -1;

  bool _chrome = true;
  bool _toolbar = true;
  bool _thumbStrip = false;
  late bool _searching = widget.initialSearch != null;
  bool _fullscreen = false;
  bool _goalToast = false;
  bool _reviewOffered = false;
  Size _viewport = Size.zero;

  @override
  void initState() {
    super.initState();
    _savedPage = _page;
    _writeBehind = ref.read(annotationWriteBehindProvider);
    _tracker = ref.read(readingTrackerProvider);
    unawaited(_tracker.open(_key(_page)));
    final index = ref.read(textIndexProvider);
    // A password-protected book's text is not stored.
    final secret = _doc.encrypted || widget.pdf.isEncrypted;
    _ocr = BookOcr(
      pdf: widget.pdf,
      texts: _texts,
      engine: ref.read(ocrEngineProvider),
      hash: _doc.contentHash,
      store: secret ? null : ref.read(ocrStoreProvider),
      onRead: (page, text) {
        _search.pageRead(page, text);
        if (!secret) index.putPage(_doc.contentHash, page, text.text);
      },
    )..visit(_page);
    _ocr.addListener(_onOcr);
    _lifecycle = AppLifecycleListener(
      onHide: () => _ocr.setPaused(true),
      onShow: () => _ocr.setPaused(false),
    );
    // Unpack the offline dictionary early so the first word tap is instant.
    ref.read(englishDictionaryProvider);
    if (widget.initialSearch case final q?) unawaited(_searchHere(q));
  }

  bool _readingWhole = false;

  /// Says when the whole book has been read.
  void _onOcr() {
    final was = _readingWhole;
    _readingWhole = _ocr.whole;
    if (!was || _ocr.whole || !_ocr.finished || !mounted) return;
    _say(
      _ocr.pagesRead == 0
          ? context.t(
              'لا توجد صفحات ممسوحة ضوئياً لقراءتها في هذا الكتاب.',
              'There are no scanned pages left to read in this book.',
            )
          : context.t(
              'تمت قراءة الصفحات الممسوحة. يمكنك الآن البحث فيها.',
              'The scanned pages have been read. You can search them now.',
            ),
    );
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  void _toggleReadScans() {
    final start = !_ocr.whole;
    if (start) {
      _say(
        context.t(
          'تُقرأ الصفحات الممسوحة على جهازك ما دام الكتاب مفتوحاً. يمكنك متابعة القراءة.',
          'Reading the scanned pages on your device while this book is open. You can keep reading.',
        ),
      );
      _readingWhole = true;
    }
    _ocr.setWhole(start);
  }

  /// Searches for [query] and stays on this page, at its first hit.
  Future<void> _searchHere(String query) async {
    final page = _page;
    await _search.search(query, startPage: page);
    if (mounted && _page == page && _search.query == query.trim()) {
      _search.selectNearest(page);
    }
  }

  @override
  void dispose() {
    _tracker.close();
    _lifecycle.dispose();
    _ocr.dispose();
    _persistPage(_page);
    _writeBehind.flush();
    _pages.dispose();
    _current.dispose();
    _search.dispose();
    _picked.dispose();
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  ReadPage _key(int page) => (doc: _doc.id, page: page);
  PageKey _pageKey(int page) => (doc: _doc.id, page: page);

  // ---------------------------------------------------------------------
  // page changes

  /// Fires as soon as a swipe crosses the half-way point, i.e. while the
  /// page is still animating, or continuously while scrolling: keep it cheap.
  void _onPageChanged(int index) {
    if (index == _current.value) return;
    _current.value = index;
    _tracker.setPage(_key(index));
    final sel = ref.read(lassoSelectionProvider);
    if (sel != null && sel.page.page != index) {
      ref.read(lassoSelectionProvider.notifier).clear();
    }
    _prefetchAround(index);
  }

  /// Runs once the page has come to rest; storage work happens here so it
  /// never competes with the turning animation.
  void _onSettled(int index) {
    _ocr.visit(index);
    _persistPage(index);
    _writeBehind.flush();
    _zoomControllers.removeWhere((p, _) => (p - index).abs() > 1);
    if (index == _pageCount - 1) unawaited(_offerReview());
  }

  /// On reaching the end of a book that was really read, offers once to
  /// look back at it.
  Future<void> _offerReview() async {
    if (_reviewOffered) return;
    _reviewOffered = true;
    final offer = await ref
        .read(studyRepositoryProvider)
        .shouldOfferReview(_doc.id, _pageCount);
    if (!offer) {
      _reviewOffered = false; // asked again after more reading
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        persist: false, // it covers the pen toolbar
        content: Text(
          context.t(
            'وصلت إلى نهاية الكتاب. راجعه الآن لتتذكره.',
            'You reached the end. Look back now to remember it.',
          ),
        ),
        action: SnackBarAction(
          label: context.t('راجع الكتاب', 'Review book'),
          onPressed: () {
            if (!mounted) return;
            ref.read(studyRepositoryProvider).setFinished(_doc.id, true);
            _openStudy();
          },
        ),
      ),
    );
  }

  void _persistPage(int index) {
    if (index == _savedPage) return;
    _savedPage = index;
    unawaited(ref.read(documentRepositoryProvider).setLastPage(_doc.id, index));
  }

  bool _onScrollEnd(ScrollEndNotification n) {
    _onSettled(_page);
    return false;
  }

  /// Renders the neighbouring pages ahead of time so a turn never shows a
  /// blank page. The cache's byte budget bounds memory.
  void _prefetchAround(int index) {
    if (_viewport.isEmpty || !mounted) return;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    for (final p in [index + 1, index - 1, index + 2]) {
      if (p < 0 || p >= _pageCount) continue;
      final box = fitPageSize(_viewport, _aspects[p]);
      widget.cache.prefetch(p, widget.cache.widthFor(box.width, dpr));
    }
  }

  // PageSwipeHandler: drive the PageView like its own drag recogniser would.
  // ScrollDragController handles the RTL axis reversal for us.

  @override
  void swipeStart(Offset globalPosition) {
    _swipe?.cancel();
    if (!_pages.hasClients) return;
    _swipe = _pages.position.drag(
      DragStartDetails(globalPosition: globalPosition),
      () => _swipe = null,
    );
  }

  @override
  void swipeUpdate(double dx, Offset globalPosition) => _swipe?.update(
    DragUpdateDetails(
      globalPosition: globalPosition,
      delta: Offset(dx, 0),
      primaryDelta: dx,
    ),
  );

  @override
  void swipeEnd(double velocityX) {
    _swipe?.end(
      DragEndDetails(
        velocity: Velocity(pixelsPerSecond: Offset(velocityX, 0)),
        primaryVelocity: velocityX,
      ),
    );
    _swipe = null;
  }

  // ---------------------------------------------------------------------
  // navigation

  void _goTo(int? index) {
    if (index == null) return;
    final i = index.clamp(0, _pageCount - 1);
    if (_doc.readingMode == ReadingMode.page) {
      if (_pages.hasClients) _pages.jumpToPage(i);
    } else {
      _continuous.jumpToPage(i);
    }
    _onPageChanged(i);
    _onSettled(i);
  }

  void _step(int delta) {
    final target = (_page + delta).clamp(0, _pageCount - 1);
    if (target == _page) return;
    if (_doc.readingMode == ReadingMode.page && _pages.hasClients) {
      _pages.animateToPage(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } else {
      _goTo(target);
    }
  }

  /// "Forward" keys move to the next page in reading order, whatever the
  /// page direction.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || _searching) return KeyEventResult.ignored;
    final rtl = _doc.direction == PageDirection.rtl;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.pageDown || k == LogicalKeyboardKey.arrowDown) {
      _step(1);
    } else if (k == LogicalKeyboardKey.pageUp ||
        k == LogicalKeyboardKey.arrowUp) {
      _step(-1);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _step(rtl ? -1 : 1);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _step(rtl ? 1 : -1);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _fitCurrent() {
    if (_doc.readingMode == ReadingMode.page) {
      _zoomControllers[_page]?.fit();
    } else {
      _continuous.fit();
    }
  }

  // ---------------------------------------------------------------------
  // per-document display options

  Future<void> _setMode(ReadingMode mode) async {
    if (mode == _doc.readingMode) return;
    final page = _page;
    _writeBehind.flush();
    setState(() {
      _doc = _copyDoc(readingMode: mode);
      _zoomControllers.clear();
      if (mode == ReadingMode.page) {
        _pages.dispose();
        _pages = PageController(initialPage: page);
      }
    });
    await ref.read(documentRepositoryProvider).setReadingMode(_doc.id, mode);
  }

  Future<void> _setDirection(PageDirection dir) async {
    if (dir == _doc.direction) return;
    setState(() => _doc = _copyDoc(direction: dir));
    await ref.read(documentRepositoryProvider).setDirection(_doc.id, dir);
  }

  LibraryDocument _copyDoc({
    ReadingMode? readingMode,
    PageDirection? direction,
  }) => _doc.copyWith(
    lastPage: _page,
    readingMode: readingMode,
    direction: direction,
  );

  // ---------------------------------------------------------------------
  // chrome

  void _toggleFullscreen() {
    setState(() {
      _fullscreen = !_fullscreen;
      _chrome = !_fullscreen;
    });
    SystemChrome.setEnabledSystemUIMode(
      _fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  /// Another screen covers the reader: no reading time or page counts
  /// meanwhile.
  Future<T?> _cover<T>(Future<T?> Function() open) async {
    _tracker.setCovered(true);
    try {
      return await open();
    } finally {
      _tracker.setCovered(false);
    }
  }

  Future<void> _openSettings() => _cover(
    () => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
  );

  Future<void> _openStudy() async {
    final page = await _cover(
      () => Navigator.of(context).push(
        MaterialPageRoute<int>(
          builder: (_) => BookReviewScreen(document: _doc, pdf: widget.pdf),
        ),
      ),
    );
    if (mounted) _goTo(page);
  }

  void _openSearch() {
    setState(() {
      _searching = true;
      _chrome = true;
    });
  }

  void _closeSearch() {
    _search.clear();
    setState(() => _searching = false);
  }

  void _showMatch(SearchMatch? m) {
    if (m != null && m.page != _page) _goTo(m.page);
  }

  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final policy = ref.watch(pointerPolicyProvider);
    final tool = ref.watch(toolProvider).tool;
    final fingerDraws = settings.allowFingerDrawing && tool != Tool.none;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    ref.listen(documentProvider(_doc.id), (_, next) {
      final d = next.value;
      if (d != null && d.title != _doc.title) {
        setState(() => _doc = _copyDocWithTitle(d.title));
      }
    });
    ref.listen(goalReachedProvider, (_, _) async {
      setState(() => _goalToast = true);
      await Future<void>.delayed(const Duration(seconds: 5));
      if (mounted) setState(() => _goalToast = false);
    });

    final reader = LayoutBuilder(
      builder: (context, constraints) {
        final first = _viewport.isEmpty;
        _viewport = constraints.biggest;
        if (first) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _prefetchAround(_page),
          );
        }
        return _doc.readingMode == ReadingMode.page
            ? NotificationListener<ScrollEndNotification>(
                onNotification: _onScrollEnd,
                child: _pageView(
                  settings,
                  fingerDraws,
                  settings.pageTransition == PageTransitionStyle.stack
                      ? constraints.maxWidth
                      : null,
                ),
              )
            : ContinuousView(
                key: ValueKey('continuous-${_doc.id}'),
                aspects: _aspects,
                initialPage: _page,
                policy: policy,
                fitMode: settings.fitMode,
                controller: _continuous,
                fingerDraws: fingerDraws,
                onTap: _toggleChrome,
                onPageChanged: _onPageChanged,
                onSettled: _onSettled,
                pageBuilder: (context, i, zoom, detail) =>
                    _pageContent(i, zoom, detail),
              );
      },
    );

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: dark ? AppColors.deskDark : AppColors.desk,
        body: Stack(
          children: [
            Positioned.fill(child: reader),
            // Quiet acknowledgement of today's goal; never takes input.
            Positioned(
              top: 84,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _goalToast ? 1 : 0,
                  duration: const Duration(milliseconds: 600),
                  child: const Center(child: GoalReachedPill()),
                ),
              ),
            ),
            ReaderChrome(
              visible: _chrome || _searching,
              top: true,
              child: _searching
                  ? ReaderSearchBar(
                      controller: _search,
                      ocr: _ocr,
                      onReadScans: _toggleReadScans,
                      onSubmit: (q) => _search.search(q, startPage: _page),
                      onNext: () => _showMatch(_search.next()),
                      onPrevious: () => _showMatch(_search.previous()),
                      onClose: _closeSearch,
                      onFirstResult: _showMatch,
                    )
                  : ValueListenableBuilder<int>(
                      valueListenable: _current,
                      builder: (context, page, _) => ReaderTopBar(
                        document: _doc,
                        page: page,
                        pageCount: _pageCount,
                        fullscreen: _fullscreen,
                        onGoTo: () async => _goTo(
                          await showGoToPageDialog(context, page, _pageCount),
                        ),
                        onSearch: _openSearch,
                        onContents: () async => _goTo(
                          await showContentsSheet(
                            context,
                            pdf: widget.pdf,
                            documentId: _doc.id,
                            currentPage: page,
                          ),
                        ),
                        onDisplay: () => showDisplaySheet(
                          context,
                          mode: _doc.readingMode,
                          direction: _doc.direction,
                          onMode: _setMode,
                          onDirection: _setDirection,
                        ),
                        onThumbnails: () =>
                            setState(() => _thumbStrip = !_thumbStrip),
                        thumbnailsOpen: _thumbStrip,
                        onFit: _fitCurrent,
                        onFullscreen: _toggleFullscreen,
                        onPrev: () => _step(-1),
                        onNext: () => _step(1),
                        onSettings: _openSettings,
                        onStudy: _openStudy,
                        ocr: _ocr,
                        onReadScans: _toggleReadScans,
                        onExportPdf: () => exportAnnotatedPdf(
                          context,
                          ref,
                          _doc,
                          password: widget.password,
                        ),
                        onExportJson: () => exportBackup(context, ref, _doc),
                        onRestoreJson: () => restoreBackup(context, ref, _doc),
                      ),
                    ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: ValueListenableBuilder<int>(
                  valueListenable: _current,
                  builder: (context, page, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_toolbar)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: AnnotationToolbar(
                              page: _pageKey(page),
                              onHide: () => setState(() => _toolbar = false),
                              onRecognize: _recognizeSelection,
                            ),
                          ),
                        )
                      else
                        Align(
                          alignment: AlignmentDirectional.bottomStart,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: FloatingActionButton.small(
                              heroTag: 'tools',
                              tooltip: context.t('إظهار الأدوات', 'Show tools'),
                              onPressed: () => setState(() => _toolbar = true),
                              child: const Icon(Icons.draw_outlined),
                            ),
                          ),
                        ),
                      if (_thumbStrip && _chrome)
                        ThumbnailStrip(
                          cache: widget.cache,
                          current: page,
                          rtl: _doc.direction == PageDirection.rtl,
                          onSelect: _goTo,
                        ),
                      if (_chrome)
                        LinearProgressIndicator(
                          value: (page + 1) / _pageCount,
                          minHeight: 3,
                          backgroundColor: scheme.surfaceContainerHighest,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  LibraryDocument _copyDocWithTitle(String title) =>
      _doc.copyWith(title: title);

  /// When a note icon was last tapped: that tap must not also toggle the
  /// bars (the page sees the same tap).
  DateTime _noteTapAt = DateTime(0);

  void _toggleChrome() {
    // With the word tool, a finger tap picks a word instead.
    if (ref.read(toolProvider).tool == Tool.word) return;
    if (DateTime.now().difference(_noteTapAt) < const Duration(seconds: 1)) {
      return;
    }
    setState(() => _chrome = !_chrome);
  }

  /// Word tool: find the word under [point] (page space) on [page] and
  /// offer to save it. A scanned page is read first; where there is no text,
  /// an empty form opens.
  Future<void> _onWordTap(int page, Offset point) async {
    final text = await _ocr.textOf(page);
    if (!mounted) return;
    final hit = text == null ? null : wordAt(text.text, text.charRects, point);
    _picked.value = hit == null ? null : (page: page, rects: hit.rects);
    final source = WordSource(
      documentId: _doc.id,
      documentTitle: _doc.title,
      pageIndex: page,
      context: hit?.sentence ?? '',
    );
    if (hit != null) {
      // Translation, definitions and pronunciation in one card.
      await showWordCard(context, word: hit.word, source: source);
    } else {
      // No text here: type the word.
      await showSaveWordSheet(context, word: '', source: source);
    }
    if (mounted) _picked.value = null;
  }

  /// Note tool: a passage was picked on [page]; open a new note about it,
  /// with the passage highlighted while the card is open.
  Future<void> _onNotePick(int page, PassagePick pick) async {
    final now = DateTime.now();
    final note = Note(
      id: newStrokeId(),
      documentId: _doc.id,
      pageIndex: page,
      anchor: pick.rects,
      quote: pick.quote,
      color: kNoteColors.first,
      createdAt: now,
      updatedAt: now,
    );
    _picked.value = (page: page, rects: pick.rects);
    await _cover(
      () => showNoteSheet(context, note, isNew: true, bookTitle: _doc.title),
    );
    if (mounted) _picked.value = null;
  }

  Future<void> _openNote(Note note) async {
    _noteTapAt = DateTime.now();
    await _cover(() => showNoteSheet(context, note, bookTitle: _doc.title));
  }

  /// Reads the lasso-selected handwriting as text; "Look up" opens the word
  /// card for the result.
  Future<void> _recognizeSelection() async {
    final sel = ref.read(lassoSelectionProvider);
    if (sel == null) return;
    final strokes = ref.read(pageAnnotationsProvider(sel.page)).strokes;
    final ink = inkFromStrokes([
      for (final s in strokes)
        if (sel.ids.contains(s.id)) s,
    ], 1 / _aspects[sel.page.page]);
    if (ink.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.t(
              'حدّد كتابة بالقلم (التظليل لا يُقرأ كنص).',
              'Select pen writing (highlights are not read as text).',
            ),
          ),
        ),
      );
      return;
    }
    final word = await showHandwritingSheet(context, ink: ink);
    if (word == null || !mounted) return;
    await showWordCard(
      context,
      word: word,
      source: WordSource(
        documentId: _doc.id,
        documentTitle: _doc.title,
        pageIndex: sel.page.page,
      ),
    );
  }

  /// The page box contents shared by both reading modes: the static page
  /// bitmap, search highlights and the annotation layer, each repainting
  /// independently.
  Widget _pageContent(
    int index,
    ValueListenable<double> zoom,
    ValueListenable<PageDetail?> detail,
  ) {
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: PdfPageLayer(
            cache: widget.cache,
            pageIndex: index,
            detail: detail,
          ),
        ),
        SearchHighlightLayer(controller: _search, page: index),
        SavedWordsLayer(texts: _texts, page: index, picked: _picked),
        AnnotationLayer(
          page: _pageKey(index),
          zoom: zoom,
          onWordTap: (p) => _onWordTap(index, p),
          onNotePick: (p) => _onNotePick(index, p),
          loadText: () => _ocr.textOf(index),
        ),
        // Above the ink so its icons take taps; elsewhere it lets them by.
        NotesLayer(
          documentId: _doc.id,
          page: index,
          zoom: zoom,
          texts: _texts,
          onOpen: _openNote,
        ),
      ],
    );
  }

  /// [stackWidth] is the viewport width when the "book" transition is on,
  /// null for the plain slide.
  Widget _pageView(AppSettings settings, bool fingerDraws, double? stackWidth) {
    final policy = ref.read(pointerPolicyProvider);
    final rtl = _doc.direction == PageDirection.rtl;
    // The PageView takes its scroll direction from the ambient
    // Directionality, so the document's own direction is applied here,
    // independent of the UI language.
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: PageView.builder(
        key: ValueKey('pages-${_doc.id}-${_doc.direction}'),
        controller: _pages,
        itemCount: _pageCount,
        allowImplicitScrolling: true, // keeps the neighbour pages laid out
        // The PageView never reads pointers itself: ZoomablePage decides
        // what a finger means and forwards swipes via PageSwipeHandler.
        // Snapping and fling still come from the PageView's page physics.
        physics: const NeverScrollableScrollPhysics(),
        onPageChanged: _onPageChanged,
        itemBuilder: (context, index) {
          final content = RepaintBoundary(
            child: ZoomablePage(
              key: ValueKey(index),
              policy: policy,
              fitMode: settings.fitMode,
              aspect: _aspects[index],
              fingerDraws: fingerDraws,
              swipeHandler: this,
              controller: _zoomControllers.putIfAbsent(
                index,
                ZoomablePageController.new,
              ),
              onTap: _toggleChrome,
              builder: (context, zoom, detail) =>
                  _pageContent(index, zoom, detail),
            ),
          );
          return stackWidth == null
              ? content
              : BookPageTransition(
                  controller: _pages,
                  index: index,
                  width: stackWidth,
                  rtl: rtl,
                  fallbackPage: _page,
                  child: content,
                );
        },
      ),
    );
  }
}
