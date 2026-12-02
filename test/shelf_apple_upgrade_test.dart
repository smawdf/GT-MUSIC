/// Task 51（Parallel Worker A）：Apple Music 库首页升级守门测试。
///
/// 只盯 shelf.dart 这一轮六处改动：原生下拉刷新、真毛玻璃顶栏、大标题交接、
/// 正在播放的活体指示、Apple 卡片按压缩放、编辑态发丝线与高度过渡。
/// 既有契约（置顶/跳转/双编辑按钮）由各自的老测试继续守。
library;

import 'dart:convert';

import 'package:flutter/cupertino.dart' show CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:gt_listen/ui/shelf.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ValueKey<String> kLargeTitleKey = ValueKey<String>('shelf-large-title');

MusicSong _song(int id, String name) => MusicSong(
  id: id,
  name: name,
  artist: '歌手 $name',
  album: '专辑 $name',
  seconds: 200,
);

BookAudio _bookOf(String id, String title) => BookAudio(
  id: id,
  albumId: 1,
  title: title,
  artist: '艺人 $title',
  total: 2,
  cover: '',
  palette: null,
  episodes: <Episode>[
    Episode(index: 1, rid: 'wy:1', name: '$title 1', duration: 100),
    Episode(index: 2, rid: 'wy:2', name: '$title 2', duration: 100),
  ],
);

HistoryEntry _historyOf(BookAudio b, {int at = 0}) => HistoryEntry(
  id: b.id,
  sourceId: 'netease',
  remoteId: b.albumId.toString(),
  title: b.title,
  artist: b.artist,
  cover: b.cover,
  total: b.total,
  ep: 1,
  atMillis: at,
);

Widget _wrap(
  Widget child, {
  required ModeController mode,
  required AppMode appMode,
  required bool dark,
  WidgetTester? tester,
}) {
  if (tester != null) {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  return ModeScope(
    controller: mode,
    child: LiquidGlassWidgets.wrap(
      theme: GlassThemeData(
        light: GlassThemeVariant.minimal,
        dark: GlassThemeVariant.minimal,
      ),
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.light, useMaterial3: true),
        darkTheme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: Scaffold(body: child),
      ),
    ),
  );
}

ShelfView _shelf(
  AppState state, {
  void Function(MusicListRequest request)? onOpenMusicList,
  Future<void> Function(String id, int ep)? onOpenHistory,
}) => ShelfView(
  state: state,
  palette: CoverPalette.fallback,
  onOpenBook: (id) async {},
  onOpenHistory: onOpenHistory,
  onOpenDiscover: () {},
  onOpenMusicList: onOpenMusicList,
);

