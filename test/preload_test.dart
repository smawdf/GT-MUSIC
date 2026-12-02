import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/preload.dart';
import 'package:gt_listen/source.dart';

void main() {
  // 目录共享，进出各清一次 —— 但只清本文件那一份：
  // 共用系统临时目录时，这里的 clear() 会顺手删掉别的测试文件正在用的缓存。
  setUp(() async {
    AudioCache.useDirectory(
      Directory('${Directory.systemTemp.path}/gt_audio_t_preload'),
    );
    await AudioCache.clear();
  });
  tearDown(() async => AudioCache.clear());

  const spec = SourceSpec(
    id: 'fake',
    platform: 'test',
    name: '测试链路',
    desc: '',
    seed: 0,
    fetch: _noFetch,
  );

  List<Episode> episodes(int n) => [
    for (var i = 0; i < n; i++)
      Episode(index: i + 1, rid: 'r${i + 1}', name: '', duration: 60),
  ];

  test('档位为 0 时一个请求都不发', () async {
    var calls = 0;
    final pre = Preloader(
      resolve: (rid) async => const Resolved('http://127.0.0.1/x', spec, 1),
      fetch: (uri, headers, part, cancelled) async {
        calls++;
        return 0;
      },
    );
    await pre.run(bookId: 't_pre', episodes: episodes(6), from: 0, ahead: 0);
    expect(calls, 0);
  });

  test('ahead=3 就只下当前回后面的三回', () async {
    final asked = <String>[];
    final pre = Preloader(
      resolve: (rid) async {
        asked.add(rid);
        return const Resolved('http://127.0.0.1/x', spec, 1);
      },
      fetch: _writePart,
    );
    await pre.run(bookId: 't_pre', episodes: episodes(6), from: 0, ahead: 3);
    expect(asked, ['r2', 'r3', 'r4']);
    for (final rid in ['r2', 'r3', 'r4']) {
      expect(await AudioCache.ready('t_pre', rid), isNotNull);
    }
    expect(await AudioCache.ready('t_pre', 'r1'), isNull);
    expect(await AudioCache.ready('t_pre', 'r5'), isNull);
  });

  test('到列表末尾就停，不会越界也不会重下当前集', () async {
    final asked = <String>[];
    final pre = Preloader(
      resolve: (rid) async {
        asked.add(rid);
        return const Resolved('http://127.0.0.1/x', spec, 1);
      },
      fetch: _writePart,
    );
    await pre.run(bookId: 't_pre', episodes: episodes(6), from: 4, ahead: 5);
    expect(asked, ['r6']);
  });

  test('已经缓存好的跳过，不重复占带宽', () async {
    final done = await AudioCache.fileFor('t_pre', 'r2');
    await done.writeAsBytes(List<int>.filled(AudioCache.minBytes + 10, 1));
    await AudioCache.markDone(done);

    final asked = <String>[];
    final pre = Preloader(
      resolve: (rid) async {
        asked.add(rid);
        return const Resolved('http://127.0.0.1/x', spec, 1);
      },
      fetch: _writePart,
    );
    await pre.run(bookId: 't_pre', episodes: episodes(4), from: 0, ahead: 3);
    expect(asked, ['r3', 'r4']);
  });

  test('stop() 之后这一轮不再继续', () async {
    late Preloader pre;
    var calls = 0;
    pre = Preloader(
      resolve: (rid) async => const Resolved('http://127.0.0.1/x', spec, 1),
      fetch: (uri, headers, part, cancelled) async {
        calls++;
        // 模拟「下载途中用户切了集」。
        pre.stop();
        return await _writePart(uri, headers, part, cancelled);
      },
    );
    await pre.run(bookId: 't_pre', episodes: episodes(6), from: 0, ahead: 3);
    expect(calls, 1);
  });

  test('字节不够的一律不盖完成章', () async {
    final pre = Preloader(
      resolve: (rid) async => const Resolved('http://127.0.0.1/x', spec, 1),
      fetch: (uri, headers, part, cancelled) async {
        await part.writeAsBytes(List<int>.filled(1024, 1));
        return 1024;
      },
    );
    await pre.run(bookId: 't_pre', episodes: episodes(3), from: 0, ahead: 2);
    expect(await AudioCache.ready('t_pre', 'r2'), isNull);
    expect(await AudioCache.ready('t_pre', 'r3'), isNull);
  });

  test('解析失败静默放弃，不留下半截文件', () async {
    final pre = Preloader(
      resolve: (rid) async => throw StateError('解析挂了'),
      fetch: _writePart,
    );
    await pre.run(bookId: 't_pre', episodes: episodes(3), from: 0, ahead: 2);
    expect(await AudioCache.usage().then((u) => u.count), 0);
  });

  test('runTargets：跨多本各下一回（音乐队列每首歌各自一本）', () async {
    final asked = <String>[];
    final pre = Preloader(
      resolve: (rid) async {
        asked.add(rid);
        return const Resolved('http://example.com/x', spec, 1);
      },
      fetch: _writePart,
    );
    await pre.runTargets([
      PreloadTarget(
        'song_a',
        Episode(index: 1, rid: 'ra', name: '', duration: 60),
      ),
      PreloadTarget(
        'song_b',
        Episode(index: 1, rid: 'rb', name: '', duration: 60),
      ),
    ]);
    expect(asked, ['ra', 'rb']);
    expect(await AudioCache.ready('song_a', 'ra'), isNotNull);
    expect(await AudioCache.ready('song_b', 'rb'), isNotNull);
  });
}

Future<String> _noFetch(String rid) async => '';

/// 假下载器：写够 minBytes 到 .part，返回字节数。
Future<int> _writePart(
  Uri uri,
  Map<String, String> headers,
  File part,
  bool Function() cancelled,
) async {
  final bytes = List<int>.filled(AudioCache.minBytes + 256, 7);
  await part.writeAsBytes(bytes);
  return bytes.length;
}
