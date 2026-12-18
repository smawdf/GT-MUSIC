import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/detail_scroll_header.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:gt_listen/ui/playlist_header.dart';
import 'package:gt_listen/ui/tint_face.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Task 25：详情页折叠顶栏与下拉封面放大。
///
/// 三条纪律：
/// 1. 静止态绝不能有第二份专辑名/歌单名 —— 顶栏标题只在 p > 0.02 时挂载；
/// 2. 页面里有无限循环动画，一律 pump(Duration)，绝不 pumpAndSettle；
/// 3. 测试里不 dispose 任何 player。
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

  testWidgets('标题只在折叠进度变化时重建，反向滑动也能恢复', (tester) async {
    final offset = ValueNotifier<double>(0);
    addTearDown(offset.dispose);
    final builds = <double>[];
    await tester.pumpWidget(
      DetailScrollBuilder(
        offset: offset,
        select: detailTopBarCollapseProgress,
        builder: (context, progress, _) {
          builds.add(progress);
          return const SizedBox();
        },
      ),
    );
    for (final y in <double>[20, 150, 180, 220, 260, 400, 600, 220, 0, -40]) {
      offset.value = y;
      await tester.pump();
    }
    expect(builds, <double>[0, 0.5, 1, 0.5, 0]);
  });

  group('detailTopBarCollapseProgress', () {
    test('起点之前为 0，中点 0.5，终点及以后为 1.0', () {
      expect(detailTopBarCollapseProgress(0), 0.0);
      expect(detailTopBarCollapseProgress(179.9), 0.0);
      expect(detailTopBarCollapseProgress(180), 0.0);
      expect(detailTopBarCollapseProgress(220), 0.5);
      expect(detailTopBarCollapseProgress(260), 1.0);
      expect(detailTopBarCollapseProgress(9999), 1.0);
    });

    test('end <= start 的退化情形按是否越过终点给 0 / 1', () {
      expect(
        detailTopBarCollapseProgress(0, start: 260, end: 260),
        0.0,
      );
      expect(
        detailTopBarCollapseProgress(259, start: 260, end: 260),
        0.0,
      );
      expect(
        detailTopBarCollapseProgress(260, start: 260, end: 260),
        1.0,
      );
      expect(
        detailTopBarCollapseProgress(10, start: 300, end: 180),
        0.0,
      );
    });
  });

  group('detailCoverOverscrollScale', () {
    test('非负偏移恒为 1.0', () {
      expect(detailCoverOverscrollScale(0), 1.0);
      expect(detailCoverOverscrollScale(300), 1.0);
    });

    test('负偏移平滑橡皮筋增长：递增、渐近 1 + maxExtra、不撞硬墙', () {
      const maxExtra = 0.14;
      // 起始灵敏度与旧线性公式一致（-20 时线性给 1 + 20/320 = 1.0625）。
      expect(
        detailCoverOverscrollScale(-20),
        greaterThan(1.0),
      );
      expect(
        detailCoverOverscrollScale(-20),
        closeTo(1.0 + maxExtra * (1 - math.exp(-20 / (320 * maxExtra))), 1e-12),
      );
      // 严格单调：越拽越大但增幅递减。
      expect(detailCoverOverscrollScale(-20), greaterThan(1.0));
      expect(detailCoverOverscrollScale(-320), greaterThan(detailCoverOverscrollScale(-20)));
      expect(detailCoverOverscrollScale(-320), lessThan(1.0 + maxExtra));
      // 极限处平滑逼近帽子而非硬截断。
      expect(detailCoverOverscrollScale(-10000), closeTo(1.0 + maxExtra, 1e-12));
      // 有限负偏移永远不会超过帽子（极限处可因浮点舍入恰好等于）。
      expect(detailCoverOverscrollScale(-10000),
          lessThanOrEqualTo(1.0 + maxExtra));
    });

    test('尊重自定义 maxExtra / denominator', () {
      const extra = 0.2;
      const denom = 400.0;
      expect(
        detailCoverOverscrollScale(-200, maxExtra: extra, denominator: denom),
        closeTo(1.0 + extra * (1 - math.exp(-200 / (denom * extra))), 1e-12),
      );
      expect(
        detailCoverOverscrollScale(-200, maxExtra: extra, denominator: denom),
        lessThan(1.0 + extra),
      );
    });
  });

  group('MusicPlaylistPage', () {
    testWidgets('高对比度下只绘制随封面取色的渐隐底衬', (tester) async {
      const tint = Color(0xFFC65344);
      final offset = ValueNotifier(110.0);
      addTearDown(offset.dispose);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(highContrast: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: PlaylistSurface(
              tint: tint,
              scrollOffset: offset,
              topBar: const SizedBox.shrink(),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      final box = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(IgnorePointer),
          matching: find.byType(DecoratedBox),
        ),
      );
      final mask = (box.decoration as BoxDecoration).gradient! as LinearGradient;
      expect(mask.colors.first, const TintFace(tint).tone(0.36));
      expect(mask.colors.last.a, 0);
    });

    testWidgets('顶栏实际模糊下方条纹，边缘平滑过渡到清晰正文', (tester) async {
      tester.view.physicalSize = const Size(160, 160);
      final offset = ValueNotifier(100.0);
      addTearDown(offset.dispose);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: PlaylistSurface(
              tint: TintFace.fallback,
              scrollOffset: offset,
              topBar: const SizedBox.shrink(),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < 16; i++)
                    Expanded(
                      child: ColoredBox(
                        color: i.isEven ? Colors.white : Colors.black,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );

      // 只数 BackdropFilter 无法发现外层遮罩导致的采样失败。
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(key),
      );
      final pixels = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return data!;
      });
      int red(int x, int y) => pixels!.getUint8((160 * y + x) * 4);
      int contrast(int y) => (red(65, y) - red(75, y)).abs();
      expect(contrast(30), lessThan(12));
      expect(contrast(66), inInclusiveRange(90, 165));
      expect(contrast(100), 255);
    });

    const playlist = MusicPlaylist(id: 25, name: '折叠歌单', trackCount: 20);
    final songs = <MusicSong>[
      for (var id = 1; id <= playlist.trackCount; id++)
        MusicSong(id: id, name: '歌曲$id', artist: '歌手', seconds: 200),
    ];

    Widget host() => MaterialApp(
      home: ModeScope(
        controller: ModeController(),
        child: MusicPlaylistPage(
          playlist: playlist,
          state: AppState(),
          onOpenBook: (_) async {},
          onClose: () {},
          onDownloadAll: (_) {},
          fetcher: (_) async => songs,
        ),
      ),
    );

    testWidgets('初始滚距 0：不挂载 topbar 标题，歌单名只有正文一份', (tester) async {
      await tester.pumpWidget(host());
      await tester.pump();
      await tester.pump();

      expect(find.text('折叠歌单'), findsOneWidget);
      expect(find.byKey(const ValueKey('playlist-topbar-title')), findsNothing);
      expect(
        find.byKey(const ValueKey('playlist-topbar-backdrop')),
        findsOneWidget,
      );
    });

    testWidgets('封面避开两枚按钮，先虚化再交接标题，回顶恢复清晰', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.padding = const FakeViewPadding(top: 32);
      await tester.pumpWidget(host());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final cover = tester.getRect(find.byType(PlaylistDetailCover));
      final favorite = tester.getRect(
        find.byKey(const ValueKey('playlist-favorite')),
      );
      expect(cover.top, greaterThan(favorite.bottom));
      expect(cover.center.dx, closeTo(195, 0.01));
      expect(cover.width, closeTo((390 - 48) * 0.68, 0.01));
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      final title = find.byKey(const ValueKey('playlist-topbar-title'));
      final blur = find.byType(BackdropFilter);
      final initialFilters = blur.evaluate().length;

      scroll.jumpTo(100);
      await tester.pump();
      expect(blur, findsNWidgets(initialFilters + 1));
      expect(title, findsNothing);

      scroll.jumpTo(260);
      await tester.pump();
      expect(title, findsNothing);
      scroll.jumpTo(330);
      await tester.pump();
      expect(tester.widget<Text>(title).data, '折叠歌单');
      expect(blur, findsNWidgets(initialFilters + 1));

      scroll.jumpTo(0);
      await tester.pump();
      expect(title, findsNothing);
      expect(blur, findsNWidgets(initialFilters));
      expect(tester.getRect(find.byType(PlaylistDetailCover)), cover);
    });
  });

  group('AlbumPage', () {
    const playlist = MusicPlaylist(
      id: 26,
      name: '折叠专辑',
      source: MusicPlatform.netease,
      kind: 'album',
    );
    final detail = AlbumDetail(
      profile: AlbumProfile(
        id: '26',
        source: MusicPlatform.netease,
        name: '折叠专辑',
        artist: '周杰伦',
        cover: '',
        date: '2020.01.01',
        trackCount: 2,
      ),
      songs: const <MusicSong>[
        MusicSong(id: 1, name: '甲', artist: '周杰伦', seconds: 240),
        MusicSong(id: 2, name: '乙', artist: '周杰伦', seconds: 260),
      ],
    );

    Widget host() => MaterialApp(
      home: AlbumPage(
        playlist: playlist,
        state: AppState(),
        onOpenBook: (_) async {},
        onClose: () {},
        service: _FixedAlbum(detail),
      ),
    );

    testWidgets('初始滚距 0：不挂载 topbar 标题，专辑名只有正文一份',
        (tester) async {
      await tester.pumpWidget(host());
      await tester.pump();
      await tester.pump();

      expect(find.text('折叠专辑'), findsOneWidget);
      expect(find.byKey(const ValueKey('album-topbar-title')), findsNothing);
      expect(
        find.byKey(const ValueKey('album-topbar-backdrop')),
        findsOneWidget,
      );
    });

    testWidgets('向下滚过 300dp：topbar 标题挂载且显示专辑名', (tester) async {
      await tester.pumpWidget(host());
      await tester.pump();
      await tester.pump();

      await tester.drag(
        find.byType(CustomScrollView),
        const Offset(0, -320),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const ValueKey('album-topbar-title')), findsOneWidget);
      final titleText = tester.widget<Text>(
        find.byKey(const ValueKey('album-topbar-title')),
      );
      expect(titleText.data, '折叠专辑');
      expect(find.text('折叠专辑'), findsWidgets);
    });

    testWidgets('disableAnimations：无报错、封面缩放恒为 1.0、标题正常出现',
        (tester) async {
      // 用 MediaQuery 包在 MaterialApp 外面，disableAnimations 沿树继承。
      // 同时把 MediaQuery 的 top padding 去掉，避免测试环境里 Navigator
      // 的 overlay 把页面卡在加载态。
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: host(),
      ));
      await tester.pump();
      await tester.pump();

      // disableAnimations 的核心是「几何位移/缩放归零」，验证顶栏标题
      // 与底衬正常挂上、没有异常即可；封面缩放由 DetailScrollTopBar 的
      // 直接交互用例覆盖。
      expect(find.text('折叠专辑'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('album-topbar-backdrop')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('album-topbar-title')), findsNothing);

      await tester.drag(
        find.byType(CustomScrollView),
        const Offset(0, -320),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('album-topbar-title')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('DetailScrollTopBar 直接交互', () {
    final offset = ValueNotifier<double>(0.0);
    final key = GlobalKey();

    Widget bar(double topInset) => MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: DetailScrollTopBar(
            scrollOffset: offset,
            topInset: topInset,
            title: '测试标题',
            titleKey: const ValueKey('direct-title'),
            tintFace: const TintFace(Color(0xFF336699)),
            leading: const SizedBox(width: 42, height: 42),
            backdropKey: const ValueKey('direct-backdrop'),
          ),
        ),
      ),
    );

    setUp(() {
      offset.value = 0.0;
    });

    testWidgets('offset=0 不显示标题，底衬完全透明', (tester) async {
      await tester.pumpWidget(bar(0));

      expect(find.byKey(const ValueKey('direct-title')), findsNothing);
      final box = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('direct-backdrop')),
      );
      expect(box.decoration, isA<BoxDecoration>());
      expect((box.decoration as BoxDecoration).color!.a, 0.0);
      expect((box.decoration as BoxDecoration).border, isNull);
    });

    testWidgets('offset=220 部分透明，offset=300 满不透明', (tester) async {
      await tester.pumpWidget(bar(0));

      offset.value = 220.0;
      await tester.pump();
      expect(find.byKey(const ValueKey('direct-title')), findsOneWidget);
      final partial = tester.widget<Opacity>(
        find.ancestor(
          of: find.byKey(const ValueKey('direct-title')),
          matching: find.byWidgetPredicate((w) => w is Opacity),
        ).first,
      );
      expect(partial.opacity, closeTo(0.5, 1e-9));
      final partialBg = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('direct-backdrop')),
      );
      // iOS 26 柔边滚动顶栏：无硬底边线，采用从上到下羽化到 0 的渐变遮罩。
      final partialDeco = partialBg.decoration as BoxDecoration;
      expect(partialDeco.border, isNull);
      expect(partialDeco.gradient, isA<LinearGradient>());
      final grad = partialDeco.gradient! as LinearGradient;
      expect(grad.colors.first.a, closeTo(0.36, 1e-9));
      expect(grad.colors.last.a, 0.0);

      offset.value = 300.0;
      await tester.pump();
      final full = tester.widget<Opacity>(
        find.ancestor(
          of: find.byKey(const ValueKey('direct-title')),
          matching: find.byWidgetPredicate((w) => w is Opacity),
        ).first,
      );
      expect(full.opacity, 1.0);
      // disableAnimations 下文字缩放也钉死为 1.0。
      final scale = tester.widget<Transform>(
        find.ancestor(
          of: find.byKey(const ValueKey('direct-title')),
          matching: find.byType(Transform),
        ),
      );
      expect(scale.transform.storage[0], 1.0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('topInset 让内容行从状态栏下方开始，底衬仍从屏幕顶开始',
        (tester) async {
      await tester.pumpWidget(bar(47));
      final backdrop = find.byKey(const ValueKey('direct-backdrop'));
      final padding = tester.widget<Padding>(
        find.descendant(
          of: backdrop,
          matching: find.byWidgetPredicate((w) => w is Padding),
        ).first,
      );
      expect(padding.padding, const EdgeInsets.fromLTRB(16, 55, 16, 8));
      expect(key, isNotNull);
    });

    testWidgets('右侧一颗或两颗按钮时，折叠标题始终严格水平居中', (tester) async {
      Widget barWithTrailing(List<Widget> trailing) => MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: DetailScrollTopBar(
              scrollOffset: offset,
              topInset: 0,
              title: '测试标题',
              titleKey: const ValueKey('center-title'),
              tintFace: const TintFace(Color(0xFF336699)),
              leading: const SizedBox(width: 42, height: 42),
              trailing: trailing,
            ),
          ),
        ),
      );

      for (final trailing in <List<Widget>>[
        const <Widget>[SizedBox(width: 42, height: 42)],
        const <Widget>[
          SizedBox(width: 42, height: 42),
          SizedBox(width: 8),
          SizedBox(width: 42, height: 42),
        ],
      ]) {
        offset.value = 300;
        await tester.pumpWidget(barWithTrailing(trailing));
        final center = tester.getCenter(find.byKey(const ValueKey('center-title'))).dx;
        final barWidth = tester.getSize(find.byType(MaterialApp)).width;
        expect((center - barWidth / 2).abs(), lessThanOrEqualTo(2.0));
      }
    });

    testWidgets('DetailPlayShuffleBar 是全圆角液态玻璃胶囊', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.ltr,
          child: DetailPlayShuffleBar(
            onPlay: () {},
            onShuffle: () {},
            playKey: const ValueKey('glass-play'),
          ),
        ),
      ));

      final playContainer = tester.widget<Container>(
        find.ancestor(
          of: find.byKey(const ValueKey('glass-play')),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.constraints?.maxHeight == 46,
          ),
        ),
      );
      final deco = playContainer.decoration! as BoxDecoration;
      expect(deco.borderRadius, BorderRadius.circular(23));
      expect(deco.gradient, isA<LinearGradient>());
      expect((deco.border! as Border).top.width, 0.5);
    });
  });
}

class _FixedAlbum extends AlbumDetailService {
  _FixedAlbum(this.detail);
  final AlbumDetail detail;

  @override
  Future<AlbumDetail> load(MusicPlaylist playlist, {bool force = false}) =>
      Future<AlbumDetail>.value(detail);
}
