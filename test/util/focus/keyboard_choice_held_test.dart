import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/focus/input_mode_tracker.dart';

void main() {
  testWidgets('arrow keys hold their pick until the mouse clicks or scrolls', (
    tester,
  ) async {
    InputModeTracker.keyboardChoiceHeld.value = false;
    await tester.pumpWidget(
      const InputModeTracker(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox.expand(),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(InputModeTracker.keyboardChoiceHeld.value, isTrue);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 10));
    await mouse.moveTo(const Offset(200, 200));
    await tester.pump();
    expect(InputModeTracker.keyboardChoiceHeld.value, isTrue);

    await mouse.down(const Offset(200, 200));
    await mouse.up();
    await tester.pump();
    expect(InputModeTracker.keyboardChoiceHeld.value, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(InputModeTracker.keyboardChoiceHeld.value, isTrue);
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(200, 200),
        scrollDelta: Offset(0, 40),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();
    expect(InputModeTracker.keyboardChoiceHeld.value, isFalse);
    await mouse.removePointer();
  });
}
