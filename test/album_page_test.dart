import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _playlist = MusicPlaylist(
  id: 1901,
  name: 'Partners 拍档',
  cover: '',
  source: MusicPlatform.netease,
  kind: 'album',
);

const _detail = AlbumDetail(
  profile: AlbumProfile(
    id: '1901',
    source: MusicPlatform.netease,
    name: 'Partners 拍档',
    artist: '周杰伦',
    cover: '',
    date: '2002.04.26',
    trackCount: 2,
    desc:
        '「拍档」精选辑跨厂牌收录新力音乐李玟的「刀马旦」，同时收进维京音乐萧亚轩的「明天」'
        '与 EMI 张宇的「雨一直下」，三家用同一张合辑打通版权，是 2001 年华语市场少见的'
        '一次跨厂牌合作。专辑在台北、北京、上海三地分别录音，混音由王力宏与钟兴民各自负责'
        '一半曲目，母带送往纽约 Sterling Sound 处理，因此同一张唱片里能听到两种截然不同的'
        '低频质感。当年发行了卡带、CD 与少量的黑胶三种载体，黑胶只印了八百张，如今在二手'
        '市场上一张难求。',
  ),
  songs: <MusicSong>[
    MusicSong(
      id: 1,
      name: '刀马旦',
      artist: '周杰伦、李玟',
      album: 'Partners 拍档',
      seconds: 205,
    ),
    MusicSong(
      id: 2,
      name: '上海一九四三',
      artist: '周杰伦',
      album: 'Partners 拍档',
      seconds: 224,
    ),
  ],
);

class _Fixed extends AlbumDetailService {
  _Fixed(this.detail);
  final AlbumDetail detail;
  int loads = 0;
  @override
  Future<AlbumDetail> load(MusicPlaylist playlist, {bool force = false}) async {
    loads++;
    return detail;
  }
}

Widget _host({
  required AppState state,
  required List<String> played,
  AlbumDetailService? service,
  void Function(List<MusicSong> songs)? onDownloadAll,
  Future<String> Function(int albumId, bool subscribe)? onAccountFavorite,
}) {
  return MaterialApp(
    home: AlbumPage(
      playlist: _playlist,
      state: state,
      onOpenBook: (id) async => played.add(id),
      onClose: () {},
      service: service ?? _Fixed(_detail),
      onDownloadAll: onDownloadAll,
      onAccountFavorite: onAccountFavorite,
    ),
  );
}

