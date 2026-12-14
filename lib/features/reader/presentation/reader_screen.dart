import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/l10n/l10n.dart';
import '../../library/data/library_providers.dart';
import '../../library/domain/document.dart';
import '../../pdf/page_render_cache.dart';
import '../../pdf/password_dialog.dart';
import '../../pdf/pdf_engine.dart';
import 'reader_view.dart';

/// Opens a library document (asking for its password if needed) and shows
/// the reader. Owns the PDFium document and the page bitmap cache for as
/// long as the reader is open.
class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({super.key, required this.documentId, this.initialPage});
  final int documentId;

  /// Opens at this zero-based page instead of the last read one.
  final int? initialPage;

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
      if (mounted) setState(() => _failure = e.failure);
    }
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
    if (failure != null) return _ErrorView(failure: failure);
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
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.failure});
  final PdfOpenFailure failure;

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
      PdfOpenFailure.notFound => (
        Icons.search_off,
        context.t('الملف غير موجود', 'File not found'),
        context.t(
          'تعذر العثور على نسخة الملف داخل التطبيق. احذفه من المكتبة ثم استورده من جديد؛ ستعود كتابتك تلقائياً.',
          'The app\'s copy of this file is missing. Remove it from the library and import it again; your ink will come back automatically.',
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
