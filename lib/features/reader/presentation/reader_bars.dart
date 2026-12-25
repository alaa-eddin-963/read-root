import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_theme.dart';
import '../../bookmarks/bookmark_providers.dart';
import '../../library/domain/document.dart';
import '../../ocr/data/book_ocr.dart';
import '../search/text_search.dart';

/// Slides a bar in or out without changing its widget structure.
class ReaderChrome extends StatelessWidget {
  const ReaderChrome({
    super.key,
    required this.visible,
    required this.top,
    required this.child,
  });
  final bool visible;
  final bool top;
  final Widget child;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    top: top ? 0 : null,
    bottom: top ? null : 0,
    child: IgnorePointer(
      ignoring: !visible,
      child: AnimatedSlide(
        offset: visible ? Offset.zero : Offset(0, top ? -1 : 1),
        duration: const Duration(milliseconds: 200),
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: child,
        ),
      ),
    ),
  );
}

class _BarShell extends StatelessWidget {
  const _BarShell({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface.withValues(alpha: 0.97),
      elevation: 2,
      child: SafeArea(bottom: false, child: SizedBox(height: 60, child: child)),
    );
  }
}

class ReaderTopBar extends ConsumerWidget {
  const ReaderTopBar({
    super.key,
    required this.document,
    required this.page,
    required this.pageCount,
    required this.fullscreen,
    required this.onGoTo,
    required this.onSearch,
    required this.onContents,
    required this.onDisplay,
    required this.onThumbnails,
    required this.thumbnailsOpen,
    required this.onFit,
    required this.onFullscreen,
    required this.onPrev,
    required this.onNext,
    required this.onSettings,
    required this.onStudy,
    required this.ocr,
    required this.onReadScans,
    required this.onExportPdf,
    required this.onExportJson,
    required this.onRestoreJson,
  });

  final LibraryDocument document;
  final int page;
  final int pageCount;
  final bool fullscreen;
  final bool thumbnailsOpen;
  final VoidCallback onGoTo, onSearch, onContents, onDisplay, onThumbnails;
  final VoidCallback onFit, onFullscreen, onPrev, onNext, onSettings;
  final BookOcr ocr;
  final VoidCallback onReadScans;
  final VoidCallback onStudy, onExportPdf, onExportJson, onRestoreJson;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final bookmarked = ref.watch(
      isBookmarkedProvider((doc: document.id, page: page)),
    );
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 760;
    // Phones: page arrows give way; swipes and the page chip still navigate.
    final compact = width < 560;
    // Buttons follow the page direction: in an RTL book "next" is on the
    // left.
    final rtlBook = document.direction == PageDirection.rtl;
    final uiRtl = Directionality.of(context) == TextDirection.rtl;
    final nextIsStart = rtlBook != uiRtl;
    final prevBtn = IconButton(
      tooltip: context.t('الصفحة السابقة', 'Previous page'),
      onPressed: page > 0 ? onPrev : null,
      icon: Icon(nextIsStart ? Icons.chevron_right : Icons.chevron_left),
    );
    final nextBtn = IconButton(
      tooltip: context.t('الصفحة التالية', 'Next page'),
      onPressed: page < pageCount - 1 ? onNext : null,
      icon: Icon(nextIsStart ? Icons.chevron_left : Icons.chevron_right),
    );
    final bookmarkBtn = IconButton(
      tooltip: bookmarked
          ? context.t('إزالة العلامة', 'Remove bookmark')
          : context.t('إضافة علامة', 'Add bookmark'),
      onPressed: () =>
          toggleBookmark(ref, document.id, page, context.pageLabel(page + 1)),
      icon: Icon(
        bookmarked ? Icons.bookmark : Icons.bookmark_border,
        color: bookmarked ? scheme.secondary : null,
      ),
    );

