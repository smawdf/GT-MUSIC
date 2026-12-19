import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/core/motion.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

BookAudio _song(String id, String title, String artist, String rid) => BookAudio(
  id: id,
  albumId: 1,
  title: title,
  artist: artist,
  total: 1,
  cover: '',
  palette: null,
  episodes: [Episode(index: 1, rid: rid, name: title, duration: 215)],
);

Widget _artBox(String label, Color color) => SizedBox(
  width: 80,
  height: 80,
  child: ColoredBox(color: color, child: Center(child: Text(label))),
);

Widget _textBox(String label) => SizedBox(
  width: 200,
  height: 46,
  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
);

List<AnimatedSwitcher> _switchers(WidgetTester tester, Type widgetType) => tester
    .widgetList<AnimatedSwitcher>(
      find.descendant(
        of: find.byType(widgetType),
        matching: find.byType(AnimatedSwitcher),
      ),
    )
    .toList();

void main() {
  group('公共切歌原语', () {
    test('公开时长锁死，减少动态效果走 0ms', () {
      expect(kTrackArtworkSwitchDuration, const Duration(milliseconds: 240));
      expect(kTrackTextSwitchDuration, const Duration(milliseconds: 180));
      expect(kMiniTrackSwitchDuration, const Duration(milliseconds: 200));
    });

    testWidgets('TrackArtworkSwitcher：中点新旧交叠，完成后只剩新项', (
      tester,
    ) async {
      Widget build(String key) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: TrackArtworkSwitcher(
              trackKey: key,
              child: _artBox(key, key == 'A' ? Colors.red : Colors.blue),
            ),
          ),
        ),
      );

      await tester.pumpWidget(build('A'));
      final switcher = tester.widget<AnimatedSwitcher>(
        find.byKey(const ValueKey<String>('track-artwork-switcher')),
      );
      expect(switcher.duration, kTrackArtworkSwitchDuration);
      expect(switcher.switchInCurve, Curves.easeOutCubic);
      expect(switcher.switchOutCurve, const Cubic(0.23, 1.0, 0.32, 1.0));
      expect(find.text('A'), findsOneWidget);

      await tester.pumpWidget(build('B'));
      await tester.pump(kTrackArtworkSwitchDuration ~/ 2);
      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);
      final mid = tester.widget<AnimatedSwitcher>(
        find.byKey(const ValueKey<String>('track-artwork-switcher')),
      );
      expect(mid.transitionBuilder, isNotNull);

      await tester.pump(kTrackArtworkSwitchDuration);
      expect(find.text('A'), findsNothing);
      expect(find.text('B'), findsOneWidget);
      // AnimatedSwitcher 在收尾后保留已完成的 transition widget（进度 1.0），
      // 所以这里验证的是「收敛到终值」，不是树里一个 ScaleTransition 都不剩。
      final settled = tester
          .widgetList<ScaleTransition>(
            find.descendant(
              of: find.byType(TrackArtworkSwitcher),
              matching: find.byType(ScaleTransition),
            ),
          )
          .single;
      expect(settled.scale.value, closeTo(1.0, 0.001));
    });

    testWidgets('TrackArtworkSwitcher：reduced 时 0ms 瞬切', (tester) async {
      Widget build(String key) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: TrackArtworkSwitcher(
              trackKey: key,
              reduced: true,
              child: _artBox(key, Colors.red),
            ),
          ),
        ),
      );

      await tester.pumpWidget(build('A'));
      await tester.pumpWidget(build('B'));
      await tester.pump();
      final switcher = tester.widget<AnimatedSwitcher>(
        find.byKey(const ValueKey<String>('track-artwork-switcher')),
      );
      expect(switcher.duration, Duration.zero);
      expect(find.text('A'), findsNothing);
      expect(find.text('B'), findsOneWidget);
    });

    testWidgets('TrackTextSwitcher：中点新旧交叠，完成后左对齐收敛', (
      tester,
    ) async {
      Widget build(String key) => MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: TrackTextSwitcher(trackKey: key, child: _textBox(key)),
          ),
        ),
      );

      await tester.pumpWidget(build('歌名 A'));
      final initial = tester.widget<AnimatedSwitcher>(
        find.descendant(
          of: find.byType(TrackTextSwitcher),
          matching: find.byType(AnimatedSwitcher),
        ),
      );
      expect(initial.duration, kTrackTextSwitchDuration);
      expect(initial.layoutBuilder, isNotNull);
      final initialLeft = tester.getTopLeft(find.text('歌名 A')).dx;

      await tester.pumpWidget(build('歌名 B'));
      await tester.pump(kTrackTextSwitchDuration ~/ 2);
      expect(find.text('歌名 A'), findsOneWidget);
      expect(find.text('歌名 B'), findsOneWidget);

      await tester.pump(kTrackTextSwitchDuration);
      expect(find.text('歌名 A'), findsNothing);
      expect(find.text('歌名 B'), findsOneWidget);
      final switcher = tester.widget<AnimatedSwitcher>(
        find.descendant(
          of: find.byType(TrackTextSwitcher),
          matching: find.byType(AnimatedSwitcher),
        ),
      );
      expect(switcher.layoutBuilder, isNotNull);
      expect(tester.getTopLeft(find.text('歌名 B')).dx, closeTo(initialLeft, 1));
    });

    testWidgets('TrackTextSwitcher：reduced 时瞬切且零滞后', (tester) async {
      var reducedSeen = false;
      Widget build(String key) => MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: Builder(
                builder: (context) {
                  reducedSeen = Motion.reduced(context);
                  return TrackTextSwitcher(
                    trackKey: key,
                    reduced: Motion.reduced(context),
                    child: _textBox(key),
                  );
                },
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(build('A'));
      await tester.pumpWidget(build('B'));
      await tester.pump();
      final switcher = tester.widget<AnimatedSwitcher>(
        find.descendant(
          of: find.byType(TrackTextSwitcher),
          matching: find.byType(AnimatedSwitcher),
        ),
      );
      expect(reducedSeen, isTrue);
      expect(switcher.duration, Duration.zero);
      expect(find.text('A'), findsNothing);
      expect(find.text('B'), findsOneWidget);
    });
  });

  group('播放页接入', () {
    late AppState state;
    late PlayerService player;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      state = AppState();
      state.db['m1'] = _song('m1', '晴天', '周杰伦', 'kw:1');
      state.db['m2'] = _song('m2', '稻香', '周杰伦', 'kw:2');
      state.setBook('m1');
      player = PlayerService(state);
    });

    Future<void> pumpPage(WidgetTester tester, {double? width}) async {
      final size = Size(width ?? 400, 869);
      if (width != null) {
        tester.view.physicalSize = size * 3;
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: NowPlaying(
              state: state,
              player: player,
              palette: CoverPalette.fallback,
              dark: true,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 320));
    }

    testWidgets('切歌触发封面与文字过渡，收敛后无溢出且封面边长不变', (
      tester,
    ) async {
      await pumpPage(tester, width: 360);
      final plan = AmLayout.playPlan(const Size(360, 869));
      final before = tester.getSize(find.byType(CoverArt).first);
      expect(before.width, closeTo(plan.side, 0.5));
      expect(before.height, closeTo(plan.side, 0.5));

      state.setBook('m2');
      await tester.pump();
      await tester.pump(kTrackArtworkSwitchDuration ~/ 2);
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('稻香'), findsOneWidget);
      final switchers = _switchers(tester, NowPlaying);
      expect(switchers.length, greaterThanOrEqualTo(2));
      expect(
        switchers.any(
          (s) => s.duration == kTrackArtworkSwitchDuration,
        ),
        isTrue,
      );
      expect(
        switchers.any(
          (s) => s.duration == kTrackTextSwitchDuration,
        ),
        isTrue,
      );

      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('晴天'), findsNothing);
      expect(find.text('稻香'), findsOneWidget);
      expect(find.text('周杰伦'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final after = tester.getSize(find.byType(CoverArt).first);
      expect(after.width, closeTo(plan.side, 0.5));
      expect(after.height, closeTo(plan.side, 0.5));
    });

    testWidgets('系统减弱动画时播放页切歌直接秒切', (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            theme: ThemeData(brightness: Brightness.dark),
            home: Scaffold(
              body: NowPlaying(
                state: state,
                player: player,
                palette: CoverPalette.fallback,
                dark: true,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 320));

      state.setBook('m2');
      await tester.pump();
      expect(find.text('晴天'), findsNothing);
      expect(find.text('稻香'), findsOneWidget);
      final switchers = _switchers(tester, NowPlaying);
      expect(
        switchers.where((s) => s.duration == Duration.zero).length,
        greaterThanOrEqualTo(2),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('迷你条接入', () {
    AppState seeded({bool loadSecond = false}) {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.db['b1'] = BookAudio(
        id: 'b1',
        albumId: 1,
        title: '乱世枭雄',
        artist: '单田芳',
        total: 300,
        cover: '',
        palette: null,
        episodes: [
          Episode(index: 7, rid: 'kw:1', name: '第7回', duration: 1200),
        ],
      );
      final second = BookAudio(
        id: 'b2',
        albumId: 2,
        title: '白纸人',
        artist: '张三',
        total: 300,
        cover: '',
        palette: null,
        episodes: [
          Episode(index: 1, rid: 'kw:2', name: '第1回', duration: 1200),
        ],
      );
      if (loadSecond) state.db['b2'] = second;
      state.setBook('b1', ep: 7);
      return state;
    }

    Future<void> pumpCapsule(
      WidgetTester tester,
      AppState state, {
      ValueListenable<double> compact = const AlwaysStoppedAnimation<double>(0),
    }) async {
      tester.view.physicalSize = const Size(360, 720) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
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
                bookId: state.bookId,
                compact: compact,
                onOpen: () {},
                onToggle: () {},
                onNext: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('切歌时封面与文字平滑过渡，右侧按钮身份不变', (tester) async {
      final state = seeded(loadSecond: true);
      await pumpCapsule(tester, state);
      final playElement = tester.element(
        find.byKey(const ValueKey<String>('mini-play')),
      );
      final nextElement = tester.element(
        find.byKey(const ValueKey<String>('mini-next')),
      );

      state.setBook('b2');
      // MiniPlayerCapsule 的 bookId 是「这条胶囊代表哪本书」的入参：真实切歌
      // 由外层 Shell 传入新 id。这里同步重建胶囊，模拟那一帧，同时断言动画
      // 起点的旧标题仍在屏上。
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
                bookId: state.bookId,
                onOpen: () {},
                onToggle: () {},
                onNext: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(kMiniTrackSwitchDuration ~/ 2);
      expect(find.text('乱世枭雄'), findsOneWidget);
      expect(find.text('白纸人'), findsOneWidget);

      final art = tester.widget<AnimatedSwitcher>(
        find.byKey(const ValueKey<String>('mini-artwork-switcher')),
      );
      expect(art.duration, kMiniTrackSwitchDuration);
      final text = tester.widget<TrackTextSwitcher>(
        find.byKey(const ValueKey<String>('mini-text-switcher')),
      );
      expect(text.duration, kMiniTrackSwitchDuration);
      expect(text.slideBegin, const Offset(0.06, 0));

      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('乱世枭雄'), findsNothing);
      expect(find.text('白纸人'), findsOneWidget);
      expect(find.text('单田芳 · 第7回'), findsNothing);
      expect(find.text('张三 · 第1回'), findsOneWidget);
      expect(
        tester.element(find.byKey(const ValueKey<String>('mini-play'))),
        playElement,
        reason: '播放键不能随切歌重建',
      );
      expect(
        tester.element(find.byKey(const ValueKey<String>('mini-next'))),
        nextElement,
        reason: '下一首键不能随切歌重建',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('360dp 窄屏切歌完成态零溢出', (tester) async {
      final state = seeded(loadSecond: true);
      await pumpCapsule(tester, state);
      state.setBook('b2');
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
                bookId: state.bookId,
                onOpen: () {},
                onToggle: () {},
                onNext: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final strip = tester.getRect(
        find.byKey(const ValueKey<String>('mini-strip')),
      );
      expect(strip.width, closeTo(360, 0.5));
      for (final r in <Rect>[
        tester.getRect(find.text('白纸人')),
        tester.getRect(find.text('张三 · 第1回')),
        tester.getRect(find.byKey(const ValueKey<String>('mini-play'))),
        tester.getRect(find.byKey(const ValueKey<String>('mini-next'))),
      ]) {
        expect(strip.contains(r.topLeft), isTrue);
        expect(strip.contains(r.bottomRight), isTrue);
      }
      expect(tester.takeException(), isNull);
    });
  });
}
