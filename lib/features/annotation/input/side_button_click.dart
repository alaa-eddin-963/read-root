import 'package:flutter/gestures.dart';

/// Detects a click of the pen's side button while the pen hovers: pressed in
/// the air and released within [maxPress], without the tip touching the
/// screen in between. Holding the button while writing (a temporary tool) is
/// never a click, even when the button is released after the pen lifts.
class SideButtonClick {
  SideButtonClick({this.maxPress = const Duration(milliseconds: 700)});
  final Duration maxPress;

  /// Start of a press that began in the air; null once the tip touches.
  Duration? _pressedAt;
  bool _wasPressed = false;

  /// The button was used while writing; it must be seen released in the air
  /// before a new click can start. (The pen-up event reports no buttons even
  /// while the button is still held.)
  bool _needsRelease = false;

  /// Feed every stylus event; returns true when [e] completes a click.
  bool observe(PointerEvent e) {
    if (e.kind != PointerDeviceKind.stylus) return false;
    if (e is PointerRemovedEvent || e is PointerCancelEvent) {
      _pressedAt = null;
      _wasPressed = false;
      _needsRelease = false;
      return false;
    }
    final touching = e.down || e is PointerUpEvent;
    final pressed = (e.buttons & kPrimaryStylusButton) != 0;
    final was = _wasPressed;
    _wasPressed = pressed;
    if (pressed) {
      if (touching) {
        _pressedAt = null; // used while writing
        _needsRelease = true;
      } else if (!was && !_needsRelease) {
        _pressedAt = e.timeStamp;
      }
      return false;
    }
    if (!touching) _needsRelease = false;
    final at = _pressedAt;
    _pressedAt = null;
    return was && at != null && e.timeStamp - at <= maxPress;
  }
}
