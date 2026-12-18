// Apple Music 展开/收起动效精修的回归线：
// * 交互下拉走「两阶段厚卡片」而不是线性缩窄；
// * 共享封面起飞后立刻藏掉迷你条里的那张，消除双影，但 artworkKey 仍在树上可量；
// * 静止态 / 既有 collapse 契约逐像素不受影响。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/player_sheet.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('playerInteractiveDragRect', () {
    const source = Rect.fromLTWH(20, 1100, 320, 64);
    const target = Rect.fromLTWH(0, 0, 360, 1280);

    test('端点精确：0 → 胶囊 source，1 → 满屏 target', () {
      expect(playerInteractiveDragRect(source, target, 0), source);
      expect(playerInteractiveDragRect(source, target, 1), target);
      // 越界也夹到端点。
      expect(playerInteractiveDragRect(source, target, -1), source);
      expect(playerInteractiveDragRect(source, target, 2), target);
    });

    test('在 pivot 处连续：两阶段共用同一个矩形', () {
      final at = playerInteractiveDragRect(
        source,
        target,
        kPlayerInteractiveCardPivot,
      );
      final below = playerInteractiveDragRect(
        source,
        target,
        kPlayerInteractiveCardPivot - 1e-7,
      );
      final above = playerInteractiveDragRect(
        source,
        target,
        kPlayerInteractiveCardPivot + 1e-7,
      );
      expect(below.left, closeTo(at.left, 0.001));
      expect(below.top, closeTo(at.top, 0.001));
      expect(below.right, closeTo(at.right, 0.001));
      expect(below.bottom, closeTo(at.bottom, 0.001));
      expect(above.left, closeTo(at.left, 0.001));
      expect(above.top, closeTo(at.top, 0.001));
      expect(above.right, closeTo(at.right, 0.001));
      expect(above.bottom, closeTo(at.bottom, 0.001));
    });

    test('p=0.85 时比线性容器更高、更接近满屏（厚卡片下拉感）', () {
      const p = 0.85;
      final drag = playerInteractiveDragRect(source, target, p);
      final linear = playerContainerRect(source, target, p);
      // 顶边更靠近满屏（更小 y）、底边更靠下：卡片还没被拉扁，
      // 这就是手指下拉第一眼看到的「厚卡片」；容器面积也明显更大。
      expect(drag.top, lessThan(linear.top - 30));
      expect(drag.bottom, greaterThan(linear.bottom + 3));
      expect(drag.height, greaterThan(linear.height + 30));
    });

    test('top 单调不增、宽度单调不减（0..1 全程无回跳）', () {
      Rect? prev;
      for (var i = 0; i <= 200; i++) {
        final p = i / 200;
        final r = playerInteractiveDragRect(source, target, p);
        if (prev != null) {
          expect(
            r.top,
            lessThanOrEqualTo(prev.top + 1e-9),
            reason: 'top 在 p=$p 回跳',
          );
          expect(
            r.width,
            greaterThanOrEqualTo(prev.width - 1e-9),
            reason: 'width 在 p=$p 回跳',
          );
        }
        prev = r;
      }
    });

    test('松手无几何瞬跳：相邻进度矩形连续，且落位端点与展开轨迹重合', () {
      // 松手后弹簧全程沿用跟手轨迹；相邻帧（Δp=0.002）之间不得跳变，
      // 否则松手那一帧容器/封面会瞬移几像素。
      Rect? prev;
      for (var i = 0; i <= 500; i++) {
        final p = i / 500;
        final r = playerInteractiveDragRect(source, target, p);
        if (prev != null) {
          expect((r.left - prev.left).abs(), lessThan(2.0), reason: 'p=$p');
          expect((r.top - prev.top).abs(), lessThan(4.0), reason: 'p=$p');
          expect((r.right - prev.right).abs(), lessThan(2.0), reason: 'p=$p');
          expect((r.bottom - prev.bottom).abs(), lessThan(4.0), reason: 'p=$p');
        }
        prev = r;
      }
      // 落位端点两条轨迹逐像素相等 —— 弹簧结束切回展开轨迹时零像素差。
      for (final p in <double>[0.0, 1.0]) {
        expect(
          playerInteractiveDragRect(source, target, p),
          playerContainerRect(source, target, p),
        );
      }
    });
  });

  group('miniCoverFlightOpacity', () {
    test('静止态 1.0，一动就 0.0（阈值 0.01）', () {
      expect(miniCoverFlightOpacity(0.0), 1.0);
      expect(miniCoverFlightOpacity(0.01), 1.0);
      for (final p in <double>[0.02, 0.2, 0.5, 1.0]) {
        expect(miniCoverFlightOpacity(p), 0.0, reason: 'p=$p');
      }
    });
  });

  testWidgets('MiniPlayerCapsule(sheetProgress) 封面藏起来但 artworkKey 仍可量', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.db['b1'] = BookAudio(
      id: 'b1',
      albumId: 1,
      title: '歌',
      artist: '歌手',
      total: 1,
      cover: '',
      palette: null,
      episodes: const [
        Episode(index: 1, rid: 'kw:1', name: '歌', duration: 215),
      ],
    );
    state.bookId = 'b1';
    state.epIndex = 1;
    addTearDown(state.dispose);

    final controller = AnimationController(vsync: tester, value: 0);
    addTearDown(controller.dispose);
    const artworkKey = ValueKey<String>('test-mini-artwork');

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: MiniPlayerCapsule(
              state: state,
              bookId: 'b1',
              compact: const AlwaysStoppedAnimation<double>(0),
              sheetProgress: controller,
              artworkKey: artworkKey,
              onOpen: () {},
              onToggle: () {},
              onNext: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 静止时 artworkKey 在树上， bounds 可测，封面不透明。
    expect(find.byKey(artworkKey), findsOneWidget);
    final cover = find.byKey(artworkKey);
    final initialBox = tester.getSize(cover);
    expect(initialBox.width, greaterThan(0));

    // 飞起来：Opacity 变 0，但同一个 CoverArt 仍挂载、bounds 仍可测。
    controller.value = 0.2;
    await tester.pump();
    expect(find.byKey(artworkKey), findsOneWidget);
    expect(tester.getSize(cover), initialBox);
    final hiding = tester.widget<Opacity>(
      find.ancestor(
        of: cover,
        matching: find.byType(Opacity),
      ).first,
    );
    expect(hiding.opacity, 0.0);

    // 落回去：Opacity 回到 1.0。
    controller.value = 0;
    await tester.pump();
    expect(find.byKey(artworkKey), findsOneWidget);
    final showing = tester.widget<Opacity>(
      find.ancestor(
        of: cover,
        matching: find.byType(Opacity),
      ).first,
    );
    expect(showing.opacity, 1.0);
  });

  testWidgets('玻璃壳外没有半透明 Opacity（saveLayer 回归）', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.db['b1'] = BookAudio(
      id: 'b1',
      albumId: 1,
      title: '歌',
      artist: '歌手',
      total: 1,
      cover: '',
      palette: null,
      episodes: const [
        Episode(index: 1, rid: 'kw:1', name: '歌', duration: 215),
      ],
    );
    state.bookId = 'b1';
    state.epIndex = 1;
    addTearDown(state.dispose);

    final controller = AnimationController(vsync: tester, value: 0.08);
    addTearDown(controller.dispose);
    const artworkKey = ValueKey<String>('test-mini-artwork-glass');
    const stripKey = ValueKey<String>('mini-strip');

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: MiniPlayerCapsule(
              state: state,
              bookId: 'b1',
              compact: const AlwaysStoppedAnimation<double>(0),
              sheetProgress: controller,
              artworkKey: artworkKey,
              onOpen: () {},
              onToggle: () {},
              onNext: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // p=0.08 正处 0 < playerMiniShellAlpha < 1 的中段：玻璃壳外不许有
    // 半透明 Opacity，否则 OpacityLayer(saveLayer) 会掐断背景采样。
    expect(playerMiniShellAlpha(0.08), greaterThan(0.0));
    expect(playerMiniShellAlpha(0.08), lessThan(1.0));
    final strip = find.byKey(stripKey);
    expect(strip, findsOneWidget);
    for (final op in find.ancestor(
      of: strip,
      matching: find.byType(Opacity),
    ).evaluate()) {
      final opacity = (op.widget as Opacity).opacity;
      expect(
        opacity > 0 && opacity < 1,
        isFalse,
        reason: 'p=0.08 玻璃壳外出现半透明 Opacity: $opacity',
      );
    }

    // p=0.2（> 0.16）整壳归零但 artworkKey bounds 仍在，供飞行封面测量。
    final initialSize = tester.getSize(find.byKey(artworkKey));
    controller.value = 0.2;
    await tester.pump();
    expect(find.byKey(artworkKey), findsOneWidget);
    expect(tester.getSize(find.byKey(artworkKey)), initialSize);
    final hiding = find.ancestor(
      of: strip,
      matching: find.byType(Opacity),
    ).first;
    expect(tester.widget<Opacity>(hiding).opacity, 0.0);
  });

  testWidgets('PlayerSheetTransition(interactiveDrag:true) 的裁切卡片更高', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AnimationController(vsync: tester, value: 0.85);
    addTearDown(controller.dispose);
    const source = Rect.fromLTWH(20, 1100, 320, 64);
    const target = Rect.fromLTWH(0, 0, 360, 640);
    const pageKey = ValueKey<String>('motion-page');
    const viewportKey = ValueKey<String>('player-sheet-viewport');

    Future<Rect> pumpClipRect({required bool interactiveDrag}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerSheetTransition(
            progress: controller,
            source: source,
            target: target,
            backdrop: const Color(0xFF101318),
            reduced: false,
            interactiveDrag: interactiveDrag,
            child: const SizedBox(key: pageKey, width: 360, height: 640),
          ),
        ),
      );
      await tester.pump();
      final viewport = tester.widget<ClipRRect>(find.byKey(viewportKey));
      expect(viewport.clipBehavior, Clip.antiAlias);
      final clipper = viewport.clipper!;
      // _PlayerViewportClipper 的 rect 就是当前容器矩形（size 恒为全屏）。
      final clip = clipper.getClip(const Size(360, 640));
      final expectedRect = interactiveDrag
          ? playerInteractiveDragRect(source, target, controller.value)
          : playerContainerRect(source, target, controller.value);
      expect(clip.outerRect, Offset.zero & expectedRect.size);
      final viewportTopLeft = tester.getTopLeft(find.byKey(viewportKey));
      expect(viewportTopLeft.dx, closeTo(expectedRect.left, 0.001));
      expect(viewportTopLeft.dy, closeTo(expectedRect.top, 0.001));
      expect(
        clip.tlRadius.x,
        closeTo(playerInteractiveCornerRadius(source.height / 2, 0.85), 0.001),
      );
      expect(tester.getSize(find.byKey(viewportKey)), const Size(360, 640));
      return clip.outerRect;
    }

    final linear = await pumpClipRect(interactiveDrag: false);
    final drag = await pumpClipRect(interactiveDrag: true);
    // 厚卡片在下拉早期仍铺满大部分屏幕高度，比线性缩窄的容器高出一截。
    expect(drag.height, greaterThan(linear.height + 30));
  });
}
