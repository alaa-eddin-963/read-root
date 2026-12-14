import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium_lib;
import 'package:pdfrx/pdfrx.dart';

/// Why a PDF could not be opened.
enum PdfOpenFailure { notFound, corrupt, passwordRequired, empty }

class PdfOpenException implements Exception {
  const PdfOpenException(this.failure, [this.detail]);
  final PdfOpenFailure failure;
  final Object? detail;

  @override
  String toString() => 'PdfOpenException($failure, $detail)';
}

/// Asks the user for a password. [attempt] is 1 for the first prompt and
/// increases after each wrong password. Returning null cancels.
typedef PasswordPrompt = Future<String?> Function(int attempt);

/// What the library needs to know about a PDF.
class PdfInfo {
  const PdfInfo({
    required this.pageCount,
    required this.encrypted,
    required this.rightToLeft,
  });
  final int pageCount;
  final bool encrypted;

  /// From `/ViewerPreferences /Direction /R2L`; null when not specified.
  final bool? rightToLeft;
}

/// Thin wrapper around pdfrx (PDFium). All rendering runs on pdfrx's
/// background worker, never on the UI isolate.
class PdfEngine {
  const PdfEngine();

  /// Opens [path]. Encrypted files are first tried without a password, then
  /// [prompt] is asked until it returns the right password or null. The
  /// password is only passed to PDFium; it is never stored.
  Future<PdfDocument> open(String path, {PasswordPrompt? prompt}) async {
    if (!await File(path).exists()) {
      throw const PdfOpenException(PdfOpenFailure.notFound);
    }
    var attempt = 0;
    bool? hasEncryption;
    try {
      final doc = await PdfDocument.openFile(
        path,
        passwordProvider: () async {
          // PDFium is asked for a password only when the plain open failed.
          // A file without an /Encrypt dictionary is damaged, not locked:
          // never prompt for a password it does not have.
          hasEncryption ??= await hasEncryptDictionary(path);
          if (!hasEncryption! || prompt == null) return null;
          attempt++;
          return prompt(attempt);
        },
      );
      if (doc.pages.isEmpty) {
        await doc.dispose();
        throw const PdfOpenException(PdfOpenFailure.empty);
      }
      return doc;
    } on PdfOpenException {
      rethrow;
    } on PdfPasswordException catch (e) {
      throw PdfOpenException(
        hasEncryption == false
            ? PdfOpenFailure.corrupt
            : PdfOpenFailure.passwordRequired,
        e,
      );
    } catch (e) {
      throw PdfOpenException(PdfOpenFailure.corrupt, e);
    }
  }

  /// True if the file declares encryption. The /Encrypt entry lives in the
  /// trailer (end of the file) or, for linearized files, near the start, so
  /// only the first and last MB are scanned.
  static Future<bool> hasEncryptDictionary(String path) async {
    const window = 1 << 20;
    final raf = await File(path).open();
    try {
      final len = await raf.length();
      bool scan(List<int> bytes) =>
          String.fromCharCodes(bytes).contains('/Encrypt');
      if (scan(await raf.read(window))) return true;
      if (len <= window) return false;
      await raf.setPosition(len - window);
      return scan(await raf.read(window));
    } finally {
      await raf.close();
    }
  }

  Future<PdfInfo> info(PdfDocument doc) async => PdfInfo(
    pageCount: doc.pages.length,
    encrypted: doc.isEncrypted,
    rightToLeft: await readDirection(doc),
  );

  /// Reads the `/Direction` viewer preference. Returns null if absent or if
  /// the native call is unavailable.
  Future<bool?> readDirection(PdfDocument doc) async {
    try {
      return await doc.useNativeDocumentHandle((handle) {
        final pdfium = nativePdfium();
        final docPtr = ffi.Pointer<pdfium_lib.fpdf_document_t__>.fromAddress(
          handle,
        );
        final key = 'Direction'.toNativeUtf8();
        final buf = calloc<ffi.Char>(64);
        try {
          final len = pdfium.FPDF_VIEWERREF_GetName(
            docPtr,
            key.cast(),
            buf,
            64,
          );
          if (len <= 1) return null;
          final value = buf.cast<Utf8>().toDartString();
          if (value == 'R2L') return true;
          if (value == 'L2R') return false;
          return null;
        } finally {
          calloc.free(key);
          calloc.free(buf);
        }
      });
    } catch (e) {
      debugPrint('Could not read PDF direction: $e');
      return null;
    }
  }

  /// Renders page [index] [width] pixels wide (height follows the page's
  /// own aspect ratio) and returns it as a [ui.Image]. Caller disposes it.
  Future<ui.Image?> renderPage(
    PdfDocument doc,
    int index, {
    required int width,
    int backgroundColor = 0xFFFFFFFF,
  }) async {
    final page = doc.pages[index];
    final height = (width * page.height / page.width).round().clamp(1, 1 << 14);
    final img = await page.render(
      fullWidth: width.toDouble(),
      fullHeight: height.toDouble(),
      backgroundColor: backgroundColor,
    );
    if (img == null) return null;
    try {
      return await img.createImage();
    } finally {
      img.dispose();
    }
  }

  /// PNG bytes of page [index] rendered [width] pixels wide.
  Future<Uint8List?> renderPng(PdfDocument doc, int index, int width) async {
    final image = await renderPage(doc, index, width: width);
    if (image == null) return null;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }
}

pdfium_lib.PDFium? _pdfium;

/// The PDFium module pdfrx already loaded (same shared library, so PDFium's
/// global state is shared). Only call inside `useNativeDocumentHandle`,
/// where pdfrx has paused its own worker.
pdfium_lib.PDFium nativePdfium() =>
    _pdfium ??= pdfium_lib.getPdfium(modulePath: Pdfrx.pdfiumModulePath);
