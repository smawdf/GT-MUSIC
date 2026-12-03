/// 终审修复回归：本地/离线播放标识、材质档全局读口、缓存预算与自定义 EQ 的
/// 持久化、备份键、音乐库版本号、歌单身份判定、酷狗发行日期解析。
///
/// 每一条都是从「用户能看见的错」倒推出来的：
/// - 已下载单曲点了不响（registry 键少了 `local:` 前缀）；
/// - 关掉液态玻璃后展开态底栏仍挂库的折射组件；
/// - 外观页随手 new 的 SkinController 把材质档改回液态玻璃；
/// - 缓存上限拖了不落盘、EQ 曲线关一次就丢；
/// - 别处收藏完，我的收藏还是旧列表；
/// - 酷我曲目「加过还显示没加过」、酷狗专辑日期永远是「未知」。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/audio_eq.dart';
import 'package:gt_listen/core/liquid_glass.dart';
import 'package:gt_listen/core/nav_glass_shell.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/local_music.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/add_to_playlist_sheet.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ── 假 HttpClient（只喂一份 JSON，不打真实网络）─────────────────────────────

class _Reply {
  const _Reply(this.status, this.body);

  final int status;
  final String body;
}

class _FakeHttp implements HttpClient {
  _FakeHttp(this._reply);

