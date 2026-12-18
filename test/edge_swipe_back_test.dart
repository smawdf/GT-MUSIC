import 'dart:math' as math;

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

  group('松手弹簧（速度继承）', () {
    test('临界阻尼：mass 1 / stiffness 380 / ratio 1.0', () {
      expect(kEdgeSwipeSpring.mass, 1);
      expect(kEdgeSwipeSpring.stiffness, 380);
      // 临界阻尼的阻尼系数 = 2 * sqrt(mass * stiffness)。
      expect(
        kEdgeSwipeSpring.damping,
        closeTo(2 * math.sqrt(380), 1e-9),
      );
    });

    test('归一化速度按屏宽换算，并夹在 ±8 之内', () {
      // 390dp 上 780px/s = 2 屏宽/秒。
      expect(edgeSwipeNormalizedVelocity(780, 390), closeTo(2, 1e-9));
      expect(edgeSwipeNormalizedVelocity(-390, 390), closeTo(-1, 1e-9));
      // 离谱速度夹住，免得第一帧就冲到端点（看起来像硬切）。
      expect(edgeSwipeNormalizedVelocity(99999, 390), 8.0);
      expect(edgeSwipeNormalizedVelocity(-99999, 390), -8.0);
      // 宽度非法时不产生 NaN。
      expect(edgeSwipeNormalizedVelocity(500, 0), 0);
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
      // 收尾是临界阻尼弹簧（不是固定 200ms 的 easeOut）：从半屏滑出要
      // ~0.4s 才落定，所以这里等动画自然跑完，而不是拍一个固定时长。
      await tester.pumpAndSettle();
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

    testWidgets('连续拖动每 8333µs 更新时手势区域实例稳定，宿主接管时不重复平移',
        (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final zoneFinder = find.byKey(const ValueKey<String>('ios-edge-swipe-zone'));
      final childKey = GlobalKey();
      var dismissed = 0;
      final progress = <double>[];
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: IosEdgeSwipeBack(
            enabled: true,
            applyTranslation: false,
            drawShadow: false,
            onProgressChanged: progress.add,
            onDismiss: () => dismissed++,
            child: SizedBox.expand(key: childKey),
          ),
        ),
      ));
      final firstZone = tester.widget<GestureDetector>(zoneFinder);
      final childRectBefore = tester.getRect(find.byKey(childKey));
      final gesture = await tester.startGesture(const Offset(8, 400));
      for (var i = 1; i <= 30; i++) {
        await gesture.moveTo(Offset(8 + i * 5.0, 400));
        await tester.pump(const Duration(microseconds: 8333));
        expect(identical(tester.widget<GestureDetector>(zoneFinder), firstZone), isTrue);
      }
      expect(progress, isNotEmpty);
      expect(tester.getRect(find.byKey(childKey)), childRectBefore);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(dismissed, 1);
    });

    testWidgets('默认平移模式逐帧跟手且保持手势实例，释放后提交并移除阴影',
        (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final zoneFinder = find.byKey(const ValueKey<String>('ios-edge-swipe-zone'));
      const contentKey = ValueKey<String>('swipe-content');
      var dismissed = 0;
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: screen),
          child: IosEdgeSwipeBack(
            onProgressChanged: (_) {},
            onDismiss: () => dismissed++,
            child: const SizedBox.expand(
              child: ColoredBox(key: contentKey, color: Colors.white),
            ),
          ),
        ),
      ));

      final firstZone = tester.widget<GestureDetector>(zoneFinder);
      final gesture = await tester.startGesture(const Offset(8, 400));
      for (var i = 1; i <= 30; i++) {
        await gesture.moveTo(Offset(8 + i * 5.0, 400));
        await tester.pump(const Duration(microseconds: 8333));
        expect(identical(tester.widget<GestureDetector>(zoneFinder), firstZone), isTrue);
        expect(tester.getTopLeft(find.byKey(contentKey)).dx, closeTo(i * 5.0, 1.0));
        expect(find.byKey(const ValueKey<String>('ios-edge-swipe-shadow')), findsOneWidget);
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(dismissed, 1);
      expect(tester.getTopLeft(find.byKey(contentKey)).dx, closeTo(screen.width, 1.0));
      expect(find.byKey(const ValueKey<String>('ios-edge-swipe-shadow')), findsNothing);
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

    testWidgets('快速右甩（位移只有 15%）也提交：松手速度被弹簧继承', (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var dismissed = 0;
      await tester.pumpWidget(
        host(
          enabled: true,
          onProgress: (_) {},
          onDismiss: () => dismissed++,
          child: const ColoredBox(color: Colors.white),
        ),
      );

      // 只拖 60dp（15% 屏宽），但甩速 1250 px/s：够快，位移远不到 35%。
      //
      // 用 flingFrom 而不是 startGesture：TestPointer 的默认时间戳是 0，
      // 手搓的 moveTo 序列在速度跟踪器眼里「瞬时完成」，报出来的
      // primaryVelocity 恒为 0 —— 那就测不到「继承速度」这件事了。
      await tester.flingFrom(const Offset(8, 400), const Offset(60, 0), 1250);
      await tester.pumpAndSettle();

      expect(dismissed, 1);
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
