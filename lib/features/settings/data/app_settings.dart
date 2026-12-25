import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../annotation/domain/eraser.dart';

enum PageFitMode { page, width }

/// How the reader animates between pages in page mode.
/// * [stack]: the turning page slides over the page beneath it, which stays
///   in place and dims slightly, like turning a leaf of a book.
/// * [slide]: both pages move together (classic carousel).
enum PageTransitionStyle { stack, slide }

/// [system] follows the device language: Arabic on an Arabic device,
/// English otherwise. (Appended last: stored indices stay valid.)
enum AppLanguage { ar, en, system }

enum LibrarySort { recent, title, progress }

/// What holding the S Pen side button does while writing. Each action is a
/// temporary tool that lasts only while the button is held.
enum PenButtonAction { erase, highlighter, marker, lasso, none }

/// Tools a click of the S Pen side button (pen in the air) switches between.
enum PenClickTool { pen, highlighter, eraser, marker, lasso, word }

/// App-wide preferences (SharedPreferences). Per-document state such as the
/// reading mode, page direction and last page lives in the database.
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.language = AppLanguage.system,
    this.penColor = 0xFF1B1B1B,
    this.penSize = 3,
    this.highlighterColor = 0xFFFFD54F,
    this.highlighterSize = 28,
    this.eraserSize = 20,
    this.eraserMode = EraserMode.partial,
    this.allowFingerDrawing = false,
    this.pressureSensitive = true,
    this.fitMode = PageFitMode.width,
    this.annotationsVisible = true,
    this.pageTransition = PageTransitionStyle.stack,
    this.goalPages = 10,
    this.minPageSeconds = 20,
    this.reminder = false,
    this.crashReports = true,
    this.reminderMinutes = 20 * 60,
    this.markerColor = 0xFFC62828,
    this.markerSize = 4,
    this.markerSeconds = 5,
    this.librarySort = LibrarySort.recent,
    this.underlineSavedWords = true,
    this.autoTranslate = true,
    this.translateTo = 'ar',
    this.penButtonAction = PenButtonAction.erase,
    this.snapHighlighter = true,
    this.handwritingLanguage = 'en',
    this.penClickSwitch = true,
    this.penClickToolA = PenClickTool.word,
    this.penClickToolB = PenClickTool.marker,
  });

  final ThemeMode themeMode;
  final AppLanguage language;
  final int penColor;

  /// Pen / highlighter / eraser / marker sizes are in thousandths of the
  /// page width, so ink keeps its proportion on every page size and zoom.
  final double penSize;
  final int highlighterColor;
  final double highlighterSize;
  final double eraserSize;
  final EraserMode eraserMode;
  final bool allowFingerDrawing;
  final bool pressureSensitive;
  final PageFitMode fitMode;
  final bool annotationsVisible;
  final PageTransitionStyle pageTransition;

  /// Daily reading goal in pages, across all documents.
  final int goalPages;

  /// Active seconds a page must stay visible before it counts as read.
  final int minPageSeconds;

  /// A daily notification, [reminderMinutes] after midnight.
  final bool reminder;
  final int reminderMinutes;

  /// Send the kind and place of errors to the developer (crash_reports.dart).
  final bool crashReports;

  /// The temporary marker (تحديد حر): ink that fades away by itself, like the
  /// self-erasing pen in Samsung Notes. Never saved.
  final int markerColor;
  final double markerSize;

  /// Seconds a temporary mark stays before fading out.
  final int markerSeconds;
  final LibrarySort librarySort;

  /// Underline saved words wherever they appear in a book.
  final bool underlineSavedWords;

  /// Translate a picked word on the device as soon as it is picked.
  final bool autoTranslate;

  /// Language words are translated into ('ar' or 'en'); a word already in
  /// that language is translated into the other one.
  final String translateTo;

  /// Action of the S Pen side button (held while writing).
  final PenButtonAction penButtonAction;

  /// A highlighter stroke that starts and ends over text becomes straight
  /// bars over those text lines.
  final bool snapHighlighter;

  /// Language handwriting is read in ('ar' or 'en'); the last one used.
  final String handwritingLanguage;

  /// A click of the side button with the pen in the air switches between
  /// [penClickToolA] and [penClickToolB].
  final bool penClickSwitch;
  final PenClickTool penClickToolA;
  final PenClickTool penClickToolB;

  AppSettings copyWith({
    ThemeMode? themeMode,
    AppLanguage? language,
    int? penColor,
    double? penSize,
    int? highlighterColor,
    double? highlighterSize,
    double? eraserSize,
    EraserMode? eraserMode,
    bool? allowFingerDrawing,
    bool? pressureSensitive,
    PageFitMode? fitMode,
    bool? annotationsVisible,
    PageTransitionStyle? pageTransition,
    int? goalPages,
    int? minPageSeconds,
    bool? reminder,
    bool? crashReports,
    int? reminderMinutes,
    int? markerColor,
    double? markerSize,
    int? markerSeconds,
    LibrarySort? librarySort,
    bool? underlineSavedWords,
    bool? autoTranslate,
    String? translateTo,
    PenButtonAction? penButtonAction,
    bool? snapHighlighter,
    String? handwritingLanguage,
    bool? penClickSwitch,
    PenClickTool? penClickToolA,
    PenClickTool? penClickToolB,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    language: language ?? this.language,
    penColor: penColor ?? this.penColor,
    penSize: penSize ?? this.penSize,
    highlighterColor: highlighterColor ?? this.highlighterColor,
    highlighterSize: highlighterSize ?? this.highlighterSize,
    eraserSize: eraserSize ?? this.eraserSize,
    eraserMode: eraserMode ?? this.eraserMode,
    allowFingerDrawing: allowFingerDrawing ?? this.allowFingerDrawing,
    pressureSensitive: pressureSensitive ?? this.pressureSensitive,
    fitMode: fitMode ?? this.fitMode,
    annotationsVisible: annotationsVisible ?? this.annotationsVisible,
    pageTransition: pageTransition ?? this.pageTransition,
    goalPages: goalPages ?? this.goalPages,
    minPageSeconds: minPageSeconds ?? this.minPageSeconds,
    reminder: reminder ?? this.reminder,
    crashReports: crashReports ?? this.crashReports,
    reminderMinutes: reminderMinutes ?? this.reminderMinutes,
    markerColor: markerColor ?? this.markerColor,
    markerSize: markerSize ?? this.markerSize,
    markerSeconds: markerSeconds ?? this.markerSeconds,
    librarySort: librarySort ?? this.librarySort,
    underlineSavedWords: underlineSavedWords ?? this.underlineSavedWords,
    autoTranslate: autoTranslate ?? this.autoTranslate,
    translateTo: translateTo ?? this.translateTo,
    penButtonAction: penButtonAction ?? this.penButtonAction,
    snapHighlighter: snapHighlighter ?? this.snapHighlighter,
    handwritingLanguage: handwritingLanguage ?? this.handwritingLanguage,
    penClickSwitch: penClickSwitch ?? this.penClickSwitch,
    penClickToolA: penClickToolA ?? this.penClickToolA,
    penClickToolB: penClickToolB ?? this.penClickToolB,
  );
}

final sharedPrefsProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('Override sharedPrefsProvider in main()'),
);

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

/// Also read before the app is up.
bool crashReportsAllowed(SharedPreferences prefs) =>
    prefs.getBool('crashReports') ?? const AppSettings().crashReports;

class SettingsNotifier extends Notifier<AppSettings> {
  late final SharedPreferences _prefs;

  @override
  AppSettings build() {
    _prefs = ref.read(sharedPrefsProvider);
    const d = AppSettings();
    return AppSettings(
      themeMode: _enumAt(ThemeMode.values, 'themeMode') ?? d.themeMode,
      language: _enumAt(AppLanguage.values, 'language') ?? d.language,
      penColor: _prefs.getInt('penColor') ?? d.penColor,
      penSize: _prefs.getDouble('penSize') ?? d.penSize,
      highlighterColor: _prefs.getInt('hlColor') ?? d.highlighterColor,
      highlighterSize: _prefs.getDouble('hlSize') ?? d.highlighterSize,
      eraserSize: _prefs.getDouble('eraserSize') ?? d.eraserSize,
      eraserMode: _enumAt(EraserMode.values, 'eraserMode') ?? d.eraserMode,
      allowFingerDrawing:
          _prefs.getBool('fingerDrawing') ?? d.allowFingerDrawing,
      pressureSensitive: _prefs.getBool('pressure') ?? d.pressureSensitive,
      fitMode: _enumAt(PageFitMode.values, 'fitMode') ?? d.fitMode,
      annotationsVisible: _prefs.getBool('annVisible') ?? d.annotationsVisible,
      pageTransition:
          _enumAt(PageTransitionStyle.values, 'pageTransition') ??
          d.pageTransition,
      goalPages: _prefs.getInt('goalPages') ?? d.goalPages,
      minPageSeconds: _prefs.getInt('minPageSeconds') ?? d.minPageSeconds,
      reminder: _prefs.getBool('reminder') ?? d.reminder,
      crashReports: crashReportsAllowed(_prefs),
      reminderMinutes: (_prefs.getInt('reminderMinutes') ?? d.reminderMinutes)
          .clamp(0, 24 * 60 - 1),
      markerColor: _prefs.getInt('markerColor') ?? d.markerColor,
      markerSize: _prefs.getDouble('markerSize') ?? d.markerSize,
      markerSeconds: _prefs.getInt('markerSeconds') ?? d.markerSeconds,
      librarySort: _enumAt(LibrarySort.values, 'librarySort') ?? d.librarySort,
      underlineSavedWords:
          _prefs.getBool('underlineWords') ?? d.underlineSavedWords,
      autoTranslate: _prefs.getBool('autoTranslate') ?? d.autoTranslate,
      translateTo: _prefs.getString('translateTo') ?? d.translateTo,
      penButtonAction:
          _enumAt(PenButtonAction.values, 'penButtonAction') ??
          d.penButtonAction,
      snapHighlighter: _prefs.getBool('snapHighlighter') ?? d.snapHighlighter,
      handwritingLanguage:
          _prefs.getString('handwritingLanguage') ?? d.handwritingLanguage,
      penClickSwitch: _prefs.getBool('penClickSwitch') ?? d.penClickSwitch,
      penClickToolA:
          _enumAt(PenClickTool.values, 'penClickToolA') ?? d.penClickToolA,
      penClickToolB:
          _enumAt(PenClickTool.values, 'penClickToolB') ?? d.penClickToolB,
    );
  }

