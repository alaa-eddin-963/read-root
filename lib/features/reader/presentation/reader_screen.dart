import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/l10n/l10n.dart';
import '../../library/data/library_providers.dart';
import '../../library/domain/document.dart';
import '../../library/presentation/import_flow.dart';
import '../../pdf/page_render_cache.dart';
import '../../pdf/password_dialog.dart';
import '../../pdf/pdf_engine.dart';
import 'reader_view.dart';

/// Opens a library document (asking for its password if needed) and shows
/// the reader. Owns the PDFium document and the page bitmap cache for as
/// long as the reader is open.
class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({
    super.key,
    required this.documentId,
    this.initialPage,
    this.initialSearch,
  });
  final int documentId;

  /// Opens at this zero-based page instead of the last read one.
  final int? initialPage;

  /// Opens with this text searched and highlighted.
  final String? initialSearch;

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen> {
  LibraryDocument? _doc;
  PdfDocument? _pdf;
  PageRenderCache? _cache;

  /// Kept in memory only while this reader is open, so "export annotated
  /// copy" can reopen an encrypted file. Never persisted.
  String? _password;
  PdfOpenFailure? _failure;

  /// The book is in the library but its PDF is not on this device.
  bool _pdfMissing = false;
  bool _relinking = false;
  Future<void> _thumbJob = Future.value();

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    final repo = ref.read(documentRepositoryProvider);
    final doc = await repo.byId(widget.documentId);
    if (!mounted) return;
    if (doc == null) {
      setState(() => _failure = PdfOpenFailure.notFound);
      return;
    }
    try {
      final pdf = await ref
          .read(pdfEngineProvider)
          .open(
            repo.absolutePath(doc),
            prompt: (attempt) async {
              if (!mounted) return null;
              final p = await showPasswordDialog(
                context,
                fileName: doc.title,
                attempt: attempt,
              );
              _password = p;
              return p;
            },
          );
      if (!mounted) {
        await pdf.dispose();
        return;
      }
      if (doc.encrypted) {
        // Thumbnails of encrypted files can only be made while unlocked.
        _thumbJob = ref
            .read(thumbnailServiceProvider)
            .ensure(doc.contentHash, repo.absolutePath(doc), openDoc: pdf);
      }
      unawaited(repo.markOpened(doc.id));
      setState(() {
        final page = widget.initialPage;
        _doc = page == null
            ? doc
            : doc.copyWith(lastPage: page.clamp(0, pdf.pages.length - 1));
        _pdf = pdf;
        _cache = PageRenderCache(pdf);
      });
    } on PdfOpenException catch (e) {
      if (mounted) {
        setState(() {
          _failure = e.failure;
          _pdfMissing = e.failure == PdfOpenFailure.notFound;
        });
      }
    }
  }

  /// Puts the missing PDF back from a file the user picks, then opens it.
  Future<void> _findPdf() async {
    if (_relinking) return;
    setState(() => _relinking = true);
    var found = false;
    try {
      found = await pickAndRelink(context, ref, widget.documentId);
    } finally {
      if (mounted) {
        setState(() {
          _relinking = false;
          if (found) {
            _failure = null;
            _pdfMissing = false;
          }
        });
      }
    }
    if (found && mounted) await _open();
  }

  @override
  void dispose() {
    _cache?.dispose();
    final pdf = _pdf;
    if (pdf != null) {
      // Let a thumbnail render that uses this document finish first.
      unawaited(_thumbJob.whenComplete(pdf.dispose));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final failure = _failure;
    if (failure != null) {
      return _ErrorView(
        failure: failure,
        busy: _relinking,
        onFindPdf: _pdfMissing ? _findPdf : null,
      );
    }
    final doc = _doc, pdf = _pdf, cache = _cache;
    if (doc == null || pdf == null || cache == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return ReaderView(
      initialDocument: doc,
      pdf: pdf,
      cache: cache,
      password: _password,
      initialSearch: widget.initialSearch,
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.failure,
    required this.busy,
    required this.onFindPdf,
  });
  final PdfOpenFailure failure;

  /// The PDF is being copied.
  final bool busy;

  /// Set when the book is in the library but its PDF is missing.
  final VoidCallback? onFindPdf;

  @override
  Widget build(BuildContext context) {
    final (icon, title, body) = switch (failure) {
      PdfOpenFailure.passwordRequired => (
        Icons.lock_outline,
        context.t('لم يتم فتح الملف', 'The file was not opened'),
        context.t(
          'هذا الملف محمي بكلمة مرور. افتحه مرة أخرى وأدخل كلمة المرور الصحيحة.',
          'This file is password-protected. Open it again and enter the correct password.',
        ),
      ),
      PdfOpenFailure.notFound when onFindPdf == null => (
        Icons.search_off,
        context.t('الكتاب غير موجود', 'Book not found'),
        context.t(
          'لم يعد هذا الكتاب في مكتبتك.',
          'This book is no longer in your library.',
        ),
      ),
      PdfOpenFailure.notFound => (
        Icons.search_off,
        context.t('الملف غير موجود', 'File not found'),
        context.t(
          'ملف PDF لهذا الكتاب ليس على هذا الجهاز، لكن كتابتك وملاحظاتك محفوظة. اختر ملف PDF نفسه لمتابعة القراءة. لا تحذف الكتاب من المكتبة، فحذفه يحذف كتابتك أيضاً.',
          'This book\'s PDF is not on this device, but your ink and notes are safe. Choose the same PDF to continue. Do not delete the book from the library: that deletes your ink too.',
        ),
      ),
      PdfOpenFailure.empty => (
        Icons.description_outlined,
        context.t('الملف لا يحتوي على صفحات', 'The file has no pages'),
        context.t('لا يوجد ما يمكن عرضه.', 'There is nothing to show.'),
      ),
      PdfOpenFailure.corrupt => (
        Icons.broken_image_outlined,
        context.t('تعذر فتح الملف', 'Could not open the file'),
        context.t(
          'يبدو أن الملف تالف أو ليس ملف PDF صالحاً.',
          'The file seems damaged or is not a valid PDF.',
        ),
      ),
    };
    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 56,
                  color: Theme.of(context).colorScheme.outline,
                ),
                const SizedBox(height: 16),
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(body, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                if (onFindPdf != null) ...[
                  FilledButton.icon(
                    onPressed: busy ? null : onFindPdf,
                    icon: busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.folder_open),
                    label: Text(context.t('اختيار ملف PDF', 'Find the PDF')),
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton.tonal(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: Text(
                    context.t('العودة إلى المكتبة', 'Back to library'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