void main() {
  // 版式换成了 Apple 那种满宽大卡：首屏比旧版高得多，默认 800x600 的测试
  // 视口装不下曲目行，点不中。统一放大到 900x2000。
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(900, 2000);
    view.devicePixelRatio = 1.0;
    addTearDown(view.reset);
  });

  testWidgets('封面、名字、档案行、简介与曲目都照数据渲染', (tester) async {
    await tester.pumpWidget(_host(state: AppState(), played: []));
    await tester.pump();

    expect(find.text('Partners 拍档'), findsWidgets);
    expect(find.text('周杰伦 · 网易云'), findsOneWidget);
    expect(find.text('2002.04.26 · 2 首'), findsOneWidget);
    expect(find.textContaining('刀马旦'), findsWidgets);
    expect(find.text('歌曲 2'), findsOneWidget);
    expect(find.text('上海一九四三'), findsOneWidget);
    expect(find.byKey(const ValueKey('album-play')), findsOneWidget);
    expect(find.byKey(const ValueKey('album-shuffle')), findsOneWidget);
    expect(find.byKey(const ValueKey('album-favorite')), findsOneWidget);
  });

  testWidgets('点播放：整张专辑入队，指针落在第一首', (tester) async {
    final state = AppState();
    final played = <String>[];
    await tester.pumpWidget(_host(state: state, played: played));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('album-play')));
    await tester.pump();
    await tester.pump();

    expect(played.length, 1);
    expect(state.queue.length, 2);
    expect(state.queue.index, 0);
  });

  testWidgets('随机播放：整张入队但顺序被打乱，指针在 0', (tester) async {
    final state = AppState();
    final played = <String>[];
    await tester.pumpWidget(_host(state: state, played: played));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('album-shuffle')));
    await tester.pump();
    await tester.pump();

    expect(played.length, 1);
    expect(state.queue.length, 2);
    expect(state.queue.index, 0);
  });

  testWidgets('下载全部把整张曲目交给宿主；一次收藏同时写本机与网易云账号', (tester) async {
    final downloaded = <List<MusicSong>>[];
    final asked = <String>[];
    await tester.pumpWidget(
      _host(
        state: AppState(),
        played: [],
        onDownloadAll: downloaded.add,
        onAccountFavorite: (id, subscribe) async {
          asked.add('$id:$subscribe');
          return '已收藏到网易云账号';
        },
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('album-download')));
    await tester.pump();
    expect(downloaded.single.length, 2);

    // 只剩一枚「收藏到音乐库」：按一下本地 + 账号一起写。
    expect(find.text('收藏到网易云'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('album-favorite')));
    await tester.pump();
    await tester.pump();
    expect(asked, <String>['1901:true']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('library.v1'), isNotNull);
    expect(find.byIcon(AppIcons.heartFilled), findsOneWidget);
    // 提示走全局 toastMsg（页面自己不带 ToastLayer）。
    expect(toastMsg.value, '已收藏到音乐库 · 已同步网易云');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('没登录网易云时只落本机，提示里说清楚', (tester) async {
    await tester.pumpWidget(
      _host(
        state: AppState(),
        played: [],
        onAccountFavorite: (id, subscribe) async => '先在设置 → 账号 登录网易云',
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('album-favorite')));
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(AppIcons.heartFilled), findsOneWidget);
    expect(toastMsg.value, '已收藏到音乐库 · 未登录网易云，只存本机');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('收藏到音乐库：点亮并落盘，刷新会再取一次', (tester) async {
    final service = _Fixed(_detail);
    await tester.pumpWidget(
      _host(state: AppState(), played: [], service: service),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('album-favorite')));
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(AppIcons.heartFilled), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList('library.v1');
    expect(raw, isNotNull);
    final map = jsonDecode(raw!.single) as Map<String, dynamic>;
    expect(map['kind'], 'album');
    expect(map['source'], 'wy');
    expect(map['id'], '1901');
    expect(map['name'], 'Partners 拍档');

    final before = service.loads;
    await tester.tap(find.byKey(const ValueKey('album-refresh')));
    await tester.pump();
    await tester.pump();
    expect(service.loads, before + 1);
  });

  testWidgets('简介默认收两行，点 MORE 展开、再点收起', (tester) async {
    final state = AppState();
    await tester.pumpWidget(_host(state: state, played: <String>[]));
    await tester.pump();

    expect(find.text('MORE'), findsOneWidget);
    await tester.tap(find.text('MORE'));
    await tester.pump();
    expect(find.text('收起'), findsOneWidget);
  });

  testWidgets('行尾 ⋯ 里「下一首播放」把这首排到当前项后面', (tester) async {
    final state = AppState();
    await tester.pumpWidget(_host(state: state, played: <String>[]));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('album-song-menu-2')));
    // 详情页现在带常驻的环境动效（封面横移 + 色面呼吸），永远有下一帧，
    // pumpAndSettle 会直接超时；弹层动画按固定时长推两帧就够。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('下一首播放'), findsOneWidget);
    expect(find.text('加入播放队列'), findsOneWidget);
    expect(
      find.text('下载这首歌'),
      findsNothing,
      reason: '宿主没给 onDownloadAll 就不该出现',
    );

    await tester.tap(find.text('下一首播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(state.queue.length, 1);
    expect(state.queue.current!.bookId, musicBook(_detail.songs[1]).id);
    // toast 挂 2.1s 计时器，收尾前让它走完。
    await tester.pump(const Duration(seconds: 3));
  });
}
