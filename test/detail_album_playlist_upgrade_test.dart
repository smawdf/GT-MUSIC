/// Task 53：专辑 / 歌单详情页 Bug 修复与 Apple 动效打磨。
///
/// 纪律：这两页带常驻的封面横移 / 呼吸动画（还有 EqualizerBars），
/// 一律不用 pumpAndSettle，只用有界的 pump(Duration)；
/// showToast 之后结尾 pump(const Duration(seconds: 3)) 消化定时器；
/// 不 dispose 任何 player。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:gt_listen/ui/tint_face.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _longDesc =
    '这张专辑横跨三个厂牌，收录了多位歌手在台北、北京与上海分别录下的曲目；'
    '混音由两位工程师各负责一半，母带送往纽约处理，因此同一张唱片里能听到'
    '两种截然不同的低频质感。当年发行了卡带、CD 与少量黑胶三种载体，'
    '其中黑胶只印了八百张，如今在二手市场上一张难求。';

const _albumPlaylist = MusicPlaylist(
  id: 1901,
  name: 'Partners 拍档',
  source: MusicPlatform.netease,
  kind: 'album',
);

final _albumDetail = AlbumDetail(
  profile: AlbumProfile(
    id: '1901',
    source: MusicPlatform.netease,
    name: 'Partners 拍档',
    artist: '周杰伦',
    desc: _longDesc,
    trackCount: 2,
  ),
  songs: const <MusicSong>[
    MusicSong(
      id: 1,
      name: '刀马旦',
      artist: '周杰伦、李玟',
      seconds: 205,
      source: MusicPlatform.netease,
    ),
    MusicSong(
      id: 2,
      name: '上海一九四三',
      artist: '周杰伦',
      seconds: 224,
      source: MusicPlatform.netease,
    ),
  ],
);

const _playlist = MusicPlaylist(
  id: 9,
  name: '深夜书房',
  trackCount: 2,
  source: MusicPlatform.netease,
  desc: _longDesc,
);

const _playlistWithMore = MusicPlaylist(
  id: 9,
  name: '深夜书房',
  trackCount: 5,
  source: MusicPlatform.netease,
  desc: _longDesc,
);

const _songs = <MusicSong>[
  MusicSong(
    id: 1,
    name: '漠河舞厅',
    artist: '柳爽',
    seconds: 221,
    source: MusicPlatform.netease,
  ),
  MusicSong(
    id: 2,
    name: '起风了',
    artist: '买辣椒也用券',
    seconds: 325,
    source: MusicPlatform.netease,
  ),
];

class _FixedAlbum extends AlbumDetailService {
  _FixedAlbum(this.detail);
  final AlbumDetail detail;

