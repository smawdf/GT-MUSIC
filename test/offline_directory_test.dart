import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/downloads.dart';
import 'package:gt_listen/downloaded_library.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

const SourceSpec _spec = SourceSpec(
  id: 'offline_fake',
  platform: '测试',
  name: '离线测试链路',
  desc: '',
  seed: 0,
  fetch: _noFetch,
);

Future<String> _noFetch(String rid) async =>
    throw StateError('offline_directory_test 不走真实链路');

SourceRouter _router() => SourceRouter(
      customSpecs: const <SourceSpec>[_spec],
      byteProbe: (url) async => null,
    );

Future<File> _complete(File file) async {
  await file.writeAsBytes(List<int>.filled(AudioCache.minBytes + 128, 5), flush: true);
  await AudioCache.markDone(file);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late Directory offlineDir;
  late Directory legacyDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempRoot = await Directory.systemTemp.createTemp('gt_offline_dir_test_');
    legacyDir = Directory('${tempRoot.path}/gt_audio');
    offlineDir = Directory('${tempRoot.path}/gt_downloads');
    AudioCache.useDirectory(legacyDir);
    AudioCache.useOfflineDirectory(offlineDir);
  });

  tearDown(() async {
    AudioCache.useOfflineDirectory(null);
    AudioCache.useDirectory(null);
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('离线下载写入持久化目录，临时边播边缓存仍在原目录', () async {
    final state = AppState();
    state.db['b_off'] = BookAudio(
      id: 'b_off',
      albumId: 1,
      title: '离线书',
      artist: '作者',
      total: 1,
      cover: '',
      palette: CoverPalette.fallback,
      episodes: <Episode>[
        Episode(index: 1, rid: 'r_off', name: '第1回', duration: 0),
      ],
    );
    state.dbReady = true;
    state.setBook('b_off');
    state.setEpisode(1);
    addTearDown(state.dispose);

    final router = _router();
    addTearDown(router.dispose);
    final manager = DownloadManager(
      state: state,
      sources: router,
      resolve: (rid, {exclude}) async =>
          Resolved('https://example.com/$rid.mp3', _spec, 1),
      fetch: (uri, headers, part, canceled, [onProgress]) async {
        expect(part.path, startsWith(offlineDir.path));
        final bytes = List<int>.filled(AudioCache.minBytes + 64, 9);
        await part.writeAsBytes(bytes, flush: true);
        return bytes.length;
      },
    );
    addTearDown(manager.dispose);

    await manager.start('b_off');

    final persistent = await AudioCache.offlineFileFor('b_off', 'r_off');
    expect(await persistent.exists(), isTrue);
    expect(await File('${persistent.path}.done').exists(), isTrue);
    expect(await AudioCache.ready('b_off', 'r_off'), persistent.path);

    // 临时缓存目录没有这一集：边播边缓存与离线下载各归其位。
    final temp = await AudioCache.fileFor('b_off', 'r_off');
    expect(await temp.exists(), isFalse);
    expect((await AudioCache.usage()).count, 0);
    expect((await AudioCache.offlineUsage()).count, 1);
  });

  test('双路兼容：ready/readyRids 优先持久化目录，未命中回落旧临时目录', () async {
    final legacy = await _complete(await AudioCache.fileFor('b_old', 'r_legacy'));
    expect(await AudioCache.ready('b_old', 'r_legacy'), legacy.path);
    expect(
      await AudioCache.readyRids('b_old', const <String>['r_legacy', 'r_missing']),
      <String>{'r_legacy'},
    );

    final persistent =
        await _complete(await AudioCache.offlineFileFor('b_old', 'r_legacy'));
    expect(await AudioCache.ready('b_old', 'r_legacy'), persistent.path);
    expect(
      await AudioCache.readyRids('b_old', const <String>['r_legacy']),
      <String>{'r_legacy'},
    );
  });

  test('clear() 只清临时缓存，不误删持久化离线下载', () async {
    final temp = await _complete(await AudioCache.fileFor('b1', 'r_temp'));
    final offline =
        await _complete(await AudioCache.offlineFileFor('b1', 'r_offline'));

    await AudioCache.clear();

    expect(await temp.exists(), isFalse);
    expect(await offline.exists(), isTrue);
    expect(await File('${offline.path}.done').exists(), isTrue);
    expect(await AudioCache.ready('b1', 'r_offline'), offline.path);
    expect((await AudioCache.usage()).count, 0);
    expect((await AudioCache.offlineUsage()).count, 1);
  });

  test('dropEpisode 与 DownloadedLibraryStore.deleteEntry 双路同步清理', () async {
    final entry = DownloadedEntry(
      bookId: 'b_del',
      rid: 'r_del',
      downloadedAtMs: 1,
    );
    final legacy = await _complete(await AudioCache.fileFor('b_del', 'r_del'));
    await _complete(await AudioCache.offlineFileFor('b_del', 'r_del'));

    final store = DownloadedLibraryStore(
      preferences: await SharedPreferences.getInstance(),
    );
    await store.record(entry);
    await store.deleteEntry(entry);

    expect(await legacy.exists(), isFalse);
    expect(await AudioCache.ready('b_del', 'r_del'), isNull);
    expect(store.index, isEmpty);
  });

  test('DownloadedLibraryStore.clearAll 同时清临时缓存与持久化离线下载', () async {
    await _complete(await AudioCache.fileFor('b_all', 'r_temp'));
    await _complete(await AudioCache.offlineFileFor('b_all', 'r_off'));
    final store = DownloadedLibraryStore(
      preferences: await SharedPreferences.getInstance(),
    );
    await store.record(
      DownloadedEntry(bookId: 'b_all', rid: 'r_off', downloadedAtMs: 1),
    );

    final remaining = await store.clearAll();

    expect(remaining.count, 0);
    expect(remaining.bytes, 0);
    expect(store.index, isEmpty);
    expect(await AudioCache.ready('b_all', 'r_off'), isNull);
  });
}
