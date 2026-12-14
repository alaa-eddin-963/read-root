import 'dart:convert';

import '../annotation/domain/stroke.dart';
import '../annotation/domain/stroke_codec.dart';

/// JSON backup of one document's annotations.
///
/// ```json
/// { "format": "readroot-annotations", "version": 1,
///   "document": { "sha256": "...", "title": "...", "pageCount": 12 },
///   "pages": { "0": [ { "id": "...", "type": "pen", "color": 4280...,
///                       "width": 0.003, "seq": 1,
///                       "createdAt": "...", "updatedAt": "...",
///                       "points": "<base64 of the StrokeCodec blob>" } ] } }
/// ```
///
/// Points use the same compact binary layout as the database (normalised
/// to each page), base64-encoded.
class AnnotationBackup {
  const AnnotationBackup({
    required this.contentHash,
    required this.title,
    required this.pageCount,
    required this.pages,
  });

  static const format = 'readroot-annotations';
  static const version = 1;

  final String contentHash;
  final String title;
  final int pageCount;
  final Map<int, List<Stroke>> pages;

  int get strokeCount => pages.values.fold(0, (n, l) => n + l.length);

  String encode() => const JsonEncoder.withIndent(' ').convert({
    'format': format,
    'version': version,
    'document': {'sha256': contentHash, 'title': title, 'pageCount': pageCount},
    'pages': {
      for (final e in pages.entries)
        if (e.value.isNotEmpty)
          '${e.key}': [for (final s in e.value) _strokeToJson(s)],
    },
  });

  /// Parses a backup. Throws [FormatException] if the file is not a
  /// ReadRoot backup; individual corrupt strokes are skipped.
  static AnnotationBackup decode(String source) {
    final Object? root;
    try {
      root = jsonDecode(source);
    } on FormatException {
      throw const FormatException('Not a JSON file');
    }
    if (root is! Map<String, Object?> || root['format'] != format) {
      throw const FormatException('Not a ReadRoot annotation backup');
    }
    final v = root['version'];
    if (v is! int || v > version) {
      throw FormatException('Unsupported backup version $v');
    }
    final docJson = root['document'];
    final pagesJson = root['pages'];
    if (docJson is! Map<String, Object?> ||
        pagesJson is! Map<String, Object?>) {
      throw const FormatException('Backup is missing document or pages');
    }
    final pages = <int, List<Stroke>>{};
    pagesJson.forEach((key, list) {
      final index = int.tryParse(key);
      if (index == null || index < 0 || list is! List) return;
      for (final item in list) {
        final s = _strokeFromJson(item);
        if (s != null) (pages[index] ??= []).add(s);
      }
    });
    return AnnotationBackup(
      contentHash: docJson['sha256'] as String? ?? '',
      title: docJson['title'] as String? ?? '',
      pageCount: docJson['pageCount'] as int? ?? 0,
      pages: pages,
    );
  }

  static Map<String, Object?> _strokeToJson(Stroke s) => {
    'id': s.id,
    'type': s.type.name,
    'color': s.color,
    'width': s.width,
    'seq': s.seq,
    'createdAt': s.createdAt.toUtc().toIso8601String(),
    'updatedAt': s.updatedAt.toUtc().toIso8601String(),
    'points': base64Encode(StrokeCodec.encode(s.points)),
  };

  static Stroke? _strokeFromJson(Object? j) {
    if (j is! Map<String, Object?>) return null;
    try {
      final type = StrokeType.values.byName(j['type'] as String);
      final width = (j['width'] as num).toDouble();
      if (!width.isFinite || width <= 0 || width > 1) return null;
      return Stroke(
        id: j['id'] as String,
        type: type,
        color: j['color'] as int,
        width: width,
        points: StrokeCodec.decode(base64Decode(j['points'] as String)),
        createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
        updatedAt: DateTime.parse(j['updatedAt'] as String).toLocal(),
        seq: j['seq'] as int,
      );
    } catch (_) {
      return null; // corrupt stroke: skip it, keep the rest
    }
  }
}
