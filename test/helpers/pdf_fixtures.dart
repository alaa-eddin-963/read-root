import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// One page of a generated test PDF.
class FixturePage {
  const FixturePage(this.width, this.height, {this.text, this.rotate = 0});
  final double width;
  final double height;

  /// Text drawn with Helvetica, giving the page a text layer for search.
  final String? text;

  /// The page's `/Rotate` value (0, 90, 180, 270).
  final int rotate;
}

/// Builds a small, valid PDF by hand (correct xref offsets), so tests do
/// not depend on binary fixture files or extra packages.
///
/// With [userPassword] the file is encrypted with the PDF Standard Security
/// Handler, revision 2 (40-bit RC4), so opening it really needs the password.
Uint8List buildPdf(
  List<FixturePage> pages, {
  bool rightToLeft = false,

  String? userPassword,
}) {
  final objects = <String>[];
  // 1: catalog, 2: pages, 3: font, then (page, content) pairs.
  final pageIds = [for (var i = 0; i < pages.length; i++) 4 + i * 2];
  final viewerPrefs = rightToLeft
      ? ' /ViewerPreferences << /Direction /R2L >>'
      : '';
  objects.add('<< /Type /Catalog /Pages 2 0 R$viewerPrefs >>');
  objects.add(
    '<< /Type /Pages /Kids [${pageIds.map((id) => '$id 0 R').join(' ')}] '
    '/Count ${pages.length} >>',
  );
  objects.add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  for (var i = 0; i < pages.length; i++) {
    final p = pages[i];
    final contentId = pageIds[i] + 1;
    final rotate = p.rotate == 0 ? '' : ' /Rotate ${p.rotate}';
    objects.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${p.width} ${p.height}]'
      '$rotate /Resources << /Font << /F1 3 0 R >> >> '
      '/Contents $contentId 0 R >>',
    );
    final stream = StringBuffer()
      ..write('0.9 0.9 0.9 rg 10 10 ${p.width - 20} ${p.height - 20} re f\n');
    if (p.text != null) {
      stream.write(
        '0 0 0 rg BT /F1 24 Tf 40 ${p.height - 80} Td (${p.text}) Tj ET\n',
      );
    }
    final plain = latin1.encode(stream.toString());
    final body = userPassword == null
        ? plain
        : _rc4(_objectKey(_fileKey(userPassword), contentId), plain);
    objects.add(
      '<< /Length ${body.length} >>\nstream\n${latin1.decode(body)}\nendstream',
    );
  }
  var encrypt = '';
  if (userPassword != null) {
    final o = _ownerValue(userPassword);
    final u = _rc4(_fileKey(userPassword), _pad);
    objects.add(
      '<< /Filter /Standard /V 1 /R 2 /O <${_hex(o)}> /U <${_hex(u)}> /P $_perms >>',
    );
    encrypt =
        ' /Encrypt ${objects.length} 0 R /ID [<${_hex(_id)}> <${_hex(_id)}>]';
  }

  final out = BytesBuilder();
  void write(String s) => out.add(latin1.encode(s));
  write('%PDF-1.7\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = out.length;
  write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R$encrypt >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return out.toBytes();
}

Future<File> writePdf(Directory dir, String name, Uint8List bytes) async {
  final f = File('${dir.path}${Platform.pathSeparator}$name');
  await f.writeAsBytes(bytes, flush: true);
  return f;
}

// --- PDF Standard Security Handler, revision 2 ------------------------------

const _perms = -44;
final _id = Uint8List.fromList(List.generate(16, (i) => i * 7 + 3));
final _pad = Uint8List.fromList(const [
  0x28,
  0xBF,
  0x4E,
  0x5E,
  0x4E,
  0x75,
  0x8A,
  0x41,
  0x64,
  0x00,
  0x4E,
  0x56,
  0xFF,
  0xFA,
  0x01,
  0x08,
  0x2E,
  0x2E,
  0x00,
  0xB6,
  0xD0,
  0x68,
  0x3E,
  0x80,
  0x2F,
  0x0C,
  0xA9,
  0xFE,
  0x64,
  0x53,
  0x69,
  0x7A,
]);

Uint8List _padded(String pw) {
  final b = latin1.encode(pw);
  return Uint8List.fromList([
    ...b.take(32),
    ..._pad.take(32 - b.length.clamp(0, 32)),
  ]);
}

/// Owner password = user password, so O is RC4(md5(pad(pw))[0..5], pad(pw)).
Uint8List _ownerValue(String pw) => _rc4(
  Uint8List.fromList(md5.convert(_padded(pw)).bytes.sublist(0, 5)),
  _padded(pw),
);

Uint8List _fileKey(String pw) {
  final p = _perms & 0xFFFFFFFF;
  final input = [
    ..._padded(pw),
    ..._ownerValue(pw),
    p & 0xFF,
    (p >> 8) & 0xFF,
    (p >> 16) & 0xFF,
    (p >> 24) & 0xFF,
    ..._id,
  ];
  return Uint8List.fromList(md5.convert(input).bytes.sublist(0, 5));
}

Uint8List _objectKey(Uint8List key, int objNum) {
  final input = [
    ...key,
    objNum & 0xFF,
    (objNum >> 8) & 0xFF,
    (objNum >> 16) & 0xFF,
    0,
    0,
  ];
  return Uint8List.fromList(
    md5.convert(input).bytes.sublist(0, key.length + 5),
  );
}

Uint8List _rc4(List<int> key, List<int> data) {
  final s = List<int>.generate(256, (i) => i);
  var j = 0;
  for (var i = 0; i < 256; i++) {
    j = (j + s[i] + key[i % key.length]) & 0xFF;
    final t = s[i];
    s[i] = s[j];
    s[j] = t;
  }
  final out = Uint8List(data.length);
  var i = 0;
  j = 0;
  for (var k = 0; k < data.length; k++) {
    i = (i + 1) & 0xFF;
    j = (j + s[i]) & 0xFF;
    final t = s[i];
    s[i] = s[j];
    s[j] = t;
    out[k] = data[k] ^ s[(s[i] + s[j]) & 0xFF];
  }
  return out;
}

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
