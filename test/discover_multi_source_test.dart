import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/discover.dart';
import 'package:gt_listen/ui/snap_row.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

MusicPlaylist _pl(
  int id,
  String name,
  MusicPlatform p, {
  String kind = 'playlist',
}) => MusicPlaylist(
  id: id,
  name: name,
  cover: '',
  source: p,
  kind: kind,
  playCount: 12345,
);

/// 一家一份最小可渲染内容：一张歌单 + 一个榜单。
MusicFeed _feed(MusicPlatform p) => MusicFeed(
  platform: p,
  playlists: <MusicPlaylist>[_pl(11, '${p.label}歌单A', p)],
  toplists: <MusicPlaylist>[_pl(12, '${p.label}榜A', p, kind: 'toplist')],
);

Future<void> _pump(
  WidgetTester tester,
  AppState state,
  Map<MusicPlatform, MusicFeed> feeds,
) async {
  await tester.pumpWidget(
    LiquidGlassWidgets.wrap(
      theme: const GlassThemeData(
        light: GlassThemeVariant.minimal,
        dark: GlassThemeVariant.minimal,
      ),
      child: ModeScope(
        controller: ModeController(),
        child: MaterialApp(
          home: Scaffold(
            body: DiscoverView(
              state: state,
              palette: CoverPalette.fallback,
              onOpenBook: (String id) async {},
              onOpenLibrary: () {},
              debugMusicFeeds: feeds,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('发现页三家全开：按来源顺序各出一段，标题带平台名', (tester) async {
    final AppState state = AppState();
    await tester.runAsync(state.load);

    await _pump(tester, state, <MusicPlatform, MusicFeed>{
      MusicPlatform.netease: _feed(MusicPlatform.netease),
      MusicPlatform.qq: _feed(MusicPlatform.qq),
      MusicPlatform.kugou: _feed(MusicPlatform.kugou),
    });

    // 第一家（网易云）在首屏：先有分类胶囊，再有带后缀的歌单段。
    expect(find.text('热门歌单 · 网易云'), findsOneWidget);
    expect(find.text('网易云歌单A'), findsWidgets);

    // 后面两家在首屏外，逐段滚过去断言 —— 也证明顺序是网易云→QQ→酷狗。
    for (final String label in <String>['QQ音乐', '酷狗']) {
      await tester.scrollUntilVisible(
        find.text('榜单 · $label'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('热门歌单 · $label'), findsWidgets);
      expect(find.text('榜单 · $label'), findsOneWidget);
    }
  });

  testWidgets('只开一家时不加平台后缀：没有平台化的段标题，榜单就是「榜单」', (tester) async {
    final AppState state = AppState();
    await tester.runAsync(state.load);

    await _pump(tester, state, <MusicPlatform, MusicFeed>{
      MusicPlatform.netease: _feed(MusicPlatform.netease),
    });

    // 单家不插「热门歌单」段标题（满宽主推卡自己说明是什么），也不带平台后缀。
    expect(find.textContaining('热门歌单'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('榜单'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('榜单'), findsOneWidget);
    // 单家不该出现任何「段标题 · 平台」的平台后缀标题。
    // （顶部的来源药丸自带「首选平台 · N源」的口径，不在此列 —— 见
    // MusicSources.chipLabel；这里只看段标题。）
    for (final p in MusicPlatform.values) {
      expect(find.textContaining(' · ${p.label}'), findsNothing);
    }
  });

  testWidgets('空歌单平台不渲染孤立的「热门歌单 · 平台」标题', (tester) async {
    final AppState state = AppState();
    await tester.runAsync(state.load);

    await _pump(tester, state, <MusicPlatform, MusicFeed>{
      MusicPlatform.netease: _feed(MusicPlatform.netease),
      MusicPlatform.qq: MusicFeed(
        platform: MusicPlatform.qq,
        playlists: const <MusicPlaylist>[],
        toplists: <MusicPlaylist>[
          _pl(21, 'QQ飙升榜', MusicPlatform.qq, kind: 'toplist'),
        ],
      ),
    });

    expect(find.text('热门歌单 · 网易云'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('榜单 · QQ音乐'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('榜单 · QQ音乐'), findsOneWidget);
    expect(find.text('热门歌单 · QQ音乐'), findsNothing);
  });

  testWidgets('多平台编辑精选显示平台标而非 QQ 播放量 tag，热门歌单走横滑 SnapRow', (
    tester,
  ) async {
    final AppState state = AppState();
    await tester.runAsync(state.load);

    await _pump(tester, state, <MusicPlatform, MusicFeed>{
      MusicPlatform.qq: const MusicFeed(
        platform: MusicPlatform.qq,
        playlists: <MusicPlaylist>[
          MusicPlaylist(
            id: 1,
            name: 'QQ主打歌单',
            source: MusicPlatform.qq,
            tag: '12.3 万播放',
            playCount: 123456,
            trackCount: 42,
          ),
          MusicPlaylist(
            id: 2,
            name: 'QQ歌单二号',
            source: MusicPlatform.qq,
            tag: '8.8 万播放',
            playCount: 88000,
            trackCount: 30,
          ),
        ],
      ),
      MusicPlatform.kugou: const MusicFeed(
        platform: MusicPlatform.kugou,
        playlists: <MusicPlaylist>[
          MusicPlaylist(
            id: 3,
            name: '酷狗主打歌单',
            source: MusicPlatform.kugou,
            tag: '酷狗歌单',
            playCount: 52000,
            trackCount: 25,
          ),
          MusicPlaylist(
            id: 4,
            name: '酷狗歌单二号',
            source: MusicPlatform.kugou,
            tag: '酷狗歌单',
            playCount: 31000,
            trackCount: 18,
          ),
        ],
      ),
    });

    // 编辑精选卡左上角标不再被 QQ 的播放量 tag 污染。
    expect(find.text('12.3 万播放'), findsNothing);
    expect(find.text('QQ音乐'), findsWidgets);
    expect(find.text('12.3万 播放'), findsOneWidget);
    expect(find.text('8.8万 播放'), findsOneWidget);
    // 编辑精选 + 热门歌单均使用 SnapRow 横滑排。
    expect(find.byType(SnapRow), findsAtLeastNWidgets(2));
  });

  testWidgets('发现页板块顺序跟随首页来源排序实时重排', (tester) async {
    final AppState state = AppState();
    await tester.runAsync(state.load);
    state.setHomeRecSources(
      enabledIds: const <String>['qq', 'kg', 'wy'],
      orderIds: const <String>['qq', 'kg', 'wy'],
    );
    tester.view.physicalSize = const Size(800, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pump(tester, state, <MusicPlatform, MusicFeed>{
      MusicPlatform.netease: _feed(MusicPlatform.netease),
      MusicPlatform.qq: _feed(MusicPlatform.qq),
      MusicPlatform.kugou: _feed(MusicPlatform.kugou),
    });

    final double qqY = tester.getTopLeft(find.text('热门歌单 · QQ音乐')).dy;
    final double kgY = tester.getTopLeft(find.text('热门歌单 · 酷狗')).dy;
    final double wyY = tester.getTopLeft(find.text('热门歌单 · 网易云')).dy;
    expect(qqY, lessThan(kgY));
    expect(kgY, lessThan(wyY));
  });
}
