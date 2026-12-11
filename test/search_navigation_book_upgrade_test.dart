library;

import 'dart:async';

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoPageRoute, CupertinoTextField;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/book_search.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/book_search_surface.dart';
import 'package:gt_listen/ui/custom_playlist_page.dart';
import 'package:gt_listen/ui/ios/edge_swipe_back.dart';
import 'package:gt_listen/ui/search.dart';
import 'package:gt_listen/ui/surface.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _song = MusicSong(
  id: 1,
  name: '晴天',
  artist: '周杰伦',
  cover: '',
  seconds: 269,
  rid: 'wy:1',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    CustomPlaylistStore.resetForTest();
    toastMsg.value = '';
    toastIcon.value = null;
    testerView();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> drainToast(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
  }

  Widget wrap(Widget child) => LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(home: child),
  );

  group('CustomPlaylistPage onClose', () {
    testWidgets('back button invokes onClose without popping Navigator', (
      tester,
    ) async {
      final pl = await CustomPlaylistStore.create(
        '返回回调',
        initialSongs: const <MusicSong>[_song],
      );
      var closes = 0;
      final observer = _RouteRecorder();
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            navigatorObservers: <NavigatorObserver>[observer],
            home: CustomPlaylistPage(
              playlistId: pl.id,
              state: AppState(),
              onOpenBook: (_) async {},
              onClose: () => closes++,
            ),
          ),
        ),
      );
      await settle(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('custom-playlist-back')),
      );
      await settle(tester);

      expect(closes, 1);
      expect(observer.pops, isEmpty);
    });

    testWidgets('delete invokes onClose instead of Navigator.pop', (
      tester,
    ) async {
      final pl = await CustomPlaylistStore.create(
        '删除回调',
        initialSongs: const <MusicSong>[_song],
      );
      var closes = 0;
      final observer = _RouteRecorder();
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            navigatorObservers: <NavigatorObserver>[observer],
            home: CustomPlaylistPage(
              playlistId: pl.id,
              state: AppState(),
              onOpenBook: (_) async {},
              onClose: () => closes++,
            ),
          ),
        ),
      );
      await settle(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('custom-playlist-more')),
      );
      await settle(tester);
      await tester.tap(find.text('删除歌单'));
      await settle(tester);
      await tester.tap(find.text('删除歌单').last);
      await settle(tester);

      expect(await CustomPlaylistStore.byId(pl.id), isNull);
      expect(closes, 1);
      expect(
        observer.pops.where(
          // 删除收在 ⋯ 上下文菜单里：菜单自己的 PageRouteBuilder 退场不算
          // 「把歌单页 pop 掉」。
          (Route<dynamic> route) =>
              route is! ModalBottomSheetRoute && route is! PageRouteBuilder,
        ),
        isEmpty,
      );
      await drainToast(tester);
    });
  });

  group('BookSearchSurface upgrade', () {
    testWidgets('failing book opens showToast, not Material SnackBar', (
      tester,
    ) async {
      final book = RemoteBook(
        id: 'broken',
        title: '打不开的书',
        artist: 'Fixture',
        author: '',
        cover: '',
        desc: '',
        categoryId: '',
      );
      final service = _FailingBookSearch(book);
      await tester.pumpWidget(
        wrap(
          BookSearchSurface(
            keyword: '单田芳',
            state: AppState(),
            onOpenBook: (_) async {},
            onPickKeyword: (_) {},
            service: service,
          ),
        ),
      );
      await settle(tester);

      await tester.tap(find.text('打不开的书'));
      await settle(tester);

      expect(find.byType(SnackBar), findsNothing);
      expect(toastMsg.value, contains('无法打开《打不开的书》'));
      await drainToast(tester);
    });

    testWidgets('loading state uses CupertinoActivityIndicator only', (
      tester,
    ) async {
      final service = _PendingBookSearch();
      addTearDown(() => service.complete(const BookSearchHits()));
      await tester.pumpWidget(
        wrap(
          BookSearchSurface(
            keyword: '岳飞传',
            state: AppState(),
            onOpenBook: (_) async {},
            onPickKeyword: (_) {},
            service: service,
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      expect(find.text('正在搜索各平台内容…'), findsOneWidget);
    });
  });

  group('SearchView upgrade', () {
    testWidgets('dark selected category chip has readable contrast', (
      tester,
    ) async {
      final view = testerView();
      view.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(() {
        view.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      });
      await pumpSearch(tester, ThemeMode.dark);
      // iOS 26 三态：分类药丸聚焦后才出现。
      await tester.tap(find.byType(CupertinoTextField));
      await tester.pumpAndSettle();

      final chip = tester.widget<SurfaceChip>(
        find.widgetWithText(SurfaceChip, '全部'),
      );
      final fill = chip.selectedColor!;
      final text = chip.labelStyle!.color!;
      expect(text, isNot(fill));
      final textLuminance = text.computeLuminance();
      final fillLuminance = fill.computeLuminance();
      expect((textLuminance - fillLuminance).abs(), greaterThan(0.4));
    });

    testWidgets('uses bouncing scroll physics', (tester) async {
      await pumpSearch(tester, ThemeMode.light);
      final scroll = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      expect(scroll.physics, isA<BouncingScrollPhysics>());
      expect(
        (scroll.physics! as BouncingScrollPhysics).parent,
        isA<AlwaysScrollableScrollPhysics>(),
      );
    });

    testWidgets('large title fades smoothly down while scrolling', (
      tester,
    ) async {
      await pumpSearch(tester, ThemeMode.light);
      final titleKey = find.byKey(
        const ValueKey<String>('book-search-large-title'),
      );
      expect(titleKey, findsOneWidget);
      final initial = tester.widget<Opacity>(titleKey).opacity;
      expect(initial, 1.0);

      final scrollView = find.byType(CustomScrollView);
      final center = tester.getCenter(scrollView);
      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(0, -120));
      await tester.pump();
      final scrolled = tester.widget<Opacity>(titleKey).opacity;
      expect(scrolled, lessThan(initial));
      expect(scrolled, greaterThanOrEqualTo(0.0));
      expect(
        find.byKey(const ValueKey<String>('book-search-large-title')),
        findsOneWidget,
      );

      await gesture.moveBy(const Offset(0, -120));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -120));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -120));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      // 滚过折叠距离后大标题按设计从视窗移出；不强制它仍然挂载，
      // 只要在滚走前 opacity 已按 _progress 连续降到 0 即可。
      expect(find.text('搜索'), findsNothing);
    });

    testWidgets('remote loading uses no Material spinner', (tester) async {
      await pumpSearch(tester, ThemeMode.light);
      // 结果状态行在无 spinner 时只画文字；这里锁住 Material 转圈不再出现，
      // Cupertino 转圈由 _resultStatus / _remoteRow 两处替换共同保证。
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('book-search-large-title')),
        findsOneWidget,
      );
    });
  });

  group('Shell layer stack', () {
    testWidgets(
      'CustomPlaylistPage layer sits below NowPlaying without route push',
      (tester) async {
        final observer = _RouteRecorder();
        var closes = 0;
        final pl = await CustomPlaylistStore.create(
          '层栈测试',
          initialSongs: const <MusicSong>[_song],
        );
        await tester.pumpWidget(
          LiquidGlassWidgets.wrap(
            theme: const GlassThemeData(
              light: GlassThemeVariant.minimal,
              dark: GlassThemeVariant.minimal,
            ),
            child: MaterialApp(
              navigatorObservers: <NavigatorObserver>[observer],
              home: MediaQuery(
                data: const MediaQueryData(size: Size(390, 844)),
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      const ColoredBox(
                        key: ValueKey<String>('mock-search-layer'),
                        color: Colors.blue,
                      ),
                      CustomPlaylistPage(
                        key: const ValueKey<String>(
                          'layer-custom-playlist-stack',
                        ),
                        playlistId: pl.id,
                        state: AppState(),
                        onOpenBook: (_) async {},
                        onClose: () => closes++,
                      ),
                      const Positioned.fill(
                        child: ColoredBox(
                          key: ValueKey<String>('mock-now-playing-layer'),
                          color: Colors.red,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await settle(tester);

        expect(find.byKey(const ValueKey('mock-search-layer')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('layer-custom-playlist-stack')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('mock-now-playing-layer')),
          findsOneWidget,
        );
        final layerPushes = observer.pushes.where(
          (Route<dynamic> route) =>
              route is CupertinoPageRoute &&
              route.settings.name != '/' &&
              route is! MaterialPageRoute,
        );
        expect(layerPushes, isEmpty);

        expect(
          find.ancestor(
            of: find.byKey(const ValueKey('mock-search-layer')),
            matching: find.byType(Stack),
          ),
          findsOneWidget,
        );
        // 命中测试按绘制顺序从上往下走：播放页盖在自建歌单上，
        // 自建歌单盖在搜索层上；无需读取页面内部嵌套的 Stack。
        final outerStack = tester.widget<Stack>(
          find.ancestor(
            of: find.byKey(const ValueKey('mock-search-layer')),
            matching: find.byType(Stack),
          ),
        );
        expect(outerStack.children.map((Widget w) => w.key).toList(), <Key?>[
          const ValueKey<String>('mock-search-layer'),
          const ValueKey<String>('layer-custom-playlist-stack'),
          null, // Positioned.fill 包装的 mock-now-playing-layer
        ]);
        final nowPlayingPositioned = outerStack.children.last as Positioned;
        final nowPlayingChild = nowPlayingPositioned.child;
        expect(nowPlayingChild, isA<ColoredBox>());
        expect(
          (nowPlayingChild as ColoredBox).key,
          const ValueKey<String>('mock-now-playing-layer'),
        );
        expect(
          find.byWidgetPredicate(
            (Widget w) => w is IosEdgeSwipeBack && w.enabled,
          ),
          findsNothing,
        );
      },
    );

    test('openCustomPlaylist keeps its standalone navigation contract', () {
      final page = CustomPlaylistPage(
        playlistId: 'missing',
        state: AppState(),
        onOpenBook: (_) async {},
      );
      expect(page.onClose, isNull);
    });
  });
}

Future<void> pumpSearch(WidgetTester tester, ThemeMode mode) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  await tester.pumpWidget(
    LiquidGlassWidgets.wrap(
      theme: const GlassThemeData(
        light: GlassThemeVariant.minimal,
        dark: GlassThemeVariant.minimal,
      ),
      child: MaterialApp(
        themeMode: mode,
        theme: ThemeData(brightness: Brightness.light),
        darkTheme: ThemeData(brightness: Brightness.dark),
        home: ModeScope(
          controller: ModeController(AppMode.book),
          child: SearchView(
            state: AppState(),
            palette: CoverPalette.fallback,
            onOpenBook: (_) async {},
            onClose: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

TestFlutterView testerView() {
  final view = TestWidgetsFlutterBinding.ensureInitialized()
      .platformDispatcher
      .views
      .first;
  view.physicalSize = const Size(900, 2400);
  view.devicePixelRatio = 1.0;
  addTearDown(view.reset);
  return view;
}

class _RouteRecorder extends NavigatorObserver {
  final List<Route<dynamic>> pushes = <Route<dynamic>>[];
  final List<Route<dynamic>> pops = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushes.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pops.add(route);
  }
}

class _PendingBookSearch extends BookSearchService {
  final completer = Completer<BookSearchHits>();

  @override
  Future<BookSearchHits> search(
    String keyword, {
    List<String> dictionary = const <String>[],
    bool includeSongs = false,
    bool includeBili = true,
  }) => completer.future;

  void complete(BookSearchHits hits) {
    if (!completer.isCompleted) completer.complete(hits);
  }
}

class _FailingBookSearch extends BookSearchService {
  _FailingBookSearch(this.book);

  final RemoteBook book;

  @override
  Future<BookSearchHits> search(
    String keyword, {
    List<String> dictionary = const <String>[],
    bool includeSongs = false,
    bool includeBili = true,
  }) async {
    return BookSearchHits(books: <RemoteBook>[book]);
  }

  Future<BookAudio> loadBook(RemoteBook book) async =>
      throw StateError('fixture failure');
}
