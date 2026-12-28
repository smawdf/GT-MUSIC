/// Task 55：搜索页结果路由 / 深色模式 / Apple 动效修复的回归测试。
///
/// 覆盖九组：
/// 1. 音乐库作用域点歌手 → onOpenArtist（不再错走 onOpenPlaylist）。
/// 2. 在线搜索点歌 → 队列整批写入，单曲也覆盖旧队列，shuffle=false。
/// 3. 库内歌曲替换陈旧多首队列；本地曲目把整组 + startIndex 交给宿主。
/// 4. 带词 / 听书面进来不抢键盘；全新搜索才 autofocus。
/// 5. 深色模式选中胶囊文字与底色不撞色（无白底白字）。
/// 6. Cupertino 刷新控件 + 橡皮筋物理 + Cupertino 转圈，没有 Material 旧控件。
/// 7. 滚动时大标题平滑淡出但始终留在树上。
/// 8. 长按菜单锚定到行级 context；最佳结果的封面叠动态波形。
/// 9. B 站行 pending 期间显示转圈，完成后收起。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/fav_store.dart';
import 'package:gt_listen/hot_words.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/local_music.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/ios/nav.dart';
import 'package:gt_listen/ui/ios/search_field.dart';
import 'package:gt_listen/ui/music_search_view.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ─────────────────────────────────────────────────────────────────────────────
// 通用夹具
// ─────────────────────────────────────────────────────────────────────────────

MusicSearchRow songRow(
  String name, {
  String id = '',
  MusicSearchSource source = MusicSearchSource.qq,
}) {
  final song = MusicSong(
    id: id.isEmpty ? name.hashCode : (int.tryParse(id) ?? name.hashCode),
    name: name,
    artist: '周杰伦',
    seconds: 200,
    source: source.platform ?? MusicPlatform.qq,
  );
  return MusicSearchRow(
    kind: MusicSearchKind.song,
    source: source,
    id: id.isEmpty ? name : id,
    title: name,
    subtitle: '周杰伦',
    meta: song.lengthLabel,
    song: song,
  );
}

BookAudio fixtureBook(String id, String title) => BookAudio(
      id: id,
      albumId: 0,
      title: title,
      artist: '周杰伦',
      total: 1,
      cover: '',
      palette: null,
      episodes: <Episode>[
        Episode(index: 1, rid: 'wy:$id', name: title, duration: 200),
      ],
    );

class _FakeLocalMusicStore extends LocalMusicStore {
  _FakeLocalMusicStore(this._tracks);

  final List<LocalTrack> _tracks;

  @override
  Future<void> load() async {}

  @override
  List<LocalTrack> get tracks => List<LocalTrack>.unmodifiable(_tracks);
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

/// iOS 26 Browse 态不弹键盘，范围切换条 / 类型药丸要聚焦后才出现。
Future<void> focus(WidgetTester tester) async {
  await tester.tap(find.byType(CupertinoTextField));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Widget host({
  required AppState state,
  required Widget child,
  bool dark = false,
}) {
  return LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(
      theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
      home: MediaQuery(
        data: MediaQueryData(size: const Size(390, 844)),
        child: child,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      CustomPlaylistStore.prefsKey: <String>[],
      LibraryStore.prefsKey: <String>[],
      LocalMusicStore.prefsKey: <String>[],
    });
    CustomPlaylistStore.resetForTest();
    toastMsg.value = '';
  });

