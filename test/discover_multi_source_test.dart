import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/discover.dart';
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
}
