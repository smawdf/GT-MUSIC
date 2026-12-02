import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/system_volume.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

BookAudio _song(String id, String title, String artist, String rid) =>
    BookAudio(
      id: id,
      albumId: 1,
      title: title,
      artist: artist,
      total: 1,
      cover: '',
      palette: null,
      episodes: [Episode(index: 1, rid: rid, name: title, duration: 215)],
    );

class _MemoryVolumeBackend implements SystemVolumeBackend {
  _MemoryVolumeBackend(this.initial);

  double initial;
  final StreamController<double> _changes =
      StreamController<double>.broadcast();

  @override
  Future<double?> read() async => initial;

  @override
  Future<bool> write(double volume) async {
    initial = volume;
    return true;
  }

  @override
  Stream<double> watch() => _changes.stream;
}

void main() {
  group('inferToastIcon', () {
    test('高频反馈文案映射到语义图标（取消收藏优先于收藏）', () {
      expect(inferToastIcon('已取消收藏'), AppIcons.favorite);
      expect(inferToastIcon('已收藏'), AppIcons.favoriteFilled);
      expect(inferToastIcon('已添加到下一首播放'), AppIcons.play);
      expect(inferToastIcon('已添加到歌单'), AppIcons.playlistAdd);
      expect(inferToastIcon('已加入播放队列'), AppIcons.playlistAdd);
      expect(inferToastIcon('已置顶'), AppIcons.pinFilled);
      expect(inferToastIcon('已复制歌词'), AppIcons.copy);
      expect(inferToastIcon('开始下载'), AppIcons.download);
      expect(inferToastIcon('已移除'), AppIcons.delete);
      expect(inferToastIcon('已删除'), AppIcons.delete);
      expect(inferToastIcon('定时关闭已开启'), AppIcons.sleep);
      expect(inferToastIcon('普通提示'), isNull);
    });
  });

  group('纯函数曲线', () {
    test('favoriteStarPopScale 两端为 1，峰值 > 1.2', () {
      expect(favoriteStarPopScale(0), 1.0);
      expect(favoriteStarPopScale(1), 1.0);
      final peak = List<double>.generate(
        101,
        (i) => favoriteStarPopScale(i / 100),
      ).reduce((a, b) => a > b ? a : b);
      expect(peak, greaterThan(1.2));
      expect(favoriteStarPopScale(-1), 1.0, reason: '越界值夹到 0');
      expect(favoriteStarPopScale(2), 1.0, reason: '越界值夹到 1');
    });

    test('volumeSpeakerNudge 左右对称、随按压线性外推', () {
      expect(volumeSpeakerNudge(0, isRight: false), 0);
      expect(volumeSpeakerNudge(0, isRight: true), 0);
      expect(volumeSpeakerNudge(1, isRight: false), -3.5);
      expect(volumeSpeakerNudge(1, isRight: true), 3.5);
      expect(volumeSpeakerNudge(0.5, isRight: false), -1.75);
      expect(volumeSpeakerNudge(0.5, isRight: true), 1.75);
      expect(
        volumeSpeakerNudge(2, isRight: true),
        3.5,
        reason: '按压值夹到 1',
      );
      expect(volumeSpeakerNudge(-1, isRight: false), 0);
    });
  });

  group('ToastLayer', () {
    testWidgets('顶部胶囊渲染推断图标与文案，2.1s 后淡出归空', (tester) async {
      // 不借用上一篇用例的全局 notifier：断言的是推断结果与 HUD 渲染。
      toastMsg.value = '';
      toastIcon.value = null;
      addTearDown(() {
        toastMsg.value = '';
        toastIcon.value = null;
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: Stack(children: <Widget>[ToastLayer()]),
        ),
      );
      // 空文案时胶囊不在树上，shown 为空 —— 不会画出空壳。
      expect(find.byKey(const ValueKey<String>('am-hud-pill')), findsNothing);

      showToast('已添加到歌单');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(find.text('已添加到歌单'), findsOneWidget);
      expect(find.byIcon(AppIcons.playlistAdd), findsOneWidget);
      expect(toastMsg.value, '已添加到歌单');
      expect(find.byKey(const ValueKey<String>('am-hud-pill')), findsOneWidget);
      expect(
        tester.widget<AnimatedOpacity>(
          find.ancestor(
                of: find.byKey(const ValueKey<String>('am-hud-pill')),
                matching: find.byType(AnimatedOpacity),
              )
              .first,
        ).opacity,
        1.0,
      );

      // 2100ms 定时器到点：文案清空，动画走完 opacity 归 0。
      await tester.pump(const Duration(milliseconds: 2000));
      await tester.pump(const Duration(milliseconds: 160));
      expect(toastMsg.value, isEmpty);
      expect(
        tester.widget<AnimatedOpacity>(
          find.ancestor(
                of: find.byKey(const ValueKey<String>('am-hud-pill')),
                matching: find.byType(AnimatedOpacity),
              )
              .first,
        ).opacity,
        0.0,
      );
      // _shown 保留最后一条文案供淡出用，正文会随 AnimatedOpacity 一起消失。
      expect(
        tester.widget<AnimatedOpacity>(
          find.byType(AnimatedOpacity).first,
        ).opacity,
        0.0,
      );
      // 排空定时器，避免 teardown 报 Timer still pending。
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('NowPlaying 集成', () {
    late AppState state;
    late PlayerService player;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      state = AppState();
      state.db['m1'] = _song('m1', '晴天', '周杰伦', 'kw:1');
      state.setBook('m1');
      player = PlayerService(state);
    });

    Future<void> pumpPage(
      WidgetTester tester, {
      SystemVolumeBridge? bridge,
      Size size = const Size(360, 640),
    }) async {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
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
              volumeBridge: bridge,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 320));
    }

    testWidgets('点星标弹跳并切到实心星，pumpAndSettle 干净收尾', (tester) async {
      toastMsg.value = '';
      toastIcon.value = null;
      await pumpPage(tester);
      final star = find.byKey(const ValueKey<String>('am-favorite-star-btn'));
      expect(star, findsOneWidget);
      expect(find.byIcon(AppIcons.favorite), findsOneWidget);

      await tester.tap(star);
      await tester.pump();
      expect(state.isFaved('m1'), isTrue);
      expect(find.byIcon(AppIcons.favoriteFilled), findsOneWidget);
      // 弹跳 340ms 自然跑完；不得留下 ticker / timer。
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(toastMsg.value, isEmpty, reason: '星标反馈不弹 toast');
    });

    testWidgets('按下音量条两侧喇叭外推，360×640 零溢出', (tester) async {
      final backend = _MemoryVolumeBackend(0.5);
      final bridge = SystemVolumeBridge(backend: backend);
      addTearDown(bridge.dispose);
      await pumpPage(tester, bridge: bridge);

      final slider = find.byKey(const ValueKey<String>('am-volume-slider'));
      final speakers = find.byKey(
        const ValueKey<String>('am-volume-speaker-icon'),
      );
      expect(slider, findsOneWidget);
      expect(speakers, findsNWidgets(2));

      // 外推值由 _VolumeStepButton 的 Transform.translate 驱动：
      // 从 speaker Icon 向外所有 Transform 中取第一个非零 x 位移。
      double dxOf(int index) => tester
          .widgetList<Transform>(
            find.ancestor(
              of: speakers.at(index),
              matching: find.byType(Transform),
            ),
          )
          .map((w) => w.transform.getTranslation().x)
          .firstWhere((x) => x != 0, orElse: () => 0);

      expect(dxOf(0), closeTo(0, 0.001));
      expect(dxOf(1), closeTo(0, 0.001));

      // 按住轨道：Locator 的 Listener 在深色条上，必须点在真实绘制的条上。
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 300));
      // spring 跑起来后父层把 press 喂给 _VolumeStepButton 的外推层。
      expect(dxOf(0), lessThan(-2.0));
      expect(dxOf(1), greaterThan(2.0));
      expect(dxOf(0), closeTo(-dxOf(1), 0.01));

      await gesture.up();
      await tester.pump();
      expect(tester.takeException(), isNull);
      final box = tester.getRect(find.byType(NowPlaying));
      expect(box.width, 360);
    });
  });
}
