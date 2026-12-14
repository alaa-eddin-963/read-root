import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';

/// Language codes the app translates between.
const kTranslationLanguages = ['ar', 'en'];

/// Arabic script → 'ar', anything else → 'en'.
String detectLanguage(String text) =>
    RegExp(r'[؀-ۿݐ-ݿ]').hasMatch(text) ? 'ar' : 'en';

/// The language to translate [text] into: [preferred] unless the text is
/// already in it, then the other one.
String targetLanguageFor(String text, String preferred) {
  final from = detectLanguage(text);
  if (from != preferred) return preferred;
  return preferred == 'ar' ? 'en' : 'ar';
}

/// On-device translation (no internet once the language pack is
/// installed).
abstract interface class WordTranslator {
  /// Whether both languages' packs are installed.
  Future<bool> isReady(String from, String to);

  /// Downloads missing packs (needs internet once). Returns success.
  Future<bool> download(String from, String to);
  Future<bool> deleteLanguage(String lang);
  Future<bool> isLanguageInstalled(String lang);

  /// Throws [TranslationUnavailable] when packs are missing or the platform
  /// has no translator.
  Future<String> translate(
    String text, {
    required String from,
    required String to,
  });
}

class TranslationUnavailable implements Exception {
  const TranslationUnavailable([this.reason]);
  final Object? reason;
  @override
  String toString() => 'TranslationUnavailable($reason)';
}

/// Google ML Kit on-device translation. English is built in; Arabic is a
/// one-time download of about 30 MB.
class MlKitWordTranslator implements WordTranslator {
  MlKitWordTranslator();

  final _models = OnDeviceTranslatorModelManager();
  final _translators = <String, OnDeviceTranslator>{};

  static TranslateLanguage _lang(String code) =>
      code == 'ar' ? TranslateLanguage.arabic : TranslateLanguage.english;

  @override
  Future<bool> isLanguageInstalled(String lang) async {
    if (lang == 'en') return true;
    try {
      return await _models.isModelDownloaded(_lang(lang).bcpCode);
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('Translation model check failed: $e');
      return false;
    }
  }

  @override
  Future<bool> isReady(String from, String to) async =>
      await isLanguageInstalled(from) && await isLanguageInstalled(to);

  @override
  Future<bool> download(String from, String to) async {
    try {
      for (final l in {from, to}) {
        if (await isLanguageInstalled(l)) continue;
        // Allowed on mobile data too: it is one small, explicit download.
        final ok = await _models.downloadModel(
          _lang(l).bcpCode,
          isWifiRequired: false,
        );
        if (!ok) {
          throw TranslationUnavailable(
            'Android ML Kit returned an unsuccessful result for the $l model.',
          );
        }
      }
      return true;
    } on MissingPluginException {
      throw const TranslationUnavailable(
        'ML Kit translation plugin is not registered. Reinstall the updated app.',
      );
    } on PlatformException catch (e) {
      // Preserve the platform error so the UI can distinguish a network
      // failure from a model/service configuration problem.
      throw TranslationUnavailable(e);
    }
  }

  @override
  Future<bool> deleteLanguage(String lang) async {
    if (lang == 'en') return false;
    try {
      for (final t in _translators.values) {
        await t.close();
      }
      _translators.clear();
      return await _models.deleteModel(_lang(lang).bcpCode);
    } on Object catch (e) {
      debugPrint('Translation model delete failed: $e');
      return false;
    }
  }

  @override
  Future<String> translate(
    String text, {
    required String from,
    required String to,
  }) async {
    final t = _translators.putIfAbsent(
      '$from>$to',
      () => OnDeviceTranslator(
        sourceLanguage: _lang(from),
        targetLanguage: _lang(to),
      ),
    );
    try {
      // ML Kit's translator also ensures that both required models are
      // available. This covers cases where Android reports a stale model
      // manager state after the user has installed a language pack.
      return (await t.translateText(text)).trim();
    } on MissingPluginException catch (e) {
      throw TranslationUnavailable(e);
    } on PlatformException catch (e) {
      throw TranslationUnavailable(e);
    }
  }

  Future<void> dispose() async {
    for (final t in _translators.values) {
      await t.close();
    }
    _translators.clear();
  }
}

final wordTranslatorProvider = Provider<WordTranslator>((ref) {
  final t = MlKitWordTranslator();
  ref.onDispose(t.dispose);
  return t;
});
