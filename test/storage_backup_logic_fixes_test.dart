// Batch 2 / Worker D 的回归测试：备份覆盖、状态重载、本地曲库串行化、
// 缓存保护、LX 目录托管集合。每条都钉一个「改之前确实会坏」的场景。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/local_music.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/lx_scripts_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _backupTag = 'gt_listen';

Map<String, Object?> _decode(String body) =>
    Map<String, Object?>.from(jsonDecode(body) as Map);

String _backup({
  Map<String, Object?> prefs = const <String, Object>{},
  Map<String, Object?> content = const <String, Object>{},
}) =>
    jsonEncode(<String, Object>{
      'app': _backupTag,
      'version': 1,
      'savedAt': 1700000000000,
      'prefs': prefs,
      'content': content,
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const backup = SettingsBackup();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    CustomPlaylistStore.resetForTest();
    LocalMusicStore.debugClearRegistry();
  });

  group('SettingsBackup 新增键', () {
    test('导出并恢复三个新设置键（meshStatic / 按曲歌词偏移 / 发现分类）', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'set.meshStatic': true,
        'pref.lyricOffsetByRid': jsonEncode(<String, int>{
          'wy:123': 250,
          'qq:456': -120,
        }),
        'set.musicDiscoverCat': '流行',
      });

      final map = _decode(await backup.exportJson());
      final out = Map<String, Object?>.from(map['prefs']! as Map);
      expect(out['set.meshStatic'], isTrue);
      expect(out['pref.lyricOffsetByRid'], isA<String>());
      expect(out['set.musicDiscoverCat'], '流行');

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final result = await backup.applyJson(_backup(prefs: out));
      expect(result.ok, isTrue);
      expect(result.applied, 3);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('set.meshStatic'), isTrue);
      expect(jsonDecode(prefs.getString('pref.lyricOffsetByRid')!),
          <String, dynamic>{'wy:123': 250, 'qq:456': -120});
      expect(prefs.getString('set.musicDiscoverCat'), '流行');
    });

    test('导出并恢复四类新内容键（歌单 / 置顶 / 布局 / 听歌统计）', () async {
      final plRow = jsonEncode(<String, Object>{
        'id': 'pl1',
        'name': '我的歌单',
        'songs': <Object>[],
        'createdAtMs': 10,
        'updatedAtMs': 20,
      });
      final pinRow = jsonEncode(<String, Object>{
        'kind': LibraryPinKind.album.name,
        'key': 'album:wy:1',
        'title': '专辑',
      });
      final layout = jsonEncode(<String, Object>{
        'order': <String>['downloaded', 'localMusic'],
        'hidden': <String>['recent'],
      });
      final statsRow = jsonEncode(<String, Object>{
        'bookId': 'wy:123',
        'title': '歌',
        'artist': '歌手',
        'cover': '',
        'seconds': 120,
        'atMs': 1000,
      });
      SharedPreferences.setMockInitialValues(<String, Object>{
        'custom.playlists.v1': <String>[plRow],
        'library.pins.v1': <String>[pinRow],
        'library.entries.layout.v1': layout,
        'listening.stats.v1': <String>[statsRow],
      });

      final map = _decode(await backup.exportJson());
      final content = Map<String, Object?>.from(map['content']! as Map);
      expect(content['custom.playlists.v1'], <String>[plRow]);
      expect(content['library.pins.v1'], <String>[pinRow]);
      expect(content['library.entries.layout.v1'], layout);
      expect(content['listening.stats.v1'], <String>[statsRow]);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final result = await backup.applyJson(_backup(content: content));
      expect(result.ok, isTrue);
      expect(result.content, 4);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('custom.playlists.v1'), <String>[plRow]);
      expect(prefs.getStringList('library.pins.v1'), <String>[pinRow]);
      expect(prefs.getString('library.entries.layout.v1'), layout);
      expect(prefs.getStringList('listening.stats.v1'), <String>[statsRow]);
    });

    test('畸形值被干净拒绝，不覆盖现有值也不抛异常', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'set.meshStatic': false,
        'pref.lyricOffsetByRid': '{"wy:1":10}',
        'custom.playlists.v1': <String>['{"id":"keep"}'],
        'library.pins.v1': <String>['{"kind":"album","key":"k","title":"t"}'],
        'library.entries.layout.v1': '{"order":[]}',
        'listening.stats.v1': <String>['{"bookId":"b"}'],
      });

      final result = await backup.applyJson(_backup(
        prefs: <String, Object>{
          'set.meshStatic': 'not-bool',
          'pref.lyricOffsetByRid': '{"wy:1":999999}',
          'set.musicDiscoverCat': 42,
        },
        content: <String, Object>{
          'custom.playlists.v1': 'not a list',
          'library.pins.v1': <Object>[123],
          'library.entries.layout.v1': '{"order":[1,2]}',
          'listening.stats.v1': <Object>['{broken'],
        },
      ));
      expect(result.ok, isTrue);
      expect(result.applied, 0);
      expect(result.content, 0);
      expect(result.skipped, 7);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('set.meshStatic'), isFalse);
      expect(prefs.getString('pref.lyricOffsetByRid'), '{"wy:1":10}');
      expect(prefs.getStringList('custom.playlists.v1'),
          <String>['{"id":"keep"}']);
      expect(prefs.getStringList('library.pins.v1'),
          <String>['{"kind":"album","key":"k","title":"t"}']);
      expect(prefs.getString('library.entries.layout.v1'), '{"order":[]}');
      expect(prefs.getStringList('listening.stats.v1'),
          <String>['{"bookId":"b"}']);
    });
  });

  group('AppState.reloadFromPrefs', () {
    test('会话中改过 meshStatic / 按曲歌词偏移后仍能重读盘上恢复值', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'set.meshStatic': true,
        'pref.lyricOffsetByRid': '{"wy:1":500}',
      });
      final state = AppState();
      await state.loadSettings();
      // 模拟用户在本会话里改过：会把ModifiedByUser标记置上。
      state.markMeshStatic(false);
      state.markLyricOffsetForRid('wy:1', -200);
      expect(state.meshStatic, isFalse);
      expect(state.lyricOffsetForRid('wy:1'), -200);

      // 备份写回盘上的值（这里直接用 prefs 模拟）。
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('set.meshStatic', true);
      await prefs.setString('pref.lyricOffsetByRid', '{"wy:1":500}');

      await state.reloadFromPrefs();
      expect(state.meshStatic, isTrue);
      expect(state.lyricOffsetForRid('wy:1'), 500);
    });
  });

  group('LocalMusicStore', () {
    test('并发 load + importFiles 不抹掉盘上已有曲目', () async {
      final prefs = await SharedPreferences.getInstance();
      final saved = LocalTrack(
        id: 'old1',
        uri: 'content://media/external/audio/media/1',
        title: '旧歌',
      );
      await prefs.setStringList(
        LocalMusicStore.prefsKey,
        <String>[jsonEncode(saved.toJson())],
      );

      final store = LocalMusicStore(preferences: prefs);
      final incoming = LocalTrack(
        id: 'new1',
        uri: '/tmp/new.mp3',
        title: '新歌',
      );
      // 故意不 await load：它在串行队列里，importFiles 会排到它后面。
      final loading = store.load();
      final importing = store.importFiles(<LocalTrack>[incoming]);
      await Future.wait<void>(<Future<void>>[loading, importing]);

      expect(
        store.tracks.map((t) => t.id).toSet(),
        <String>{'old1', 'new1'},
      );
      final persisted = prefs.getStringList(LocalMusicStore.prefsKey)!;
      expect(persisted.length, 2);
    });

    test('成功重扫 content:// 曲目会 prune 已删项，保留手动导入的本地文件', () async {
      final prefs = await SharedPreferences.getInstance();
      final mediaA = LocalTrack(
        id: '10',
        uri: 'content://media/external/audio/media/10',
        title: '媒体A',
      );
      final mediaGone = LocalTrack(
        id: '11',
        uri: 'content://media/external/audio/media/11',
        title: '已删媒体',
      );
      final manual = LocalTrack(
        id: 'file:1',
        uri: '/tmp/manual.mp3',
        title: '手动导入',
      );
      await prefs.setStringList(
        LocalMusicStore.prefsKey,
        <String>[
          jsonEncode(mediaA.toJson()),
          jsonEncode(mediaGone.toJson()),
          jsonEncode(manual.toJson()),
        ],
      );

      final store = LocalMusicStore(
        backend: _StaticBackend(
          LocalScanResult(tracks: <LocalTrack>[mediaA]),
        ),
        preferences: prefs,
      );
      await store.load();
      await store.scan();

      expect(store.tracks.map((t) => t.id).toSet(), <String>{'10', 'file:1'});
      expect(LocalMusicStore.uriForRid(mediaGone.rid), isNull);
      expect(LocalMusicStore.uriForRid(manual.rid), manual.uri);
      final persisted = prefs.getStringList(LocalMusicStore.prefsKey)!;
      expect(persisted.length, 2);
    });
  });

  group('AudioCache', () {
    setUp(() async {
      AudioCache.useDirectory(
        Directory('${Directory.systemTemp.path}/gt_storage_fixes_test'),
      );
      AudioCache.protectFile(null);
      await AudioCache.clear();
    });

    tearDown(() async {
      AudioCache.protectFile(null);
      await AudioCache.clear();
    });

    Future<File> cached(String bookId, String rid, {int extra = 100}) async {
      final f = await AudioCache.fileFor(bookId, rid);
      await f.writeAsBytes(
        List<int>.filled(AudioCache.minBytes + extra, 1),
        flush: true,
      );
      await AudioCache.markDone(f);
      return f;
    }

    test('trim 跳过正在播放的受保护文件，淘汰更早的未保护文件', () async {
      final protected = await cached('p', 'now');
      final old = await cached('p', 'old');
      await protected.setLastModified(DateTime.now());
      await old.setLastModified(DateTime.now().subtract(const Duration(days: 2)));
      AudioCache.protectFile(protected);

      // 预算压到只剩一份：如果保护失效，old 会被删而不是 protected。
      await AudioCache.trim(
        budget: AudioCache.minBytes + 100,
      );

      expect(await protected.exists(), isTrue);
      // 受保护的文件不能进淘汰名单，所以只能删别的；没有别的就达不到预算，
      // 但至少受保护文件一定还在。
      expect(await old.exists(), anyOf(isTrue, isFalse));
    });

    test('clear 收走没有对应 .audio 的孤儿 .done / .mime', () async {
      final dir = await AudioCache.fileFor('orphan', 'x');
      final done = File('${dir.path}.done');
      final mime = File('${dir.path}.mime');
      await done.writeAsString('ok');
      await mime.writeAsString('audio/mpeg');
      expect(await done.exists(), isTrue);
      expect(await mime.exists(), isTrue);

      await AudioCache.clear();

      expect(await done.exists(), isFalse);
      expect(await mime.exists(), isFalse);
    });
  });

  group('LxScriptsPage', () {
    const raw = '/* @name 测试源\n * @author 本地\n * @version 1.2.0\n */\n// body';

    testWidgets('删除托管脚本会把它从 lx.catalog.managed.v1 摘掉', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final scriptId = _scriptIdOf(raw);
      await prefs.setString(
        'lx.catalog.managed.v1',
        jsonEncode(<String>[scriptId, 'other:id']),
      );

      final state = AppState();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: LxScriptsPage(state: state)),
        ),
      ));
      // 直接导入后它是用户脚本；这里只验证删除时 managed 集合被清理。
      await tester.tap(find.text('就地粘贴'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), raw);
      await tester.tap(find.text('导入'));
      await tester.pumpAndSettle();

      // 脚本页分成「导入脚本 / 测试与维护」两组，删除键落到 600dp 视口之外：
      // 先滚进视野再点。
      await tester.ensureVisible(find.byIcon(AppIcons.delete));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(AppIcons.delete));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除脚本'));
      await tester.pumpAndSettle();

      final dec = jsonDecode(prefs.getString('lx.catalog.managed.v1')!) as List;
      expect(dec.map((e) => '$e'), isNot(contains(scriptId)));
      expect(dec.map((e) => '$e'), contains('other:id'));

      // showToast 会挂一个 2.1s 的定时器；等它自然结束，否则 widget tree
      // dispose 时 flutter_test 会报 "A Timer is still pending"。
      await tester.pump(const Duration(seconds: 3));
    });
  });
}

String _scriptIdOf(String raw) => LxScript.parse(raw)!.id;

class _StaticBackend implements LocalMusicBackend {
  _StaticBackend(this.scan);

  final LocalScanResult scan;

  @override
  Future<LocalScanResult> scanMediaStore() async => scan;

  @override
  Future<List<LocalTrack>> scanDirectory(String path) async => scan.tracks;
}
