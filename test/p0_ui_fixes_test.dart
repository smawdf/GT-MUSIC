/// Task 30：P0 界面实锤 Bug 一次清零。
///
/// 覆盖 9 组修复里的可单测面：HUD 动画方向、音乐库双编辑键、桌面小组件
/// 强调色、底部留白、播放页待播/音量/全出血 drift、歌曲来源、Replay
/// 浅色头卡、已下载随机播放。
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/downloaded_library.dart';
import 'package:gt_listen/home_widget_bridge.dart';
import 'package:gt_listen/listening_stats.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/system_volume.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/downloaded_library_page.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:gt_listen/ui/replay_page.dart';
import 'package:gt_listen/ui/shelf.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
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

class _FakeVolumeBackend implements SystemVolumeBackend {
  _FakeVolumeBackend(this.initial);

  double initial;

  @override
  Future<double?> read() async => initial;

  @override
  Future<bool> write(double volume) async {
    initial = volume;
    return true;
  }

  @override
  Stream<double> watch() => const Stream<double>.empty();
}

Widget _glassWrap(Widget child) {
  return LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(home: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
    toastIcon.value = null;
  });

  group('HUD 动画方向', () {
    testWidgets('可见时 AnimatedScale=1、AnimatedSlide=Offset.zero',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Stack(children: <Widget>[ToastLayer()])),
      );
      showToast('已添加到歌单');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));

      final pill = find.byKey(const ValueKey<String>('am-hud-pill'));
      expect(pill, findsOneWidget);
      final slide = tester.widget<AnimatedSlide>(
        find.ancestor(
          of: pill,
          matching: find.byType(AnimatedSlide),
        ).first,
      );
      final scale = tester.widget<AnimatedScale>(
        find.ancestor(
          of: pill,
          matching: find.byType(AnimatedScale),
        ).first,
      );
      expect(slide.offset, Offset.zero);
      expect(scale.scale, 1.0);

      // showToast 用例结尾排空 2100ms 定时器。
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('音乐库编辑按钮', () {
    testWidgets('静止态 library-edit-btn 恰一个、collapsed 不存在', (tester) async {
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _glassWrap(
          ModeScope(
            controller: ModeController(),
            child: Scaffold(
              body: ShelfView(
                state: AppState(),
                palette: CoverPalette.fallback,
                onOpenBook: (id) async {},
                onOpenDiscover: () {},
                onOpenMusicList: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('library-edit-btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('library-edit-btn-collapsed')),
        findsNothing,
      );
    });
  });

  group('桌面小组件强调色', () {
    test('黑色回落到 Apple Music 绯红，对比度足够的颜色原样返回', () {
      expect(homeWidgetAccent(Colors.black), 0xFFFA2D48);
      // 白色与深色底对比度远超 3:1。
      expect(homeWidgetAccent(Colors.white), Colors.white.toARGB32());
      // 绯红自身也保留。
      expect(
        homeWidgetAccent(const Color(0xFFFA2D48)),
        0xFFFA2D48,
      );
    });
  });

  group('底部留白', () {
    testWidgets('measured 已含迷你条，不得再叠加', (tester) async {
      double? inset;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              inset = calculateBottomInset(
                context,
                hasActiveTrack: true,
                measured: 120,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(inset, 134);
    });
  });

  group('NowPlaying 三处', () {
    late AppState state;
    late PlayerService player;

    setUp(() {
      state = AppState();
      state.db['m1'] = _song('m1', '晴天', '周杰伦', 'wy:1');
      state.setBook('m1');
      player = PlayerService(state);
    });

    Future<void> pumpPage(
      WidgetTester tester, {
      SystemVolumeBridge? bridge,
    }) async {
      tester.view.physicalSize = const Size(390, 844) * 3;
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

    testWidgets('打开待播后待播按钮处于选中态', (tester) async {
      await pumpPage(tester);
      final queueBtn = find.bySemanticsLabel('待播清单');
      expect(queueBtn, findsOneWidget);
      expect(
        tester.widget<Semantics>(queueBtn).properties.selected,
        isFalse,
      );
      await tester.tap(queueBtn);
      await tester.pump(const Duration(milliseconds: 350));
      final selected = find.bySemanticsLabel('待播清单');
      expect(selected, findsOneWidget);
      expect(tester.widget<Semantics>(selected).properties.selected, isTrue);
    });

    testWidgets('静音时左喇叭按钮 isRight == false', (tester) async {
      final bridge = SystemVolumeBridge(backend: _FakeVolumeBackend(0));
      addTearDown(bridge.dispose);
      await pumpPage(tester, bridge: bridge);
      // 静音时左侧图标换成 volumeOff，但仍必须是左键（不能因为图标形状
      // 被误判成右侧）——它的中心必须在音量轨道左边。
      final off = find.byIcon(AppIcons.volumeOff);
      expect(off, findsOneWidget);
      final slider = find.byKey(const ValueKey<String>('am-volume-slider'));
      expect(
        tester.getCenter(off).dx,
        lessThan(tester.getCenter(slider).dx),
      );
      // 纯函数契约同步锁定：左侧 nudge 为负、右侧为正。
      expect(volumeSpeakerNudge(1, isRight: false), lessThan(0));
      expect(volumeSpeakerNudge(1, isRight: true), greaterThan(0));
    });

    test('全出血高度纯函数按宽与控制区顶取小值', () {
      const plan = PlayPlan(
        scale: 1,
        hPad: 0,
        side: 300,
        topLimit: 0,
        coverGap: 0,
        controlsHeight: 200,
        controlsScale: 1,
        controlsTop: 300,
        artBottom: 300,
      );
      // 360 宽：wanted=424.8 被控制区顶 356 截住。
      expect(fullBleedArtworkHeight(360, plan), 300 + 56);
      // 极窄控制区时按 wanted 取。
      const tallPlan = PlayPlan(
        scale: 1,
        hPad: 0,
        side: 300,
        topLimit: 0,
        coverGap: 0,
        controlsHeight: 200,
        controlsScale: 1,
        controlsTop: 900,
        artBottom: 900,
      );
      expect(fullBleedArtworkHeight(360, tallPlan), 360 * 1.18);
    });
  });

  group('添加到歌单的歌曲身份', () {
    MusicSong songFor(String rid, {int albumId = 0}) {
      final book = BookAudio(
        id: 'x',
        albumId: albumId,
        title: '歌',
        artist: '歌手',
        total: 1,
        cover: '',
        palette: null,
        episodes: [Episode(index: 1, rid: rid, name: '歌', duration: 200)],
      );
      return songFromPlaying(book, book.episodes.first);
    }

    test('qq / kg / mg 的 source 正确且 id 非 0', () {
      final qq = songFor('qq:abc');
      expect(qq.source, MusicPlatform.qq);
      expect(qq.id, isNonZero);
      expect(qq.rid, 'qq:abc');

      final kg = songFor('kg:h:a');
      expect(kg.source, MusicPlatform.kugou);
      expect(kg.id, isNonZero);
      expect(kg.rid, 'kg:h:a');

      final mg = songFor('mg:c:p');
      expect(mg.source, MusicPlatform.migu);
      expect(mg.id, isNonZero);
      expect(mg.rid, 'mg:c:p');
    });

    test('无有效尾段时用 rid.hashCode 兜底，albumId 优先', () {
      final hashed = songFor('qq:abc');
      expect(hashed.id, 'qq:abc'.hashCode & 0x7fffffff);
      final album = songFor('qq:abc', albumId: 42);
      expect(album.id, 42);
    });
  });

  group('Replay 浅色头卡', () {
    testWidgets('浅色模式下头卡文字为白色', (tester) async {
      final store = ListeningStatsStore();
      await store.recordPlay(
        bookId: 'w:1',
        title: '歌',
        artist: '歌手',
        cover: '',
        seconds: 300,
      );
      final state = AppState();
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _glassWrap(
          ReplayPage(
            state: state,
            store: store,
            onClose: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      final timeText = find.text('你的总聆听时长');
      expect(timeText, findsOneWidget);
      final text = tester.widget<Text>(timeText);
      // 副标亮到 85% 白：70% 白压在浅色头卡的亮端 stop 上达不到 WCAG AA。
      expect(text.style?.color, const Color(0xD9FFFFFF));
    });
  });

  group('已下载随机播放', () {
    DownloadedEntry entry(String id) => DownloadedEntry(
      bookId: 'b$id',
      rid: 'r$id',
      title: '曲$id',
      downloadedAtMs: 1,
      isMusic: true,
    );

    test('固定种子打乱顺序且全部条目入队', () {
      final original = List.generate(8, (i) => entry('$i'));
      final shuffled = shuffledEntries(original, random: Random(42));
      expect(shuffled, hasLength(original.length));
      expect(
        shuffled.map((e) => e.key).toSet(),
        original.map((e) => e.key).toSet(),
      );
      expect(
        shuffled.map((e) => e.key).toList(),
        isNot(original.map((e) => e.key).toList()),
      );
      // 原列表不被改动。
      expect(original.first.key, 'b0|r0');
    });
  });
}
