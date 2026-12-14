import 'package:flutter/gestures.dart';

/// Neutral pressure used when the device reports none (finger, mouse) or when
/// pressure sensitivity is disabled. The painter maps 0.5 to the nominal width.
const double kNeutralPressure = 0.5;

/// Decides which pointers may draw and which touches must be ignored.
///
/// Software palm rejection is best-effort: Android already cancels many palm
/// contacts at the hardware/OS level (surfacing here as pointer-cancel
/// events). On top of that we ignore all finger input for a short grace
/// period around stylus activity (including hover), because a resting palm
/// usually lands just before / after the pen tip.
class PointerPolicy {
  PointerPolicy({
    this.allowFingerDrawing = false,
    this.allowMouseDrawing = true,
    this.palmGrace = const Duration(milliseconds: 700),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  bool allowFingerDrawing;
  bool allowMouseDrawing;
  final Duration palmGrace;
  final DateTime Function() _clock;

  DateTime? _lastStylusActivity;
  final Set<int> _stylusDown = {};

  static bool isStylus(PointerDeviceKind k) =>
      k == PointerDeviceKind.stylus || k == PointerDeviceKind.invertedStylus;

  /// Feed every pointer event (down/move/up/cancel/hover) through here.
  void observe(PointerEvent e) {
    if (!isStylus(e.kind)) return;
    _lastStylusActivity = _clock();
    if (e is PointerDownEvent) _stylusDown.add(e.pointer);
    if (e is PointerUpEvent || e is PointerCancelEvent) {
      _stylusDown.remove(e.pointer);
    }
  }

  bool get stylusActive {
    if (_stylusDown.isNotEmpty) return true;
    final t = _lastStylusActivity;
    return t != null && _clock().difference(t) < palmGrace;
  }

  /// May this pointer produce ink / eraser / lasso input?
  bool canDraw(PointerDeviceKind kind) {
    if (isStylus(kind)) return true;
    if (kind == PointerDeviceKind.mouse) return allowMouseDrawing;
    if (kind == PointerDeviceKind.touch) {
      return allowFingerDrawing && !stylusActive;
    }
    return false;
  }

  /// May this pointer drive navigation (pan / pinch / tap)? Only fingers do,
  /// and only while no stylus is active.
  bool canNavigate(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.touch && !stylusActive;

  /// Pressure in 0..1 for [e], or [kNeutralPressure] if unavailable.
  static double pressureOf(PointerEvent e, {bool enabled = true}) {
    if (!enabled || !isStylus(e.kind)) return kNeutralPressure;
    final range = e.pressureMax - e.pressureMin;
    if (range <= 0) return kNeutralPressure;
    return ((e.pressure - e.pressureMin) / range).clamp(0.0, 1.0);
  }
}
