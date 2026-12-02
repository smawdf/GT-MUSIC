import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/now_playing.dart';

/// 多回目书（B 站分 P / 有声书）在音乐播放页要显示「第几集 · 共几集」，
/// 并给一个「选集」入口直接跳段 —— 不再只能靠「下一首」一个个挪。
BookAudio _multi() => BookAudio(
  id: 'vX',
  albumId: 1,
  title: '视频',
  artist: 'UP主',
  total: 3,
  cover: '',
  palette: null,
  episodes: const <Episode>[
    Episode(index: 1, rid: 'bili:BV1xx411c7mD:101', name: '第一段', duration: 900),
    Episode(index: 2, rid: 'bili:BV1xx411c7mD:102', name: '第二段', duration: 900),
    Episode(index: 3, rid: 'bili:BV1xx411c7mD:103', name: '第三段', duration: 900),
  ],
);

void main() {
  testWidgets('多回目播放页：副标报集数，选集入口在待播清单里', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.db['vX'] = _multi();
    state.setBook('vX', ep: 2);
    final player = PlayerService(state);

    var openedEpisodes = false;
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
            onOpenEpisodes: () => openedEpisodes = true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 320));

    // 副标带「第 2 集 · 共 3 集」，用户知道停在整条视频的第几段、共几段。
    expect(find.textContaining('第 2 集 · 共 3 集'), findsOneWidget);
    // 底部动作条与听歌一致（歌词 / 模式 / 待播），不再多出一颗「选集」——
    // 同一个页面在两种内容下必须长得一样。
    expect(find.byIcon(AppIcons.listBulleted), findsNothing);

    // 选集入口挪到待播清单的标题行：列表本身就是整本回目，这里补的是
    // 下载整本 / 已缓存 / 正倒序这些能力。
    await tester.tap(find.byIcon(AppIcons.queue));
    await tester.pumpAndSettle();
    expect(find.byIcon(AppIcons.listBulleted), findsOneWidget);
    await tester.tap(find.byIcon(AppIcons.listBulleted));
    await tester.pump();
    expect(openedEpisodes, isTrue);

    // 收尾：卸载以释放 Marquee 等可能启动的 ticker。
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('单集歌曲：不出现「选集」按钮', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.db['w1'] = BookAudio(
      id: 'w1',
      albumId: 1,
      title: '晴天',
      artist: '周杰伦',
      total: 1,
      cover: '',
      palette: null,
      episodes: const <Episode>[
        Episode(index: 1, rid: 'wy:1', name: '晴天', duration: 215),
      ],
    );
    state.setBook('w1');
    final player = PlayerService(state);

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
            onOpenEpisodes: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 320));

    expect(find.byIcon(AppIcons.listBulleted), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
