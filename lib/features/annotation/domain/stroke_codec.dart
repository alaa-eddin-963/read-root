import 'dart:typed_data';

import 'stroke.dart';

/// Compact binary encoding of stroke points.
///
/// Layout (little endian): byte 0 = format version, bytes 1..3 reserved,
/// then repeated float32 triplets `x, y, pressure`. 12 bytes per point.
class StrokeCodec {
  const StrokeCodec._();

  static const int version = 1;
  static const int _header = 4;
  static const int _stride = 12;

  static Uint8List encode(List<StrokePoint> points) {
    final data = ByteData(_header + points.length * _stride);
    data.setUint8(0, version);
    var o = _header;
    for (final p in points) {
      data.setFloat32(o, p.x, Endian.little);
      data.setFloat32(o + 4, p.y, Endian.little);
      data.setFloat32(o + 8, p.pressure, Endian.little);
      o += _stride;
    }
    return data.buffer.asUint8List();
  }

  /// Throws [FormatException] for corrupt or unknown-version data.
  static List<StrokePoint> decode(Uint8List bytes) {
    if (bytes.length < _header || (bytes.length - _header) % _stride != 0) {
      throw const FormatException('Invalid stroke data length');
    }
    final data = ByteData.sublistView(bytes);
    final v = data.getUint8(0);
    if (v != version) {
      throw FormatException('Unsupported stroke data version $v');
    }
    final count = (bytes.length - _header) ~/ _stride;
    final out = <StrokePoint>[];
    var o = _header;
    for (var i = 0; i < count; i++) {
      out.add(
        StrokePoint(
          data.getFloat32(o, Endian.little),
          data.getFloat32(o + 4, Endian.little),
          data.getFloat32(o + 8, Endian.little),
        ),
      );
      o += _stride;
    }
    return out;
  }
}
