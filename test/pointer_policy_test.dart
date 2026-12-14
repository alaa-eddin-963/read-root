import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/features/annotation/input/pointer_policy.dart';

void main() {
  late DateTime now;
  late PointerPolicy policy;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    policy = PointerPolicy(clock: () => now);
  });

  test('stylus draws, finger navigates by default', () {
    expect(policy.canDraw(PointerDeviceKind.stylus), isTrue);
    expect(policy.canDraw(PointerDeviceKind.invertedStylus), isTrue);
    expect(policy.canDraw(PointerDeviceKind.touch), isFalse);
    expect(policy.canNavigate(PointerDeviceKind.touch), isTrue);
    expect(policy.canNavigate(PointerDeviceKind.stylus), isFalse);
  });

  test('touch is suppressed while the stylus is down and briefly after', () {
    policy.observe(
      const PointerDownEvent(pointer: 1, kind: PointerDeviceKind.stylus),
    );
    expect(policy.canNavigate(PointerDeviceKind.touch), isFalse);
    policy.observe(
      const PointerUpEvent(pointer: 1, kind: PointerDeviceKind.stylus),
    );
    now = now.add(const Duration(milliseconds: 300));
    expect(policy.canNavigate(PointerDeviceKind.touch), isFalse);
    now = now.add(const Duration(seconds: 1));
    expect(policy.canNavigate(PointerDeviceKind.touch), isTrue);
  });

  test('stylus hover also suppresses touch (palm resting before pen-down)', () {
    policy.observe(const PointerHoverEvent(kind: PointerDeviceKind.stylus));
    expect(policy.stylusActive, isTrue);
    expect(policy.canNavigate(PointerDeviceKind.touch), isFalse);
  });

  test('finger drawing option, still blocked while the stylus is active', () {
    policy.allowFingerDrawing = true;
    expect(policy.canDraw(PointerDeviceKind.touch), isTrue);
    policy.observe(
      const PointerDownEvent(pointer: 1, kind: PointerDeviceKind.stylus),
    );
    expect(policy.canDraw(PointerDeviceKind.touch), isFalse);
  });

  test('pressure normalisation', () {
    expect(
      PointerPolicy.pressureOf(
        const PointerDownEvent(
          kind: PointerDeviceKind.stylus,
          pressure: 0.8,
          pressureMin: 0,
          pressureMax: 1,
        ),
      ),
      closeTo(0.8, 1e-9),
    );
    expect(
      PointerPolicy.pressureOf(
        const PointerDownEvent(
          kind: PointerDeviceKind.stylus,
          pressure: 0.8,
          pressureMin: 0,
          pressureMax: 1,
        ),
        enabled: false,
      ),
      kNeutralPressure,
    );
    expect(
      PointerPolicy.pressureOf(
        const PointerDownEvent(kind: PointerDeviceKind.touch, pressure: 1),
      ),
      kNeutralPressure,
    );
  });
}
