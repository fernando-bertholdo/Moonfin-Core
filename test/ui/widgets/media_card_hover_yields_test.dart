import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/marquee_text.dart';
import 'package:moonfin/ui/widgets/media_card.dart';
import 'package:moonfin/util/focus/input_mode_tracker.dart';

void main() {
  tearDown(() => InputModeTracker.keyboardChoiceHeld.value = false);

  Widget card({required bool yields}) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: MediaCard(
          title: 'Under the mouse',
          width: 150,
          aspectRatio: 2 / 3,
          itemType: 'Movie',
          externalIsFocused: false,
          hoverYieldsToKeyboard: yields,
          onTap: () {},
        ),
      ),
    ),
  );

  Future<void> hover(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(MediaCard)));
    await tester.pump();
  }

  bool marquee(WidgetTester tester) =>
      find.byType(MarqueeText).evaluate().isNotEmpty;

  testWidgets('a resting mouse highlights nothing while the keys hold a pick', (
    tester,
  ) async {
    InputModeTracker.keyboardChoiceHeld.value = true;
    await tester.pumpWidget(card(yields: true));
    await hover(tester);
    expect(marquee(tester), isFalse);

    // A click or scroll ends the hold: the hovered card lights up again.
    InputModeTracker.keyboardChoiceHeld.value = false;
    await tester.pump();
    expect(marquee(tester), isTrue);

    // A key press takes it back.
    InputModeTracker.keyboardChoiceHeld.value = true;
    await tester.pump();
    expect(marquee(tester), isFalse);
  });

  testWidgets('cards that do not opt in keep their hover look', (tester) async {
    InputModeTracker.keyboardChoiceHeld.value = true;
    await tester.pumpWidget(card(yields: false));
    await hover(tester);
    expect(marquee(tester), isTrue);
  });
}
