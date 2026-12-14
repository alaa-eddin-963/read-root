import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart'
    as mlkit;

import '../domain/ink_input.dart';

/// Languages handwriting can be read in.
const kHandwritingLanguages = ['ar', 'en'];

/// On-device handwriting recognition (no internet once the language model
/// is installed).
abstract interface class HandwritingRecognizer {
  /// Whether the model for [lang] is installed.
  Future<bool> isReady(String lang);

  /// Downloads the model for [lang] (needs internet once).
  Future<void> download(String lang);

  /// Candidate readings of [ink], most likely first. Throws
  /// [HandwritingUnavailable] when the model is missing or the platform has
  /// no recogniser.
  Future<List<String>> recognize(List<List<InkPoint>> ink, String lang);
}

class HandwritingUnavailable implements Exception {
  const HandwritingUnavailable([this.reason]);
  final Object? reason;
  @override
  String toString() => 'HandwritingUnavailable($reason)';
}

/// Google ML Kit Digital Ink Recognition. Each language model is a one-time
/// download of about 20 MB.
class MlKitHandwritingRecognizer implements HandwritingRecognizer {
  final _models = mlkit.DigitalInkRecognizerModelManager();
  final _recognizers = <String, mlkit.DigitalInkRecognizer>{};

  /// BCP 47 tags of the ML Kit models.
  static String _model(String lang) => lang == 'ar' ? 'ar' : 'en-US';

  @override
  Future<bool> isReady(String lang) async {
    try {
      return await _models.isModelDownloaded(_model(lang));
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('Handwriting model check failed: $e');
      return false;
    }
  }

  @override
  Future<void> download(String lang) async {
    try {
      // Allowed on mobile data too: it is one small, explicit download.
      final ok = await _models.downloadModel(
        _model(lang),
        isWifiRequired: false,
      );
      if (!ok) {
        throw HandwritingUnavailable(
          'ML Kit returned an unsuccessful result for the $lang model.',
        );
      }
    } on MissingPluginException catch (e) {
      throw HandwritingUnavailable(e);
    } on PlatformException catch (e) {
      throw HandwritingUnavailable(e);
    }
  }

  @override
  Future<List<String>> recognize(List<List<InkPoint>> ink, String lang) async {
    final r = _recognizers.putIfAbsent(
      lang,
      () => mlkit.DigitalInkRecognizer(languageCode: _model(lang)),
    );
    final input = mlkit.Ink()
      ..strokes = [
        for (final s in ink)
          mlkit.Stroke()
            ..points = [
              for (final p in s) mlkit.StrokePoint(x: p.x, y: p.y, t: p.t),
            ],
      ];
    try {
      final candidates = await r.recognize(input);
      return [
        for (final c in candidates)
          if (c.text.trim().isNotEmpty) c.text.trim(),
      ];
    } on MissingPluginException catch (e) {
      throw HandwritingUnavailable(e);
    } on PlatformException catch (e) {
      throw HandwritingUnavailable(e);
    }
  }

  Future<void> dispose() async {
    for (final r in _recognizers.values) {
      await r.close();
    }
    _recognizers.clear();
  }
}

final handwritingRecognizerProvider = Provider<HandwritingRecognizer>((ref) {
  final r = MlKitHandwritingRecognizer();
  ref.onDispose(r.dispose);
  return r;
});
