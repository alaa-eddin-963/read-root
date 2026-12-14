import 'package:flutter/services.dart';

enum TranslateResult { app, web, none }

class TranslateOutcome {
  const TranslateOutcome(this.result, {this.text});
  final TranslateResult result;
  final String? text;
}

/// Opens Google Translate for a word (its floating panel when the app is
/// installed, otherwise translate.google.com). The meaning is not read back
/// automatically: the user copies it from Google Translate and pastes it.
class Translator {
  const Translator();
  static const _channel = MethodChannel('readroot/translate');

  Future<TranslateOutcome> translate(String text, {String? target}) async {
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('translate', {
        'text': text,
        'target': target ?? targetFor(text),
      });
      final status = switch (r?['source']) {
        'app' => TranslateResult.app,
        'web' => TranslateResult.web,
        _ => TranslateResult.none,
      };
      return TranslateOutcome(status, text: r?['text'] as String?);
    } on MissingPluginException {
      return const TranslateOutcome(
        TranslateResult.none,
      ); // tests / non-Android
    } on PlatformException {
      return const TranslateOutcome(TranslateResult.none);
    }
  }

  /// Arabic words are translated to English, everything else to Arabic.
  static String targetFor(String word) =>
      RegExp(r'[؀-ۿ]').hasMatch(word) ? 'en' : 'ar';
}