  Future<void> pumpView(
    WidgetTester tester, {
    AppState? state,
    Future<List<MusicSearchRow>> Function(
      MusicSearchKind,
      String,
      List<MusicSearchSource>,
    )?
    rowSearcher,
    void Function(MusicSearchRow)? onOpenArtist,
    List<MusicPlaylist>? openedPlaylists,
    Future<void> Function(String)? onOpenBook,
    Future<List<RemoteBook>> Function(String, String)? biliSearcher,
    Future<void> Function(RemoteBook)? onOpenRemote,
    String? initialQuery,
    bool initialBookSurface = false,
    MusicSearchKind? initialKind,
    List<LocalTrack>? localTracks,
    Future<void> Function(List<LocalTrack>, int)? onPlayLocalTracks,
    bool dark = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final effectiveState = state ?? AppState();
    await tester.pumpWidget(
      host(
        dark: dark,
        state: effectiveState,
        child: MusicSearchView(
          state: effectiveState,
          onOpenBook: onOpenBook ?? ((id) async {}),
          onOpenPlaylist: (pl) => openedPlaylists?.add(pl),
          onClose: () {},
          onOpenArtist: onOpenArtist,
          initialQuery: initialQuery,
          initialBookSurface: initialBookSurface,
          initialKind: initialKind,
          rowSearcher: rowSearcher,
          biliSearcher: biliSearcher,
          onOpenRemote: onOpenRemote,
          hotWords: HotWords(loader: () async => const <String, List<String>>{}),
          localMusicStore: localTracks == null
              ? null
              : _FakeLocalMusicStore(localTracks),
          onPlayLocalTracks: onPlayLocalTracks,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  // ── 1. 音乐库作用域 artist 路由 ───────────────────────────────────────────

  testWidgets('库内歌手条目走 onOpenArtist，而不是 onOpenPlaylist(kind: artist)', (
    tester,
  ) async {
    // 写入一条收藏夹里的歌手
    final artistEntry = LibraryEntry(
      kind: LibraryKind.artist,
      sourceId: 'wy',
      id: '6452',
      name: '周杰伦',
      aliases: 'Jay Chou',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{
      CustomPlaylistStore.prefsKey: <String>[],
      LibraryStore.prefsKey: <String>[jsonEncode(artistEntry.toJson())],
      LocalMusicStore.prefsKey: <String>[],
    });
    CustomPlaylistStore.resetForTest();

    final openedArtist = <MusicSearchRow>[];
    final openedPlaylists = <MusicPlaylist>[];
    await pumpView(
      tester,
      openedPlaylists: openedPlaylists,
      onOpenArtist: openedArtist.add,
      localTracks: const <LocalTrack>[],
    );

    await focus(tester);
    await tester.tap(find.byKey(const ValueKey('search-scope-library')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.enterText(find.byType(EditableText), '周杰伦');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 收藏夹里那条歌手行
    final entryFinder = find.byKey(const ValueKey('library-entry-artist:wy:6452'));
    expect(entryFinder, findsOneWidget);
    await tester.tap(entryFinder);
    await tester.pump();

    expect(openedArtist, hasLength(1));
    final row = openedArtist.single;
    expect(row.kind, MusicSearchKind.artist);
    expect(row.source, MusicSearchSource.netease);
    expect(row.id, '6452');
    expect(row.title, '周杰伦');
    expect(row.subtitle, 'Jay Chou');
    expect(openedPlaylists, isEmpty, reason: '歌手不该再走歌单详情');
  });

  // ── 2. 在线搜索点歌入队 ───────────────────────────────────────────────────

  testWidgets('点歌整批入队：shuffle=false，单曲也替换旧队列', (tester) async {
    final state = AppState();
    state.queue.setList(
      <QueueItem>[QueueItem('stale-1', 1), QueueItem('stale-2', 1)],
      startAt: 0,
      shuffle: true,
    );
    final opened = <String>[];
    await pumpView(
      tester,
      state: state,
      rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
        songRow('晴天'),
      ],
      onOpenBook: (id) async => opened.add(id),
    );
    await tester.enterText(find.byType(EditableText), '晴天');
    await settle(tester);

    // 用 IosGroupedSliver 里的行文字定位，避开搜索框里的输入文本。
    await tester.tap(
      find.descendant(
        of: find.byType(IosGroupedSliver),
        matching: find.text('晴天'),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(opened, hasLength(1));
    expect(state.queue.length, 1, reason: '单曲结果也要覆盖旧的两首队列');
    expect(state.queue.shuffle, isFalse);
    expect(state.queue.items.first.bookId, isNotEmpty);
    expect(state.musicSeed, hasLength(1));
    await tester.pump(const Duration(seconds: 3)); // drain toast timer
  });

  testWidgets('排序后点歌：整批队列落位且 startAt 指向被点那首，shuffle=false', (
    tester,
  ) async {
    final state = AppState();
    final picked = songRow('夜曲', source: MusicSearchSource.kugou);
    final opened = <String>[];
    await pumpView(
      tester,
      state: state,
      rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
        songRow('晴天'),
        picked,
        songRow('稻香', source: MusicSearchSource.netease),
      ],
      onOpenBook: (id) async => opened.add(id),
    );
    await tester.enterText(find.byType(EditableText), '周杰伦');
    await settle(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(IosGroupedSliver),
        matching: find.text('夜曲'),
      ),
    );
    await tester.pump();

    expect(state.queue.length, 3);
    final pickedId = picked.song!.toRemote().localId;
    expect(state.queue.current?.bookId, pickedId);
    expect(opened, [pickedId]);
    expect(state.queue.shuffle, isFalse);
    expect(state.musicSeed, hasLength(3));
  });

  // ── 3. 库内歌曲 / 本地曲目整组入队 ────────────────────────────────────────

  testWidgets('库内歌曲替换陈旧多首队列，本地曲目把整组 + startIndex 交给宿主', (
    tester,
  ) async {
    final state = AppState();
    final fav1 = fixtureBook('w1', '晴天');
    state.adoptRemote(fav1);
    state.favs.add(fav1.id);
    state.favMetas[fav1.id] = FavMeta.ofBook(fav1);
    state.queue.setList(
      <QueueItem>[
        QueueItem('old1', 1),
        QueueItem('old2', 1),
        QueueItem('old3', 1),
      ],
      startAt: 0,
      shuffle: true,
    );
    final localTracks = <LocalTrack>[
      const LocalTrack(
        id: 'l1',
        uri: '/l1.mp3',
        title: '晴天-local',
        artist: '周杰伦',
      ),
      const LocalTrack(
        id: 'l2',
        uri: '/l2.mp3',
        title: '夜曲-local',
        artist: '周杰伦',
      ),
    ];
    List<LocalTrack>? playedTracks;
    var startIndex = -1;
    await pumpView(
      tester,
      state: state,
      localTracks: localTracks,
      onPlayLocalTracks: (tracks, index) async {
        playedTracks = tracks;
        startIndex = index;
      },
    );
    await focus(tester);
    await tester.tap(find.byKey(const ValueKey('search-scope-library')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    // 用「周杰伦」同时命中收藏歌（歌手）与两条本地曲（artist）。
    await tester.enterText(find.byType(EditableText), '周杰伦');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 点收藏歌曲：替换旧队列
    expect(
      find.byKey(const ValueKey('library-song-w1'), skipOffstage: false),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('library-song-w1')));
    await tester.pump();
    expect(state.queue.length, 1, reason: '库内搜到一首就只排这一首');
    expect(state.queue.shuffle, isFalse);
    expect(state.queue.items.first.bookId, fav1.id);

    // 点第二条本地曲目：整组 + startIndex=1
    await tester.tap(find.byKey(const ValueKey('library-local-l2')));
    await tester.pump();
    expect(playedTracks, isNotNull);
    expect(playedTracks!.map((t) => t.id), <String>['l1', 'l2']);
    expect(startIndex, 1);
  });

  // ── 4. Autofocus ──────────────────────────────────────────────────────────

  testWidgets('Browse 落地态 autofocus=false：全新搜索 / 带词 / 听书面都不弹键盘', (
    tester,
  ) async {
    await pumpView(
      tester,
      initialQuery: '周杰伦',
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    var field = tester.widget<IosSearchField>(find.byType(IosSearchField));
    expect(field.autofocus, isFalse, reason: '预填歌手词不该弹键盘');

    await pumpView(
      tester,
      initialBookSurface: true,
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    field = tester.widget<IosSearchField>(find.byType(IosSearchField));
    expect(field.autofocus, isFalse, reason: '书表面不该弹键盘');

    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    field = tester.widget<IosSearchField>(find.byType(IosSearchField));
    expect(field.autofocus, isFalse, reason: 'iOS 26 Browse 态永不自动弹键盘');
  });

  // ── 5. 深色模式对比度 ─────────────────────────────────────────────────────

  testWidgets('深色模式选中 scope 玻璃滑块文字与底色不撞色', (tester) async {
    await pumpView(
      tester,
      dark: true,
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    await focus(tester);

    final onlineTextFinder = find.descendant(
      of: find.byKey(const ValueKey('search-scope-online')),
      matching: find.text('全网'),
    );
    final onlinePill = tester.widget<Text>(onlineTextFinder);
    final onlineStyle = onlinePill.style?.color != null
        ? onlinePill.style
        : DefaultTextStyle.of(tester.element(onlineTextFinder)).style;
    final textColor = onlineStyle?.color;
    expect(textColor, isNotNull);
    // 深色模式玻璃拇指是 Color(0x2EFFFFFF) / 品牌白，选中文字走
    // MeiloAccent.content 反算（高对比度），绝不能也是白色。
    expect(textColor, isNot(Colors.white));
  });

  testWidgets('深色模式来源药丸「全部 ▾」与类型 pill 文字与底色不撞色', (tester) async {
    await pumpView(
      tester,
      dark: true,
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    await focus(tester);

    // iOS 26：来源筛选已是紧凑玻璃药丸 search-source-picker（`全部 ▾`），
    // 未选中时中性玻璃底 Color(0x2EFFFFFF)，文字走 MeiloSkin.text(dark)。
    // 深色主题下正文就是白色 —— 它压在半透明深色玻璃上才是高对比度（旧
    // SurfaceChip 是实心浅底才需要反黑）；这里只验文字有明确可读颜色，
    // 不再是 SurfaceChip('全部') 的 AnimatedDefaultTextStyle 缺省色。
    final sourcePill = find.byKey(const ValueKey('search-source-picker'));
    expect(sourcePill, findsOneWidget);
    final sourceText = tester.widget<Text>(
      find.descendant(of: sourcePill, matching: find.text('全部 ▾')),
    );
    expect(sourceText.style?.color, isNotNull);
    expect(sourceText.style!.color!.a, 1.0, reason: '文字必须完全不透明才可读');

    // 类型 pill 未选中态同样是玻璃底 + MeiloSkin.text(dark)，文字色走
    // AnimatedDefaultTextStyle（Text 本身不带 style）。
    final songPill = find.byKey(const ValueKey('search-kind-song'));
    expect(songPill, findsOneWidget);
    final songStyle = tester.widget<AnimatedDefaultTextStyle>(
      find.descendant(
        of: songPill,
        matching: find.byType(AnimatedDefaultTextStyle),
      ),
    );
    expect(songStyle.style.color, isNotNull);
    expect(songStyle.style.color!.a, 1.0, reason: '文字必须完全不透明才可读');
  });

  // ── 6. Cupertino 刷新 / 加载 ──────────────────────────────────────────────

  testWidgets('Cupertino 刷新控件 + 橡皮筋物理，没有 Material RefreshIndicator', (
    tester,
  ) async {
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
    );
    expect(
      find.byType(CupertinoSliverRefreshControl, skipOffstage: false),
      findsOneWidget,
    );
    expect(find.byType(RefreshIndicator, skipOffstage: false), findsNothing);
    final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    final physics = scroll.physics!;
    expect(physics, isA<BouncingScrollPhysics>());
    expect(physics.parent, isA<AlwaysScrollableScrollPhysics>());
  });

  testWidgets('加载态用 CupertinoActivityIndicator，没有 CircularProgressIndicator', (
    tester,
  ) async {
    final gate = Completer<List<MusicSearchRow>>();
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) => gate.future,
    );
    await tester.enterText(find.byType(EditableText), '周杰伦');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(CupertinoActivityIndicator), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    gate.complete(const <MusicSearchRow>[]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  });

  // ── 7. 大标题淡出 ─────────────────────────────────────────────────────────

  testWidgets('滚动时 search-large-title 平滑淡出，p=0 时大标题仍在树上', (
    tester,
  ) async {
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
        for (var i = 0; i < 8; i++) songRow('歌$i'),
      ],
    );
    await tester.enterText(find.byType(EditableText), '周杰伦');
    await settle(tester);

    expect(find.byType(IosLargeTitle), findsOneWidget);
    expect(find.text('搜索'), findsOneWidget);
    var fade = tester.widget<Opacity>(
      find.byKey(const ValueKey<String>('search-large-title')),
    );
    expect(fade.opacity, closeTo(1.0, 0.01));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -80));
    await tester.pump();
    fade = tester.widget<Opacity>(
      find.byKey(const ValueKey<String>('search-large-title')),
    );
    expect(fade.opacity, lessThan(1.0));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pump();
    fade = tester.widget<Opacity>(
      find.byKey(const ValueKey<String>('search-large-title'),
          skipOffstage: false),
    );
    expect(fade.opacity, lessThan(0.5));
    expect(find.byType(IosLargeTitle, skipOffstage: false), findsOneWidget);
  });

  // ── 8. 长按锚点 / 活跃封面 ────────────────────────────────────────────────

  testWidgets('长按最佳结果行弹出菜单，活跃时显示 PlayingCoverOverlay', (
    tester,
  ) async {
    final state = AppState();
    final row = songRow('晴天');
    final activeBook = musicBook(row.song!);
    state.adoptRemote(activeBook);
    state.bookId = activeBook.id;
    state.playing = true;

    await pumpView(
      tester,
      state: state,
      rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
        row,
        songRow('夜曲'),
      ],
    );
    await tester.enterText(find.byType(EditableText), '晴天');
    await settle(tester);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('search-top-result')),
        matching: find.byType(PlayingCoverOverlay),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('search-top-result')),
        matching: find.byKey(const ValueKey('active-equalizer-bars')),
      ),
      findsOneWidget,
    );

    await tester.longPress(find.byKey(const ValueKey('search-top-result')));
    await settle(tester);
    expect(find.byKey(const ValueKey('ios-context-menu')), findsOneWidget);
    await tester.pump(const Duration(seconds: 3)); // drain toast timer
  });

