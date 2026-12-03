import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/shelf.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 音乐库首页的「已置顶」+「最近添加」两块封面网格。
///
/// 这一页是「库页不该在八行入口之下留白」的落点：置顶是用户自己钉的，
/// 最近添加是本地收藏夹（专辑/歌单/歌手）+ 收藏单曲 + 历史单曲合并出来的。
/// 用例分两层盯着：
/// - 存储层：[LibraryPinsStore] 的持久化、去重、6 项上限与坏 JSON 容错；
/// - 界面层：两块网格画不画、画成几列、点/长按落到哪个回调。

const _song = MusicSong(
  id: 1,
  name: '漠河舞厅',
  artist: '柳爽',
  album: '漠河舞厅·2022',
  seconds: 221,
);

const _other = MusicSong(id: 2, name: '起风了', artist: '买辣椒也用券', seconds: 325);

const _albumEntry = LibraryEntry(
  kind: LibraryKind.album,
  sourceId: 'wy',
  id: '1901',
  name: 'Partners 拍档',
  artist: '周杰伦',
  date: '2002.04.26',
  trackCount: 13,
);

const _artistEntry = LibraryEntry(
  kind: LibraryKind.artist,
  sourceId: 'wy',
  id: '6452',
  name: '陈奕迅',
  aliases: 'Eason Chan',
  trackCount: 591,
);

const _playlistEntry = LibraryEntry(
  kind: LibraryKind.playlist,
  sourceId: 'wy',
  id: '9001',
  name: '深夜书房',
  artist: '小云',
  trackCount: 12,
);

/// 一条置顶（专辑）。
const _pin = LibraryPin(
  kind: LibraryPinKind.album,
  key: 'album:wy:1901',
  title: 'Partners 拍档',
  subtitle: '周杰伦',
  sourceId: 'wy',
  id: '1901',
);

LibraryPin _pinOf(String id) => LibraryPin(
  kind: LibraryPinKind.album,
  key: 'album:wy:$id',
  title: '专辑 $id',
);

/// 收藏夹的内容：最新的在前（与 `LibraryStore.toggle` 的插入序一致）。
Map<String, Object> _libraryPrefs() => <String, Object>{
  'library.v1': <String>[
    for (final e in <LibraryEntry>[_playlistEntry, _artistEntry, _albumEntry])
      jsonEncode(e.toJson()),
  ],
};

HistoryEntry _historyOf(BookAudio b, {int at = 0, int ep = 1}) => HistoryEntry(
  id: b.id,
  sourceId: 'netease',
  remoteId: b.albumId.toString(),
  title: b.title,
  artist: b.artist,
  cover: b.cover,
  total: 1,
  ep: ep,
  atMillis: at,
);

Future<void> _pumpShelf(
  WidgetTester tester,
  AppState state, {
  void Function(MusicPlaylist playlist)? onOpenPlaylist,
  void Function(MusicSearchRow row)? onOpenArtist,
  Future<void> Function(String bookId)? onOpenBook,
  Future<void> Function(String bookId, int ep)? onOpenHistory,
}) async {  await tester.pumpWidget(
    LiquidGlassWidgets.wrap(
      theme: const GlassThemeData(
        light: GlassThemeVariant.minimal,
        dark: GlassThemeVariant.minimal,
      ),
      child: MaterialApp(
        home: ModeScope(
          controller: ModeController(),
          child: Scaffold(
            body: ShelfView(
              state: state,
              palette: CoverPalette.fallback,
              onOpenBook: onOpenBook ?? (id) async {},
              onOpenHistory: onOpenHistory,
              onOpenDiscover: () {},
              onOpenPlaylist: onOpenPlaylist,
              onOpenArtist: onOpenArtist,
            ),
          ),
        ),
      ),
    ),
  );
  // 一帧画壳，一帧等 prefs（收藏夹 + 置顶 + 账号登录态）落地。
  await tester.pump();
  await tester.pump();
}

