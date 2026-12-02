import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_preset.dart';
import 'package:gt_listen/mesh/album_texture.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/mesh_backdrop.dart';
import 'package:gt_listen/ui/now_playing.dart';

/// 一份「有第二、第三色系」的固定取色板：封面渐变与兜底色的推导才有东西可测。
const CoverPalette _palette = CoverPalette(
  base: Color(0xFF243447),
  deep: Color(0xFF101820),
  accent: Color(0xFF3E7BFA),
  accent2: Color(0xFFE45C7B),
  accent3: Color(0xFF35C2A0),
);

/// 造一本「单集专辑」（音乐模式里每一首歌都是这个形状）。
BookAudio _song(String id) => BookAudio(
  id: id,
  albumId: 1,
  title: '晴天',
  artist: '周杰伦',
  total: 1,
  cover: '',
  palette: null,
  episodes: const [Episode(index: 1, rid: 'kw:1', name: '晴天', duration: 215)],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ── 1. 白色封面的自适应压暗 ────────────────────────────────────────────

  group('AlbumTexture.averageLuminance / effectiveMeshBrightness', () {
    test('纯白纹理亮度为 1，压暗后 <= 0.85', () {
      final white = AlbumTexture.flatGray(value: 0xFF);
      expect(white.averageLuminance, closeTo(1.0, 1e-6));

      final damped = effectiveMeshBrightness(
        kMeshBrightness,
        white.averageLuminance,
      );
      expect(damped, lessThanOrEqualTo(0.85));
      // 最低不低于 0.64 倍，避免矫枉过正变成一团黑。
      expect(damped, greaterThanOrEqualTo(kMeshBrightness * 0.64 - 1e-9));
    });

    test('暗色 / 常规封面保持 1.25 原亮度', () {
      expect(effectiveMeshBrightness(kMeshBrightness, 0.0), kMeshBrightness);
      expect(effectiveMeshBrightness(kMeshBrightness, 0.21), kMeshBrightness);
      expect(effectiveMeshBrightness(kMeshBrightness, 0.42), kMeshBrightness);
    });

    test('亮度超过阈值后单调平滑下降', () {
      var last = effectiveMeshBrightness(kMeshBrightness, 0.42);
      for (final lum in <double>[0.5, 0.6, 0.7, 0.8, 0.9, 1.0]) {
        final next = effectiveMeshBrightness(kMeshBrightness, lum);
        expect(next, lessThanOrEqualTo(last));
        expect(next, greaterThanOrEqualTo(kMeshBrightness * 0.64 - 1e-9));
        last = next;
      }
      expect(last, closeTo(kMeshBrightness * 0.64, 1e-9));
    });

    test('走完整条调色管线的白封面也会被压暗', () {
      // 32x32 全白源：六步调色（对比 → 饱和 → 对比 → 亮度 0.75）之后
      // 落到 0.6 上下，仍然高于 0.42 阈值，于是亮度被压低。
      final pixels = Uint8List.fromList(
        List<int>.generate(32 * 32 * 4, (_) => 0xFF),
      );
      final tex = AlbumTexture.fromRgba(pixels, 32, 32);
      expect(tex.averageLuminance, greaterThan(0.42));
      expect(
        effectiveMeshBrightness(kMeshBrightness, tex.averageLuminance),
        lessThan(kMeshBrightness),
      );
      // 同一条纹理反复读不会重算（late final 缓存）：值恒定。
      expect(tex.averageLuminance, tex.averageLuminance);
    });

    test('纯黑封面的平均亮度为 0', () {
      final black = AlbumTexture.flatGray(value: 0x00);
      expect(black.averageLuminance, 0.0);
    });
  });

  // ── 2. 四档背景各自的渲染 ──────────────────────────────────────────────

  group('NowPlayingBackdrop 四档渲染', () {
    Future<void> pumpBackdrop(
      WidgetTester tester,
      PlayerBackground mode, {
      ThemeData? theme,
      Color? fallbackColor,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme ?? ThemeData.dark(),
          home: Scaffold(
            body: NowPlayingBackdrop(
              mode: mode,
              coverUrl: '',
              palette: _palette,
              playing: false,
              staticMode: true,
              fallbackColor: fallbackColor,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('cover：挂载流体网格', (tester) async {
      await pumpBackdrop(tester, PlayerBackground.cover);
      expect(find.byType(MeshFlowBackdrop), findsOneWidget);
    });

    testWidgets('coverGradient：只画三停渐变，不建网格', (tester) async {
      await pumpBackdrop(tester, PlayerBackground.coverGradient);
      final finder = find.byKey(
        const ValueKey<String>('now-playing-bg-cover-gradient'),
      );
      expect(finder, findsOneWidget);
      expect(find.byType(MeshFlowBackdrop), findsNothing);

      final box = tester.widget<AnimatedContainer>(finder);
      final gradient =
          (box.decoration! as BoxDecoration).gradient! as LinearGradient;
      expect(gradient.colors, hasLength(3));
      // 三段都是「按封面取色压暗」的深色，亮度逐段下降。
      final lightness = gradient.colors
          .map((c) => HSLColor.fromColor(c).lightness)
          .toList();
      expect(lightness[0], lessThan(0.262), reason: '0.26 定标（含取整误差）');
      expect(lightness[1], lessThan(lightness[0]));
      expect(lightness[2], lessThan(lightness[1]));
    });

    testWidgets('solid：浅色主题下也是固定深色画布', (tester) async {
      await pumpBackdrop(
        tester,
        PlayerBackground.solid,
        theme: ThemeData.light(),
      );
      final finder = find.byKey(const ValueKey<String>('now-playing-bg-solid'));
      expect(finder, findsOneWidget);
      expect(find.byType(MeshFlowBackdrop), findsNothing);
      expect(tester.widget<ColoredBox>(finder).color, const Color(0xFF14161B));
    });

    testWidgets('gradient：浅色主题下也是固定深色渐变', (tester) async {
      await pumpBackdrop(
        tester,
        PlayerBackground.gradient,
        theme: ThemeData.light(),
      );
      final finder = find.byKey(
        const ValueKey<String>('now-playing-bg-gradient'),
      );
      expect(finder, findsOneWidget);
      expect(find.byType(MeshFlowBackdrop), findsNothing);

      final box = tester.widget<DecoratedBox>(finder);
      final gradient =
          (box.decoration as BoxDecoration).gradient! as LinearGradient;
      expect(gradient.colors, NowPlayingBackdrop.neutralGradient);
      for (final c in gradient.colors) {
        expect(c.computeLuminance(), lessThan(0.05));
      }
    });
  });

  // ── 3. 与全局主题彻底解耦 ──────────────────────────────────────────────

  group('播放页背景与全局主题解耦', () {
    testWidgets('改 themeSource / preset / coverMood 不影响 solid 画布', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final skin = SkinController();
      addTearDown(skin.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: SkinScope(
            controller: skin,
            child: const Scaffold(
              body: NowPlayingBackdrop(
                mode: PlayerBackground.solid,
                coverUrl: '',
                palette: _palette,
                playing: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      Color canvas() => tester
          .widget<ColoredBox>(
            find.byKey(const ValueKey<String>('now-playing-bg-solid')),
          )
          .color;

      expect(canvas(), const Color(0xFF14161B));

      await skin.setThemeSource(ThemeSource.preset);
      await skin.setThemePreset('sakura');
      await skin.setCoverMood(CoverMood.vivid);
      await tester.pump();

      expect(canvas(), const Color(0xFF14161B), reason: '全局主题换色不该碰播放页');
      expect(find.byType(MeshFlowBackdrop), findsNothing);
    });

    testWidgets('改 themeSource / preset / coverMood 不影响封面流体兜底色', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final skin = SkinController();
      addTearDown(skin.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: SkinScope(
            controller: skin,
            child: const Scaffold(
              body: NowPlayingBackdrop(
                mode: PlayerBackground.cover,
                coverUrl: '',
                palette: _palette,
                playing: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      Color fallback() => tester
          .widget<ColoredBox>(
            find
                .descendant(
                  of: find.byType(MeshFlowBackdrop),
                  matching: find.byType(ColoredBox),
                )
                .first,
          )
          .color;

      final before = fallback();
      expect(find.byType(MeshFlowBackdrop), findsOneWidget);

      await skin.setThemeSource(ThemeSource.cover);
      await skin.setThemePreset('ocean');
      await skin.setCoverMood(CoverMood.vivid);
      await tester.pump();

      expect(fallback(), before);
      expect(find.byType(MeshFlowBackdrop), findsOneWidget);
    });

    testWidgets('切 playerBackground 立即换 NowPlaying 背景，且不动全局主题', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.db['m1'] = _song('m1');
      state.setBook('m1');
      final player = PlayerService(state);
      final skin = SkinController();
      addTearDown(skin.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: SkinScope(
            controller: skin,
            child: Scaffold(
              body: NowPlaying(
                state: state,
                player: player,
                palette: _palette,
                dark: true,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 320));

      expect(find.byType(MeshFlowBackdrop), findsOneWidget);
      final themeSource = skin.themeSource;
      final preset = skin.preset.id;

      await skin.setPlayerBackground(PlayerBackground.coverGradient);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(
        find.byKey(const ValueKey<String>('now-playing-bg-cover-gradient')),
        findsOneWidget,
      );
      expect(find.byType(MeshFlowBackdrop), findsNothing);
      // 播放页背景单独一条线：切它不该连带改全局主题。
      expect(skin.themeSource, themeSource);
      expect(skin.preset.id, preset);
    });
  });

  // ── 4. 换封面交叉淡入 ─────────────────────────────────────────────────

  group('MeshFlowBackdrop 换封面交叉淡入', () {
    int meshLayers(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .where((w) => w.painter.runtimeType.toString() == '_MeshPainter')
        .length;

    /// 读 [_MeshPainter] 的 `image` 字段：类名是库私有的，但字段名公开，
    /// 用 dynamic 取即可（只用于断言「最后画的是新色浆」）。
    Object? meshImage(WidgetTester tester) {
      final painter = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .firstWhere((w) => w.painter.runtimeType.toString() == '_MeshPainter')
          .painter;
      return (painter as dynamic).image as Object?;
    }

    testWidgets('两张缓存色浆之间平滑过渡，结束后只剩新的一层', (tester) async {
      final a = AlbumTexture.flatGray(value: 0x30);
      final b = AlbumTexture.flatGray(value: 0xC0);
      // 真正解码 GPU 纹理要走引擎的真实异步，测试的假时钟会把它挂住。
      await tester.runAsync(() async {
        await a.toImage();
        await b.toImage();
      });
      debugRememberAlbumTexture('mem://a', a);
      debugRememberAlbumTexture('mem://b', b);

      final url = ValueNotifier<String>('mem://a');
      addTearDown(url.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<String>(
              valueListenable: url,
              builder: (context, u, _) => MeshFlowBackdrop(
                url: u,
                playing: false,
                fallback: const ColoredBox(color: Color(0xFF101010)),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 首帧就命中预热缓存：一张网格直出，不挂 Opacity 层。
      expect(meshLayers(tester), 1);
      expect(
        find.descendant(
          of: find.byType(MeshFlowBackdrop),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );

      url.value = 'mem://b';
      await tester.pump();
      // 过渡中：旧色浆垫在下面，新色浆 0 → 1 盖上来。
      expect(meshLayers(tester), 2);

      await tester.pumpAndSettle();
      // 收尾后旧图层被摘掉，静止态只画一层。
      expect(meshLayers(tester), 1);
      // 最后画的是新色浆。
      expect(identical(meshImage(tester), b.cachedImage), isTrue);
    });

    testWidgets('减少动态效果时瞬时切换，不留过渡层', (tester) async {
      final a = AlbumTexture.flatGray(value: 0x20);
      final b = AlbumTexture.flatGray(value: 0xD0);
      await tester.runAsync(() async {
        await a.toImage();
        await b.toImage();
      });
      debugRememberAlbumTexture('mem://rm-a', a);
      debugRememberAlbumTexture('mem://rm-b', b);

      final url = ValueNotifier<String>('mem://rm-a');
      addTearDown(url.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: ValueListenableBuilder<String>(
                valueListenable: url,
                builder: (context, u, _) => MeshFlowBackdrop(
                  url: u,
                  playing: false,
                  fallback: const ColoredBox(color: Color(0xFF101010)),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(meshLayers(tester), 1);

      url.value = 'mem://rm-b';
      await tester.pump();
      expect(meshLayers(tester), 1, reason: '减动效下没有旧图层可淡出');
      await tester.pumpAndSettle();
      expect(identical(meshImage(tester), b.cachedImage), isTrue);
    });
  });
}