  @override
  Future<AlbumDetail> load(
    MusicPlaylist playlist, {
    bool force = false,
  }) async => detail;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  /// 两帧让 load() 的 Future 落地，再推 60ms 过进场/展开动画的开头。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
  }

  Widget albumHost(
    AppState state, {
    void Function(List<MusicSong>)? download,
  }) => MaterialApp(
    home: AlbumPage(
      playlist: _albumPlaylist,
      state: state,
      onOpenBook: (_) async {},
      onClose: () {},
      service: _FixedAlbum(_albumDetail),
      onDownloadAll: download,
    ),
  );

  Widget playlistHost({
    required AppState state,
    MusicPlaylist playlist = _playlist,
    Future<List<MusicSong>> Function(MusicPlaylist, int)? pageFetcher,
    void Function(List<MusicSong>)? download,
  }) => MaterialApp(
    home: ModeScope(
      controller: ModeController(),
      child: MusicPlaylistPage(
        playlist: playlist,
        state: state,
        onOpenBook: (_) async {},
        onClose: () {},
        fetcher: (_) async => _songs,
        pageFetcher: pageFetcher,
        onDownloadAll: download,
      ),
    ),
  );

  /// 长按行的中心（而不是行尾 ⋯）：验证 IosListRow 自己的 onLongPress
  /// 拿到的是行级 BuildContext，菜单锚点贴在被按的那一行附近。
  Future<Rect> longPressRow(WidgetTester tester, String rowKey) async {
    final row = find.byKey(ValueKey<String>(rowKey));
    expect(row, findsOneWidget);
    final rect = tester.getRect(row);
    await tester.longPress(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return rect;
  }

  Future<void> expectRowAnchoredMenu(WidgetTester tester, Rect rowRect) async {
    expect(
      find.byKey(const ValueKey<String>('ios-context-preview')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('ios-context-menu')),
      findsOneWidget,
    );
    for (final text in <String>['下一首播放', '加入播放队列', '添加到歌单']) {
      expect(find.text(text), findsOneWidget);
    }
    // 预览卡是整叠卡片的顶端：行级锚点下它紧跟被按行 12px（空间不够时
    // 整叠翻到行上方）。若传整页 context，锚点会落在视口中部附近
    // （屏幕 2000 高 → y≈900），预览卡会离曲目行几百像素之外。
    final previewRect = tester.getRect(
      find.byKey(const ValueKey<String>('ios-context-preview')),
    );
    final gapBelow = previewRect.top - rowRect.bottom;
    final gapAbove = rowRect.top - previewRect.bottom;
    final anchored =
        (gapBelow >= -1 && gapBelow <= 40) ||
        (gapAbove >= -1 && gapAbove <= 40);
    expect(
      anchored,
      isTrue,
      reason: '预览卡应贴在被长按的曲目行附近；row=$rowRect preview=$previewRect',
    );
  }

  group('AlbumPage', () {
    testWidgets(
      'album-shuffle 置 shuffle=true 且 index=0；album-play 清掉 shuffle',
      (tester) async {
        final state = AppState();
        await tester.pumpWidget(albumHost(state));
        await settle(tester);

        await tester.tap(find.byKey(const ValueKey('album-shuffle')));
        await tester.pump();
        await tester.pump();

        expect(state.queue.shuffle, isTrue);
        expect(state.queue.length, 2);
        expect(state.queue.index, 0);

        await tester.tap(find.byKey(const ValueKey('album-play')));
        await tester.pump();
        await tester.pump();

        expect(state.queue.shuffle, isFalse);
        expect(state.queue.length, 2);
        expect(state.queue.index, 0);
      },
    );

    testWidgets('单曲专辑随机播放也同步队列，shuffle=true 且 index=0', (tester) async {
      final state = AppState();
      final oneSong = AlbumDetail(
        profile: _albumDetail.profile.copyWith(trackCount: 1, desc: ''),
        songs: _albumDetail.songs.sublist(0, 1),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AlbumPage(
            playlist: _albumPlaylist,
            state: state,
            onOpenBook: (_) async {},
            onClose: () {},
            service: _FixedAlbum(oneSong),
          ),
        ),
      );
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('album-shuffle')));
      await tester.pump();
      await tester.pump();

      expect(state.queue.length, 1);
      expect(state.queue.index, 0);
      expect(state.queue.shuffle, isTrue);
      expect(
        state.queue.current!.bookId,
        musicBook(_albumDetail.songs.first).id,
      );
    });

    testWidgets('长按曲目行打开 iOS 菜单并锚在行上，「下一首播放」入队', (tester) async {
      final state = AppState();
      await tester.pumpWidget(albumHost(state));
      await settle(tester);

      final rowRect = await longPressRow(tester, 'album-song-row-2');
      await expectRowAnchoredMenu(tester, rowRect);

      expect(state.queue.items, isEmpty);
      await tester.tap(find.text('下一首播放'));
      await tester.pump();

      expect(
        state.queue.items.single.bookId,
        musicBook(_albumDetail.songs[1]).id,
      );
      await tester.pump(const Duration(seconds: 3)); // 消化 toast 定时器
      await tester.pump(const Duration(milliseconds: 300)); // 菜单退场
      expect(
        find.byKey(const ValueKey<String>('ios-context-menu')),
        findsNothing,
      );
    });

    testWidgets('底部留白含常驻底栏实测高度；简介用 AnimatedSize；底色用 TweenAnimationBuilder', (
      tester,
    ) async {
      // MaterialApp 会从 view 重建自己的 MediaQuery，所以要在 view 上塞 padding。
      tester.view.padding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.resetPadding);

      await tester.pumpWidget(albumHost(AppState()));
      await settle(tester);

      final spacer = tester.widget<SliverToBoxAdapter>(
        find.byKey(const ValueKey<String>('album-bottom-spacer')),
      );
      final sized = spacer.child! as SizedBox;
      // 未实测时回退值：安全区 24 + Dock 76 + 呼吸 14 + 额外 24。
      expect(sized.height, 24 + 76 + 14 + 24);

      final animations = tester.widgetList<TweenAnimationBuilder<Color?>>(
        find.byType(TweenAnimationBuilder<Color?>),
      );
      expect(animations, isNotEmpty);
      final tintAnimation = animations.first;
      expect(tintAnimation.duration, const Duration(milliseconds: 420));
      expect(tintAnimation.curve, Curves.easeOutCubic);
      expect(tintAnimation.tween, isA<ColorTween>());
      expect((tintAnimation.tween as ColorTween).end, TintFace.fallback);

      // MORE 展开 / 收起仍走同一棵 AnimatedSize（220ms / easeOutCubic）。
      final more = find.text('MORE');
      expect(more, findsOneWidget);
      await tester.tap(more);
      await tester.pump();
      final expandedAnimations = tester
          .widgetList<AnimatedSize>(find.byType(AnimatedSize))
          .where(
            (a) =>
                a.duration == const Duration(milliseconds: 220) &&
                a.alignment == Alignment.topLeft &&
                a.curve == Curves.easeOutCubic,
          );
      expect(expandedAnimations, isNotEmpty);
      expect(find.text('收起'), findsOneWidget);
      await tester.tap(find.text('收起'));
      await tester.pump(const Duration(milliseconds: 250));
    });
  });

  group('MusicPlaylistPage', () {
    testWidgets(
      'playlist-shuffle 置 shuffle=true 且 index=0；playlist-play 清掉 shuffle',
      (tester) async {
        final state = AppState();
        await tester.pumpWidget(playlistHost(state: state));
        await settle(tester);

        await tester.tap(find.byKey(const ValueKey('playlist-shuffle')));
        await tester.pump();
        await tester.pump();

        expect(state.queue.shuffle, isTrue);
        expect(state.queue.length, 2);
        expect(state.queue.index, 0);

        await tester.tap(find.byKey(const ValueKey('playlist-play')));
        await tester.pump();
        await tester.pump();

        expect(state.queue.shuffle, isFalse);
        expect(state.queue.length, 2);
        expect(state.queue.index, 0);
      },
    );

    testWidgets('长按曲目行打开 iOS 菜单并锚在行上，「下一首播放」入队', (tester) async {
      final state = AppState();
      await tester.pumpWidget(playlistHost(state: state));
      await settle(tester);

      final rowRect = await longPressRow(tester, 'playlist-song-row-2');
      await expectRowAnchoredMenu(tester, rowRect);

      expect(state.queue.items, isEmpty);
      await tester.tap(find.text('下一首播放'));
      await tester.pump();

      expect(state.queue.items.single.bookId, musicBook(_songs[1]).id);
      await tester.pump(const Duration(seconds: 3)); // 消化 toast 定时器
      await tester.pump(const Duration(milliseconds: 300)); // 菜单退场
      expect(
        find.byKey(const ValueKey<String>('ios-context-menu')),
        findsNothing,
      );
    });

    testWidgets('底部留白含常驻底栏实测高度；简介用 AnimatedSize；底色用 TweenAnimationBuilder', (
      tester,
    ) async {
      tester.view.padding = const FakeViewPadding(bottom: 20);
      addTearDown(tester.view.resetPadding);

      await tester.pumpWidget(playlistHost(state: AppState()));
      await settle(tester);

      final spacer = tester.widget<SliverToBoxAdapter>(
        find.byKey(const ValueKey<String>('playlist-bottom-spacer')),
      );
      final sized = spacer.child! as SizedBox;
      expect(sized.height, 20 + 76 + 14 + 24);

      final animations = tester.widgetList<TweenAnimationBuilder<Color?>>(
        find.byType(TweenAnimationBuilder<Color?>),
      );
      expect(animations, isNotEmpty);
      expect(animations.first.duration, const Duration(milliseconds: 420));
      expect(animations.first.curve, Curves.easeOutCubic);
      expect((animations.first.tween as ColorTween).end, TintFace.fallback);

      expect(find.text('MORE'), findsOneWidget);
      await tester.tap(find.text('MORE'));
      await tester.pump();
      final expandedAnimations = tester
          .widgetList<AnimatedSize>(find.byType(AnimatedSize))
          .where(
            (a) =>
                a.duration == const Duration(milliseconds: 220) &&
                a.alignment == Alignment.topCenter &&
                a.curve == Curves.easeOutCubic,
          );
      expect(expandedAnimations, isNotEmpty);
      expect(find.text('收起'), findsOneWidget);
      await tester.tap(find.text('收起'));
      await tester.pump(const Duration(milliseconds: 250));
    });

    testWidgets(
      '加载更多显示 CupertinoActivityIndicator，不留 CircularProgressIndicator',
      (tester) async {
        final gate = Completer<List<MusicSong>>();
        await tester.pumpWidget(
          playlistHost(
            state: AppState(),
            // trackCount 比已载入的首页多，才有「加载更多」；blocked future
            // 让 _moreBusy 停在 true，转圈稳定可见。
            playlist: _playlistWithMore,
            pageFetcher: (_, _) => gate.future,
          ),
        );
        await settle(tester);

        expect(find.text('加载更多'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        await tester.tap(find.text('加载更多'));
        await tester.pump();

        expect(find.text('正在取…'), findsOneWidget);
        expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        gate.complete(const <MusicSong>[]);
        await tester.pump();
        await tester.pump();
        expect(find.byType(CupertinoActivityIndicator), findsNothing);
      },
    );
  });
}