/// 长按一张封面卡：先滚到看得见的位置，再等置顶写入 + 重读走完。
Future<void> _longPressCard(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.longPress(finder);
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
    // 默认 800x600 装不下八行入口 + 封面网格，点不中卡片。
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(900, 2000);
    view.devicePixelRatio = 1.0;
    addTearDown(view.reset);
  });

  group('LibraryPinsStore', () {
    test('置顶一条就落盘，重读还在；再 toggle 一次是取消', () async {
      expect(await LibraryPinsStore.load(), isEmpty);
      expect(await LibraryPinsStore.isPinned(_pin.key), isFalse);

      expect(await LibraryPinsStore.toggle(_pin), PinToggle.pinned);
      expect(await LibraryPinsStore.isPinned(_pin.key), isTrue);

      final prefs = await SharedPreferences.getInstance();
      final rows = prefs.getStringList(LibraryPinsStore.prefsKey)!;
      expect(rows.length, 1);
      final map = jsonDecode(rows.single) as Map<String, dynamic>;
      expect(map['kind'], 'album');
      expect(map['key'], _pin.key);
      expect(map['title'], 'Partners 拍档');
      expect(map['source'], 'wy');
      expect(map['id'], '1901');

      final loaded = await LibraryPinsStore.load();
      expect(loaded.single.key, _pin.key);
      expect(loaded.single.subtitle, '周杰伦');

      expect(await LibraryPinsStore.toggle(_pin), PinToggle.unpinned);
      expect(await LibraryPinsStore.load(), isEmpty);
    });

    test('置顶与收藏是两份数据：写置顶不动 library.v1', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'library.v1': <String>[jsonEncode(_albumEntry.toJson())],
      });
      await LibraryPinsStore.toggle(_pin);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('library.v1')!.length, 1);
      // library.v1 的 JSON 一个字段都没变（老版本读到的仍是同一张专辑）。
      expect(
        LibraryEntry.fromJson(
          jsonDecode(prefs.getStringList('library.v1')!.single),
        )!.key,
        _albumEntry.key,
      );
      expect((await LibraryStore.load()).single.key, _albumEntry.key);
      expect((await LibraryPinsStore.load()).single.key, _pin.key);
    });

    test('同一条内容不会置顶两次：重复行只读第一条', () async {
      await LibraryPinsStore.toggle(_pin);
      // 同一个 key 再 toggle 是取消，不是塞第二条。
      expect(await LibraryPinsStore.toggle(_pin), PinToggle.unpinned);
      expect(await LibraryPinsStore.load(), isEmpty);

      final row = jsonEncode(_pin.toJson());
      SharedPreferences.setMockInitialValues(<String, Object>{
        LibraryPinsStore.prefsKey: <String>[row, row],
      });
      final loaded = await LibraryPinsStore.load();
      expect(loaded.length, 1);
      expect(loaded.single.key, _pin.key);
    });

    test('最多 6 项：第 7 条被拦下，已有置顶一条不丢', () async {
      for (var i = 1; i <= LibraryPinsStore.maxPins; i++) {
        expect(await LibraryPinsStore.toggle(_pinOf('$i')), PinToggle.pinned);
      }
      expect(
        (await LibraryPinsStore.load()).length,
        LibraryPinsStore.maxPins,
      );

      expect(await LibraryPinsStore.toggle(_pinOf('7')), PinToggle.limitReached);
      final loaded = await LibraryPinsStore.load();
      expect(loaded.length, 6);
      expect(loaded.map((p) => p.key), isNot(contains('album:wy:7')));
      // 已有的六条原样都在、顺序不变。
      expect(loaded.map((p) => p.key), [
        for (var i = 1; i <= 6; i++) 'album:wy:$i',
      ]);
    });

    test('坏 JSON / 类型不对 / 空值：能读的照读，不抛异常', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        LibraryPinsStore.prefsKey: <String>[
          'not json',
          '{}',
          '{"kind":"album","key":"","title":"没有 key"}',
          '{"kind":"nope","key":"x","title":"种类不认识"}',
          jsonEncode(_pin.toJson()),
        ],
      });
      final loaded = await LibraryPinsStore.load();
      expect(loaded.single.key, _pin.key);

      // 整个键的类型都不对：当作还没置顶过。
      SharedPreferences.setMockInitialValues(<String, Object>{
        LibraryPinsStore.prefsKey: 'not-a-list',
      });
      expect(await LibraryPinsStore.load(), isEmpty);
      expect(await LibraryPinsStore.isPinned(_pin.key), isFalse);

      // 空值。
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect(await LibraryPinsStore.load(), isEmpty);
    });

    test('unpin 按 key 直接拔掉，clear 清空', () async {
      await LibraryPinsStore.toggle(_pin);
      await LibraryPinsStore.toggle(_pinOf('2'));

      await LibraryPinsStore.unpin(_pin.key);
      expect((await LibraryPinsStore.load()).single.key, 'album:wy:2');

      // 拔一条不存在的：什么都不发生，也不报错。
      await LibraryPinsStore.unpin('album:wy:nope');
      expect((await LibraryPinsStore.load()).length, 1);

      await LibraryPinsStore.clear();
      expect(await LibraryPinsStore.load(), isEmpty);
    });

    test('收藏条目与单曲都能换算成置顶项', () {
      final pin = LibraryPin.ofEntry(_albumEntry);
      expect(pin.kind, LibraryPinKind.album);
      expect(pin.key, 'album:wy:1901');
      expect(pin.subtitle, '周杰伦');
      final back = pin.toEntry()!;
      expect(back.kind, LibraryKind.album);
      expect(back.sourceId, 'wy');
      expect(back.id, '1901');
      expect(back.trackCount, 13);

      final song = LibraryPin.ofSong(
        bookId: 'w1',
        title: '漠河舞厅',
        subtitle: '柳爽',
      )!;
      expect(song.kind, LibraryPinKind.song);
      expect(song.key, 'song:w1');
      expect(song.bookId, 'w1');
      // 没有本地书 id 就没有可播的东西：不造一张点不动的卡。
      expect(LibraryPin.ofSong(bookId: '', title: '漠河舞厅'), isNull);
    });
  });

  group('ShelfView · 最近添加', () {
    test('合并收藏夹 + 收藏单曲 + 历史单曲，按 key 去重，最多 20 项', () {
      final faved = musicBook(_song);
      final heard = musicBook(_other);
      final items = buildRecentlyAdded(
        library: <LibraryEntry>[_albumEntry],
        songs: <BookAudio>[faved],
        history: <HistoryEntry>[_historyOf(faved), _historyOf(heard)],
      );
      expect(items.map((i) => i.key), <String>[
        _albumEntry.key,
        'song:${faved.id}',
        'song:${heard.id}',
      ]);

      final many = buildRecentlyAdded(
        library: <LibraryEntry>[
          for (var i = 0; i < 25; i++)
            LibraryEntry(
              kind: LibraryKind.album,
              sourceId: 'wy',
              id: '$i',
              name: '专辑 $i',
            ),
        ],
        songs: const <BookAudio>[],
        history: const <HistoryEntry>[],
      );
      expect(many.length, 20);
      // 倒序最新在前：收藏夹第一条就是最新那条。
      expect(many.first.title, '专辑 0');
    });

    testWidgets('收藏夹 + 收藏单曲 + 历史单曲都进双列封面网格', (tester) async {
      SharedPreferences.setMockInitialValues(_libraryPrefs());
      final state = AppState();
      // 一首既收藏又听过：只该出现一格。
      final faved = musicBook(_song);
      state.adoptRemote(faved);
      state.toggleFavOf(faved.id);
      final heard = musicBook(_other);
      state.adoptRemote(heard);
      state.history.add(_historyOf(heard, at: 3));
      state.history.add(_historyOf(faved, at: 2));

      await _pumpShelf(tester, state);

      expect(
        find.byKey(const ValueKey<String>('library-recent-section')),
        findsOneWidget,
      );
      expect(find.text('最近添加'), findsOneWidget);
      // 空置顶时不画「已置顶」。
      expect(find.byKey(const ValueKey<String>('library-pins-section')), findsNothing);

      expect(
        find.byKey(const ValueKey<String>('library-recent-album:wy:1901')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('library-recent-artist:wy:6452')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('library-recent-playlist:wy:9001')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('library-recent-song:${faved.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('library-recent-song:${heard.id}')),
        findsOneWidget,
      );
      // 收藏与历史重复的那首只有一格（两个来源合并去重）。
      expect(find.text('漠河舞厅'), findsOneWidget);
      expect(find.text('起风了'), findsOneWidget);
      expect(find.text('Partners 拍档'), findsOneWidget);
      expect(find.text('深夜书房'), findsOneWidget);
      expect(find.text('陈奕迅'), findsOneWidget);

      // Apple Music 的双列大封面：2 列、列缝 12。
      final grid = tester.widget<SliverGrid>(
        find.byKey(const ValueKey<String>('library-recent-grid')),
      );
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate.crossAxisCount, 2);
      expect(delegate.crossAxisSpacing, 12);

      expect(tester.takeException(), isNull);
    });

    testWidgets('点卡片：专辑/歌单走 onOpenPlaylist，歌手走 onOpenArtist，单曲（含有声书）走 onOpenBook', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(_libraryPrefs());
      final state = AppState();
      final faved = musicBook(_song);
      state.adoptRemote(faved);
      state.toggleFavOf(faved.id);

      MusicPlaylist? opened;
      MusicSearchRow? artist;
      String? historyId;
      String? bookId;

      await _pumpShelf(
        tester,
        state,
        onOpenPlaylist: (pl) => opened = pl,
        onOpenArtist: (row) => artist = row,
        onOpenBook: (id) async => bookId = id,
        onOpenHistory: (id, ep) async {
          historyId = id;
        },
      );

      await tester.tap(find.text('Partners 拍档'));
      await tester.pump();
      expect(opened?.kind, 'album');
      expect(opened?.name, 'Partners 拍档');
      expect(opened?.id, 1901);
      expect(opened?.source, MusicPlatform.netease);

      await tester.tap(find.text('深夜书房'));
      await tester.pump();
      expect(opened?.kind, 'playlist');
      expect(opened?.id, 9001);
      expect(opened?.trackCount, 12);

      await tester.tap(find.text('陈奕迅'));
      await tester.pump();
      expect(artist?.kind, MusicSearchKind.artist);
      expect(artist?.id, '6452');
      expect(artist?.source, MusicSearchSource.netease);
      expect(artist?.subtitle, 'Eason Chan');

      await tester.tap(find.text('漠河舞厅'));
      await tester.pump();
      // 单曲（置顶 / 最近添加都算）一律走 onOpenBook：它绑的是
      // `_openBookFromLibrary`，会回到这本书自己的断点并把整本回目铺进队列。
      // 早先写死 `onOpenHistory(id, 1)`，置顶的有声书每次点开都从第 1 回重来。
      expect(bookId, faved.id);
      expect(historyId, isNull);
    });

    testWidgets('单曲没有 onOpenHistory 时同样走 onOpenBook', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      final faved = musicBook(_song);
      state.adoptRemote(faved);
      state.toggleFavOf(faved.id);

      String? bookId;
      await _pumpShelf(tester, state, onOpenBook: (id) async => bookId = id);

      await tester.tap(find.text('漠河舞厅'));
      await tester.pump();
      expect(bookId, faved.id);
    });
  });

  group('ShelfView · 已置顶', () {
    testWidgets('置顶的有声书：点开走 onOpenBook 的续播入口，不写死第 1 回', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      const bookId = 'echo:580137';
      await LibraryPinsStore.toggle(
        LibraryPin.ofSong(
          bookId: bookId,
          title: '白眉大侠',
          subtitle: '单田芳',
          sourceId: 'echo',
        )!,
      );

      String? openedBook;
      String? openedHistoryId;
      int? openedEp;
      await _pumpShelf(
        tester,
        state,
        onOpenBook: (id) async => openedBook = id,
        onOpenHistory: (id, ep) async {
          openedHistoryId = id;
          openedEp = ep;
        },
      );

      expect(
        find.byKey(const ValueKey<String>('library-pins-section')),
        findsOneWidget,
      );

      await tester.tap(find.text('白眉大侠'));
      await tester.pump();

      // onOpenBook 在 Shell 里绑的是 `_openBookFromLibrary`（resumeSaved: true），
      // 它会按 resumeOf(ep + 秒) → history(ep) → startEp 回到上次停下的位置，
      // 并把整本回目铺进待播队列。早先这里写死 `onOpenHistory(bookId, 1)`，
      // 置顶的有声书每次都从第 1 回第 0 秒重来。
      expect(openedBook, bookId);
      expect(openedHistoryId, isNull);
      expect(openedEp, isNull);
    });
    testWidgets('长按「最近添加」卡片置顶后出现「已置顶」，再长按取消后整块消失', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(_libraryPrefs());
      final state = AppState();
      await _pumpShelf(tester, state);

      expect(
        find.byKey(const ValueKey<String>('library-pins-section')),
        findsNothing,
      );

      await _longPressCard(
        tester,
        find.byKey(const ValueKey<String>('library-recent-album:wy:1901')),
      );

      expect(
        find.byKey(const ValueKey<String>('library-pins-section')),
        findsOneWidget,
      );
      expect(find.text('已置顶'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('library-pin-album:wy:1901')),
        findsOneWidget,
      );
      expect(toastMsg.value, '已置顶到音乐库');
      // 真的落盘了：换一次读盘仍然只有这一条。
      expect((await LibraryPinsStore.load()).single.key, _albumEntry.key);

      await _longPressCard(
        tester,
        find.byKey(const ValueKey<String>('library-pin-album:wy:1901')),
      );

      expect(
        find.byKey(const ValueKey<String>('library-pins-section')),
        findsNothing,
      );
      expect(find.text('已置顶'), findsNothing);
      expect(toastMsg.value, '已取消置顶');
      expect(await LibraryPinsStore.load(), isEmpty);

      // toast 的 2100ms 定时器不跑完，测试框架会判「Timer 还在排队」。
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('满 6 项时再长按只提示「最多置顶 6 项」，已有置顶不动', (tester) async {
      final seeded = <String>[
        for (var i = 1; i <= LibraryPinsStore.maxPins; i++)
          jsonEncode(_pinOf('$i').toJson()),
      ];
      SharedPreferences.setMockInitialValues(<String, Object>{
        ..._libraryPrefs(),
        LibraryPinsStore.prefsKey: seeded,
      });
      final state = AppState();
      await _pumpShelf(tester, state);

      expect(
        find.byKey(const ValueKey<String>('library-pins-grid')),
        findsOneWidget,
      );
      for (var i = 1; i <= LibraryPinsStore.maxPins; i++) {
        expect(
          find.byKey(ValueKey<String>('library-pin-album:wy:$i')),
          findsOneWidget,
        );
      }

      await _longPressCard(
        tester,
        find.byKey(const ValueKey<String>('library-recent-album:wy:1901')),
      );

      expect(toastMsg.value, '最多置顶 6 项');
      expect(
        find.byKey(const ValueKey<String>('library-pin-album:wy:1901')),
        findsNothing,
      );
      expect((await LibraryPinsStore.load()).length, LibraryPinsStore.maxPins);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('窄屏满置顶：滚到底也不溢出', (tester) async {
      // 390x844 = 常见手机；6 条置顶 + 5 张最近添加卡都摆上去。
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;

      final seeded = <String>[
        for (var i = 1; i <= LibraryPinsStore.maxPins; i++)
          jsonEncode(_pinOf('$i').toJson()),
      ];
      SharedPreferences.setMockInitialValues(<String, Object>{
        ..._libraryPrefs(),
        LibraryPinsStore.prefsKey: seeded,
        'library.v1': <String>[
          for (final e in <LibraryEntry>[
            _playlistEntry,
            _artistEntry,
            _albumEntry,
          ])
            jsonEncode(e.toJson()),
          for (var i = 0; i < 8; i++)
            jsonEncode(
              LibraryEntry(
                kind: LibraryKind.album,
                sourceId: 'wy',
                id: '80$i',
                name: '一张标题特别长的专辑名字用来挤满这一格 $i',
                artist: '某位歌手',
                trackCount: 10,
              ).toJson(),
            ),
        ],
      });
      final state = AppState();
      final faved = musicBook(_song);
      state.adoptRemote(faved);
      state.toggleFavOf(faved.id);
      await _pumpShelf(tester, state);

      await tester.drag(
        find.byType(CustomScrollView),
        const Offset(0, -2400),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('全空数据：两块封面区都不画空标题，也不溢出', (tester) async {
      final state = AppState();
      await _pumpShelf(tester, state);

      expect(
        find.byKey(const ValueKey<String>('library-pins-section')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('library-recent-section')),
        findsNothing,
      );
      expect(find.text('已置顶'), findsNothing);
      expect(find.text('最近添加'), findsNothing);
      // 八行入口一行都不能少。
      for (final title in <String>[
        '最近播放',
        '我的书库',
        '我喜欢',
        '我的歌单',
        '我的收藏',
        '收藏的专辑',
        '收藏的歌手',
        '收藏的歌单',
      ]) {
        expect(find.text(title), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('只听过有声书：音乐库不摆书，也不画空的「最近添加」', (tester) async {
      final state = AppState();
      state.history.add(
        HistoryEntry(
          id: '580137',
          sourceId: 'echo',
          remoteId: '580137',
          title: '白眉大侠',
          artist: '单田芳',
          cover: '',
          total: 320,
          ep: 1,
          atMillis: 1,
        ),
      );
      await _pumpShelf(tester, state);

      expect(
        find.byKey(const ValueKey<String>('library-recent-section')),
        findsNothing,
      );
      expect(find.text('最近添加'), findsNothing);
      // 「最近播放」照旧可点：书在听书那边，不该被音乐网格挤掉。
      expect(find.text('最近播放'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
