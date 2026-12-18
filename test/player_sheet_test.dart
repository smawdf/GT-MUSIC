import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/ui/play.dart';
import 'package:gt_listen/ui/player_sheet.dart';

void main() {
  group('弹簧', () {
    test('阻尼 = 2*sqrt(stiffness)（临界阻尼，零回弹）', () {
      final s = playerSheetSpring();
      expect(s.stiffness, kPlayerSheetStiffness);
      expect(s.damping, closeTo(2 * math.sqrt(300), 0.0001));
      final sim = SpringSimulation(s, 0, 1, 0);
      var maxV = 0.0;
      for (var t = 0.0; t <= 1.2; t += 0.001) {
        if (sim.x(t) > maxV) maxV = sim.x(t);
      }
      // 临界阻尼不许冲过头：超过 1 就是回弹，MeiloX 那边是 NoBouncy。
      expect(maxV, lessThan(1.0001));
      expect(sim.x(1.2), closeTo(1, 0.01));
    });

    test('灵动展开弹簧起步更快、带轻微弹性呼吸，收起弹簧干脆落位', () {
      final slow = SpringSimulation(playerSheetSpring(), 0, 1, 0);
      final open = SpringSimulation(
        playerSheetOpenSpring(),
        0,
        1,
        kPlayerSheetOpenLaunchVelocity,
      );
      // 100ms 时比旧版临界阻尼明显更利落
      expect(open.x(0.10), greaterThan(slow.x(0.10) + 0.15));
      expect(open.x(0.10), greaterThan(0.70));
      var peak = 0.0;
      for (var t = 0.0; t <= 0.6; t += 0.002) {
        final x = open.x(t);
        if (x > peak) peak = x;
      }
      // 有柔和的轻弹呼吸，但绝不过度弹跳
      expect(peak, greaterThan(1.001));
      expect(peak, lessThan(1.03));
      expect(open.x(0.5), closeTo(1, 0.005));

      final close = SpringSimulation(playerSheetCloseSpring(), 1, 0, -1.5);
      expect(close.x(0.25), lessThan(0.05));
      expect(close.x(0.45), closeTo(0, 0.005));
    });
  });

  group('层次展开与景深曲线', () {
    test('标题早于控制排、控制排早于抓手浮出，落位全部归零/归 1', () {
      expect(playerTitleAlpha(0), 0);
      expect(playerControlsAlpha(0), 0);
      expect(playerHandleAlpha(0), 0);

      // 中段错峰：标题 > 控制排 > 抓手
      expect(playerTitleAlpha(0.5), greaterThan(playerControlsAlpha(0.5)));
      expect(playerControlsAlpha(0.5), greaterThan(playerHandleAlpha(0.5)));
      expect(playerTitleSlideY(0.5), greaterThan(0));
      expect(playerControlsSlideY(0.5), greaterThan(0));
      expect(playerControlsScale(0.5), inInclusiveRange(0.965, 1.0));

      // 终态恒等（不偏移、不缩放、满不透明）
      expect(playerTitleAlpha(1), 1);
      expect(playerTitleSlideY(1), 0);
      expect(playerControlsAlpha(1), 1);
      expect(playerControlsSlideY(1), 0);
      expect(playerControlsScale(1), 1);
      expect(playerHandleAlpha(1), 1);
    });

    test('底层景深缩放与微压暗随展开连续过渡', () {
      expect(playerUnderlayScale(0), 1);
      expect(playerUnderlayDim(0), 0);
      expect(playerUnderlayScale(1), closeTo(0.94, 0.0001));
      expect(playerUnderlayDim(1), closeTo(0.16, 0.0001));
      // 过冲夹住不继续缩
      expect(playerUnderlayScale(1.03), closeTo(0.94, 0.0001));
    });

    test('封面微弹呼吸只在 p > 1 时生效，[0, 1] 区间恒等不破坏对齐路径', () {
      for (final p in <double>[0, 0.25, 0.5, 0.8, 1.0]) {
        expect(playerArtworkOvershootScale(p), 1.0);
        expect(playerArtworkOvershootLift(p), 0.0);
      }
      expect(playerArtworkOvershootScale(1.01), greaterThan(1.0));
      expect(playerArtworkOvershootLift(1.01), lessThan(0.0));
    });
  });

  group('透明度全部由同一个 p 派生', () {
    test('背景接管：0.99 才满，中途按 easeInCubic', () {
      expect(playerBackgroundAlpha(0), 0);
      expect(playerBackgroundAlpha(0.495), closeTo(0.125, 0.0001));
      expect(playerBackgroundAlpha(0.99), 1);
      expect(playerBackgroundAlpha(1.5), 1);
    });

    test('按下高亮与背景反相', () {
      expect(playerPressHighlightAlpha(0), 1);
      expect(playerPressHighlightAlpha(0.495), closeTo(0.125, 0.0001));
      expect(playerPressHighlightAlpha(0.99), 0);
    });

    test('迷你条内容 0.8 之前淡净', () {
      expect(playerMiniContentAlpha(0), 1);
      expect(playerMiniContentAlpha(0.4), closeTo(0.125, 0.0001));
      expect(playerMiniContentAlpha(0.8), 0);
      expect(playerMiniContentAlpha(1), 0);
    });

    test('播放页内容 0.2 起淡入、0.8 全显、曲线前重后轻', () {
      expect(playerContentAlpha(0), 0);
      expect(playerContentAlpha(0.2), 0);
      // easeOutCubic：(0.4−0.2)/0.6 = 1/3 → 1−(2/3)³
      expect(playerContentAlpha(0.4), closeTo(0.7037, 0.001));
      expect(playerContentAlpha(0.5), closeTo(0.875, 0.001));
      expect(playerContentAlpha(0.8), 1);
      expect(playerContentAlpha(1), 1);
      // 回归线：中段必须已经看得见页面。曾用源码的 easeInCubic，
      // p=0.6 时内容只有 0.125，遮罩 0.875 ≈ 整块纯色 —— 就是「展开先空白」。
      expect(playerContentAlpha(0.6), greaterThan(0.9));
    });

    test('共享飞行封面全程不透明：p=0.05 也不淡', () {
      // 封面起飞/落地都必须是 100% 不透明，不能乘 playerSurfaceAlpha。
      for (final p in <double>[0, 0.01, 0.05, 0.2, 0.5, 0.95, 1.0]) {
        expect(
          playerFlightArtworkAlpha(p, 1.0),
          closeTo(1.0, 1e-9),
          reason: 'p=$p',
        );
      }
    });

    test('队列页滚动后下拉关闭：最后 5% 平滑恢复为 1.0', () {
      // 头部小封面在队列滚动后可能只剩 0.2，但一开始下拉就必须往 1.0 收，
      // 绝不凭空消失。
      expect(playerFlightArtworkAlpha(1.0, 0.2), closeTo(0.2, 1e-9));
      expect(playerFlightArtworkAlpha(0.98, 0.2), greaterThan(0.2));
      expect(playerFlightArtworkAlpha(0.95, 0.2), closeTo(1.0, 1e-9));
      expect(playerFlightArtworkAlpha(0.0, 0.2), closeTo(1.0, 1e-9));
      // 单调不减
      double prev = 0;
      for (var p = 1.0; p >= 0.0; p -= 0.01) {
        final a = playerFlightArtworkAlpha(p, 0.2);
        expect(a, greaterThanOrEqualTo(prev - 1e-9));
        prev = a;
      }
    });

    test('展开起步阶段整条迷你胶囊（含玻璃壳）快速淡净', () {
      expect(playerMiniShellAlpha(0), 1);
      expect(playerMiniShellAlpha(0.16), 0);
      expect(playerMiniShellAlpha(0.4), 0);
      // 单调递减
      double prev = 1;
      for (var p = 0.0; p <= 0.2; p += 0.01) {
        final a = playerMiniShellAlpha(p);
        expect(a, lessThanOrEqualTo(prev + 1e-9));
        prev = a;
      }
    });
  });

  group('几何', () {
    test('容器矩形四边线性：0 是胶囊、1 是全屏', () {
      const from = Rect.fromLTWH(20, 1100, 320, 64);
      const to = Rect.fromLTWH(0, 0, 360, 1280);
      expect(playerContainerRect(from, to, 0), from);
      expect(playerContainerRect(from, to, 1), to);
      final half = playerContainerRect(from, to, 0.5);
      expect(half.left, closeTo(10, 0.001));
      expect(half.top, closeTo(550, 0.001));
      expect(half.width, closeTo(340, 0.001));
      expect(half.height, closeTo(672, 0.001));
    });

    test('容器圆角：p 到 1 直接归零，其余线性', () {
      expect(playerContainerCornerRadius(32, 0, 0), 32);
      expect(playerContainerCornerRadius(32, 0, 0.5), 16);
      expect(playerContainerCornerRadius(46, 0, 1), 0);
      expect(playerContainerCornerRadius(46, 0, 1.2), 0);
    });

    test('交互圆角从胶囊半高单调收平到 0，没有中途反弹', () {
      const pill = 25.0;
      expect(playerInteractiveCornerRadius(pill, 0), pill);
      expect(playerInteractiveCornerRadius(pill, 1), 0);
      double prev = pill;
      for (var p = 0.0; p <= 1.0; p += 0.005) {
        final r = playerInteractiveCornerRadius(pill, p);
        expect(r, lessThanOrEqualTo(prev + 1e-9), reason: 'p=$p');
        expect(r, greaterThanOrEqualTo(-1e-9));
        prev = r;
      }
      // 最后 4.5% 不再有 25→36→0 那种断层：p=0.955 与 p=0.995 的差很小。
      final a = playerInteractiveCornerRadius(pill, 0.955);
      final b = playerInteractiveCornerRadius(pill, 0.995);
      expect(a - b, lessThan(2.5));
    });

    test('封面：横向先归位、纵向滞后（x 用 easeOutCubic，y 只走 40%）', () {
      const from = Rect.fromLTWH(280, 1120, 120, 120);
      const to = Rect.fromLTWH(26, 100, 308, 308);
      final r = playerArtworkRect(from, to, 0.5);
      final xProgress =
          (from.center.dx - r.center.dx).abs() /
          (from.center.dx - to.center.dx).abs();
      final yProgress =
          (from.center.dy - r.center.dy).abs() /
          (from.center.dy - to.center.dy).abs();
      expect(xProgress, greaterThan(yProgress));
      expect(xProgress, closeTo(0.875, 0.001)); // easeOutCubic(0.5)
      expect(yProgress, closeTo(0.275, 0.001)); // mix(0.125, 0.5, 0.4)
      expect(playerArtworkRect(from, to, 1).center, to.center);
    });

    test('顶边锚定版本沿用同一套封面插值', () {
      const from = Rect.fromLTWH(280, 1120, 120, 120);
      const to = Rect.fromLTWH(26, 100, 308, 308);
      const fromBox = Rect.fromLTWH(20, 1100, 320, 64);
      const toBox = Rect.fromLTWH(0, 0, 360, 1280);
      final r = playerTopAnchoredArtworkRect(from, to, fromBox, toBox, 0);
      expect(r.top, closeTo(1120, 0.001));
      expect(r.width, closeTo(120, 0.001));
    });
  });

  group('背景接管的底色', () {
    test('取主色相、饱和 0.30、亮度 0.10（与播放页底图第一层同一个公式）', () {
      const p1 = CoverPalette(
        base: Color(0xFF111111),
        deep: Color(0xFF222222),
        accent: Color(0xFFFF3B30),
      );
      final c = playerBackdropColor(p1);
      final hsl = HSLColor.fromColor(c);
      // HSL 往返在低亮度上会有 ±4° 的量化误差，容差给 2°。
      expect(
        hsl.hue,
        closeTo(HSLColor.fromColor(const Color(0xFFFF3B30)).hue, 2),
      );
      expect(hsl.saturation, closeTo(0.30, 0.02));
      expect(hsl.lightness, closeTo(0.10, 0.02));
    });

    test('有第二色系时用第二色系的色相（第一层就是用 accent2）', () {
      const p2 = CoverPalette(
        base: Color(0xFF111111),
        deep: Color(0xFF222222),
        accent: Color(0xFFFF3B30),
        accent2: Color(0xFF1E88E5),
      );
      final hsl = HSLColor.fromColor(playerBackdropColor(p2));
      expect(
        hsl.hue,
        closeTo(HSLColor.fromColor(const Color(0xFF1E88E5)).hue, 2),
      );
    });

    test('浅色主题取提亮那一档：饱和 0.20、亮度 0.58', () {
      const p1 = CoverPalette(
        base: Color(0xFF111111),
        deep: Color(0xFF222222),
        accent: Color(0xFFFF3B30),
      );
      final hsl = HSLColor.fromColor(playerBackdropColor(p1, dark: false));
      expect(hsl.saturation, closeTo(0.20, 0.02));
      expect(hsl.lightness, closeTo(0.58, 0.02));
    });

    test('浅色底色必须明显亮于暗色底色（否则展开中段整屏先黑一下）', () {
      const p1 = CoverPalette(
        base: Color(0xFF111111),
        deep: Color(0xFF222222),
        accent: Color(0xFFFF3B30),
      );
      double lum(Color c) =>
          c.r * 0.2126 * 255 + c.g * 0.7152 * 255 + c.b * 0.0722 * 255;
      final darkLum = lum(playerBackdropColor(p1));
      final lightLum = lum(playerBackdropColor(p1, dark: false));
      expect(darkLum, lessThan(60));
      expect(lightLum, greaterThan(110)); // 实测浅色播放页底图中位亮度 ~130
      expect(lightLum - darkLum, greaterThan(70));
    });
  });

  group('拖拽', () {
    test('速度定方向，速度为 0 看最后一段位移，全零保持原状', () {
      expect(
        playerDragOpens(velocityY: -1, lastDeltaY: 30, originOpen: false),
        isTrue,
      );
      expect(
        playerDragOpens(velocityY: 1, lastDeltaY: -30, originOpen: true),
        isFalse,
      );
      expect(
        playerDragOpens(velocityY: 0, lastDeltaY: -5, originOpen: false),
        isTrue,
      );
      expect(
        playerDragOpens(velocityY: 0, lastDeltaY: 5, originOpen: true),
        isFalse,
      );
      expect(
        playerDragOpens(velocityY: 0, lastDeltaY: 0, originOpen: true),
        isTrue,
      );
      expect(
        playerDragOpens(velocityY: 0, lastDeltaY: 0, originOpen: false),
        isFalse,
      );
    });

    test('位移按像素密度换算并夹在两端之间', () {
      expect(
        playerDragValue(
          value: 0.5,
          deltaPx: 0,
          density: 3,
          collapsed: 0,
          expanded: 1,
        ),
        closeTo(0.5, 0.0001),
      );
      expect(
        playerDragValue(
          value: 0.5,
          deltaPx: 0.3,
          density: 1,
          collapsed: 0,
          expanded: 1,
        ),
        closeTo(0.2, 0.0001),
      );
      // 拖得比整段还长：夹在两端，不会跑出 0..1。
      expect(
        playerDragValue(
          value: 0.5,
          deltaPx: 300,
          density: 3,
          collapsed: 0,
          expanded: 1,
        ),
        0,
      );
      expect(
        playerDragValue(
          value: 0.1,
          deltaPx: -300,
          density: 3,
          collapsed: 0,
          expanded: 1,
        ),
        closeTo(1, 0.0001),
      );
      expect(
        playerDragValue(
          value: 0.1,
          deltaPx: 300,
          density: 3,
          collapsed: 0,
          expanded: 1,
        ),
        0,
      );
    });
  });

  group('底层那页什么时候可以 offstage', () {
    test('没有覆盖层时永远可见', () {
      expect(
        playerHidesUnderlying(false, playing: false, progress: 0),
        isFalse,
      );
      expect(playerHidesUnderlying(false, playing: true, progress: 1), isFalse);
    });

    test('别的全屏层（搜索/歌单/全部书目）一盖就把底层拿掉', () {
      expect(playerHidesUnderlying(true, playing: false, progress: 1), isTrue);
    });

    test('播放页形变期间必须留着底层，走到 1 才收起', () {
      for (final p in <double>[0, 0.2, 0.5, 0.9, 0.99]) {
        expect(
          playerHidesUnderlying(true, playing: true, progress: p),
          isFalse,
          reason: 'p=$p 时底层被 offstage 就是用户报的「展开先空白/黑屏」',
        );
      }
      expect(playerHidesUnderlying(true, playing: true, progress: 1), isTrue);
    });
  });

  group('内容淡入与遮罩', () {
    test('遮罩不透明度 = 1 - 内容 alpha，越界夹住', () {
      expect(playerContentVeil(0), 1);
      expect(playerContentVeil(0.5), closeTo(0.5, 0.0001));
      expect(playerContentVeil(1), 0);
      expect(playerContentVeil(-1), 1);
      expect(playerContentVeil(2), 0);
      // 与 playerContentAlpha 互为补：p=0.6 时内容 0.96、遮罩 0.04。
      final p = playerContentAlpha(0.6);
      expect(playerContentVeil(p), closeTo(1 - p, 0.0001));
    });

    testWidgets('页面从 p=0 就建上，只靠不透明底色遮罩盖住', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const source = Rect.fromLTWH(10, 500, 300, 44);
      const target = Rect.fromLTWH(0, 0, 360, 640);
      final controller = AnimationController(
        vsync: tester,
        duration: const Duration(milliseconds: 100),
        value: 0,
      );
      addTearDown(controller.dispose);
      const pageKey = ValueKey<String>('fake-page');
      const viewportKey = ValueKey<String>('player-sheet-viewport');

      await tester.pumpWidget(
        MaterialApp(
          home: PlayerSheetTransition(
            progress: controller,
            source: source,
            target: target,
            backdrop: const Color(0xFF101318),
            reduced: false,
            child: const SizedBox(key: pageKey, width: 360, height: 640),
          ),
        ),
      );

      // p = 0：页面这棵树已经在了 —— 整页第一次 paint+raster（自带曲面底 +
      // 45σ 模糊封面）必须落在动画起跑前的静止帧，否则这 10–17ms 会砸在
      // 淡入中段（实测 +175…300ms 的微卡就是它）。此时遮罩全不透明，看不见。
      expect(find.byKey(pageKey), findsOneWidget);
      final originalElement = tester.element(find.byKey(pageKey));
      final viewportFinder = find.byKey(viewportKey);
      final viewportSize = tester.getSize(viewportFinder);
      final initialClip = tester.widget<ClipRRect>(viewportFinder);
      expect(initialClip.clipBehavior, Clip.antiAlias);
      final initialRRect = initialClip.clipper!.getClip(viewportSize);
      expect(initialRRect.outerRect, Offset.zero & source.size);
      expect(tester.getTopLeft(viewportFinder), source.topLeft);
      expect(initialRRect.tlRadius.x, 22);
      expect(
        tester
            .widget<ColoredBox>(
              find
                  .descendant(
                    of: find.byType(IgnorePointer),
                    matching: find.byType(ColoredBox),
                  )
                  .last,
            )
            .color
            .a,
        closeTo(1, 0.001),
      );

      // p=0.3 是过去「空白」出现的位置：那时内容只有 0、整块纯色。现在应当
      // 已经有四成页面可见（遮罩 < 0.6），且依然不建 Opacity 层。
      controller.value = 0.3;
      await tester.pump();
      expect(tester.getSize(viewportFinder), viewportSize);
      final midClip = tester.widget<ClipRRect>(viewportFinder);
      final midRRect = midClip.clipper!.getClip(viewportSize);
      final midRect = playerContainerRect(
        const Rect.fromLTWH(10, 500, 300, 44),
        const Rect.fromLTWH(0, 0, 360, 640),
        0.3,
      );
      expect(midClip.clipBehavior, Clip.antiAlias);
      expect(midRRect.outerRect, Offset.zero & midRect.size);
      expect(tester.getTopLeft(viewportFinder), midRect.topLeft);
      expect(
        midRRect.tlRadius.x,
        closeTo(playerInteractiveCornerRadius(source.height / 2, 0.3), 0.001),
      );
      expect(find.byKey(pageKey), findsOneWidget);
      final midVeil = tester.widget<ColoredBox>(
        find
            .descendant(
              of: find.byType(IgnorePointer),
              matching: find.byType(ColoredBox),
            )
            .last,
      );
      expect(midVeil.color.a, lessThan(0.6));

      controller.value = 0.6; // 内容 0.96
      await tester.pump();
      expect(find.byKey(pageKey), findsOneWidget);
      expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
      final veil = tester.widget<ColoredBox>(
        find
            .descendant(
              of: find.byType(IgnorePointer),
              matching: find.byType(ColoredBox),
            )
            .last,
      );
      expect(veil.color.a, closeTo(1 - playerContentAlpha(0.6), 0.01));

      controller.value = 1;
      await tester.pump();
      expect(tester.getSize(viewportFinder), viewportSize);
      final endClip = tester.widget<ClipRRect>(viewportFinder);
      expect(endClip.clipper!.getClip(viewportSize).outerRect,
          Offset.zero & target.size);
      expect(tester.getTopLeft(viewportFinder), target.topLeft);
      expect(endClip.clipper!.getClip(viewportSize).tlRadius.x, 0);
      expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
      expect(find.byKey(pageKey), findsOneWidget);
      expect(tester.element(find.byKey(pageKey)), same(originalElement));
      controller.value = 0.05;
      await tester.pump();
      expect(
        tester.widget<Opacity>(find.byType(Opacity)).opacity,
        closeTo(playerSurfaceAlpha(0.05), 0.0001),
      );
      controller.value = 0.5;
      await tester.pump();
      expect(tester.element(find.byKey(pageKey)), same(originalElement));
    });

    testWidgets('音乐模式收起末段只淡出底图，共享封面/页面不受外层 Opacity 影响', (
      tester,
    ) async {
      // 曲线边界校验：<=0.02 彻底让位给真实液态玻璃，>=0.16 满不透明零 saveLayer。
      expect(playerBackdropHandoffAlpha(0.0), 0.0);
      expect(playerBackdropHandoffAlpha(0.02), 0.0);
      expect(playerBackdropHandoffAlpha(0.08), greaterThan(0.0));
      expect(playerBackdropHandoffAlpha(0.08), lessThan(0.5));
      expect(playerBackdropHandoffAlpha(kPlayerMiniShellFadeEnd), 1.0);
      expect(playerBackdropHandoffAlpha(0.5), 1.0);

      final controller = AnimationController(
        vsync: const TestVSync(),
        value: 0.2,
      );
      addTearDown(controller.dispose);
      const bgKey = ValueKey<String>('music-bg');
      const pageKey = ValueKey<String>('music-page');

      await tester.pumpWidget(
        MaterialApp(
          home: PlayerSheetTransition(
            progress: controller,
            source: const Rect.fromLTWH(20, 700, 350, 44),
            target: const Rect.fromLTWH(0, 0, 390, 844),
            backdrop: const Color(0xFF141822),
            background: const SizedBox.expand(key: bgKey),
            childOwnsContentFade: true,
            reduced: false,
            child: const SizedBox.expand(key: pageKey),
          ),
        ),
      );

      double bgOpacity() => tester
          .widget<Opacity>(
            find
                .ancestor(
                  of: find.byKey(bgKey),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity;

      // p=0.20：底图满不透明，页面外无 Opacity。
      expect(bgOpacity(), 1.0);
      expect(
        find.ancestor(of: find.byKey(pageKey), matching: find.byType(Opacity)),
        findsNothing,
      );

      // p=0.08：底图平滑融化，真实玻璃条透出。
      controller.value = 0.08;
      await tester.pump();
      expect(bgOpacity(), closeTo(playerBackdropHandoffAlpha(0.08), 0.0001));
      expect(bgOpacity(), lessThan(0.3));

      // p=0.02：落位尾段底图归零，彻底消除灰空白胶囊；页面（含飞行封面）仍无外层 Opacity。
      controller.value = 0.02;
      await tester.pump();
      expect(bgOpacity(), 0.0);
      expect(
        find.ancestor(of: find.byKey(pageKey), matching: find.byType(Opacity)),
        findsNothing,
      );
    });
  });
}
