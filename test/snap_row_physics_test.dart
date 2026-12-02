import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/pressable.dart';
import 'package:gt_listen/ui/snap_row.dart';

const double _step = 148.8;

FixedScrollMetrics metricsAt(
  double pixels, {
  double min = 0,
  double max = 10 * _step,
}) {
  return FixedScrollMetrics(
    minScrollExtent: min,
    maxScrollExtent: max,
    pixels: pixels,
    viewportDimension: 360,
    axisDirection: AxisDirection.right,
    devicePixelRatio: 1,
  );
}

double snap({
  required double pixels,
  required double velocity,
  double min = 0,
  double max = 10 * _step,
}) {
  return snapTargetPixels(
    pixels: pixels,
    velocity: velocity,
    step: _step,
    minScrollExtent: min,
    maxScrollExtent: max,
  );
}

void main() {
  group('snapTargetPixels', () {
    test('低速就近吸附到整卡位', () {
      expect(snap(pixels: 0.4 * _step, velocity: 0), closeTo(0, 1e-9));
      expect(snap(pixels: 0.6 * _step, velocity: 0), closeTo(_step, 1e-9));
      expect(snap(pixels: 2.4 * _step, velocity: 119), closeTo(2 * _step, 1e-9));
      expect(snap(pixels: 2.6 * _step, velocity: -119), closeTo(3 * _step, 1e-9));
    });

    test('中速前滑推进恰好一张卡', () {
      expect(snap(pixels: 1.15 * _step, velocity: 120), closeTo(2 * _step, 1e-9));
      expect(snap(pixels: 1.85 * _step, velocity: 500), closeTo(2 * _step, 1e-9));
    });

    test('高速前滑推进多张卡并夹到 maxScrollExtent', () {
      expect(snap(pixels: 0.1 * _step, velocity: 2800), closeTo(2 * _step, 1e-9));
      expect(snap(pixels: 1.9 * _step, velocity: 3000), closeTo(4 * _step, 1e-9));
      expect(snap(pixels: 8.5 * _step, velocity: 3000), closeTo(10 * _step, 1e-9));
    });

    test('后滑吸附到上一张卡并夹到 minScrollExtent', () {
      expect(snap(pixels: 3.2 * _step, velocity: -400), closeTo(3 * _step, 1e-9));
      expect(snap(pixels: 3.85 * _step, velocity: -400), closeTo(3 * _step, 1e-9));
      expect(snap(pixels: 1.5 * _step, velocity: -2800), 0);
      expect(snap(pixels: 0.1 * _step, velocity: -120), 0);
    });

    test('step <= 0 时只夹在滚动区间内', () {
      final target = snapTargetPixels(
        pixels: 123,
        velocity: 9999,
        step: 0,
        minScrollExtent: 0,
        maxScrollExtent: 100,
      );
      expect(target, 100);
    });
  });

  group('SnapScrollPhysics', () {
    test('applyTo 保留 step 并接上 ancestor', () {
      const physics = SnapScrollPhysics(step: _step);
      final applied = physics.applyTo(const BouncingScrollPhysics());
      expect(applied, isA<SnapScrollPhysics>());
      expect(applied.step, _step);
      expect(applied.parent, isA<BouncingScrollPhysics>());
    });

    test('普通区间松手返回一步到位的弹簧模拟', () {
      const physics = SnapScrollPhysics(step: _step);
      final simulation = physics.createBallisticSimulation(
        metricsAt(1.15 * _step),
        300,
      );
      expect(simulation, isA<ScrollSpringSimulation>());
      expect(
        simulation!.x(100),
        closeTo(2 * _step, 1e-6),
        reason: '弹簧模拟应当稳定落到目标卡位',
      );
    });

    test('边界处交给父物理回弹', () {
      const physics = SnapScrollPhysics(
        step: _step,
        parent: BouncingScrollPhysics(),
      );
      expect(
        physics.createBallisticSimulation(metricsAt(0), -500),
        isA<BouncingScrollSimulation>(),
      );
      expect(
        physics.createBallisticSimulation(metricsAt(10 * _step), 500),
        isA<BouncingScrollSimulation>(),
      );
    });

    test('已在卡位且速度很小则不动', () {
      const physics = SnapScrollPhysics(step: _step);
      expect(
        physics.createBallisticSimulation(metricsAt(2 * _step), 0),
        isNull,
      );
    });
  });

  group('SnapRow 手势', () {
    Future<void> pumpRow(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 360,
                height: 120,
                child: SnapRow(
                  height: 120,
                  step: _step,
                  itemCount: 8,
                  itemBuilder: (context, i) => SizedBox(
                    key: ValueKey<int>(i),
                    width: _step - 12,
                    child: Container(color: Colors.blue),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('轻微拖动无需 microtask 二次吸附即可落在整卡位', (tester) async {
      await pumpRow(tester);

      await tester.drag(find.byType(ListView), const Offset(-100, 0));
      await tester.pumpAndSettle();

      final dx = tester.getTopLeft(find.byKey(const ValueKey<int>(1))).dx;
      expect(dx, closeTo(16, 0.6));
    });

    testWidgets('快速甩动一次弹簧落在多张卡之后的边界', (tester) async {
      await pumpRow(tester);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ListView)),
      );
      await gesture.moveBy(const Offset(-120, 0), timeStamp: Duration.zero);
      await gesture.moveBy(const Offset(-120, 0), timeStamp: Duration.zero);
      await gesture.moveBy(const Offset(-120, 0), timeStamp: Duration.zero);
      await gesture.moveBy(
        const Offset(-120, 0),
        timeStamp: const Duration(microseconds: 1),
      );
      await gesture.up(timeStamp: const Duration(microseconds: 1));
      await tester.pumpAndSettle();

      final dx = tester.getTopLeft(find.byKey(const ValueKey<int>(3))).dx;
      expect(dx, closeTo(16, 0.6));
    });
  });

  group('AppleCardPressable', () {
    Widget host({
      required Widget child,
      bool disableAnimations = false,
    }) {
      return MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations),
        child: MaterialApp(home: Scaffold(body: Center(child: child))),
      );
    }

    double scaleOf(WidgetTester tester) =>
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;

    testWidgets('按下缩到 0.96，松手回到 1', (tester) async {
      await tester.pumpWidget(
        host(
          child: SizedBox(
            width: 120,
            height: 80,
            child: AppleCardPressable(
              onTap: () {},
              child: Container(color: Colors.blue),
            ),
          ),
        ),
      );
      expect(scaleOf(tester), 1.0);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(AppleCardPressable)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(scaleOf(tester), 0.96);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(scaleOf(tester), 1.0);
    });

    testWidgets('减弱动态效果时始终保持原始比例', (tester) async {
      await tester.pumpWidget(
        host(
          disableAnimations: true,
          child: SizedBox(
            width: 120,
            height: 80,
            child: AppleCardPressable(
              onTap: () {},
              child: Container(color: Colors.blue),
            ),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(AppleCardPressable)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(scaleOf(tester), 1.0);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(scaleOf(tester), 1.0);
    });

    testWidgets('onTap 与 onLongPress 正常触发', (tester) async {
      var taps = 0;
      var longPresses = 0;
      Widget card() => SizedBox(
        width: 120,
        height: 80,
        child: AppleCardPressable(
          onTap: () => taps++,
          onLongPress: () => longPresses++,
          child: Container(color: Colors.blue),
        ),
      );

      await tester.pumpWidget(host(child: card()));
      await tester.tap(find.byType(AppleCardPressable));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(longPresses, 0);

      await tester.pumpWidget(host(child: card()));
      await tester.longPress(find.byType(AppleCardPressable));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(longPresses, 1);
    });
  });
}
