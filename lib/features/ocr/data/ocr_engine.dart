import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/ocr_text.dart';

/// Reads the text in a picture of a page.
abstract interface class OcrEngine {
  Future<bool> available();

  /// The words of a BGRA image, in reading order.
  Future<List<OcrWord>> read(
    Uint8List pixels,
    int width,
    int height, {
    required int dpi,
  });
}

/// Talks to PageOcr.kt.
class AndroidOcrEngine implements OcrEngine {
  const AndroidOcrEngine();
  static const _channel = MethodChannel('readroot/ocr');

  @override
  Future<bool> available() async {
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false; // tests and other platforms
    }
  }

  @override
  Future<List<OcrWord>> read(
    Uint8List pixels,
    int width,
    int height, {
    required int dpi,
  }) async {
    final words = await _channel.invokeListMethod<List<Object?>>('read', {
      'pixels': pixels,
      'width': width,
      'height': height,
      'dpi': dpi,
    });
    return [
      for (final w in words ?? const <List<Object?>>[])
        OcrWord(
          w[0]! as String,
          Rect.fromLTRB(
            (w[1]! as int) / width,
            (w[2]! as int) / height,
            (w[3]! as int) / width,
            (w[4]! as int) / height,
          ),
          startsLine: w[5]! as bool,
        ),
    ];
  }
}

final ocrEngineProvider = Provider<OcrEngine>(
  (ref) => const AndroidOcrEngine(),
);