  final _Reply _reply;
  final List<Uri> calls = <Uri>[];

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    calls.add(url);
    return _FakeRequest(_reply);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this.reply);

  final _Reply reply;

  @override
  HttpHeaders get headers => _FakeHeaders();

  @override
  Future<HttpClientResponse> close() async => _FakeResponse(reply);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = true}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(this.reply);

  final _Reply reply;

  @override
  int get statusCode => reply.status;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(reply.body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

MusicSong _song({
  required int id,
  required String name,
  String artist = '测试歌手',
  String rid = '',
  MusicPlatform source = MusicPlatform.netease,
}) => MusicSong(
  id: id,
  name: name,
  artist: artist,
  rid: rid,
  source: source,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // 全局读口是进程级的，测试之间必须复位。
    kGlassHiTrans = true;
    kGlassRefraction = kDefaultGlassRefraction;
    kGlassTransparency = kDefaultGlassTransparency;
  });

  tearDown(() {
    kGlassHiTrans = true;
    kGlassRefraction = kDefaultGlassRefraction;
    kGlassTransparency = kDefaultGlassTransparency;
  });

  // ── ① 缓存上限 / 自定义 EQ 的落盘 ─────────────────────────────────────────
  group('设置持久化', () {
    test('markAudioCacheBudgetMb 落盘 set.cacheBudgetMb，冷启动读得回来', () async {
      final state = AppState();
      await state.loadSettings();
      expect(state.audioCacheBudgetMb, 512, reason: '出厂默认');

      state.markAudioCacheBudgetMb(1024);
      // 等 unawaited(_saveFlags()) 落盘。
      await Future<void>.delayed(Duration.zero);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getInt('set.cacheBudgetMb'),
        1024,
        reason: '预算写在 _saveFlags 里，走 savePreferences 等于没写',
      );

      final restored = AppState();
      await restored.loadSettings();
      expect(restored.audioCacheBudgetMb, 1024);
    });

    test('关掉 EQ 再重启，自定义 5 段曲线还在', () async {
      final state = AppState();
      await state.loadSettings();

      state.markEqBands(const <double>[3, 1, 0, -2, 4]);
      expect(state.eqPreset, EqPreset.custom.id);
      await Future<void>.delayed(Duration.zero);

      // 关主开关做 A/B 对比（这一下会把 eqBands 清成 0、eqPreset 变 off）。
      state.setEqEnabled(false);
      expect(state.eqEnabled, isFalse);
      await Future<void>.delayed(Duration.zero);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('set.eqLastCustomBands'),
        isNotNull,
        reason: '自定义曲线必须自己落盘，否则重启就丢',
      );

      // 冷启动：重新读盘，再打开 EQ，曲线要原样回来。
      final restored = AppState();
      await restored.loadSettings();
      expect(restored.eqEnabled, isFalse);
      restored.setEqEnabled(true);
      expect(restored.eqPreset, EqPreset.custom.id);
      expect(restored.eqBands, <double>[3, 1, 0, -2, 4]);
    });
  });

  // ── ② 临时 SkinController 不许改全局材质读口 ─────────────────────────────
  test('随手 new 的 SkinController 不会覆盖 kGlassRefraction / kGlassTransparency', () async {
    kGlassRefraction = 0.11;
    kGlassTransparency = 0.22;
    final throwaway = SkinController();
    addTearDown(throwaway.dispose);
    expect(
      kGlassRefraction,
      0.11,
      reason: '构造函数是默认值持有者，不是真值来源；同步只发生在 load/reload/set',
    );
    expect(kGlassTransparency, 0.22);
    // 真值来源仍然会同步：两个 setter 就是那条路。
    await throwaway.setGlassRefraction(0.9);
    await throwaway.setGlassTransparency(0.8);
    expect(kGlassRefraction, 0.9);
    expect(kGlassTransparency, 0.8);
  });

  // ── ③ 总开关不再影响底栏：磨砂/纯色已取消，底栏永远是液态玻璃 ────────────
  testWidgets('kGlassHiTrans = false 时 MeiloDock 仍挂 GlassTabBar', (tester) async {
    const tabs = <MeiloDockTab>[
      MeiloDockTab(icon: AppIcons.navHome, label: '首页'),
      MeiloDockTab(icon: AppIcons.navDiscover, label: '发现'),
      MeiloDockTab(icon: AppIcons.navLibrary, label: '书库'),
      MeiloDockTab(icon: AppIcons.navSettings, label: '设置'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: MeiloDock(
                index: 0,
                dark: false,
                tabs: tabs,
                refraction: 0.0,
                transparency: 0.2,
                morph: const AlwaysStoppedAnimation<double>(0),
                onSelected: (_) {},
                onSearch: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 看穿一步：`navGlassShell` 现在会包一层 Builder，GlassTabBar 的 settings
    // 仍由 MeiloDock 直接给。
    expect(
      find.byType(GlassTabBar),
      findsOneWidget,
      reason: '总开关只影响播放页滑槽，底栏不再有纯色分支',
    );
    expect(find.byType(SolidNavSurface), findsNothing);
    final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(bar.settings!.thickness, 0.0);
  });

  // ── ④ 音乐库版本号 ───────────────────────────────────────────────────────
  test('LibraryStore.revision 在 toggle 之后自增', () async {
    final before = LibraryStore.revision.value;
    const entry = LibraryEntry(
      kind: LibraryKind.album,
      sourceId: 'wy',
      id: '123',
      name: '测试专辑',
    );
    final saved = await LibraryStore.toggle(entry);
    expect(saved, isTrue);
    expect(LibraryStore.revision.value, before + 1);

    // 取消收藏同样是一次写入，同样要通知。
    await LibraryStore.toggle(entry);
    expect(LibraryStore.revision.value, before + 2);

    await LibraryStore.remove(entry.key);
    expect(LibraryStore.revision.value, before + 3);
  });

  // ── ⑤ 歌单身份：酷我裸 rid 与 playRid 对齐 ───────────────────────────────
  group('AddToPlaylistSheet 的「已在歌单里」判定', () {
    Finder checkIn(String playlistId) => find.descendant(
      of: find.byKey(ValueKey<String>('add-to-$playlistId')),
      matching: find.byIcon(AppIcons.check),
    );

    testWidgets('酷我裸 rid（12345）能对上歌单里存的 kw:12345', (tester) async {
      final playlist = await CustomPlaylistStore.create(
        '通勤',
        initialSongs: <MusicSong>[
          _song(
            id: 12345,
            name: '已有',
            rid: 'kw:12345',
            source: MusicPlatform.kuwo,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AddToPlaylistSheet(
              // 列表点进来的酷我曲目 rid 是裸数字。
              song: _song(
                id: 12345,
                name: '已有',
                rid: '12345',
                source: MusicPlatform.kuwo,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(checkIn(playlist.id), findsOneWidget);
    });

    testWidgets('同名同歌手但 rid 不同的两首不互相误判', (tester) async {
      final playlist = await CustomPlaylistStore.create(
        '通勤',
        initialSongs: <MusicSong>[
          _song(
            id: 1,
            name: '同名',
            rid: 'kw:1',
            source: MusicPlatform.kuwo,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AddToPlaylistSheet(
              song: _song(
                id: 2,
                name: '同名',
                rid: 'kw:2',
                source: MusicPlatform.kuwo,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(checkIn(playlist.id), findsNothing);
    });
  });

  // ── ⑥ 酷狗专辑发行日期 ───────────────────────────────────────────────────
  test('AlbumDetailService 把酷狗字符串 publishtime 解析成 2025.08.15', () async {
    final client = _FakeHttp(
      _Reply(
        HttpStatus.ok,
        jsonEncode(<String, Object?>{
          'status': 1,
          'data': <String, Object?>{
            'albumid': 4242,
            'albumname': '测试专辑',
            'singername': '测试歌手',
            'imgurl': 'http://imge.kugou.com/soft/collection/{size}/4242.jpg',
            'publishtime': '2025-08-15 00:00:00',
            'intro': '简介',
            'songcount': 10,
          },
        }),
      ),
    );
    final service = AlbumDetailService(
      client: client,
      songFetcher: (MusicPlaylist _) async => const <MusicSong>[],
    );

    final detail = await service.load(
      const MusicPlaylist(
        id: 4242,
        name: '测试专辑',
        source: MusicPlatform.kugou,
      ),
    );

    expect(detail.profile.date, '2025.08.15');
    expect(detail.profile.name, '测试专辑');
    expect(client.calls.single.host, 'mobilecdn.kugou.com');
  });

  // ── ⑦ 备份键与文件导入的空正文文案 ───────────────────────────────────────
  group('SettingsBackup', () {
    test('导出并恢复 set.eqLastPreset', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'set.eqLastPreset': EqPreset.vocalBoost.id,
      });
      const backup = SettingsBackup();
      final body = await backup.exportJson();
      final exported =
          (jsonDecode(body) as Map)['prefs']! as Map<String, Object?>;
      expect(exported['set.eqLastPreset'], EqPreset.vocalBoost.id);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('set.eqLastPreset', EqPreset.bassBoost.id);
      final result = await backup.applyJson(body);
      expect(result.ok, isTrue);
      expect(prefs.getString('set.eqLastPreset'), EqPreset.vocalBoost.id);

      // 脏值一律拒收，本机当前值留着。
      final invalid = await backup.applyJson(
        jsonEncode(<String, Object?>{
          'app': SettingsBackup.appTag,
          'version': SettingsBackup.formatVersion,
          'prefs': <String, Object?>{'set.eqLastPreset': 'not-a-preset'},
        }),
      );
      expect(invalid.skipped, 1);
      expect(prefs.getString('set.eqLastPreset'), EqPreset.vocalBoost.id);
    });

    test('文件导入可以自带「备份文件是空的」', () async {
      const backup = SettingsBackup();
      expect((await backup.applyJson('   ')).error, '剪贴板是空的');
      expect(
        (await backup.applyJson('   ', emptyError: '备份文件是空的')).error,
        '备份文件是空的',
      );
    });
  });

  // ── ⑧ 已下载单曲的 rid 口径 ──────────────────────────────────────────────
  test('LocalTrack.localRidFor 与 toBookAudio 的单集 rid 完全一致', () {
    const entryKey = 'w1901371647|1901371647';
    final rid = LocalTrack.localRidFor(entryKey);
    expect(rid, 'local:w1901371647|1901371647');

    final track = LocalTrack(
      id: entryKey,
      uri: '/tmp/cache/abc.audio',
      title: '已下载单曲',
      durationSec: 208,
    );
    final book = track.toBookAudio();
    expect(book.id, rid);
    expect(book.episodes.single.rid, rid);
    // 播放器按 `local:` 前缀拦下来直接装载本地文件，所以前缀少一个字符都不行。
    expect(LocalTrack.isLocalRid(book.episodes.single.rid), isTrue);
    // 注册表也必须按同一个键写（见 main.dart 的 _playDownloadedTracks）。
    LocalMusicStore.debugRegisterUri(rid, track.uri);
    expect(LocalMusicStore.uriForRid(rid), track.uri);
    expect(LocalMusicStore.uriForRid(entryKey), isNull);
    LocalMusicStore.debugClearRegistry();
  });
}