  T? _enumAt<T>(List<T> values, String key) {
    final i = _prefs.getInt(key);
    return i != null && i >= 0 && i < values.length ? values[i] : null;
  }

  /// Persists only the keys that changed, so frequent small updates (a
  /// slider) don't rewrite every preference.
  void update(AppSettings next) {
    final p = _prefs;
    final s = state;
    if (next.themeMode != s.themeMode) {
      p.setInt('themeMode', next.themeMode.index);
    }
    if (next.language != s.language) p.setInt('language', next.language.index);
    if (next.penColor != s.penColor) p.setInt('penColor', next.penColor);
    if (next.penSize != s.penSize) p.setDouble('penSize', next.penSize);
    if (next.highlighterColor != s.highlighterColor) {
      p.setInt('hlColor', next.highlighterColor);
    }
    if (next.highlighterSize != s.highlighterSize) {
      p.setDouble('hlSize', next.highlighterSize);
    }
    if (next.eraserSize != s.eraserSize) {
      p.setDouble('eraserSize', next.eraserSize);
    }
    if (next.eraserMode != s.eraserMode) {
      p.setInt('eraserMode', next.eraserMode.index);
    }
    if (next.allowFingerDrawing != s.allowFingerDrawing) {
      p.setBool('fingerDrawing', next.allowFingerDrawing);
    }
    if (next.pressureSensitive != s.pressureSensitive) {
      p.setBool('pressure', next.pressureSensitive);
    }
    if (next.fitMode != s.fitMode) p.setInt('fitMode', next.fitMode.index);
    if (next.annotationsVisible != s.annotationsVisible) {
      p.setBool('annVisible', next.annotationsVisible);
    }
    if (next.pageTransition != s.pageTransition) {
      p.setInt('pageTransition', next.pageTransition.index);
    }
    if (next.goalPages != s.goalPages) p.setInt('goalPages', next.goalPages);
    if (next.minPageSeconds != s.minPageSeconds) {
      p.setInt('minPageSeconds', next.minPageSeconds);
    }
    if (next.reminder != s.reminder) p.setBool('reminder', next.reminder);
    if (next.crashReports != s.crashReports) {
      p.setBool('crashReports', next.crashReports);
    }
    if (next.reminderMinutes != s.reminderMinutes) {
      p.setInt('reminderMinutes', next.reminderMinutes);
    }
    if (next.markerColor != s.markerColor) {
      p.setInt('markerColor', next.markerColor);
    }
    if (next.markerSize != s.markerSize) {
      p.setDouble('markerSize', next.markerSize);
    }
    if (next.markerSeconds != s.markerSeconds) {
      p.setInt('markerSeconds', next.markerSeconds);
    }
    if (next.librarySort != s.librarySort) {
      p.setInt('librarySort', next.librarySort.index);
    }
    if (next.underlineSavedWords != s.underlineSavedWords) {
      p.setBool('underlineWords', next.underlineSavedWords);
    }
    if (next.autoTranslate != s.autoTranslate) {
      p.setBool('autoTranslate', next.autoTranslate);
    }
    if (next.translateTo != s.translateTo) {
      p.setString('translateTo', next.translateTo);
    }
    if (next.penButtonAction != s.penButtonAction) {
      p.setInt('penButtonAction', next.penButtonAction.index);
    }
    if (next.snapHighlighter != s.snapHighlighter) {
      p.setBool('snapHighlighter', next.snapHighlighter);
    }
    if (next.handwritingLanguage != s.handwritingLanguage) {
      p.setString('handwritingLanguage', next.handwritingLanguage);
    }
    if (next.penClickSwitch != s.penClickSwitch) {
      p.setBool('penClickSwitch', next.penClickSwitch);
    }
    if (next.penClickToolA != s.penClickToolA) {
      p.setInt('penClickToolA', next.penClickToolA.index);
    }
    if (next.penClickToolB != s.penClickToolB) {
      p.setInt('penClickToolB', next.penClickToolB.index);
    }
    state = next;
  }
}