    return _BarShell(
      child: Row(
        children: [
          const BackButton(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                document.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          if (!compact) nextIsStart ? nextBtn : prevBtn,
          ActionChip(
            label: Text(context.ofCount(page + 1, pageCount)),
            onPressed: onGoTo,
            tooltip: context.t('الانتقال إلى صفحة', 'Go to page'),
          ),
          if (!compact) nextIsStart ? prevBtn : nextBtn,
          const SizedBox(width: 4),
          IconButton(
            tooltip: context.t('بحث في النص', 'Search text'),
            onPressed: onSearch,
            icon: const Icon(Icons.search),
          ),
          IconButton(
            tooltip: context.t('المحتويات والعلامات', 'Contents & bookmarks'),
            onPressed: onContents,
            icon: const Icon(Icons.toc),
          ),
          bookmarkBtn,
          if (wide) ...[
            IconButton(
              tooltip: context.t('شريط الصفحات', 'Page strip'),
              isSelected: thumbnailsOpen,
              onPressed: onThumbnails,
              icon: const Icon(Icons.view_carousel_outlined),
              selectedIcon: const Icon(Icons.view_carousel),
            ),
            IconButton(
              tooltip: context.t('طريقة العرض', 'View options'),
              onPressed: onDisplay,
              icon: const Icon(Icons.chrome_reader_mode_outlined),
            ),
            IconButton(
              tooltip: context.t('ملاءمة الصفحة', 'Fit page'),
              onPressed: onFit,
              icon: const Icon(Icons.fit_screen_outlined),
            ),
            IconButton(
              tooltip: fullscreen
                  ? context.t('إنهاء ملء الشاشة', 'Exit full screen')
                  : context.t('ملء الشاشة', 'Full screen'),
              onPressed: onFullscreen,
              icon: Icon(fullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
            ),
          ],
          PopupMenuButton<VoidCallback>(
            tooltip: context.t('المزيد', 'More'),
            onSelected: (action) => action(),
            itemBuilder: (context) => [
              if (!wide) ...[
                _item(
                  context,
                  Icons.view_carousel_outlined,
                  context.t('شريط الصفحات', 'Page strip'),
                  onThumbnails,
                ),
                _item(
                  context,
                  Icons.chrome_reader_mode_outlined,
                  context.t('طريقة العرض', 'View options'),
                  onDisplay,
                ),
                _item(
                  context,
                  Icons.fit_screen_outlined,
                  context.t('ملاءمة الصفحة', 'Fit page'),
                  onFit,
                ),
                _item(
                  context,
                  fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                  fullscreen
                      ? context.t('إنهاء ملء الشاشة', 'Exit full screen')
                      : context.t('ملء الشاشة', 'Full screen'),
                  onFullscreen,
                ),
                const PopupMenuDivider(),
              ],
              _item(
                context,
                Icons.school_outlined,
                context.t('دراسة هذا الكتاب', 'Study this book'),
                onStudy,
              ),
              if (ocr.available)
                _item(
                  context,
                  Icons.document_scanner_outlined,
                  ocr.whole
                      ? context.t(
                          'إيقاف قراءة الصفحات الممسوحة (${context.ofCount(ocr.pagesDone, pageCount)})',
                          'Stop reading scanned pages (${context.ofCount(ocr.pagesDone, pageCount)})',
                        )
                      : context.t(
                          'قراءة نص الصفحات الممسوحة',
                          'Read text in scanned pages',
                        ),
                  onReadScans,
                ),
              const PopupMenuDivider(),
              _item(
                context,
                Icons.picture_as_pdf_outlined,
                context.t(
                  'تصدير نسخة مع الكتابة (PDF)',
                  'Export annotated copy (PDF)',
                ),
                onExportPdf,
              ),
              _item(
                context,
                Icons.save_alt,
                context.t('نسخ احتياطي للكتابة (JSON)', 'Back up ink (JSON)'),
                onExportJson,
              ),
              _item(
                context,
                Icons.restore,
                context.t(
                  'استعادة الكتابة من نسخة احتياطية',
                  'Restore ink from backup',
                ),
                onRestoreJson,
              ),
              const PopupMenuDivider(),
              _item(
                context,
                Icons.settings_outlined,
                context.t('الإعدادات', 'Settings'),
                onSettings,
              ),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  PopupMenuItem<VoidCallback> _item(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback action,
  ) => PopupMenuItem(
    value: action,
    child: ListTile(
      leading: Icon(icon),
      title: Text(label),
      contentPadding: EdgeInsets.zero,
    ),
  );
}

/// Search field with results count and previous/next.
class ReaderSearchBar extends StatefulWidget {
  const ReaderSearchBar({
    super.key,
    required this.controller,
    required this.ocr,
    required this.onReadScans,
    required this.onSubmit,
    required this.onNext,
    required this.onPrevious,
    required this.onClose,
    required this.onFirstResult,
  });

  final PdfSearchController controller;
  final BookOcr ocr;

  /// Has the whole book's scanned pages read.
  final VoidCallback onReadScans;
  final ValueChanged<String> onSubmit;
  final VoidCallback onNext, onPrevious, onClose;

  /// Called once with the first hit of a new search.
  final ValueChanged<SearchMatch?> onFirstResult;

  @override
  State<ReaderSearchBar> createState() => _ReaderSearchBarState();
}

class _ReaderSearchBarState extends State<ReaderSearchBar> {
  late final _text = TextEditingController(text: widget.controller.query);
  bool _awaitingFirst = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onResults);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onResults);
    _text.dispose();
    super.dispose();
  }

  void _onResults() {
    if (_awaitingFirst && widget.controller.matches.isNotEmpty) {
      _awaitingFirst = false;
      widget.onFirstResult(widget.controller.current);
    }
  }

  void _submit(String q) {
    if (q.trim().isEmpty) return;
    _awaitingFirst = true;
    widget.onSubmit(q);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return _BarShell(
      child: ListenableBuilder(
        listenable: Listenable.merge([c, widget.ocr]),
        builder: (context, _) {
          final ocr = widget.ocr;
          final offer = ocr.available && !ocr.whole && c.mostlyUnread;
          final reading = ocr.whole
              ? context.t(
                  'قُرئت ${context.ofCount(ocr.pagesDone, ocr.pageCount)} من الصفحات',
                  'Reading pages: ${context.ofCount(ocr.pagesDone, ocr.pageCount)}',
                )
              : null;
          final found = c.query.isEmpty
              ? ''
              : reading != null && c.matches.isEmpty
              ? ''
              : offer
              ? context.t(
                  'صفحات هذا الكتاب ممسوحة ضوئياً ولم يُقرأ نصها بعد',
                  'This book is scanned and its text has not been read yet',
                )
              : c.noTextLayer
              ? context.t(
                  'لا يحتوي هذا الملف على نص قابل للبحث (صفحات ممسوحة ضوئياً)',
                  'This PDF has no searchable text (scanned pages)',
                )
              : c.matches.isEmpty
              ? (c.running
                    ? context.t('جارٍ البحث…', 'Searching…')
                    : context.t('لا توجد نتائج', 'No results'))
              : context.ofCount(c.currentIndex + 1, c.matches.length);
          final status = [if (found.isNotEmpty) found, ?reading].join('\n');
          return Row(
            children: [
              IconButton(
                tooltip: context.t('إغلاق البحث', 'Close search'),
                onPressed: widget.onClose,
                icon: const Icon(Icons.close),
              ),
              Expanded(
                child: TextField(
                  controller: _text,
                  // Opened with a search running, the page is to be read.
                  autofocus: _text.text.isEmpty,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _submit,
                  decoration: InputDecoration(
                    hintText: context.t('ابحث في النص…', 'Search the text…'),
                    isDense: true,
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: c.running
                        ? Padding(
                            padding: const EdgeInsets.all(12),
                            child: SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                value: c.progress,
                              ),
                            ),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(
                  status,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (offer)
                TextButton(
                  onPressed: widget.onReadScans,
                  child: Text(context.t('اقرأ النص', 'Read text')),
                ),
              IconButton(
                tooltip: context.t('النتيجة السابقة', 'Previous result'),
                onPressed: c.matches.isEmpty ? null : widget.onPrevious,
                icon: const Icon(Icons.keyboard_arrow_up),
              ),
              IconButton(
                tooltip: context.t('النتيجة التالية', 'Next result'),
                onPressed: c.matches.isEmpty ? null : widget.onNext,
                icon: const Icon(Icons.keyboard_arrow_down),
              ),
              const SizedBox(width: 8),
            ],
          );
        },
      ),
    );
  }
}

/// Quiet acknowledgement shown once when today's goal is reached.
class GoalReachedPill extends StatelessWidget {
  const GoalReachedPill({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      shape: const StadiumBorder(),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.spa_outlined, color: scheme.onSecondaryContainer),
            const SizedBox(width: 10),
            Text(
              context.t(
                'أتممت هدف اليوم. بارك الله في وقتك.',
                'Today\'s goal is done. Well read.',
              ),
              style: TextStyle(color: scheme.onSecondaryContainer),
            ),
          ],
        ),
      ),
    );
  }
}

/// Book-like turn: the page with the lower index stays where it is and dims
/// while the next page slides over it with a soft shadow. PageView paints
/// higher indices on top, which is what makes this work.
///
/// The widget structure is identical in every state: a change of wrapper
/// type would remount the page mid-swipe and drop the finger.
class BookPageTransition extends StatelessWidget {
  const BookPageTransition({
    super.key,
    required this.controller,
    required this.index,
    required this.width,
    required this.rtl,
    required this.fallbackPage,
    required this.child,
  });

  final PageController controller;
  final int index;
  final double width;
  final bool rtl;
  final int fallbackPage;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) {
        final pos = controller.hasClients && controller.position.haveDimensions
            ? controller.page!
            : fallbackPage.toDouble();
        final t = pos - index; // (0,1): page is underneath; (-1,0): on top
        final under = t > 0 && t < 1 ? t : 0.0;
        final onTop = t < 0 && t > -1;
        return Transform.translate(
          // Cancel the scroll offset so the lower page stays in place.
          offset: Offset((rtl ? -1 : 1) * under * width, 0),
          child: Transform.scale(
            scale: 1 - 0.03 * under,
            child: DecoratedBox(
              // Opaque: the margins around a fitted page box must hide the
              // page underneath.
              decoration: BoxDecoration(
                color: dark ? AppColors.deskDark : AppColors.desk,
                boxShadow: onTop
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: dark ? 0.5 : 0.25,
                          ),
                          blurRadius: 28,
                          spreadRadius: 2,
                        ),
                      ]
                    : null,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  child!,
                  IgnorePointer(
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.22 * under),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