  testWidgets('长按普通歌曲行弹出菜单', (tester) async {
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => <MusicSearchRow>[
        songRow('晴天'),
        songRow('夜曲'),
      ],
    );
    await tester.enterText(find.byType(EditableText), '周杰伦');
    await settle(tester);

    await tester.longPress(find.text('夜曲').first);
    await settle(tester);
    expect(find.byKey(const ValueKey('ios-context-menu')), findsOneWidget);
    await tester.pump(const Duration(seconds: 3)); // drain toast timer
  });

  // ── 9. B 站行反馈 ─────────────────────────────────────────────────────────

  testWidgets('点 B 站行：pending 时该行转圈，完成后收起', (tester) async {
    final gate = Completer<void>();
    final biliBook = RemoteBook(
      id: 'BV1test',
      title: '测试视频',
      artist: 'UP主',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      sourceId: RemoteBook.bili,
      episodeCount: 0,
      heat: 1000,
    );
    await pumpView(
      tester,
      rowSearcher: (kind, kw, sources) async => const <MusicSearchRow>[],
      biliSearcher: (kw, order) async => <RemoteBook>[biliBook],
      onOpenRemote: (book) => gate.future,
    );
    await tester.enterText(find.byType(EditableText), 'Adele');
    await settle(tester);

    expect(find.text('测试视频'), findsOneWidget);
    expect(find.byType(CupertinoActivityIndicator), findsNothing);

    await tester.tap(find.text('测试视频'));
    await tester.pump();

    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);

    gate.complete();
    await tester.pump();
    await tester.pump();

    expect(find.byType(CupertinoActivityIndicator), findsNothing);
  });
}


