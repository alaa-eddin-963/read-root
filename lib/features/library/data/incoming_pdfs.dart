import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/utils/app_storage.dart';
import 'pdf_importer.dart';

/// A PDF chosen by the user: picked, or handed over by another app.
/// [open] reads it, once.
typedef PickedPdf = ({
  String name,
  int? size,
  Stream<List<int>> Function() open,
});

/// PDFs other apps hand over with "Open with" or "Share".
abstract interface class IncomingPdfs {
  /// Something new is waiting. Files that arrived before anyone listened
  /// are only reported by [take].
  Stream<void> get arrivals;

  /// The files waiting; each is returned once.
  Future<List<PickedPdf>> take();
}

/// Talks to `IncomingPdfs.kt`.
class AndroidIncomingPdfs implements IncomingPdfs {
  AndroidIncomingPdfs(this._storage, {this.maxBytes = kMaxPdfBytes}) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'arrived') _arrivals.add(null);
    });
  }

  static const _channel = MethodChannel('readroot/incoming');
  final AppStorage _storage;
  final int maxBytes;
  final _arrivals = StreamController<void>.broadcast();
  static int _copies = 0;

  @override
  Stream<void> get arrivals => _arrivals.stream;

  @override
  Future<List<PickedPdf>> take() async {
    final List<Map<Object?, Object?>>? found;
    try {
      found = await _channel.invokeListMethod<Map<Object?, Object?>>('take');
    } on MissingPluginException {
      return const []; // tests and other platforms
    } on PlatformException catch (e) {
      debugPrint('Incoming PDFs unavailable: $e');
      return const [];
    }
    return [
      for (final f in found ?? const <Map<Object?, Object?>>[])
        (
          name: _name(f['name'] as String?),
          size: (f['size'] as num?)?.toInt(),
          open: () => _read(f['uri']! as String),
        ),
    ];
  }

  static String _name(String? name) =>
      name == null || name.trim().isEmpty ? 'PDF' : name.trim();

  /// Copies the file into the scratch folder first: only Android can read
  /// another app's file, and the copy survives that app closing.
  Stream<List<int>> _read(String uri) async* {
    await _storage.incomingDir.create(recursive: true);
    final copy = File(
      p.join(
        _storage.incomingDir.path,
        'shared-${DateTime.now().microsecondsSinceEpoch}-${_copies++}',
      ),
    );
    try {
      await _channel.invokeMethod<void>('copy', {
        'uri': uri,
        'to': copy.path,
        'maxBytes': maxBytes,
      });
      yield* copy.openRead();
    } on PlatformException catch (e) {
      throw ImportException(
        e.code == 'too_large'
            ? ImportFailure.tooLarge
            : ImportFailure.unreadable,
        e,
      );
    } finally {
      if (await copy.exists()) await copy.delete();
    }
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
    _arrivals.close();
  }
}

final incomingPdfsProvider = Provider<IncomingPdfs>((ref) {
  final incoming = AndroidIncomingPdfs(ref.watch(appStorageProvider));
  ref.onDispose(incoming.dispose);
  return incoming;
});