Future<void> _pump(
  WidgetTester tester, {
  required AppState state,
  required bool dark,
  AppMode appMode = AppMode.music,
  void Function(MusicListRequest request)? onOpenMusicList,
}) async {
  final mode = ModeController(appMode);
  addTearDown(mode.dispose);
  await tester.pumpWidget(
    _wrap(
      _shelf(state, onOpenMusicList: onOpenMusicList),
      mode: mode,
      appMode: appMode,
      dark: dark,
      tester: tester,
    ),
  );
  // 一帧画壳，一帧等 prefs（置顶/账号）落地。
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
  });

  group('Task 51 · 原生下拉刷新 / 顶栏毛玻璃 / 大标题交接', () {
    testWidgets('深色模式下用 CupertinoSliverRefreshControl，不挂 Material RefreshIndicator', (
      tester,
    ) async {
      await _pump(tester, state: AppState(), dark: true);

      final scrolls = tester.widgetList<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      final hasIosRefresh = scrolls.any(
        (s) => s.slivers.any(
          (sliver) => sliver is CupertinoSliverRefreshControl,
        ),
      );
      expect(hasIosRefresh, isTrue, reason: '必须使用 CupertinoSliverRefreshControl');
      expect(find.byType(RefreshIndicator), findsNothing);

      // 顶栏常驻钉住 iOS 刷新 sliver 之上。
      final slivers = scrolls.first.slivers;
      expect(slivers.first, isA<SliverPersistentHeader>());
      expect(slivers[1], isA<CupertinoSliverRefreshControl>());
    });

    testWidgets('滚动时大标题淡出，顶栏挂 BackdropFilter 且底色不是不透明 1.0', (
      tester,
    ) async {
      await _pump(tester, state: AppState(), dark: true);

      Opacity largeTitle() => tester.widget<Opacity>(find.byKey(kLargeTitleKey));
      expect(largeTitle().opacity, closeTo(1.0, 0.001));

      final scrollView = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView).first,
      );
      scrollView.controller!.jumpTo(30);
      await tester.pump();

      expect(largeTitle().opacity, lessThan(0.5), reason: '滚动后大标题应淡出');

      final filters = tester.widgetList<BackdropFilter>(
        find.byType(BackdropFilter),
      );
      expect(filters, isNotEmpty, reason: '滚动后顶栏应挂毛玻璃');
      // tint = 0.82 * min(p*1.6, 1) < 1：页色是半透明的，blur 能透出来。
      final tints = tester
          .widgetList<ColoredBox>(find.byType(ColoredBox))
          .map((box) => box.color.a)
          .where((a) => a > 0 && a < 1)
          .toList();
      expect(
        tints.any((a) => a < 1.0),
        isTrue,
        reason: '顶栏底色必须是半透明，不能 1.0 实心盖住 blur',
      );
    });

    testWidgets('静止态编辑按钮在、折叠按钮不在；折叠后反之', (tester) async {
      await _pump(tester, state: AppState(), dark: false);

      expect(find.byKey(const ValueKey<String>('library-edit-btn')), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('library-edit-btn-collapsed')),
        findsNothing,
      );

      final scrollView = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView).first,
      );
      scrollView.controller!.jumpTo(40); // collapse ≈ 0.71 > 0.5
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('library-edit-btn-collapsed')),
        findsOneWidget,
      );
    });
  });

  group('Task 51 · 正在播放的活体指示', () {
    Future<void> pumpHistory(
      WidgetTester tester, {
      required bool playing,
      required String bookId,
    }) async {
      final state = AppState();
      final b1 = _bookOf('b1', '当前书');
      state.db['b1'] = b1;
      state.adoptRemote(b1);
      state.history.add(_historyOf(b1, at: 1));
      state.setBook(bookId);
      state.playing = playing;
      await _pump(
        tester,
        state: state,
        dark: false,
        appMode: AppMode.book,
      );
    }

    testWidgets('正在听药丸：playing=true 时 EqualizerBars active=true，暂停后 active=false', (
      tester,
    ) async {
      await pumpHistory(tester, playing: true, bookId: 'b1');

      Finder bars() => find.byKey(const ValueKey<String>('now-playing-pill-bars'));
      expect(bars(), findsOneWidget);
      expect(tester.widget<EqualizerBars>(bars()).active, isTrue);

      // 直接改同一个 AppState：ListenableBuilder 重建，不重挂页面。
      final state = tester
          .widget<ShelfView>(find.byType(ShelfView))
          .state;
      state.playing = false;
      state.notifyListeners();
      await tester.pump();
      expect(tester.widget<EqualizerBars>(bars()).active, isFalse);
    });

    testWidgets('活跃歌曲卡（最近添加）叠 PlayingCoverOverlay(isActive:true)，非活跃不叠', (
      tester,
    ) async {
      final song = musicBook(_song(1, '晴天'));
      final other = musicBook(_song(2, '起风了'));
      final state = AppState();
      state.adoptRemote(song);
      state.adoptRemote(other);
      state.favs.add(song.id);
      state.favs.add(other.id);
      state.setBook(song.id);
      state.playing = true;
      await _pump(tester, state: state, dark: false);

      final activeCard = find.byKey(
        ValueKey<String>('library-recent-song:${song.id}'),
      );
      final idleCard = find.byKey(
        ValueKey<String>('library-recent-song:${other.id}'),
      );
      expect(activeCard, findsOneWidget);
      expect(idleCard, findsOneWidget);

      expect(
        find.descendant(
          of: activeCard,
          matching: find.byType(PlayingCoverOverlay),
        ),
        findsOneWidget,
      );
      final overlay = tester.widget<PlayingCoverOverlay>(
        find.descendant(
          of: activeCard,
          matching: find.byType(PlayingCoverOverlay),
        ),
      );
      expect(overlay.isActive, isTrue);
      expect(overlay.playing, isTrue);
      expect(overlay.borderRadius, MeiloSkin.radiusCard);
      expect(
        find.descendant(
          of: idleCard,
          matching: find.byType(PlayingCoverOverlay),
        ),
        findsNothing,
      );
      // 非活跃卡不该建无限动画 ticker。
      expect(
        find.descendant(of: idleCard, matching: find.byType(EqualizerBars)),
        findsNothing,
      );
    });

    testWidgets('活跃有声书（书库收藏）叠 PlayingCoverOverlay(isActive:true)', (
      tester,
    ) async {
      final state = AppState();
      final book = _bookOf('b1', '白眉大侠');
      state.db['b1'] = book;
      state.toggleFavOf('b1');
      state.setBook('b1');
      state.playing = true;
      await _pump(tester, state: state, dark: false, appMode: AppMode.book);

      await tester.tap(find.textContaining('收藏 ('));
      await tester.pump();

      final overlay = find.byType(PlayingCoverOverlay);
      expect(overlay, findsOneWidget);
      expect(tester.widget<PlayingCoverOverlay>(overlay).isActive, isTrue);
      expect(tester.widget<PlayingCoverOverlay>(overlay).borderRadius, 10.0);
    });
  });

  group('Task 51 · Apple 卡片按压 / 置顶契约 / 编辑态', () {
    Map<String, Object> libraryPrefs() => <String, Object>{
      'library.v1': <String>[
        jsonEncode(
          LibraryEntry(
            kind: LibraryKind.album,
            sourceId: 'wy',
            id: '1901',
            name: 'Partners',
            artist: '周杰伦',
          ).toJson(),
        ),
      ],
    };

    testWidgets('PinCard / RecentCard 用 AppleCardPressable，点+长按仍直接生效', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(libraryPrefs());
      final state = AppState();
      await _pump(tester, state: state, dark: false);

      final recent = find.byKey(
        const ValueKey<String>('library-recent-album:wy:1901'),
      );
      expect(recent, findsOneWidget);
      expect(
        find.descendant(
          of: recent,
          matching: find.byType(AppleCardPressable),
        ),
        findsOneWidget,
      );

      // 点：打开歌单（本测试没注入 onOpenPlaylist，所以不崩即可）。
      await tester.ensureVisible(recent);
      await tester.pump();
      await tester.tap(recent);
      await tester.pump();
      expect(tester.takeException(), isNull);

      // 长按：直接置顶（不弹菜单）。
      await tester.longPress(recent);
      await tester.pump();
      await tester.pump();
      final pinCard = find.byKey(
        const ValueKey<String>('library-pin-album:wy:1901'),
      );
      expect(pinCard, findsOneWidget);
      expect(
        find.descendant(
          of: pinCard,
          matching: find.byType(AppleCardPressable),
        ),
        findsOneWidget,
      );
      expect(toastMsg.value, '已置顶到音乐库');

      // 长按 PinCard：直接取消置顶。
      await tester.ensureVisible(pinCard);
      await tester.pump();
      await tester.longPress(pinCard);
      await tester.pump();
      await tester.pump();
      expect(pinCard, findsNothing);
      expect(toastMsg.value, '已取消置顶');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('书库收藏 GridCard 用 AppleCardPressable 且保留点击', (tester) async {
      final state = AppState();
      final book = _bookOf('b1', '白眉大侠');
      state.db['b1'] = book;
      state.toggleFavOf('b1');
      await _pump(tester, state: state, dark: false, appMode: AppMode.book);

      await tester.tap(find.textContaining('收藏 ('));
      await tester.pump();

      final card = find.ancestor(
        of: find.text('白眉大侠'),
        matching: find.byType(AppleCardPressable),
      );
      expect(card, findsOneWidget);
      await tester.tap(card);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('编辑态分隔线用 IosKit.hairline；360×640 切换不溢出、隐藏项单次 pump 即消失', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final mode = ModeController();
      addTearDown(mode.dispose);
      await tester.pumpWidget(
        _wrap(
          _shelf(AppState()),
          mode: mode,
          appMode: AppMode.music,
          dark: false,
        ),
      );
      await tester.pump();
      await tester.pump();

      final edit = find.byKey(const ValueKey<String>('library-edit-btn'));
      await tester.tap(edit);
      await tester.pump();

      // 编辑态里隐藏的那条「我的书库」列表用 0.5dp 发丝线。
      final dividers = tester.widgetList<Divider>(find.byType(Divider));
      expect(dividers, isNotEmpty);
      expect(
        dividers.every(
          (d) => d.height == IosKit.hairline && d.thickness == IosKit.hairline,
        ),
        isTrue,
      );
      expect(IosKit.hairline, 0.5);
      expect(find.byType(AnimatedSize), findsWidgets);

      // 隐藏「我的书库」后完成：一次 pump 内就消失（不能用 AnimatedSwitcher）。
      await tester.tap(
        find.byKey(const ValueKey<String>('library-edit-toggle-favoriteBooks')),
      );
      await tester.pump();
      await tester.tap(edit);
      await tester.pump();
      expect(find.text('我的书库'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
    });
  });
}
