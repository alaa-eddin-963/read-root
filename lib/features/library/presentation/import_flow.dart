import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../pdf/password_dialog.dart';
import '../data/incoming_pdfs.dart';
import '../data/library_providers.dart';
import '../data/pdf_importer.dart';

/// Files above this size ask for confirmation first (copying takes a while
/// and uses storage space).
const int kLargeFileBytes = 200 * 1024 * 1024;

/// Picks one PDF with the system document picker; null when cancelled.
/// Overridable for tests.
final pdfPickerProvider = Provider<Future<PickedPdf?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (files.isEmpty) return null;
    final f = files.first;
    return (
      name: f.name,
      size: f.lengthSync() ?? await f.length(),
      open: f.readAsByteStream,
    );
  },
);

/// Lets the user pick the PDF of the book [documentId], whose private copy
/// is missing, and puts it back; the book keeps its ink. Returns whether
/// it did. Failures are shown to the user.
Future<bool> pickAndRelink(
  BuildContext context,
  WidgetRef ref,
  int documentId,
) async {
  final importer = ref.read(pdfImporterProvider);
  final PickedPdf? picked;
  try {
    picked = await ref.read(pdfPickerProvider)();
  } catch (e) {
    if (context.mounted) _snack(context, '$e');
    return false;
  }
  if (picked == null) return false;
  try {
    await importer.relink(
      documentId: documentId,
      bytes: picked.open(),
      sizeHint: picked.size,
    );
    return true;
  } on ImportException catch (e) {
    if (context.mounted) {
      await _showImportError(context, picked.name, e.failure);
    }
    return false;
  }
}

/// Lets the user pick PDFs with the system document picker (no storage
/// permission needed) and imports them. If exactly one file was picked and
/// it was already in the library, [onOpen] is called with its id so its
/// existing annotations open straight away.
Future<void> pickAndImport(
  BuildContext context,
  WidgetRef ref, {
  required ValueChanged<int> onOpen,
}) async {
  final List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
  } catch (e) {
    if (context.mounted) _snack(context, '$e');
    return;
  }
  if (files.isEmpty || !context.mounted) return;
  final picked = <PickedPdf>[
    for (final f in files)
      (
        name: f.name,
        size: f.lengthSync() ?? await f.length(),
        open: f.readAsByteStream,
      ),
  ];
  if (!context.mounted) return;
  await importPdfs(context, ref, picked, onOpen: onOpen);
}

/// Imports [files] one after the other, showing progress and errors.
/// [onOpen] is called when there was exactly one, if it was already in the
/// library or [openNew] is set.
Future<void> importPdfs(
  BuildContext context,
  WidgetRef ref,
  List<PickedPdf> files, {
  required ValueChanged<int> onOpen,
  bool openNew = false,
}) async {
  if (!context.mounted) return;
  var added = 0;
  int? lastId;
  var lastWasExisting = false;
  // Always cleared, not hidden: hiding does nothing to a message that still
  // waits for the previous one to slide away, so a quick import would leave
  // its progress message on screen.
  final messenger = ScaffoldMessenger.of(context);
  for (final f in files) {
    if (!context.mounted) return;
    final size = f.size;
    if (size != null && size > kLargeFileBytes && context.mounted) {
      final mb = (size / (1024 * 1024)).round();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.t('ملف كبير', 'Large file')),
          content: Text(
            ctx.t(
              '«${f.name}» حجمه $mb ميغابايت. سيُنسخ إلى التطبيق وقد يستغرق ذلك بعض الوقت. متابعة؟',
              '"${f.name}" is $mb MB. It will be copied into the app, which may take a while. Continue?',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.t('تخطي', 'Skip')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.t('استيراد', 'Import')),
            ),
          ],
        ),
      );
      if (ok != true) continue;
    }
    if (!context.mounted) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(minutes: 5),
          content: Row(
            children: [
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  context.t(
                    'جارٍ استيراد «${f.name}»…',
                    'Importing "${f.name}"…',
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    try {
      final result = await ref
          .read(pdfImporterProvider)
          .import(
            bytes: f.open(),
            fileName: f.name,
            sizeHint: size,
            passwordPrompt: (attempt) async {
              if (!context.mounted) return null;
              messenger.clearSnackBars();
              return showPasswordDialog(
                context,
                fileName: f.name,
                attempt: attempt,
              );
            },
          );
      lastId = result.documentId;
      lastWasExisting = result.alreadyInLibrary;
      if (!result.alreadyInLibrary) added++;
    } on ImportException catch (e) {
      if (context.mounted) {
        messenger.clearSnackBars();
        await _showImportError(context, f.name, e.failure);
      }
    }
  }
  messenger.clearSnackBars();
  if (!context.mounted) return;
  if (files.length == 1 && lastWasExisting && lastId != null) {
    _snack(
      context,
      context.t(
        'هذا الملف موجود في مكتبتك؛ فُتح مع كتابتك السابقة.',
        'This file is already in your library; opened with your existing ink.',
      ),
    );
    onOpen(lastId);
  } else if (added > 0) {
    _snack(
      context,
      context.t(
        added == 1
            ? 'أُضيف ملف إلى المكتبة.'
            : 'أُضيفت $added ملفات إلى المكتبة.',
        added == 1
            ? 'Added 1 file to the library.'
            : 'Added $added files to the library.',
      ),
    );
    if (openNew && files.length == 1 && lastId != null) onOpen(lastId);
  } else if (lastId != null) {
    _snack(
      context,
      context.t(
        'هذه الملفات موجودة في مكتبتك.',
        'These files are already in your library.',
      ),
    );
  }
}

Future<void> _showImportError(
  BuildContext context,
  String name,
  ImportFailure failure,
) {
  final body = switch (failure) {
    ImportFailure.notPdf => context.t(
      'هذا الملف ليس بصيغة PDF.',
      'This file is not a PDF.',
    ),
    ImportFailure.corrupt => context.t(
      'تعذرت قراءة الملف؛ يبدو أنه تالف.',
      'The file could not be read; it seems to be damaged.',
    ),
    ImportFailure.empty => context.t(
      'الملف فارغ أو لا يحتوي على صفحات.',
      'The file is empty or has no pages.',
    ),
    ImportFailure.passwordCancelled => context.t(
      'الملف محمي بكلمة مرور ولم تُدخل كلمة صحيحة، فلم يُستورد.',
      'The file is password-protected and no correct password was given, so it was not imported.',
    ),
    ImportFailure.tooLarge => context.t(
      'الملف أكبر من الحد المسموح (2 غيغابايت).',
      'The file is larger than the 2 GB limit.',
    ),
    ImportFailure.io => context.t(
      'تعذر نسخ الملف. تأكد من وجود مساحة كافية ثم حاول مرة أخرى.',
      'Could not copy the file. Check free storage and try again.',
    ),
    ImportFailure.unreadable => context.t(
      'لم يسمح التطبيق الآخر بقراءة الملف. احفظه على الجهاز ثم استورده من هنا.',
      'The other app did not let the file be read. Save it to the device, then import it here.',
    ),
    ImportFailure.differentFile => context.t(
      'هذا ليس الملف نفسه الذي كتبت عليه. اختر ملف PDF الأصلي (لا يهم إن تغيّر اسمه). لم يتغيّر شيء.',
      'This is not the same file you wrote on. Choose the original PDF (a different name is fine). Nothing was changed.',
    ),
  };
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.error_outline),
      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: Text(body),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(ctx.t('حسناً', 'OK')),
        ),
      ],
    ),
  );
}

void _snack(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..clearSnackBars()
  ..showSnackBar(SnackBar(content: Text(text)));
