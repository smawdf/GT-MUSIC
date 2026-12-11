/// Task 16：搜索页「全网 / 音乐库」作用域切换 + 彩色曲风分类磁贴墙。
///
/// 覆盖三层：
/// 1. [LibrarySearchEngine] 纯函数：中文 / 拼音 / 首字母匹配、四类来源同时命中、
///    去重与排序（收藏优先）。
/// 2. 全网空态的曲风磁贴墙：12 张色块、点「摇滚」直接填入并触发搜索。
/// 3. 音乐库作用域：本地收藏 / 自建歌单 / 本地音乐实时命中，点歌曲触发 onOpenBook；
///    无命中时空态 + 一键切回全网并重跑在线检索。
library;

import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/fav_store.dart';
import 'package:gt_listen/library_search.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/local_music.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/category_grid.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/music_search_view.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // ── 1. LibrarySearchEngine 纯函数 ──────────────────────────────────────────

  BookAudio song(String id, String title, String artist) => BookAudio(
    id: id,
    albumId: 0,
    title: title,
    artist: artist,
    total: 1,
    cover: '',
    palette: null,
    episodes: <Episode>[
      Episode(index: 1, rid: 'wy:$id', name: title, duration: 200),
    ],
  );

  AppState stateWithFavorites() {
    final s = AppState();
    final fav = song('w1', '晴天', '周杰伦');
    s.adoptRemote(fav);
    s.favs.add(fav.id);
    s.favMetas[fav.id] = FavMeta(
      id: fav.id,
      sourceId: RemoteBook.netease,
      remoteId: '1',
      title: fav.title,
      artist: fav.artist,
      cover: '',
      total: 1,
      atMillis: 2000,
    );
    final heard = song('w2', '漠河舞厅', '柳爽');
    s.adoptRemote(heard);
    s.history.add(
      HistoryEntry(
        id: heard.id,
        sourceId: RemoteBook.netease,
        remoteId: '2',
        title: heard.title,
        artist: heard.artist,
        cover: '',
        total: 1,
        ep: 1,
        atMillis: 1000,
      ),
    );
    return s;
  }

  List<LocalTrack> sampleLocalTracks() => <LocalTrack>[
    const LocalTrack(
      id: 'local-1',
      uri: 'file:///sdcard/晴天.mp3',
      title: '晴天-local',
      artist: '周杰伦',
      album: '',
    ),
    const LocalTrack(
      id: 'local-2',
      uri: 'file:///sdcard/mohe.mp3',
      title: '漠河舞厅-local',
      artist: '柳爽',
      album: '',
    ),
  ];

  List<CustomPlaylist> samplePlaylists() => <CustomPlaylist>[
    CustomPlaylist(
      id: 'pl-1',
      name: '周杰伦精选',
      songs: <MusicSong>[
        MusicSong(id: 1, name: '晴天', artist: '周杰伦', seconds: 200),
      ],
      createdAtMs: 1,
      updatedAtMs: 1,
    ),
    CustomPlaylist(
      id: 'pl-2',
      name: '深夜循环',
      description: '漠河舞厅',
      songs: const <MusicSong>[],
      createdAtMs: 2,
      updatedAtMs: 2,
    ),
  ];

  List<LibraryEntry> sampleEntries() => <LibraryEntry>[
    const LibraryEntry(
      kind: LibraryKind.album,
      sourceId: 'wy',
      id: '10',
      name: '范特西',
      artist: '周杰伦',
    ),
    const LibraryEntry(
      kind: LibraryKind.artist,
      sourceId: 'wy',
      id: '11',
      name: '周杰伦',
    ),
    const LibraryEntry(
      kind: LibraryKind.playlist,
      sourceId: 'qq',
      id: '12',
      name: '华语金曲',
    ),
  ];

  LibrarySearchResults runSearch(String query, {AppState? state}) =>
      const LibrarySearchEngine().search(
        query,
        state: state ?? stateWithFavorites(),
        localTracks: sampleLocalTracks(),
        customPlaylists: samplePlaylists(),
        libraryEntries: sampleEntries(),
      );

  test('中文关键词：收藏歌曲、本地音乐、自建歌单、收藏夹同时命中', () {
    final r = runSearch('周杰伦');
    expect(r.songs.map((b) => b.title), contains('晴天'));
    expect(r.localTracks.map((t) => t.title), contains('晴天-local'));
    expect(r.customPlaylists.map((p) => p.name), contains('周杰伦精选'));
    expect(
      r.libraryEntries.map((e) => e.name),
      containsAll(<String>['范特西', '周杰伦']),
    );
    expect(r.isEmpty, isFalse);
    expect(r.totalCount, greaterThan(3));
  });

  test('拼音全拼与首字母：qingtian / qt 命中晴天，zjl / zhoujielun 命中周杰伦', () {
    for (final q in <String>['qingtian', 'qt']) {
      final r = runSearch(q);
      expect(r.songs.map((b) => b.title), contains('晴天'), reason: q);
    }
    for (final q in <String>['zjl', 'zhoujielun']) {
      final r = runSearch(q);
      expect(
        r.libraryEntries.map((e) => e.name),
        contains('周杰伦'),
        reason: q,
      );
    }
  });

  test('漠河舞厅：mhwt / mohe 命中中文标题', () {
    for (final q in <String>['mhwt', 'mohe', '漠河']) {
      final r = runSearch(q);
      expect(r.songs.map((b) => b.title), contains('漠河舞厅'), reason: q);
      expect(
        r.localTracks.map((t) => t.title),
        contains('漠河舞厅-local'),
        reason: q,
      );
    }
  });

  test('去重与排序：收藏优先于最近播放，same id 只留一条', () {
    final s = stateWithFavorites();
    // 同一首「晴天」再加一条最近播放（同 id），去重后仍只有一首。
    s.history.insert(
      0,
      HistoryEntry(
        id: 'w1',
        sourceId: RemoteBook.netease,
        remoteId: '1',
        title: '晴天',
        artist: '周杰伦',
        cover: '',
        total: 1,
        ep: 1,
        atMillis: 9999,
      ),
    );
    final r = const LibrarySearchEngine().search(
      '',
      state: s,
      localTracks: sampleLocalTracks(),
      customPlaylists: samplePlaylists(),
      libraryEntries: sampleEntries(),
    );
    expect(r.songs.where((b) => b.id == 'w1'), hasLength(1));
    expect(r.songs.first.title, '晴天', reason: '收藏排在最近播放前面');
  });

  test('空 query 不过滤，totalCount 与 isEmpty 口径一致', () {
    final empty = const LibrarySearchEngine().search(
      '',
      state: AppState(),
      localTracks: const <LocalTrack>[],
      customPlaylists: const <CustomPlaylist>[],
      libraryEntries: const <LibraryEntry>[],
    );
    expect(empty.isEmpty, isTrue);
    expect(empty.totalCount, 0);
    final r = runSearch('');
    expect(r.isEmpty, isFalse);
    expect(r.totalCount, r.songs.length + r.localTracks.length +
        r.customPlaylists.length + r.libraryEntries.length);
  });

  // ── 2. 全网空态：彩色曲风磁贴墙 ────────────────────────────────────────────

  Future<void> pumpView(
    WidgetTester tester, {
    AppState? state,
    Future<List<MusicSearchRow>> Function(
      MusicSearchKind,
      String,
      List<MusicSearchSource>,
    )?
    rowSearcher,
    List<String>? opened,
    List<LocalTrack> Function()? localTracks,
    void Function(String)? onOpenCustomPlaylist,
    Future<void> Function(List<LocalTrack>, int)? onPlayLocalTracks,
    Map<String, Object>? prefs,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues(prefs ?? <String, Object>{
      CustomPlaylistStore.prefsKey: <String>[],
      LibraryStore.prefsKey: <String>[],
      LocalMusicStore.prefsKey: <String>[],
    });
    CustomPlaylistStore.resetForTest();
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: MusicSearchView(
            state: state ?? AppState(),
            onOpenBook: (id) async => opened?.add(id),
            onOpenPlaylist: (_) {},
            onClose: () {},
            rowSearcher: rowSearcher,
            localMusicStore: localTracks == null
                ? null
                : _FakeLocalMusicStore(localTracks()),
            onOpenCustomPlaylist: onOpenCustomPlaylist,
            onPlayLocalTracks: onPlayLocalTracks,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// iOS 26 Browse 态不弹键盘；范围切换条 / 类型药丸只在聚焦后出现。
  Future<void> focus(WidgetTester tester) async {
    await tester.tap(find.byType(CupertinoTextField));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  testWidgets('全网空态：展示浏览分类与 12 张曲风磁贴，点击摇滚直接发起搜索', (
    tester,
  ) async {
    final asked = <String>[];
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async {
        asked.add(kw);
        return const <MusicSearchRow>[];
      },
    );

    expect(find.text('浏览分类'), findsOneWidget);
    expect(find.byType(SliverCategoryGrid), findsOneWidget);
    for (final label in <String>['华语', '流行', '摇滚', '电子', '说唱']) {
      expect(find.text(label, skipOffstage: false), findsOneWidget, reason: label);
    }

    // 磁贴墙在热搜/历史下方，先滚到可见区。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pump();

    await tester.tap(find.text('摇滚'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.controller.text, '摇滚');
    expect(asked, contains('摇滚'));
  });

  testWidgets('Browse 态无筛选控件；聚焦后玻璃范围切换条默认全网，类型药丸取代 IosSegmented', (
    tester,
  ) async {
    await pumpView(tester);

    // iOS 26 Browse 落地态：顶部只有大标题 + 浏览分类，没有范围切换条。
    expect(find.byKey(const ValueKey('music-search-scope')), findsNothing);
    expect(find.byKey(const ValueKey('search-large-title')), findsOneWidget);

    await focus(tester);
    expect(find.byKey(const ValueKey('music-search-scope')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-scope-online')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-scope-library')), findsOneWidget);
    // 类型分段已换成单行 search-kind-* 药丸，不再有 IosSegmented。
    expect(find.byType(IosSegmented), findsNothing);
    expect(find.byKey(const ValueKey('search-kind-song')), findsOneWidget);
  });

  // ── 3. 音乐库作用域 ────────────────────────────────────────────────────────

  testWidgets('切到音乐库：实时搜出收藏歌曲 / 自建歌单 / 本地音乐，点歌曲触发 onOpenBook', (
    tester,
  ) async {
    final s = stateWithFavorites();
    final opened = <String>[];
    final custom = <String>[];
    final played = <List<LocalTrack>>[];
    // 直接把歌单 JSON 写进 mock prefs，避免 pumpView 重置掉后创建丢失。
    final pl = CustomPlaylist(
      id: 'pl-qt',
      name: '晴天歌单',
      songs: <MusicSong>[
        MusicSong(id: 1, name: '晴天', artist: '周杰伦', seconds: 200),
      ],
      createdAtMs: 1,
      updatedAtMs: 1,
    );
    await pumpView(
      tester,
      state: s,
      opened: opened,
      localTracks: sampleLocalTracks,
      onOpenCustomPlaylist: custom.add,
      onPlayLocalTracks: (tracks, index) async => played.add(tracks),
      prefs: <String, Object>{
        CustomPlaylistStore.prefsKey: <String>[
          _jsonEncodePlaylist(pl),
        ],
        LibraryStore.prefsKey: <String>[],
        LocalMusicStore.prefsKey: <String>[],
      },
    );

    // 切到音乐库：先聚焦让范围切换条出现，类型药丸与来源 pill 收起。
    await focus(tester);
    await tester.tap(find.byKey(const ValueKey('search-scope-library')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    expect(find.byKey(const ValueKey('search-kind-song')), findsNothing);
    expect(find.text('搜歌名、艺术家、专辑'), findsNothing);
    expect(find.text('全部 ▾'), findsNothing);
    expect(find.text('在音乐库中搜索'), findsOneWidget);
    expect(find.text('搜索你的音乐库'), findsOneWidget);

    // 输入关键词：即时本地过滤，零网络延迟。
    await tester.enterText(find.byType(EditableText), '晴天');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('歌曲'), findsOneWidget);
    expect(find.text('自建歌单'), findsOneWidget);
    expect(find.text('本地音乐'), findsOneWidget);

    // 点收藏歌曲 → onOpenBook（用稳定 key，避免与歌单名 / 本地曲重名歧义）。
    expect(find.byKey(const ValueKey('library-song-w1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('library-song-w1')));
    await tester.pump();
    expect(opened, isNotEmpty);
  });

  testWidgets('音乐库无命中：显示空态，点切到全网搜索切回并触发在线检索', (
    tester,
  ) async {
    final asked = <String>[];
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async {
        asked.add(kw);
        return const <MusicSearchRow>[];
      },
      localTracks: sampleLocalTracks,
    );

    await focus(tester);
    await tester.tap(find.byKey(const ValueKey('search-scope-library')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(EditableText), 'zzzznotfound');
    await tester.pump();

    expect(find.text('音乐库里没有找到「zzzznotfound」'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-switch-online-btn')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('search-switch-online-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    // 切回全网：类型药丸恢复，关键词保留并真的问了一次在线检索。
    expect(find.byKey(const ValueKey('search-kind-song')), findsOneWidget);
    expect(asked, contains('zzzznotfound'));
  });
}

String _jsonEncodePlaylist(CustomPlaylist pl) => jsonEncode(pl.toJson());

/// 测试用本地曲库：跳过 MethodChannel，直接提供预置曲目。
class _FakeLocalMusicStore extends LocalMusicStore {
  _FakeLocalMusicStore(this._tracks);

  final List<LocalTrack> _tracks;

  @override
  Future<void> load() async {}

  @override
  List<LocalTrack> get tracks => List<LocalTrack>.unmodifiable(_tracks);
}
