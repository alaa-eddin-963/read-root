import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A ReadRoot backup file (`.readroot`): a sequence of named entries.
///
///     magic "RRBACKUP" (8 bytes), u16 format version
///     entry*: u16 name length, name (UTF-8), u8 flags, u64 data length, data
///     end:    u16 0
///
/// Numbers are big-endian. Flag bit 0 marks gzip-compressed data. Entries
/// are streamed in and out, so large PDFs never sit in memory.
const kBackupMagic = 'RRBACKUP';
const kBackupFormat = 1;
const _gzip = 1;

class BackupFormatException implements Exception {
  const BackupFormatException(this.message);
  final String message;
  @override
  String toString() => 'BackupFormatException: $message';
}

/// Writes a backup file entry by entry.
class BackupWriter {
  BackupWriter._(this._sink);

  final IOSink _sink;

  static BackupWriter create(File file) {
    final w = BackupWriter._(file.openWrite());
    w._sink
      ..add(ascii.encode(kBackupMagic))
      ..add(_u16(kBackupFormat));
    return w;
  }

  /// Adds [data] as entry [name], gzip-compressed when [compress].
  void addBytes(String name, List<int> data, {bool compress = true}) {
    final body = compress ? gzip.encode(data) : data;
    _header(name, compress ? _gzip : 0, body.length);
    _sink.add(body);
  }

  /// Streams [file] in as entry [name], uncompressed (PDFs barely compress).
  Future<void> addFile(String name, File file) async {
    _header(name, 0, await file.length());
    await _sink.addStream(file.openRead());
  }

  Future<void> close() async {
    _sink.add(_u16(0));
    await _sink.flush();
    await _sink.close();
  }

  void _header(String name, int flags, int length) {
    final n = utf8.encode(name);
    if (n.isEmpty || n.length > 0xFFFF) {
      throw ArgumentError.value(name, 'name');
    }
    _sink
      ..add(_u16(n.length))
      ..add(n)
      ..add([flags])
      ..add(_u64(length));
  }
}

/// One entry of a backup file, located by [offset] (start of its data).
class BackupEntry {
  const BackupEntry(this.name, this.compressed, this.offset, this.length);
  final String name;
  final bool compressed;
  final int offset;
  final int length;
}

/// Reads a backup file: the entry index first, then entries on demand.
class BackupReader {
  BackupReader._(this._file, this.entries);

  final File _file;
  final List<BackupEntry> entries;

  /// Reads the index of [file]. Throws [BackupFormatException] when it is not
  /// a ReadRoot backup, is from a newer app, or is truncated.
  static Future<BackupReader> open(File file) async {
    final raf = await file.open();
    try {
      final total = await raf.length();
      Future<Uint8List> take(int n) async {
        final b = await raf.read(n);
        if (b.length != n) {
          throw const BackupFormatException('The file is incomplete.');
        }
        return b;
      }

      if (total < kBackupMagic.length + 2 ||
          ascii.decode(await take(8), allowInvalid: true) != kBackupMagic) {
        throw const BackupFormatException('Not a ReadRoot backup file.');
      }
      final format = _readU16(await take(2));
      if (format > kBackupFormat) {
        throw const BackupFormatException(
          'The backup was made by a newer version of ReadRoot.',
        );
      }
      final entries = <BackupEntry>[];
      while (true) {
        final nameLength = _readU16(await take(2));
        if (nameLength == 0) break;
        final name = utf8.decode(await take(nameLength));
        final flags = (await take(1))[0];
        final length = _readU64(await take(8));
        final offset = await raf.position();
        if (length < 0 || offset + length > total) {
          throw const BackupFormatException('The file is incomplete.');
        }
        entries.add(BackupEntry(name, flags & _gzip != 0, offset, length));
        await raf.setPosition(offset + length);
      }
      return BackupReader._(file, entries);
    } finally {
      await raf.close();
    }
  }

  BackupEntry? operator [](String name) {
    for (final e in entries) {
      if (e.name == name) return e;
    }
    return null;
  }

  /// The (decompressed) data of a small entry.
  Future<Uint8List> readBytes(BackupEntry e) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in _raw(e)) {
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    return e.compressed ? Uint8List.fromList(gzip.decode(bytes)) : bytes;
  }

  /// Streams entry [e] into [target] (decompressing it if needed).
  Future<void> copyTo(BackupEntry e, File target) async {
    final sink = target.openWrite();
    try {
      final data = e.compressed ? _raw(e).transform(gzip.decoder) : _raw(e);
      await sink.addStream(data);
    } finally {
      await sink.close();
    }
  }

  Stream<List<int>> _raw(BackupEntry e) =>
      _file.openRead(e.offset, e.offset + e.length);
}

Uint8List _u16(int v) => Uint8List(2)..buffer.asByteData().setUint16(0, v);
Uint8List _u64(int v) => Uint8List(8)..buffer.asByteData().setUint64(0, v);
int _readU16(Uint8List b) => b.buffer.asByteData(b.offsetInBytes).getUint16(0);
int _readU64(Uint8List b) => b.buffer.asByteData(b.offsetInBytes).getUint64(0);

/// Settings travel as typed JSON: plain JSON would turn the double 3.0 into
/// the int 3, and SharedPreferences cares about the difference.
Map<String, Object?> encodePrefs(Map<String, Object> values) => {
  for (final k in values.keys.toList()..sort())
    k: switch (values[k]!) {
      final bool v => {'t': 'b', 'v': v},
      final int v => {'t': 'i', 'v': v},
      final double v => {'t': 'd', 'v': v},
      final String v => {'t': 's', 'v': v},
      final List<String> v => {'t': 'l', 'v': v},
      final v => throw ArgumentError.value(v, k, 'unsupported setting type'),
    },
};

Map<String, Object> decodePrefs(Map<String, Object?> json) {
  final out = <String, Object>{};
  json.forEach((k, raw) {
    if (raw is! Map) return;
    final v = raw['v'];
    final value = switch (raw['t']) {
      'b' when v is bool => v,
      'i' when v is num => v.toInt(),
      'd' when v is num => v.toDouble(),
      's' when v is String => v,
      'l' when v is List => [for (final e in v) '$e'],
      _ => null,
    };
    if (value != null) out[k] = value;
  });
  return out;
}

/// Splits [data] into pieces of at most [size] bytes (for Firestore, whose
/// documents hold at most 1 MiB).
List<Uint8List> splitChunks(Uint8List data, int size) => [
  for (var i = 0; i < data.length; i += size)
    Uint8List.sublistView(
      data,
      i,
      i + size > data.length ? data.length : i + size,
    ),
];
