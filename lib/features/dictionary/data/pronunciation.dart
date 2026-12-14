import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../vocabulary/data/word_translator.dart';

/// Speaks a word with the device's own text-to-speech voices (offline on
/// Samsung and Google engines once a voice is installed).
abstract interface class Pronouncer {
  /// Returns false if no voice for the language is available.
  Future<bool> speak(String text);
}

/// Uses the native `speak` method of the app's platform channel
/// (MainActivity.kt, Android TextToSpeech).
class NativePronouncer implements Pronouncer {
  const NativePronouncer();
  static const _channel = MethodChannel('readroot/translate');

  @override
  Future<bool> speak(String text) async {
    try {
      await _channel.invokeMethod<Object>('speak', {
        'text': text,
        'language': detectLanguage(text),
      });
      return true;
    } on MissingPluginException {
      return false; // tests / non-Android
    } on PlatformException catch (e) {
      debugPrint('Text-to-speech failed: ${e.code}');
      return false;
    }
  }
}

final pronouncerProvider = Provider<Pronouncer>(
  (ref) => const NativePronouncer(),
);
