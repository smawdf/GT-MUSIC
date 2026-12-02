import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/ios/edge_swipe_back.dart';

void main() {
  group('shouldCommitEdgeSwipeBack', () {
    test('低位移低速不返回', () {
      expect(
        shouldCommitEdgeSwipeBack(
          progress: 0.15,
          velocityPxPerSec: 120,
        ),
        isFalse,
      );
    });

    test('超过 35% 屏宽返回', () {
      expect(
        shouldCommitEdgeSwipeBack(
          progress: kEdgeSwipeDismissFraction,
          velocityPxPerSec: 0,
        ),
        isTrue,
      );
      expect(
        shouldCommitEdgeSwipeBack(
          progress: kEdgeSwipeDismissFraction + 0.01,
          velocityPxPerSec: -100,
        ),
        isTrue,
      );
    });

    test('高速甩动（>=650 px/s）即使位移小也返回', () {
      expect(
        shouldCommitEdgeSwipeBack(
          progress: 0.05,
          velocityPxPerSec: kEdgeSwipeFlingVelocity,
        ),
        isTrue,
      );
    });

    test('反方向甩动取消返回', () {
      expect(
        shouldCommitEdgeSwipeBack(
          progress: 0.6,
          velocityPxPerSec: -800,
        ),
        isFalse,
      );
    });
  });

  group('edgeSwipeUnderlayShift', () {
    test('p=0 时 -0.25*width，p=1 时 0', () {
      const width = 390.0;
      expect(edgeSwipeUnderlayShift(0, width), closeTo(-0.25 * width, 1e-9));
      expect(edgeSwipeUnderlayShift(1, width), 0);
    });
  });

  group('IosEdgeSwipeBack 手势', () {
    const screen = Size(390, 844);

    Widget host({
      required Widget child,
      required bool enabled,
      required ValueChanged<double> onProgress,
      required VoidCallback onDismiss,
    }) {
      return MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: IosEdgeSwipeBack(
              enabled: enabled,
              onProgressChanged: onProgress,
              onDismiss: onDismiss,
              child: child,
            ),
          ),
        ),
      );
    }

    Future<void> drag(
      WidgetTester tester,
      Offset from,
      double dx,
    ) async {
      final gesture = await tester.startGesture(from);
      final steps = (dx.abs() / 16).ceil().clamp(1, 24);
      for (var i = 1; i <= steps; i++) {
        await gesture.moveTo(from + Offset(dx * i / steps, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('左边缘 x=8 右拖超过 35% 屏宽，实时上报进度并触发 onDismiss',
        (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var dismissed = 0;
      final progress = <double>[];
      await tester.pumpWidget(
        host(
          enabled: true,
          onProgress: progress.add,
          onDismiss: () => dismissed++,
          child: const ColoredBox(color: Colors.white),
        ),
      );

      expect(
        find.byKey(const ValueKey<String>('ios-edge-swipe-zone')),
        findsOneWidget,
      );
      await drag(tester, const Offset(8, 400), screen.width * 0.5);
      expect(progress.isNotEmpty, isTrue);
      expect(progress.reduce((a, b) => a > b ? a : b), greaterThan(0));
      expect(dismissed, 1);
    });

    testWidgets('左边缘只拖 15% 屏宽，弹性回弹至 0 且不触发 onDismiss',
        (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var dismissed = 0;
      final progress = <double>[];
      await tester.pumpWidget(
        host(
          enabled: true,
          onProgress: progress.add,
          onDismiss: () => dismissed++,
          child: const ColoredBox(color: Colors.white),
        ),
      );

      await drag(tester, const Offset(8, 400), screen.width * 0.15);
      expect(dismissed, 0);
      expect(progress.isEmpty || progress.last < kEdgeSwipeDismissFraction,
          isTrue);
    });

    testWidgets('屏幕中部 x=200 右拖不触发边缘返回，不抢占中部横滑手势', (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var dismissed = 0;
      final progress = <double>[];
      var rowSwipes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: screen),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: IosEdgeSwipeBack(
                enabled: true,
                onProgressChanged: progress.add,
                onDismiss: () => dismissed++,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (_) => rowSwipes++,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );

      await drag(tester, const Offset(200, 400), screen.width * 0.6);
      expect(dismissed, 0);
      expect(progress, isEmpty);
      expect(rowSwipes, greaterThan(0));
    });

    testWidgets('enabled: false 时左边缘拖动不触发返回', (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var dismissed = 0;
      final progress = <double>[];
      await tester.pumpWidget(
        host(
          enabled: false,
          onProgress: progress.add,
          onDismiss: () => dismissed++,
          child: const ColoredBox(color: Colors.white),
        ),
      );

      expect(
        find.byKey(const ValueKey<String>('ios-edge-swipe-zone')),
        findsNothing,
      );
      await drag(tester, const Offset(8, 400), screen.width * 0.6);
      expect(dismissed, 0);
      expect(progress, isEmpty);
    });
  });
}
