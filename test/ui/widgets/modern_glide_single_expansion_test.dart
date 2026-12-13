import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/widgets/focus/row_glide.dart';
import 'package:moonfin/ui/widgets/modern_row.dart';
import 'package:moonfin/util/focus/input_mode_tracker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late UserPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
  });

  Future<Map<String, double>> pumpRow(
    WidgetTester tester, {
    required ModernCardExpansion expansion,
    required RowGlide glide,
  }) async {
    final open = <String, double>{};
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: InputModeTracker(
          child: Row(
            children: [
              for (final (i, key) in ['a', 'b'].indexed)
                ModernGlideBuilder(
                  glide: glide,
                  expansion: expansion,
                  cardKey: key,
                  index: i,
                  prefs: prefs,
                  builder: (context, value, hovered) {
                    open[key] = value;
                    return const SizedBox(width: 100, height: 100);
                  },
                ),
            ],
          ),
        ),
      ),
    );
    return open;
  }

  RowGlide focusedGlide() {
    final glide = RowGlide(prefs)
      ..active = true
      ..jumpTo(0);
    for (var i = 0; i < 200 && glide.tick(1 / 60); i++) {}
    return glide;
  }

  testWidgets('with single expansion the pointer card wins over focus', (
    tester,
  ) async {
    final expansion = ModernCardExpansion()..singleExpansion = true;
    final glide = focusedGlide();
    final open = await pumpRow(tester, expansion: expansion, glide: glide);
    expect(open['a'], 1.0);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(150, 50));
    await mouse.moveTo(const Offset(151, 50));
    expansion.hoveredKey.value = 'b';
    await tester.pumpAndSettle();

    expect(open['a'], 0.0, reason: 'focus yields to the hovered card');
    expect(open['b'], 1.0);

    // A key press hands the open card back to focus.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(open['a'], 1.0);
    expect(open['b'], 0.0);
    expansion.dispose();
  });

  testWidgets('without it the focused and hovered cards both stay open', (
    tester,
  ) async {
    final expansion = ModernCardExpansion();
    final glide = focusedGlide();
    final open = await pumpRow(tester, expansion: expansion, glide: glide);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(150, 50));
    await mouse.moveTo(const Offset(151, 50));
    expansion.hoveredKey.value = 'b';
    await tester.pumpAndSettle();

    expect(open['a'], 1.0);
    expect(open['b'], 1.0);
    expansion.dispose();
  });
}
