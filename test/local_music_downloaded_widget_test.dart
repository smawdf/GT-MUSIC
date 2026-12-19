import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/downloaded_library.dart';
import 'package:gt_listen/home_widget_bridge.dart';
import 'package:gt_listen/local_music.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/downloaded_library_page.dart';
import 'package:gt_listen/ui/local_music_page.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:gt_listen/ui/shelf.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Task 12 的针对性回归：本地扫描 / 离线曲库 / 桌面小组件三条链路共用一套
/// 数据契约，这里用真实临时目录与 fake backend 把它们逐个钉住。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocalMusicStore.debugClearRegistry();
  });

  group('LocalTrack / LocalMusicStore', () {
    test('JSON 往返与 toBookAudio 产出可播放的单集', () {
      final track = LocalTrack(
        id: '7',
        uri: 'content://media/external/audio/media/7',
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
        durationSec: 269,
        sizeBytes: 9_000_000,
        dateAddedMs: 123,
        mimeType: 'audio/mpeg',
      );
      final restored = LocalTrack.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(jsonEncode(track.toJson())) as Map,
        ),
      );
      expect(restored, track);
      final book = restored.toBookAudio();
      expect(book.id, 'local:7');
      expect(book.artist, '周杰伦');
      expect(book.total, 1);
      expect(book.episodes.single.rid, 'local:7');
      expect(book.episodes.single.duration, 269);
      expect(LocalTrack.isLocalRid(book.episodes.single.rid), isTrue);

      final unknown = LocalTrack(
        id: '8',
        uri: '/tmp/a.mp3',
        title: 'A',
      ).toBookAudio();
      expect(unknown.artist, '未知歌手');
    });

    test('真目录扫描解析 歌手 - 歌名.mp3，Store 合并持久化后重读', () async {
      final dir = await Directory(
        '${Directory.systemTemp.path}/gt_local_music_task12',
      ).create(recursive: true);
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      await File('${dir.path}/周杰伦 - 晴天.mp3')
          .writeAsBytes(List<int>.filled(2048, 1));
      await File('${dir.path}/notes.txt').writeAsString('ignore');

      final backend = PlatformLocalMusicBackend();
      final scanned = await backend.scanDirectory(dir.path);
      expect(scanned.length, 1);
      expect(scanned.single.artist, '周杰伦');
      expect(scanned.single.title, '晴天');
      expect(scanned.single.sizeBytes, 2048);

      final prefs = await SharedPreferences.getInstance();
      final store = LocalMusicStore(
        backend: _FakeBackend(scan: LocalScanResult(tracks: scanned)),
        preferences: prefs,
      );
      await store.importDirectory(dir.path);
      expect(store.tracks.length, 1);
      expect(LocalMusicStore.uriForRid(scanned.single.rid), scanned.single.uri);
      expect(prefs.getStringList(LocalMusicStore.prefsKey)!.length, 1);

      final reloaded = LocalMusicStore(preferences: prefs);
      await reloaded.load();
      expect(reloaded.tracks.single.title, '晴天');
      await reloaded.remove(scanned.single.id);
      expect(reloaded.tracks, isEmpty);
      expect(LocalMusicStore.uriForRid(scanned.single.rid), isNull);

      await reloaded.importFiles(scanned);
      await reloaded.clear();
      expect(reloaded.tracks, isEmpty);
    });

    test('权限拒绝状态与错误文案能单独拿到', () async {
      final store = LocalMusicStore(
        backend: _FakeBackend(
          scan: const LocalScanResult(
            tracks: <LocalTrack>[],
            permissionDenied: true,
            error: '没有权限',
          ),
        ),
      );
      await store.scan();
      expect(store.permissionDenied, isTrue);
      expect(store.lastError, '没有权限');
      expect(store.scanning, isFalse);
    });

    testWidgets('本地音乐页：空态 → 扫描 → 列表 → 搜索 → 点击起播', (tester) async {
      final scanned = await tester.runAsync(() async {
        final dir = await Directory(
          '${Directory.systemTemp.path}/gt_local_music_widget_task12',
        ).create(recursive: true);
        addTearDown(() async {
          if (await dir.exists()) await dir.delete(recursive: true);
        });
        await File('${dir.path}/周杰伦 - 晴天.mp3')
            .writeAsBytes(List<int>.filled(2048, 1));
        await File('${dir.path}/柳爽 - 漠河舞厅.mp3')
            .writeAsBytes(List<int>.filled(4096, 1));
        final backend = PlatformLocalMusicBackend();
        return backend.scanDirectory(dir.path);
      });
      final store = LocalMusicStore(
        backend: _FakeBackend(scan: LocalScanResult(tracks: scanned!)),
      );
      LocalTrack? played;
      await tester.pumpWidget(
        MaterialApp(
          home: LocalMusicPage(
            store: store,
            state: AppState(),
            onClose: () {},
            onPlayTracks: (tracks, at) async {
              played = tracks[at];
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('未扫描到本地歌曲'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('local-music-empty-scan')));
      await tester.pump();
      await tester.pump();
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('漠河舞厅'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('local-music-search')),
        '漠河',
      );
      await tester.pump();
      expect(find.text('晴天'), findsNothing);
      expect(find.text('漠河舞厅'), findsOneWidget);

      await tester.tap(find.text('漠河舞厅'));
      await tester.pump();
      expect(played?.title, '漠河舞厅');
    });
  });

  group('DownloadedLibraryStore / Page', () {
    setUp(() async {
      AudioCache.useDirectory(
        Directory('${Directory.systemTemp.path}/gt_downloaded_task12'),
      );
      await AudioCache.clear();
    });
    tearDown(() async => AudioCache.clear());

    Future<File> cache(String bookId, String rid, {int extra = 700}) async {
      final file = await AudioCache.fileFor(bookId, rid);
      await file.writeAsBytes(
        List<int>.filled(AudioCache.minBytes + extra, 3),
        flush: true,
      );
      await AudioCache.markDone(file);
      return file;
    }

    test('记录 + 核验 + 自动发现旧缓存 + 删除同步', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = DownloadedLibraryStore(preferences: prefs);
      final file = await cache('book1', 'r1', extra: 1024);
      final size = await file.length();
      await store.record(
        DownloadedEntry(
          bookId: 'book1',
          rid: 'r1',
          title: '第一回',
          artist: '演播者',
          sizeBytes: 0,
          downloadedAtMs: 10,
        ),
      );
      final state = AppState();
      final verified = await store.loadVerified(state: state);
      expect(verified.entries.length, 1);
      expect(verified.entries.single.sizeBytes, size);
      expect(verified.totalBytes, size);

      // 旧缓存没有索引也能被自动补录。
      await cache('book2', 'r2');
      state.adoptRemote(
        BookAudio(
          id: 'book2',
          albumId: 0,
          title: '旧书',
          artist: '',
          total: 1,
          cover: '',
          palette: null,
          episodes: <Episode>[
            const Episode(index: 1, rid: 'r2', name: '旧缓存', duration: 30),
          ],
        ),
      );
      final again = await store.loadVerified(state: state);
      expect(again.entries.map((e) => e.key), contains('book2|r2'));

      await store.deleteEntry(again.entries.firstWhere((e) => e.rid == 'r1'));
      expect(await AudioCache.ready('book1', 'r1'), isNull);
      final left = await store.loadVerified(state: state);
      expect(left.entries.map((e) => e.rid), isNot(contains('r1')));
    });

    test('清空缓存时保留写手中已就绪的下载与索引', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = DownloadedLibraryStore(preferences: prefs);
      final keptFile = await cache('keep-book', 'keep-rid');
      final keptSize = await keptFile.length();
      await cache('drop-book', 'drop-rid');
      await store.record(
        DownloadedEntry(
          bookId: 'keep-book',
          rid: 'keep-rid',
          title: '写手中',
          sizeBytes: keptSize,
          downloadedAtMs: 20,
        ),
      );
      await store.record(
        const DownloadedEntry(
          bookId: 'drop-book',
          rid: 'drop-rid',
          title: '普通缓存',
          downloadedAtMs: 10,
        ),
      );

      final fresh = DownloadedLibraryStore(preferences: prefs);
      expect(AudioCache.claimWriting('keep-book', 'keep-rid'), isTrue);
      try {
        final remaining = await fresh.clearAll();
        expect(remaining.count, 1);
        expect(await AudioCache.ready('keep-book', 'keep-rid'), isNotNull);
        expect(await AudioCache.ready('drop-book', 'drop-rid'), isNull);
        expect(fresh.index.map((e) => e.key), <String>['keep-book|keep-rid']);
        final kept = fresh.index.single;
        expect(kept.title, '写手中');
        expect(kept.sizeBytes, keptSize);
        expect(kept.downloadedAtMs, 20);

        final reloaded = DownloadedLibraryStore(preferences: prefs);
        final verified = await reloaded.loadVerified(state: AppState());
        expect(
          verified.entries.map((e) => e.key),
          <String>['keep-book|keep-rid'],
        );
        expect(verified.entries.single.title, '写手中');
        expect(verified.entries.single.downloadedAtMs, 20);
      } finally {
        AudioCache.releaseWriting('keep-book', 'keep-rid');
      }

      final cleared = await fresh.clearAll();
      expect(cleared.isEmpty, isTrue);
      expect(fresh.index, isEmpty);
      expect(await AudioCache.ready('keep-book', 'keep-rid'), isNull);
    });

    testWidgets('页面：汇总、分类过滤、单条删除', (tester) async {
      final store = (await tester.runAsync(() async {
        final prefs = await SharedPreferences.getInstance();
        final s = DownloadedLibraryStore(preferences: prefs);
        await cache('song1', 's1', extra: 100);
        await cache('audio1', 'a1', extra: 200);
        await s.record(
          DownloadedEntry(
            bookId: 'song1',
            rid: 's1',
            title: '下载歌曲',
            artist: '歌手',
            sizeBytes: AudioCache.minBytes + 100,
            downloadedAtMs: 20,
            isMusic: true,
          ),
        );
        await s.record(
          DownloadedEntry(
            bookId: 'audio1',
            rid: 'a1',
            title: '下载有声书',
            artist: '主播',
            sizeBytes: AudioCache.minBytes + 200,
            downloadedAtMs: 10,
            isMusic: false,
          ),
        );
        return s;
      }))!;

      DownloadedEntry? played;
      await tester.pumpWidget(
        MaterialApp(
          home: DownloadedLibraryPage(
            store: store,
            state: AppState(),
            onClose: () {},
            onPlayTracks: (entries, at) async => played = entries[at],
          ),
        ),
      );
      for (var i = 0; i < 20 && find.text('下载歌曲').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }

      expect(find.text('2 首已下载 · 128 KB'), findsOneWidget);
      expect(find.text('下载歌曲'), findsOneWidget);
      expect(find.text('下载有声书'), findsOneWidget);

      await tester.tap(find.text('下载歌曲'));
      await tester.pump();
      expect(played?.title, '下载歌曲');

      // 行尾不在裸放垃圾桶：⋯ 菜单里才有「从下载移除」，并经过二次确认。
      await tester.tap(find.byKey(const ValueKey('downloaded-more-song1-s1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从下载移除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除下载'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 20 && find.text('下载歌曲').evaluate().isNotEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('下载歌曲'), findsNothing);
      final readyAfter = await tester.runAsync(
        () => AudioCache.ready('song1', 's1'),
      );
      expect(readyAfter, isNull);
    });
  });

  group('HomeWidgetBridge', () {
    test('状态去重、变更重推、三种动作分发', () async {
      final backend = _FakeWidgetBackend();
      final bridge = HomeWidgetBridge(backend: backend);
      final state = const HomeWidgetState(
        title: '晴天',
        artist: '周杰伦',
        playing: true,
        accentColor: 0xFFFF0000,
      );
      await bridge.push(state);
      await bridge.push(state);
      expect(backend.pushes.length, 1);
      await bridge.push(
        const HomeWidgetState(
          title: '晴天',
          artist: '周杰伦',
          playing: false,
          accentColor: 0xFFFF0000,
        ),
      );
      expect(backend.pushes.length, 2);

      final actions = <HomeWidgetAction>[];
      bridge.bindActions(actions.add);
      backend.fire(HomeWidgetAction.prev);
      backend.fire(HomeWidgetAction.toggle);
      backend.fire(HomeWidgetAction.next);
      expect(actions, <HomeWidgetAction>[
        HomeWidgetAction.prev,
        HomeWidgetAction.toggle,
        HomeWidgetAction.next,
      ]);
      bridge.dispose();
      expect(backend.handler, isNull);

      final map = state.toMap();
      expect(map['title'], '晴天');
      expect(state.hashCode, state.hashCode);
      expect(
        state ==
            const HomeWidgetState(
              title: '晴天',
              artist: '周杰伦',
              playing: true,
              accentColor: 0xFFFF0000,
            ),
        isTrue,
      );
    });

    test('非 Android 平台通道实现安全 no-op，绝不调用未注册通道', () async {
      if (Platform.isAndroid) return;
      final backend = PlatformHomeWidgetBackend(
        channel: const MethodChannel('gt_should_not_be_called'),
      );
      await backend.push(
        const HomeWidgetState(
          title: '',
          artist: '',
          playing: false,
          accentColor: 0,
        ),
      );
      backend.setActionHandler((_) {});
      final music = PlatformLocalMusicBackend(
        channel: const MethodChannel('gt_should_not_be_called_music'),
      );
      final result = await music.scanMediaStore();
      expect(result.tracks, isEmpty);
      expect(result.permissionDenied, isFalse);
    });
  });

  testWidgets('ShelfView 的「已下载」「本地音乐」入口派发正确 kind', (tester) async {
    final requests = <MusicListRequest>[];
    await tester.pumpWidget(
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
                state: AppState(),
                palette: CoverPalette.fallback,
                onOpenBook: (id) async {},
                onOpenDiscover: () {},
                onOpenMusicList: requests.add,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -260));
    await tester.pump();
    await tester.tap(find.text('已下载'));
    await tester.pump();
    await tester.tap(find.text('本地音乐'));
    await tester.pump();
    expect(requests.map((r) => r.kind), <MusicListKind>[
      MusicListKind.downloaded,
      MusicListKind.localMusic,
    ]);
  });

  test('Android 小组件 XML / Manifest 静态结构齐全', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(manifest, contains('.MusicAppWidgetProvider'));
    expect(manifest, contains('@xml/music_widget_info'));
    expect(manifest, contains('android.permission.READ_MEDIA_AUDIO'));
    expect(manifest, contains('android:screenOrientation="portrait"'));
    for (final path in <String>[
      'android/app/src/main/kotlin/com/yg/gt_listen/MusicAppWidgetProvider.kt',
      'android/app/src/main/res/layout/widget_music_player.xml',
      'android/app/src/main/res/xml/music_widget_info.xml',
      'android/app/src/main/res/drawable/widget_bg_rounded.xml',
      'android/app/src/main/res/drawable/ic_widget_prev.xml',
      'android/app/src/main/res/drawable/ic_widget_play.xml',
      'android/app/src/main/res/drawable/ic_widget_pause.xml',
      'android/app/src/main/res/drawable/ic_widget_next.xml',
      'android/app/src/main/res/drawable/ic_widget_note.xml',
      'android/app/src/main/res/values/strings.xml',
    ]) {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: '$path 不存在');
      if (path.endsWith('.xml')) {
        expect(file.readAsStringSync(), contains('<'));
      }
    }
  });
}

class _FakeBackend implements LocalMusicBackend {
  _FakeBackend({required this.scan});

  final LocalScanResult scan;

  @override
  Future<LocalScanResult> scanMediaStore() async => scan;

  @override
  Future<List<LocalTrack>> scanDirectory(String path) async => scan.tracks;
}

class _FakeWidgetBackend implements HomeWidgetBackend {
  final List<HomeWidgetState> pushes = <HomeWidgetState>[];
  void Function(HomeWidgetAction action)? handler;

  @override
  Future<void> push(HomeWidgetState state) async => pushes.add(state);

  @override
  void setActionHandler(void Function(HomeWidgetAction action)? h) =>
      handler = h;

  void fire(HomeWidgetAction action) => handler?.call(action);
}
