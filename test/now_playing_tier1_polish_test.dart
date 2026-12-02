import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/motion.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/am_chrome.dart';
import 'package:gt_listen/ui/am_lossless_badge.dart';
import 'package:gt_listen/ui/am_transport.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:shared_preferences/shared_preferences.dart';

BookAudio _song({
  String id = 'm1',
  String title = '晴天 (Explicit)',
  String rid = 'wy:1',
}) =>
    BookAudio(
      id: id,
      albumId: 1,
      title: title,
      artist: '周杰伦',
      total: 1,
      cover: '',
      palette: null,
      episodes: [Episode(index: 1, rid: rid, name: title, duration: 215)],
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  late AppState state;
  late PlayerService player;

  setUp(() {
    state = AppState();
    state.db['m1'] = _song();
    state.setBook('m1');
    player = PlayerService(state);
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    bool dark = true,
    MusicQuality? quality,
    String title = '晴天 (Explicit)',
    String rid = 'wy:1',
  }) async {
    state.db['m1'] = _song(title: title, rid: rid);
    state.setBook('m1');
    if (quality != null) {
      state.markMusicQuality(
        MusicQualityPrefs.initial
            .withQuality(MusicPlatform.netease, quality)
            .encode(),
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: dark ? Brightness.dark : Brightness.light,
        ),
        home: Scaffold(
          body: NowPlaying(
            state: state,
            player: player,
            palette: CoverPalette.fallback,
            dark: dark,
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 320));
  }

  group('纯函数', () {
    test('scrubSpeedMultiplier 四档边界', () {
      expect(scrubSpeedMultiplier(0), 1.0);
      expect(scrubSpeedMultiplier(35.99), 1.0);
      expect(scrubSpeedMultiplier(36), 0.5);
      expect(scrubSpeedMultiplier(71.99), 0.5);
      expect(scrubSpeedMultiplier(72), 0.25);
      expect(scrubSpeedMultiplier(115.99), 0.25);
      expect(scrubSpeedMultiplier(116), 0.1);
      // 负偏移取绝对值：向上/向下同样减速
      expect(scrubSpeedMultiplier(-80), 0.25);
    });

    test('scrubSpeedLabel 文案', () {
      expect(scrubSpeedLabel(1.0), isNull);
      expect(scrubSpeedLabel(0.5), '半速拖动');
      expect(scrubSpeedLabel(0.25), '四分之一速');
      expect(scrubSpeedLabel(0.1), '精细微调');
    });

    test('volumeRightSpeakerIcon 三档', () {
      expect(volumeRightSpeakerIcon(0), AppIcons.volumeDown);
      expect(volumeRightSpeakerIcon(0.35), AppIcons.volumeDown);
      expect(volumeRightSpeakerIcon(0.36), AppIcons.volumeMid);
      expect(volumeRightSpeakerIcon(0.7), AppIcons.volumeMid);
      expect(volumeRightSpeakerIcon(0.71), AppIcons.volumeUp);
      expect(volumeRightSpeakerIcon(1), AppIcons.volumeUp);
    });

    test('isDolbyAtmosQuality / isExplicitTitle', () {
      expect(isDolbyAtmosQuality(MusicQuality.atmos), isTrue);
      for (final q in [
        MusicQuality.flac,
        MusicQuality.k320,
        MusicQuality.master,
      ]) {
        expect(isDolbyAtmosQuality(q), isFalse);
      }
      expect(isDolbyAtmosQuality(null), isFalse);
      expect(isExplicitTitle('晴天 (Explicit)'), isTrue);
      expect(isExplicitTitle('Track [explicit]'), isTrue);
      expect(isExplicitTitle('晴天'), isFalse);
    });
  });

  group('缓冲流光', () {
    testWidgets('isLoading 不渲染 CircularProgressIndicator、保留播放键、显示流光', (
      tester,
    ) async {
      player.isLoading = true;
      await pumpPage(tester);

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(AppleMusicPlayPauseIcon), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('am-scrub-buffering-shimmer')),
        findsOneWidget,
      );
      // 按钮仍可按（三颗传输键里中间那颗是播放/暂停）
      await tester.tap(find.byType(AppleMusicTransportButton).at(1));
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.takeException(), isNull);
    });

    testWidgets('isLoading 变 false 后流光消失且动画停得干净', (tester) async {
      player.isLoading = true;
      await pumpPage(tester);
      expect(
        find.byKey(const ValueKey<String>('am-scrub-buffering-shimmer')),
        findsOneWidget,
      );

      player.isLoading = false;
      // PlayerService 的 isLoading 是普通字段，直接赋值不会发通知；
      // 由 AppState 触发一次重建，让 _Scrubber 收到新的 buffering=false。
      state.notifyListenersPublic();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byKey(const ValueKey<String>('am-scrub-buffering-shimmer')),
        findsNothing,
      );
      // pumpAndSettle 能干净结束 = 没有悬挂 ticker
      await tester.pumpAndSettle();
    });
  });

  group('高对比反色胶囊', () {
    testWidgets('歌词与待播选中态是亮底反色图标', (tester) async {
      await pumpPage(tester);

      await tester.tap(find.byIcon(AppIcons.lyrics));
      await tester.pumpAndSettle();
      final lyricsPill = find.byKey(
        const ValueKey<String>('am-bottom-pill-退出歌词'),
      );
      final lyricsDeco =
          (tester.widget<Positioned>(lyricsPill).child as DecoratedBox)
              .decoration as BoxDecoration;
      expect(lyricsDeco.color!.a, greaterThanOrEqualTo(0.85));
      expect(lyricsDeco.color, Colors.white.withValues(alpha: 0.88));
      final lyricsIcon = tester.widget<Icon>(find.byIcon(AppIcons.lyricsFilled));
      expect(lyricsIcon.color, const Color(0xFF1C1C1E));

      await tester.tap(find.byIcon(AppIcons.queue));
      await tester.pumpAndSettle();
      final queuePill = find.byKey(
        const ValueKey<String>('am-bottom-pill-待播清单'),
      );
      final queueDeco =
          (tester.widget<Positioned>(queuePill).child as DecoratedBox)
              .decoration as BoxDecoration;
      expect(queueDeco.color!.a, greaterThanOrEqualTo(0.85));
      final queueIcon = tester.widget<Icon>(find.byIcon(AppIcons.queue));
      expect(queueIcon.color, const Color(0xFF1C1C1E));
    });

    testWidgets('浅色模式胶囊是黑底白字', (tester) async {
      await pumpPage(tester, dark: false);
      await tester.tap(find.byIcon(AppIcons.lyrics));
      await tester.pumpAndSettle();
      final pill = find.byKey(
        const ValueKey<String>('am-bottom-pill-退出歌词'),
      );
      final deco =
          (tester.widget<Positioned>(pill).child as DecoratedBox)
              .decoration as BoxDecoration;
      expect(deco.color, Colors.black.withValues(alpha: 0.86));
      final icon = tester.widget<Icon>(find.byIcon(AppIcons.lyricsFilled));
      expect(icon.color, Colors.white);
    });
  });

  group('徽标与胶囊', () {
    testWidgets('AmSourceChip 不再画 expandVert', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: AmSourceChip(
                label: '无损',
                dark: true,
                tracking: 0,
                trailing: true,
              ),
            ),
          ),
        ),
      );
      expect(find.byIcon(AppIcons.expandVert), findsNothing);
      final container = tester.widget<Container>(
        find.descendant(of: find.byType(AmSourceChip), matching: find.byType(Container)).first,
      );
      final deco = container.decoration as BoxDecoration;
      expect(deco.borderRadius, BorderRadius.circular(6));
      expect(deco.color, Colors.white.withValues(alpha: 0.14));
    });

    testWidgets('全景声档显示 AmAtmosIcon', (tester) async {
      await pumpPage(tester, quality: MusicQuality.atmos);
      expect(find.byKey(const ValueKey<String>('am-atmos-icon')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('am-lossless-icon')), findsNothing);
      expect(find.text('全景声'), findsOneWidget);
    });

    testWidgets('标题带 (Explicit) 显示 E 徽标', (tester) async {
      await pumpPage(tester, title: '晴天 (Explicit)');
      expect(
        find.byKey(const ValueKey<String>('am-explicit-badge')),
        findsOneWidget,
      );
    });

    testWidgets('AmTitleRow explicit: true 直接显示徽标', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AmTitleRow(
              title: '晴天',
              artist: '周杰伦',
              dark: true,
              tracking: 0,
              liked: false,
              explicit: true,
              onLike: () {},
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey<String>('am-explicit-badge')),
        findsOneWidget,
      );
    });
  });

  group('相对拖动与变速', () {
    testWidgets('垂直拉开进度条显示速度胶囊，松手收起', (tester) async {
      await pumpPage(tester, title: '晴天');
      final scrub = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_Scrubber',
      );
      final center = tester.getCenter(scrub);
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 150));

      // 按住后横向拖一点：常速下不显示胶囊
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('am-scrub-speed-pill')), findsNothing);

      // 向下拉开超过 36dp → 半速
      await gesture.moveBy(const Offset(0, 50));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('am-scrub-speed-pill')), findsOneWidget);
      expect(find.text('半速拖动'), findsOneWidget);

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey<String>('am-scrub-speed-pill')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('按下进度条不突然跳到落点', (tester) async {
      await pumpPage(tester, title: '晴天');
      final scrub = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_Scrubber',
      );
      final rect = tester.getRect(scrub);
      // 在轨道 20% 处按下，但 _dragFrac 从 widget.fraction(0) 起，不改状态。
      final gesture = await tester.startGesture(
        Offset(rect.left + rect.width * 0.2, rect.center.dy),
      );
      await tester.pump(const Duration(milliseconds: 150));
      // 时间仍是 0:00，没有在按下瞬间跳到 20%。
      expect(find.text('0:00'), findsOneWidget);
      await gesture.up();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });
  });

  group('音量档位', () {
    testWidgets('右端可见声波弧随音量切换', (tester) async {
      await pumpPage(tester, title: '晴天');
      // 默认无桥时 _s.volume=1.0 → 高档（3 道弧全亮）
      final arcs = find.byKey(const ValueKey<String>('am-volume-wave-arcs'));
      expect(arcs, findsOneWidget);
      final painter = tester.widget<CustomPaint>(arcs).painter! as dynamic;
      expect(painter.tier, volumeWaveTier(1.0));
      expect(volumeWaveTier(1.0), 3);
    });
  });

  group('封面弹簧', () {
    testWidgets('暂停/恢复缩放精确落到 0.88 / 1.0', (tester) async {
      state.markPlaying(false);
      await pumpPage(tester, title: '晴天');
      await tester.pump(const Duration(milliseconds: 900));
      // 契约端点仍在 TweenAnimationBuilder 上
      final ends = tester
          .widgetList<TweenAnimationBuilder<double>>(
            find.byType(TweenAnimationBuilder<double>),
          )
          .map((w) => w.tween.end)
          .toList();
      expect(ends, contains(NowPlaying.artworkScalePaused));

      state.markPlaying(true);
      await tester.pump(const Duration(milliseconds: 900));
      final ends2 = tester
          .widgetList<TweenAnimationBuilder<double>>(
            find.byType(TweenAnimationBuilder<double>),
          )
          .map((w) => w.tween.end)
          .toList();
      expect(ends2, contains(1.0));
    });

    testWidgets('reduced motion 下不悬挂动画', (tester) async {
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
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(Motion.reduced(tester.element(find.byType(NowPlaying))), isTrue);
    });
  });
}
