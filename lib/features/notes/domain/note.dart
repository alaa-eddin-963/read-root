import 'dart:typed_data';
import 'dart:ui';

import '../../annotation/domain/stroke.dart';
import '../../annotation/domain/stroke_codec.dart';

/// Colours offered for notes; the first is the default.
const List<int> kNoteColors = [
  0xFFF9A825, // amber
  0xFF1E88E5, // blue
  0xFF43A047, // green
  0xFFE53935, // red
  0xFF8E24AA, // purple
];

/// A note on a passage of one page.
///
/// [anchor] holds the passage's line boxes, normalised to the page (0..1).
/// [ink] is handwriting on the note's own writing area: x is a fraction of
/// the area's width and y is in the same unit (width = 1), so the area can
/// grow downwards without moving what is already written.
class Note {
  const Note({
    required this.id,
    required this.documentId,
    required this.pageIndex,
    required this.anchor,
    this.quote = '',
    this.body = '',
    this.ink = const [],
    this.color = 0xFFF9A825,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final int documentId;
  final int pageIndex;
  final List<Rect> anchor;
  final String quote;
  final String body;
  final List<Stroke> ink;
  final int color;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isEmpty => body.trim().isEmpty && ink.isEmpty;

  /// Top of the passage on the page, for ordering notes top to bottom.
  double get top => anchor.isEmpty
      ? 0
      : anchor.map((r) => r.top).reduce((a, b) => a < b ? a : b);

  Note copyWith({
    String? body,
    List<Stroke>? ink,
    int? color,
    DateTime? updatedAt,
  }) => Note(
    id: id,
    documentId: documentId,
    pageIndex: pageIndex,
    anchor: anchor,
    quote: quote,
    body: body ?? this.body,
    ink: ink ?? this.ink,
    color: color ?? this.color,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// Text form of a note's anchor: `left,top,right,bottom` per box, boxes
/// separated by `;`.
class NoteAnchorCodec {
  const NoteAnchorCodec._();

  static String encode(List<Rect> rects) => rects
      .map(
        (r) => [
          r.left,
          r.top,
          r.right,
          r.bottom,
        ].map((v) => v.toStringAsFixed(5)).join(','),
      )
      .join(';');

  /// Skips malformed boxes.
  static List<Rect> decode(String s) {
    final out = <Rect>[];
    for (final part in s.split(';')) {
      final v = part.split(',').map(double.tryParse).toList();
      if (v.length != 4 || v.any((x) => x == null || !x.isFinite)) continue;
      out.add(Rect.fromLTRB(v[0]!, v[1]!, v[2]!, v[3]!));
    }
    return out;
  }
}

/// Binary form of a note's handwriting.
///
/// Layout (little endian): byte 0 = format version, bytes 1..3 reserved,
/// uint32 stroke count; then per stroke: uint32 colour, float32 width,
/// uint8 type, 3 reserved bytes, uint32 length of the StrokeCodec blob of
/// its points, the blob.
class NoteInkCodec {
  const NoteInkCodec._();

  static const int version = 1;

  static Uint8List encode(List<Stroke> strokes) {
    final blobs = [for (final s in strokes) StrokeCodec.encode(s.points)];
    final size = 8 + blobs.fold<int>(0, (n, b) => n + 16 + b.length);
    final data = ByteData(size);
    final bytes = data.buffer.asUint8List();
    data.setUint8(0, version);
    data.setUint32(4, strokes.length, Endian.little);
    var o = 8;
    for (var i = 0; i < strokes.length; i++) {
      final s = strokes[i];
      data.setUint32(o, s.color, Endian.little);
      data.setFloat32(o + 4, s.width, Endian.little);
      data.setUint8(o + 8, s.type.index);
      data.setUint32(o + 12, blobs[i].length, Endian.little);
      o += 16;
      bytes.setRange(o, o + blobs[i].length, blobs[i]);
      o += blobs[i].length;
    }
    return bytes;
  }

  /// Throws [FormatException] for corrupt or unknown-version data. Strokes
  /// get ids `ink-<n>` and seq `n`, in the stored (paint) order.
  static List<Stroke> decode(Uint8List bytes, DateTime at) {
    if (bytes.length < 8) throw const FormatException('Invalid note ink');
    final data = ByteData.sublistView(bytes);
    final v = data.getUint8(0);
    if (v != version) {
      throw FormatException('Unsupported note ink version $v');
    }
    final count = data.getUint32(4, Endian.little);
    final out = <Stroke>[];
    var o = 8;
    for (var i = 0; i < count; i++) {
      if (o + 16 > bytes.length) {
        throw const FormatException('Truncated note ink');
      }
      final color = data.getUint32(o, Endian.little);
      final width = data.getFloat32(o + 4, Endian.little);
      final type = data.getUint8(o + 8);
      final len = data.getUint32(o + 12, Endian.little);
      o += 16;
      if (type >= StrokeType.values.length || o + len > bytes.length) {
        throw const FormatException('Corrupt note ink');
      }
      out.add(
        Stroke(
          id: 'ink-$i',
          type: StrokeType.values[type],
          color: color,
          width: width,
          points: StrokeCodec.decode(Uint8List.sublistView(bytes, o, o + len)),
          createdAt: at,
          updatedAt: at,
          seq: i,
        ),
      );
      o += len;
    }
    return out;
  }
}
