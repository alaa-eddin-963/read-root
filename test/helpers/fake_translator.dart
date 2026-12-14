import 'package:read_root/features/dictionary/data/pronunciation.dart';
import 'package:read_root/features/vocabulary/data/word_translator.dart';

/// Deterministic on-device translator for tests: "[ar] word".
class FakeTranslator implements WordTranslator {
  FakeTranslator({this.arabicInstalled = true, this.downloadSucceeds = true});

  bool arabicInstalled;
  bool downloadSucceeds;
  final translated = <String>[];
  int downloads = 0;

  @override
  Future<bool> isLanguageInstalled(String lang) async =>
      lang == 'en' || arabicInstalled;

  @override
  Future<bool> isReady(String from, String to) async =>
      await isLanguageInstalled(from) && await isLanguageInstalled(to);

  @override
  Future<bool> download(String from, String to) async {
    downloads++;
    if (downloadSucceeds) arabicInstalled = true;
    return downloadSucceeds;
  }

  @override
  Future<bool> deleteLanguage(String lang) async {
    arabicInstalled = false;
    return true;
  }

  @override
  Future<String> translate(
    String text, {
    required String from,
    required String to,
  }) async {
    if (!await isReady(from, to)) throw const TranslationUnavailable('model');
    translated.add(text);
    return '[$to] $text';
  }
}

/// Records what would be spoken.
class FakePronouncer implements Pronouncer {
  final spoken = <String>[];

  @override
  Future<bool> speak(String text) async {
    spoken.add(text);
    return true;
  }
}
