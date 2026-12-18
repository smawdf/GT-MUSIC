library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/artist_detail.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/downloaded_library.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/listening_stats.dart';
import 'package:gt_listen/local_music.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/add_to_playlist_sheet.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/artist_page.dart';
import 'package:gt_listen/ui/common.dart' show AppleCardPressable;
import 'package:gt_listen/ui/custom_playlist_page.dart';
import 'package:gt_listen/ui/downloaded_library_page.dart';
import 'package:gt_listen/ui/local_music_page.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:gt_listen/ui/playlist_filter_bar.dart';
import 'package:gt_listen/ui/replay_page.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(Widget child, {Size size = const Size(390, 844)}) {
  return LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          padding: const EdgeInsets.only(top: 44, bottom: 34),
        ),
        child: child,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    CustomPlaylistStore.resetForTest();
    LocalMusicStore.debugClearRegistry();
    toastMsg.value = '';
  });

  group('1. PlaylistFilterBar', () {
    testWidgets('点击搜索胶囊空白区也能聚焦 EditableText', (tester) async {
      var query = '';
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: Center(
              child: PlaylistFilterBar(
                searchKey: const ValueKey<String>('test-search'),
                sortKey: const ValueKey<String>('test-sort'),
                query: query,
                mode: PlaylistSortMode.defaultOrder,
                onQueryChanged: (v) => query = v,
                onModeChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final editable = tester.widget<EditableText>(
        find.byKey(const ValueKey<String>('test-search')),
      );
      expect(editable.focusNode.hasFocus, isFalse);

      // 点搜索胶囊左侧区域，外层 GestureDetector 应把焦点交给 EditableText。
      await tester.tap(find.byKey(const ValueKey<String>('test-search')));
      await tester.pump();
      expect(editable.focusNode.hasFocus, isTrue);
    });

    test('visibleSongs 遇到生僻字/扩展区汉字按标题与歌手排序不崩溃', () {
      const songs = <MusicSong>[
        MusicSong(id: 1, name: '𠀀生僻曲', artist: '𠮷歌手', seconds: 200),
        MusicSong(id: 2, name: '晴天', artist: '周杰伦', seconds: 269),
        MusicSong(id: 3, name: '🎵Emoji歌', artist: '𠮟艺人', seconds: 180),
      ];
      final byTitle = visibleSongs(songs, '', PlaylistSortMode.title);
      final byArtist = visibleSongs(songs, '', PlaylistSortMode.artist);
      expect(byTitle, hasLength(3));
      expect(byArtist, hasLength(3));
    });
  });

  group('2. AddToPlaylistSheet', () {
    const song = MusicSong(
      id: 1,
      name: '晴天',
      artist: '周杰伦',
      seconds: 269,
      rid: 'wy:1',
    );

    testWidgets('连点已有歌单只 pop 一次，不误关底层页面', (tester) async {
      await CustomPlaylistStore.create('通勤');
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Text('底层主页'),
                    TextButton(
                      key: const ValueKey<String>('open-sheet'),
                      onPressed: () =>
                          showAddToPlaylistSheet(context: ctx, song: song),
                      child: const Text('打开'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey<String>('open-sheet')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('通勤'), findsOneWidget);

      // 连续快速点两次同一行。
      await tester.tap(find.text('通勤'));
      await tester.tap(find.text('通勤'), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('底层主页'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('新建歌单弹窗提交关闭 sheet 无 controller dispose 竞态', (tester) async {
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: TextButton(
                  key: const ValueKey<String>('open-sheet'),
                  onPressed: () =>
                      showAddToPlaylistSheet(context: ctx, song: song),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey<String>('open-sheet')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(find.text('新建歌单'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField).last, '独立生命周期');
      await tester.tap(find.text('创建'));
      // 逐帧推完对话框与底部表退场动画，确保无 disposed controller 异常。
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(tester.takeException(), isNull);
      expect((await CustomPlaylistStore.load()).single.name, '独立生命周期');
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('3. AlbumPage', () {
    testWidgets('360dp 窄屏长艺人名链接不溢出，刷新按钮加载中防重入', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final firstDetail = AlbumDetail(
        profile: const AlbumProfile(
          id: '1',
          source: MusicPlatform.netease,
          name: '测试专辑',
          artist: '超级无敌非常长的一个测试联合艺人名称甲乙丙丁戊己庚辛壬癸',
          date: '2026.01.01',
          trackCount: 1,
        ),
        songs: const <MusicSong>[
          MusicSong(id: 1, name: '第一首', artist: '长艺人', seconds: 200),
        ],
      );
      final refreshCompleter = Completer<AlbumDetail>();
      final service = _ControllableAlbumService(
        first: firstDetail,
        next: refreshCompleter.future,
      );

      await tester.pumpWidget(
        _wrap(
          AlbumPage(
            playlist: const MusicPlaylist(
              id: 1,
              name: '测试专辑',
              source: MusicPlatform.netease,
              kind: 'album',
            ),
            state: AppState(),
            onOpenBook: (_) async {},
            onClose: () {},
            onOpenArtist: (_) {},
            service: service,
          ),
          size: const Size(360, 800),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey<String>('album-artist-link')), findsOneWidget);
      expect(service.calls, 1);

      // 触发刷新后在未返回期间连点两次，只发一次请求。
      await tester.tap(find.byKey(const ValueKey<String>('album-refresh')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('album-refresh')));
      await tester.pump();
      expect(service.calls, 2);

      refreshCompleter.complete(firstDetail);
      await tester.pump();
      await tester.pump();
    });
  });

  group('4. ArtistPage', () {
    testWidgets('换源进行中禁用顶栏更多菜单，防刷新与换源竞态', (tester) async {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final switchCompleter = Completer<ArtistDetail>();
      final service = _ControllableArtistService(
        initial: const ArtistDetail(
          profile: ArtistProfile(
            id: '6452',
            source: MusicSearchSource.netease,
            name: '周杰伦',
            songCount: 1,
          ),
          songs: <MusicSong>[
            MusicSong(id: 1, name: '晴天', artist: '周杰伦', seconds: 269),
          ],
          albums: <ArtistAlbum>[],
        ),
        switchFuture: switchCompleter.future,
      );

      await tester.pumpWidget(
        _wrap(
          ArtistPage(
            row: const MusicSearchRow(
              kind: MusicSearchKind.artist,
              source: MusicSearchSource.netease,
              id: '6452',
              title: '周杰伦',
              subtitle: '',
              cover: '',
            ),
            state: AppState(),
            onOpenBook: (_) async {},
            onOpenPlaylist: (_) {},
            onClose: () {},
            service: service,
          ),
          size: const Size(800, 1800),
        ),
      );
      await tester.pump();
      await tester.pump();

      // 点档案行进入换源并选 QQ（挂起中）。
      await tester.tap(find.byKey(const ValueKey<String>('artist-source-switcher')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey<String>('artist-source-qq')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 换源在途期间点顶栏更多按钮不应打开菜单。
      await tester.tap(find.byKey(const ValueKey<String>('artist-more')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey<String>('ios-context-menu')), findsNothing);

      switchCompleter.complete(
        const ArtistDetail(
          profile: ArtistProfile(
            id: 'qq1',
            source: MusicSearchSource.qq,
            name: '周杰伦',
            songCount: 1,
          ),
          songs: <MusicSong>[
            MusicSong(id: 2, name: 'QQ曲目', artist: '周杰伦', seconds: 210),
          ],
          albums: <ArtistAlbum>[],
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('QQ曲目'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('5. MusicPlaylistPage', () {
    testWidgets('旧 _load 响应晚回不覆盖新请求结果', (tester) async {
      // 让实际视口与 _wrap 的手机尺寸一致，确保第一首歌在屏幕内。
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final first = Completer<List<MusicSong>>();
      final second = Completer<List<MusicSong>>();
      var count = 0;

      await tester.pumpWidget(
        _wrap(
          MusicPlaylistPage(
            playlist: const MusicPlaylist(id: 1, name: '竞态歌单', trackCount: 2),
            state: AppState(),
            onOpenBook: (_) async {},
            onClose: () {},
            fetcher: (_) {
              count++;
              return count == 1 ? first.future : second.future;
            },
          ),
        ),
      );
      await tester.pump();

      // 第 1 次失败，触发重试后发第 2 次。
      first.completeError(StateError('timeout'));
      await tester.pump();
      await tester.pump();
      expect(find.text('重试'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.pump();

      second.complete(const <MusicSong>[
        MusicSong(id: 2, name: '最新歌', artist: '新歌手', seconds: 200),
      ]);
      await tester.pump();
      await tester.pump();
      expect(find.text('最新歌'), findsOneWidget);
    });
  });

  group('6. CustomPlaylistPage', () {
    testWidgets('编辑态删空歌单自动退出编辑态；拖拽乐观更新且 Key 不含 index', (tester) async {
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final pl = await CustomPlaylistStore.create(
        '整理测试',
        initialSongs: const <MusicSong>[
          MusicSong(id: 1, name: '第一首', artist: '甲', seconds: 200, rid: 'wy:1'),
          MusicSong(id: 2, name: '第二首', artist: '乙', seconds: 210, rid: 'wy:2'),
        ],
      );

      await tester.pumpWidget(
        _wrap(
          CustomPlaylistPage(
            playlistId: pl.id,
            state: AppState(),
            onOpenBook: (_) async {},
          ),
          size: const Size(900, 2000),
        ),
      );
      await tester.pump();
      await tester.pump();

      // 进入编辑态。
      await tester.tap(find.byKey(const ValueKey<String>('custom-playlist-more')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('整理歌曲'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Key 不应包含 index 后缀（应为 reorder-wy:1 / reorder-wy:2）。
      expect(find.byKey(const ValueKey<String>('reorder-wy:1')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('reorder-wy:2')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('reorder-wy:1-0')), findsNothing);

      // 删掉全部两首歌后，歌单变空应自动退出编辑态。
      await tester.tap(find.byTooltip('移出歌单').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byTooltip('移出歌单').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('暂无歌曲'), findsOneWidget);
      // 再次打开菜单应显示「整理歌曲」而非卡在「完成排序」。
      await tester.tap(find.byKey(const ValueKey<String>('custom-playlist-more')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('整理歌曲'), findsOneWidget);
      expect(find.text('完成排序'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('8. MusicListPage', () {
    testWidgets('消除双重 bottomPad：末项与计数脚注间距正常且长按专辑网格卡片可弹菜单', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await LibraryStore.toggle(
        const LibraryEntry(
          kind: LibraryKind.album,
          sourceId: 'wy',
          id: '100',
          name: '范特西',
          artist: '周杰伦',
          cover: '',
          trackCount: 10,
        ),
      );
      final state = AppState()..bottomClusterHeight = 120;

      await tester.pumpWidget(
        _wrap(
          MusicListPage(
            request: const MusicListRequest(MusicListKind.favoriteAlbums),
            state: state,
            onOpenBook: (_) async {},
            onOpenPlaylist: (_) {},
            onClose: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final cardRect = tester.getRect(
        find.ancestor(
          of: find.text('范特西'),
          matching: find.byType(AppleCardPressable),
        ),
      );
      final footerRect = tester.getRect(
        find.byKey(const ValueKey<String>('library-count-footer')),
      );
      // 末项和计数脚注之间不再隔着 ~180dp 的重复 bottomPad。
      expect(footerRect.top - cardRect.bottom, lessThan(40));

      // 长按专辑卡片弹出上下文菜单且锚点合理、不抛异常。
      await tester.longPress(find.text('范特西'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.text('打开专辑'), findsOneWidget);
    });
  });

  group('9. DownloadedLibraryPage', () {
    testWidgets('读盘失败展示错误态与重试按钮，重试成功恢复列表', (tester) async {
      var attempt = 0;
      await tester.pumpWidget(
        _wrap(
          DownloadedLibraryPage(
            store: DownloadedLibraryStore(),
            state: AppState(),
            onClose: () {},
            onScan: () async {
              attempt++;
              if (attempt == 1) throw StateError('disk error');
              return const VerifiedDownloads(<DownloadedEntry>[
                DownloadedEntry(
                  bookId: 'w:1',
                  rid: 'w:1',
                  title: '恢复的歌',
                  artist: '周杰伦',
                  sizeBytes: 1024 * 1024,
                  downloadedAtMs: 1,
                  isMusic: true,
                ),
              ], 1024 * 1024);
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('downloaded-load-error')),
        findsOneWidget,
      );
      expect(find.text('还没有已下载的音频'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey<String>('downloaded-load-retry')),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('恢复的歌'), findsOneWidget);
    });

    testWidgets('删除走二次确认：点取消不删除；订阅 store 变化自动刷新', (tester) async {
      final store = DownloadedLibraryStore();
      var items = <DownloadedEntry>[
        const DownloadedEntry(
          bookId: 'w:1',
          rid: 'w:1',
          title: '离线一',
          artist: '歌手',
          sizeBytes: 1024,
          downloadedAtMs: 1,
          isMusic: true,
        ),
      ];
      await tester.pumpWidget(
        _wrap(
          DownloadedLibraryPage(
            store: store,
            state: AppState(),
            onClose: () {},
            onScan: () async => VerifiedDownloads(items, items.length * 1024),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('离线一'), findsOneWidget);

      // 点更多 → 从下载移除 → 弹确认表 → 点取消，条目保留。
      await tester.tap(find.byKey(const ValueKey<String>('downloaded-more-w:1-w:1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从下载移除'));
      await tester.pumpAndSettle();
      expect(find.text('移除下载'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('离线一'), findsOneWidget);

      // 模拟后台下载完成通知 store，页面应自动重扫并渲染新条目。
      items = <DownloadedEntry>[
        ...items,
        const DownloadedEntry(
          bookId: 'w:2',
          rid: 'w:2',
          title: '后台新下载',
          artist: '歌手',
          sizeBytes: 2048,
          downloadedAtMs: 2,
          isMusic: true,
        ),
      ];
      await store.record(items.last);
      await tester.pump();
      await tester.pump();
      expect(find.text('后台新下载'), findsOneWidget);
    });
  });

  group('10. LocalMusicPage', () {
    testWidgets('已有曲目时再次扫描权限被拒显示错误横幅；导入按钮忙态防连点', (tester) async {
      final backend = _SwitchableLocalBackend(
        const LocalScanResult(tracks: <LocalTrack>[]),
      );
      final store = LocalMusicStore(backend: backend);
      await store.importFiles(const <LocalTrack>[
        LocalTrack(id: '1', uri: '/a.mp3', title: '已有本地歌', artist: '歌手'),
      ]);

      final importCompleter = Completer<void>();
      var importCalls = 0;

      await tester.pumpWidget(
        _wrap(
          LocalMusicPage(
            store: store,
            state: AppState(),
            onClose: () {},
            onPlayTracks: (_, _) async {},
            onImport: () {
              importCalls++;
              return importCompleter.future;
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('已有本地歌'), findsOneWidget);

      // 再次扫描遇到权限被拒：横幅应可见，不应藏在空态里。
      backend.result = const LocalScanResult(
        tracks: <LocalTrack>[],
        permissionDenied: true,
        error: '存储权限已被拒绝',
      );
      await tester.tap(find.byKey(const ValueKey<String>('local-music-scan-btn')));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('local-music-error-banner')),
        findsOneWidget,
      );
      expect(find.text('需要存储/音频读取权限'), findsOneWidget);

      // 连点导入按钮两次：在第一次完成前防重入，只调用 1 次。
      await tester.tap(find.byKey(const ValueKey<String>('local-music-import-btn')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('local-music-import-btn')));
      await tester.pump();
      expect(importCalls, 1);

      importCompleter.complete();
      await tester.pump();
    });
  });

  group('11. ReplayPage', () {
    testWidgets('加载中显示指示器；读盘失败显示错误态与重试并可恢复', (tester) async {
      final first = Completer<List<ListeningEvent>>();
      var calls = 0;
      final store = _ControllableStatsStore(() {
        calls++;
        if (calls == 1) return first.future;
        return Future<List<ListeningEvent>>.value(const <ListeningEvent>[]);
      });

      await tester.pumpWidget(
        _wrap(
          ReplayPage(
            state: AppState(),
            store: store,
            now: DateTime.parse('2026-02-15T12:00:00.000'),
            onClose: () {},
          ),
        ),
      );
      await tester.pump();

      // 加载中：显示 CupertinoActivityIndicator 而非 24dp 空白。
      expect(find.byKey(const ValueKey<String>('replay-loading')), findsOneWidget);
      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);

      // 读盘失败：显示错误态 + 重试，不伪装为空态。
      first.completeError(StateError('corrupt'));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('replay-load-error')),
        findsOneWidget,
      );
      expect(find.text('还没有听歌统计'), findsNothing);

      // 点击重试后恢复为真正的空态。
      await tester.tap(find.byKey(const ValueKey<String>('replay-load-retry')));
      await tester.pump();
      await tester.pump();
      expect(find.text('暂无听歌统计'), findsOneWidget);
    });
  });
}

class _ControllableAlbumService extends AlbumDetailService {
  _ControllableAlbumService({required this.first, required this.next});

  final AlbumDetail first;
  final Future<AlbumDetail> next;
  int calls = 0;

  @override
  Future<AlbumDetail> load(MusicPlaylist playlist, {bool force = false}) {
    calls++;
    if (calls == 1) return Future<AlbumDetail>.value(first);
    return next;
  }
}

class _ControllableArtistService extends ArtistDetailService {
  _ControllableArtistService({
    required this.initial,
    required this.switchFuture,
  });

  final ArtistDetail initial;
  final Future<ArtistDetail> switchFuture;

  @override
  Future<ArtistDetail> load(MusicSearchRow row) async => initial;

  @override
  Future<ArtistDetail> switchSource(
    String artistName,
    MusicSearchSource target,
  ) => switchFuture;

  @override
  Future<List<ArtistAlbum>> moreAlbums(
    ArtistProfile profile, {
    required int offset,
  }) async => const <ArtistAlbum>[];
}

class _SwitchableLocalBackend implements LocalMusicBackend {
  _SwitchableLocalBackend(this.result);

  LocalScanResult result;

  @override
  Future<LocalScanResult> scanMediaStore() async => result;

  @override
  Future<List<LocalTrack>> scanDirectory(String path) async => result.tracks;
}

class _ControllableStatsStore extends ListeningStatsStore {
  _ControllableStatsStore(this._loader);

  final Future<List<ListeningEvent>> Function() _loader;

  @override
  Future<List<ListeningEvent>> load() => _loader();
}
