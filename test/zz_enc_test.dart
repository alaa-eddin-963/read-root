import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'helpers/pdf_fixtures.dart';

void main() {
  test('enc', () async {
    await pdfrxInitialize();
    final dir = await Directory.systemTemp.createTemp('enc');
    final f = await writePdf(
      dir,
      'e.pdf',
      buildPdf([
        const FixturePage(300, 400, text: 'Secret'),
      ], userPassword: 'abc'),
    );
    await expectLater(
      PdfDocument.openFile(f.path),
      throwsA(isA<PdfPasswordException>()),
    );
    final d = await PdfDocument.openFile(f.path, passwordProvider: () => 'abc');
    expect(d.isEncrypted, isTrue);
    expect(
      (await d.pages[0].loadStructuredText()).fullText,
      contains('Secret'),
    );
    await d.dispose();
  });
}
