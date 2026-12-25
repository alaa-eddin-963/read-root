import 'dart:async';
import 'dart:io';

import 'package:pdfrx/pdfrx.dart';

/// Runs before every test file (`flutter test` finds it by its name).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // On Linux, PDFium is looked for beside a finished app. In tests it is
  // where Flutter put the libraries it fetched for them.
  if (Platform.isLinux) {
    final pdfium = File('build/native_assets/linux/libpdfium.so').absolute;
    if (pdfium.existsSync()) Pdfrx.pdfiumModulePath = pdfium.path;
  }
  await testMain();
}
