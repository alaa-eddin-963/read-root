import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/features/annotation/input/side_button_click.dart';
import 'package:read_root/features/annotation/presentation/tool_state.dart';
import 'package:read_root/features/settings/data/app_settings.dart';

const _stylus = PointerDeviceKind.stylus;

Duration ms(int v) => Duration(milliseconds: v);

PointerEvent hover(int t, {bool button = false}) => PointerHoverEvent(
  kind: _stylus,
  buttons: button ? kPrimaryStylusButton : 0,
  timeStamp: ms(t),
);

PointerEvent down(int t, {bool button = false}) => PointerDownEvent(
  kind: _stylus,
  buttons: kPrimaryButton | (button ? kPrimaryStylusButton : 0),
  timeStamp: ms(t),
);

PointerEvent up(int t) => PointerUpEvent(kind: _stylus, timeStamp: ms(t));

/// Feeds [events] and returns at which of them a click was reported.
List<int> clicks(List<PointerEvent> events) {
  final c = SideButtonClick();
  return [
    for (var i = 0; i < events.length; i++)
      if (c.observe(events[i])) i,
  ];
}

void main() {
  group('side button click', () {
    test('a short press in the air is a click', () {
      expect(
        clicks([
          hover(0),
          hover(10, button: true),
          hover(200, button: true),
          hover(300),
        ]),
        [3],
      );
    });

    test('a long press is not a click', () {
      expect(clicks([hover(0, button: true), hover(1500)]), isEmpty);
    });

    test('holding the button while writing is not a click', () {
      expect(
        clicks([
          hover(0, button: true),
          down(50, button: true),
          up(300),
          hover(320, button: true), // pen lifted, button still held
          hover(400), // released
        ]),
        isEmpty,
      );
    });

    test('a press that starts while writing is not a click', () {
      expect(
        clicks([
          down(0),
          down(40, button: true),
          up(100),
          hover(150, button: true),
          hover(200),
        ]),
        isEmpty,
      );
    });

    test('fingers and the eraser end are ignored', () {
      final c = SideButtonClick();
      for (final kind in [
        PointerDeviceKind.touch,
        PointerDeviceKind.invertedStylus,
      ]) {
        expect(
          c.observe(
            PointerHoverEvent(kind: kind, buttons: kPrimaryStylusButton),
          ),
          isFalse,
        );
        expect(c.observe(PointerHoverEvent(kind: kind)), isFalse);
      }
    });

    test('clicks toggle between the two chosen tools', () {
      const s = AppSettings(
        penClickToolA: PenClickTool.word,
        penClickToolB: PenClickTool.marker,
      );
      expect(clickTarget(Tool.pen, s), Tool.word);
      expect(clickTarget(Tool.word, s), Tool.marker);
      expect(clickTarget(Tool.marker, s), Tool.word);
    });
  });
}
