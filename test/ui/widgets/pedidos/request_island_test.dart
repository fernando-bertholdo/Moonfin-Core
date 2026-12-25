import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/pedidos/request_progress.dart';
import 'package:moonfin/ui/widgets/pedidos/request_island.dart';

RequestProgress _r(RequestStage stage, {double? fraction}) => RequestProgress(
  id: '1',
  isTv: false,
  tmdbId: 1,
  title: 'Paprika',
  stage: stage,
  text: '',
  detail: null,
  fraction: fraction,
  hasPortugueseSubtitle: false,
  times: const {},
);

Future<bool> _turns(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(child);
  return tester.widget<RequestMotion>(find.byType(RequestMotion)).active;
}

void main() {
  Widget ring(RequestProgress r) => MaterialApp(
    home: Center(child: RequestProgressRing(request: r)),
  );

  testWidgets('the ring only turns while something unmeasured is worked on', (
    tester,
  ) async {
    expect(await _turns(tester, ring(_r(RequestStage.preparing))), isTrue);
    expect(await _turns(tester, ring(_r(RequestStage.queued))), isFalse);
    expect(
      await _turns(tester, ring(_r(RequestStage.preparing, fraction: .4))),
      isFalse,
    );
    expect(await _turns(tester, ring(_r(RequestStage.ready))), isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('motion runs, and stops with reduced motion', (tester) async {
    double? now;
    Widget app(bool still) => MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: RequestMotion(
        active: true,
        builder: (_, s) => ListenableBuilder(
          listenable: s,
          builder: (_, _) {
            now = s.value;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpWidget(app(false));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(now, greaterThan(.9));
    await tester.pumpWidget(app(true));
    final stopped = now;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(now, stopped);
  });

  testWidgets('the whole pill takes the click, its padding too', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RequestHoverButton(
            onTap: () => taps++,
            child: const Padding(
              padding: EdgeInsets.all(20),
              child: SizedBox(width: 60, height: 10),
            ),
          ),
        ),
      ),
    );
    final box = tester.getRect(find.byType(RequestHoverButton));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(box.topLeft + const Offset(3, 3));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
      1.03,
    );
    await tester.tapAt(box.topLeft + const Offset(3, 3));
    await tester.tapAt(box.bottomRight - const Offset(3, 3));
    expect(taps, 2);
    await mouse.removePointer();
    await tester.pumpAndSettle();
  });

  testWidgets('what hangs from the capsule is never narrower than it', (
    tester,
  ) async {
    Widget at(double width) => MaterialApp(
      home: Column(
        children: [
          Row(
            children: [
              RequestIslandMeasure(child: SizedBox(width: width, height: 10)),
            ],
          ),
          const RequestHangingGlass(
            width: 400,
            child: SizedBox(height: 10, width: double.infinity),
          ),
        ],
      ),
    );
    double glass() => tester.getSize(find.byType(RequestHangingGlass)).width;
    await tester.pumpWidget(at(300));
    await tester.pumpAndSettle();
    expect(glass(), 400);
    await tester.pumpWidget(at(452));
    await tester.pumpAndSettle();
    expect(glass(), 452);
    await tester.pumpWidget(at(300));
    await tester.pumpAndSettle();
    expect(glass(), 400);
  });

  testWidgets('the pill shows every request and opens as the list header', (
    tester,
  ) async {
    late BuildContext context;
    final done = DateTime.now().subtract(const Duration(minutes: 95));
    RequestProgress ready(int id) => RequestProgress(
      id: '$id',
      isTv: false,
      tmdbId: id,
      title: 'Filme $id',
      stage: RequestStage.ready,
      text: 'Pronto para assistir',
      detail: null,
      fraction: null,
      hasPortugueseSubtitle: true,
      times: {RequestStage.ready: done},
    );
    requestProgress.apply([ready(1), ready(2)]);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return Align(
              alignment: Alignment.topRight,
              child: SizedBox(
                height: 58,
                child: Stack(
                  children: [
                    const RequestIslandMeasure(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          RequestIslandSlot(divider: false),
                          SizedBox(width: 90),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      width: 0,
                      child: CompositedTransformTarget(
                        link: requestIslandLink,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    final slot = find.byType(RequestIslandSlot);
    final closed = tester.getSize(slot).width;
    expect(
      find.descendant(of: slot, matching: find.byType(RequestProgressRing)),
      findsNWidgets(2),
    );
    expect(find.text('Pedidos'), findsNothing);

    showRequestTimeline(context);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Pedidos'), findsOneWidget);
    expect(find.text('2 prontos'), findsOneWidget);
    expect(
      tester.getRect(slot).left,
      tester.getRect(find.byType(RequestHangingGlass)).left,
    );

    Navigator.of(context).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getSize(slot).width, closed);
    await tester.pumpWidget(const SizedBox());
    // Lets the poster's retry run out.
    await tester.pump(const Duration(seconds: 20));
    requestProgress.dispose();
  });
}
