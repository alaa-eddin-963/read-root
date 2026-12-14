import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/features/annotation/data/handwriting_recognizer.dart';
import 'package:read_root/features/annotation/domain/ink_input.dart';
import 'package:read_root/features/annotation/domain/stroke.dart';
import 'package:read_root/features/annotation/presentation/handwriting_sheet.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

Stroke stroke(
  String id,
  int seq,
  List<(double, double)> pts, {
  StrokeType type = StrokeType.pen,
}) => Stroke(
  id: id,
  type: type,
  color: 0xFF000000,
  width: 0.003,
  points: [for (final (x, y) in pts) StrokePoint(x, y)],
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  seq: seq,
);

class FakeRecognizer implements HandwritingRecognizer {
  FakeRecognizer({this.installed = const {}, this.results = const {}});
  final Set<String> installed;
  final Map<String, List<String>> results;
  final downloads = <String>[];

  @override
  Future<bool> isReady(String lang) async =>
      installed.contains(lang) || downloads.contains(lang);

  @override
  Future<void> download(String lang) async => downloads.add(lang);

  @override
  Future<List<String>> recognize(List<List<InkPoint>> ink, String lang) async {
    if (!await isReady(lang)) throw const HandwritingUnavailable('model');
    return results[lang] ?? const [];
  }
}

void main() {
  group('ink input', () {
    test('pen strokes in writing order, scaled, with rising time', () {
      final ink = inkFromStrokes([
        stroke('b', 2, [(0.5, 0.5)]),
        stroke('h', 1, [(0.1, 0.1)], type: StrokeType.highlighter),
        stroke('a', 0, [(0.1, 0.2), (0.2, 0.2)]),
      ], 1.5);
      expect(ink, hasLength(2)); // the highlighter is not handwriting
      expect(ink[0].first.x, closeTo(100, 1e-9));
      expect(ink[0].first.y, closeTo(0.2 * 1.5 * kInkScale, 1e-9));
      expect(ink[1].single.x, closeTo(500, 1e-9));
      final times = [for (final s in ink) ...s.map((p) => p.t)];
      for (var i = 1; i < times.length; i++) {
        expect(times[i], greaterThan(times[i - 1]));
      }
      // A clear pause between strokes.
      expect(ink[1].first.t - ink[0].last.t, greaterThanOrEqualTo(100));
    });

    test('nothing to read without pen strokes', () {
      expect(
        inkFromStrokes([
          stroke('h', 0, [(0.1, 0.1)], type: StrokeType.highlighter),
        ], 1.4),
        isEmpty,
      );
    });
  });

  group('handwriting sheet', () {
    final ink = [
      [(x: 1.0, y: 1.0, t: 0)],
    ];

    /// What the sheet returned when it closed.
    String? lookedUp;

    Future<void> open(WidgetTester tester, FakeRecognizer recognizer) async {
      lookedUp = null;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            handwritingRecognizerProvider.overrideWithValue(recognizer),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async =>
                      lookedUp = await showHandwritingSheet(context, ink: ink),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('offers the model download, then shows the reading', (
      tester,
    ) async {
      final r = FakeRecognizer(
        results: {
          'en': ['hello', 'hullo', 'hells'],
        },
      );
      await open(tester, r);
      expect(find.text('Download'), findsOneWidget);

      await tester.tap(find.text('Download'));
      await tester.pumpAndSettle();
      expect(r.downloads, ['en']);
      expect(find.widgetWithText(TextField, 'hello'), findsOneWidget);

      // An alternative replaces the text.
      await tester.tap(find.widgetWithText(ActionChip, 'hullo'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'hullo'), findsOneWidget);
    });

    testWidgets('switching language reads again and is remembered', (
      tester,
    ) async {
      final r = FakeRecognizer(
        installed: {'en', 'ar'},
        results: {
          'en': ['book'],
          'ar': ['كتاب'],
        },
      );
      await open(tester, r);
      expect(find.widgetWithText(TextField, 'book'), findsOneWidget);

      await tester.tap(find.text('Arabic'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'كتاب'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('handwritingLanguage'), 'ar');
    });

    testWidgets('Look up closes the sheet with the text', (tester) async {
      final r = FakeRecognizer(
        installed: {'en'},
        results: {
          'en': ['word'],
        },
      );
      await open(tester, r);
      await tester.tap(find.text('Look up'));
      await tester.pumpAndSettle();
      expect(find.byType(HandwritingSheet), findsNothing);
      expect(lookedUp, 'word');
    });

    testWidgets('says so when nothing is recognised', (tester) async {
      await open(tester, FakeRecognizer(installed: {'en'}));
      expect(find.textContaining('No text recognised'), findsOneWidget);
    });
  });
}
