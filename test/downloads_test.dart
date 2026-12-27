import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/downloads.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';

/// 一条永远解析不出来的链路：这个文件里的下载全部走注入的假 implementation，
/// 谁要是漏了注入，测试应该当场炸，而不是悄悄去联网。
const SourceSpec _spec = SourceSpec(
  id: 'fake',
  platform: '测试',
  name: '测试链路',
  desc: '',
  seed: 0,
  fetch: _noFetch,
);

Future<String> _noFetch(String rid) async =>
    throw StateError('downloads_test 不走真实链路');

/// 假链路：记下「哪一回先被下」、可以按回目制造失败、也可以把某一集吊在半空，
/// 用来观察下载中的状态和取消时机。
class _Harness {
  /// 每集写入的字节数，远大于 [AudioCache.minBytes]，能通过「写满了才算数」的校验。
  static const int size = 96 * 1024;

  /// 被抓取的回目 rid，按先后顺序记录。测试靠它断言队列顺序。
  final List<String> order = <String>[];

  /// 这些回目只回 0 字节（模拟源站给空响应 / 半截断流）。
  final Set<String> busted = <String>{};

  /// 写完后制造真实文件系统故障，保留生产落盘流程。
  Future<void> Function(String rid, File part)? afterWrite;

  /// 第几次抓取要卡住（从 1 数，0 = 不卡）。
  int holdAt = 0;

  /// 卡住那次抓取的闸门，测试放行它才会继续。
  final Completer<void> gate = Completer<void>();

  final Map<int, Completer<void>> _marks = <int, Completer<void>>{};

  /// 第 [n] 次抓取已经开始（此刻 fetch 正挂在闸门上）。
  Future<void> reached(int n) => (_marks[n] ??= Completer<void>()).future;

  Future<Resolved> resolve(String rid, {Set<String>? exclude}) async =>
      Resolved('http://127.0.0.1/dl/$rid', _spec, 1);

  Future<int> fetch(
    Uri uri,
    Map<String, String> headers,
    File part,
    bool Function() canceled, [
    void Function(int received, int? total)? onProgress,
  ]) async {
    final rid = uri.pathSegments.last;
    order.add(rid);
    for (var i = 1; i <= order.length; i++) {
      final mark = _marks[i];
      if (mark != null && !mark.isCompleted) mark.complete();
    }
    if (order.length == holdAt) await gate.future;
    if (canceled()) return 0;
    if (busted.contains(rid)) return 0;
    await part.writeAsBytes(List<int>.filled(size, 7), flush: true);
    await afterWrite?.call(rid, part);
    return size;
  }
}

SourceRouter _router() => SourceRouter(
  customSpecs: const <SourceSpec>[_spec],
  byteProbe: (url) async => null,
);

BookAudio _book(String bookId, int count) => BookAudio(
  id: bookId,
  albumId: 1,
  title: '测试书',
  artist: '测试员',
  total: count,
  cover: '',
  palette: CoverPalette.fallback,
  episodes: List.generate(
    count,
    (i) => Episode(
      index: i + 1,
      rid: '${bookId}_r${i + 1}',
      name: '第${i + 1}回 试音',
      duration: 0,
    ),
  ),
);

/// 下载器 + 假链路的成套夹具。
///
/// 卡在闸门上的那次抓取会一直占着那一集的写权（[AudioCache] 的登记是静态的、
/// 跨用例存活），所以测试半路失败时必须把闸门放开、把任务取消 —— 否则后面的
/// 用例会莫名其妙少下一集，报出来的错误和真正的原因完全对不上。
class _Rig {
  _Rig(this.harness, this.manager);

  final _Harness harness;
  final DownloadManager manager;
}

_Rig _rig(AppState state, {int holdAt = 0}) {
  final harness = _Harness()..holdAt = holdAt;
  final manager = DownloadManager(
    state: state,
    sources: _router(),
    resolve: harness.resolve,
    fetch: harness.fetch,
  );
  addTearDown(() async {
    manager.cancelAll();
    if (!harness.gate.isCompleted) harness.gate.complete();
    await Future.wait(manager.tasks.map((task) => task.settled))
        .timeout(const Duration(seconds: 5));
    manager.dispose();
  });
  return _Rig(harness, manager);
}

AppState _stateWith({String bookId = 'b1', int count = 6}) {
  final state = AppState();
  state.db[bookId] = _book(bookId, count);
  state.dbReady = true;
  state.setBook(bookId);
  state.setEpisode(1);
  return state;
}

/// 真写一份缓存（.audio + .done），走的是 AudioCache 自己的判据 —— 不自己拼路径，
/// 否则「已缓存」的判定和被测代码对不上号。
Future<void> _markCached(String bookId, String rid) async {
  final file = await AudioCache.fileFor(bookId, rid);
  await file.writeAsBytes(
    List<int>.filled(AudioCache.minBytes + 100, 3),
    flush: true,
  );
  await AudioCache.markDone(file);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 每条用例独占临时目录，故障测试留下的阻塞目录也由 teardown 一并清理。
  late Directory cacheDirectory;
  setUp(() async {
    cacheDirectory = await Directory.systemTemp.createTemp(
      'gt_audio_t_downloads_',
    );
    AudioCache.useDirectory(cacheDirectory);
  });

  tearDown(() async {
    AudioCache.useDirectory(null);
    if (await cacheDirectory.exists()) {
      await cacheDirectory.delete(recursive: true);
    }
  });

  test('按回目顺序下完，盘上已有的回目直接跳过', () async {
    final state = _stateWith();
    await _markCached('b1', 'b1_r2');
    final rig = _rig(state);
    final harness = rig.harness;
    final manager = rig.manager;

    await manager.start('b1');

    expect(harness.order, <String>[
      'b1_r1',
      'b1_r3',
      'b1_r4',
      'b1_r5',
      'b1_r6',
    ]);
    final task = manager.taskOf('b1')!;
    expect(task.total, 5);
    expect(task.done, 5);
    expect(task.failed, 0);
    expect(task.skipped, 0);
    expect(task.running, isFalse);
    expect(task.progress, 1.0);
    expect(task.isComplete, isTrue);
    expect(await AudioCache.ready('b1', 'b1_r2'), isNotNull);
    expect(await AudioCache.ready('b1', 'b1_r1'), isNotNull);
    expect(await AudioCache.ready('b1', 'b1_r6'), isNotNull);
  });

  test('单集失败记一笔就往下走，不拖累整本', () async {
    final state = _stateWith();
    final rig = _rig(state);
    final harness = rig.harness..busted.add('b1_r2');
    final manager = rig.manager;

    await manager.start('b1');

    expect(harness.order.length, 6);
    final task = manager.taskOf('b1')!;
    expect(task.done, 5);
    expect(task.failed, 1);
    expect(task.aborted, isFalse);
    expect(task.isComplete, isFalse);
    expect(task.lastError, contains('第 2 回'));
    expect(await AudioCache.ready('b1', 'b1_r2'), isNull);
    expect(await AudioCache.ready('b1', 'b1_r3'), isNotNull);
  });

  group('缓存存储故障', () {
    final writeFaults = <String, Future<void> Function(File part)>{
      '目标路径被目录占用，rename 失败': (part) async {
        final target = part.path.substring(
          0,
          part.path.length - '.part'.length,
        );
        await Directory(target).create();
      },
      '下载返回后 part 已丢失，rename 失败': (part) async {
        await part.delete();
      },
      '完成标记路径被目录占用': (part) async {
        final target = part.path.substring(
          0,
          part.path.length - '.part'.length,
        );
        await Directory('$target.done').create();
      },
    };

    for (final fault in writeFaults.entries) {
      test('${fault.key}：记失败并释放写权，下一本继续', () async {
        final state = _stateWith(count: 1);
        state.db['b2'] = _book('b2', 1);
        final rig = _rig(state, holdAt: 1);
        final harness = rig.harness;
        final manager = rig.manager;
        harness.afterWrite = (rid, part) async {
          if (rid == 'b1_r1') await fault.value(part);
        };

        final first = manager.start('b1');
        await harness.reached(1).timeout(const Duration(seconds: 5));
        final failed = manager.taskOf('b1')!;
        final second = manager.start('b2');
        final next = manager.taskOf('b2')!;
        harness.gate.complete();
        await Future.wait(<Future<void>>[
          first,
          second,
          failed.settled,
          next.settled,
        ]).timeout(const Duration(seconds: 5));

        expect(failed.running, isFalse);
        expect(failed.isComplete, isFalse);
        expect(failed.done, 0);
        expect(failed.failed, 1);
        expect(failed.bytes, 0);
        expect(failed.lastError, contains('写入缓存失败'));
        expect(failed.statusText, contains('失败'));
        expect(AudioCache.isWriting('b1', 'b1_r1'), isFalse);
        expect(AudioCache.isWriting('b2', 'b2_r1'), isFalse);
        expect(await AudioCache.ready('b1', 'b1_r1'), isNull);
        final file = await AudioCache.fileFor('b1', 'b1_r1');
        expect(await File('${file.path}.part').exists(), isFalse);
        expect(next.running, isFalse);
        expect(next.isComplete, isTrue);
        expect(await AudioCache.ready('b2', 'b2_r1'), isNotNull);
        expect(harness.order, <String>['b1_r1', 'b2_r1']);
      });
    }

    test('清点阶段目录不可用：中止并结束 settled，恢复后排队任务继续', () async {
      final blocked = File('${cacheDirectory.path}/blocked');
      await blocked.writeAsString('not a directory', flush: true);
      AudioCache.useDirectory(Directory(blocked.path));
      final state = _stateWith(count: 1);
      state.db['b2'] = _book('b2', 1);
      final rig = _rig(state);
      final manager = rig.manager;
      var recovered = false;
      void recoverStorage() {
        final task = manager.taskOf('b1');
        if (recovered || task == null || task.running) return;
        recovered = true;
        AudioCache.useDirectory(cacheDirectory);
      }

      manager.addListener(recoverStorage);
      addTearDown(() => manager.removeListener(recoverStorage));
      final first = manager.start('b1');
      final failed = manager.taskOf('b1')!;
      final second = manager.start('b2');
      final next = manager.taskOf('b2')!;
      await Future.wait(<Future<void>>[
        first,
        second,
        failed.settled,
        next.settled,
      ]).timeout(const Duration(seconds: 5));

      expect(recovered, isTrue);
      expect(failed.prepared, isFalse);
      expect(failed.running, isFalse);
      expect(failed.aborted, isTrue);
      expect(failed.isComplete, isFalse);
      expect(failed.done, 0);
      expect(failed.lastError, contains('下载未完成'));
      expect(failed.statusText, failed.lastError);
      expect(AudioCache.isWriting('b1', 'b1_r1'), isFalse);
      expect(AudioCache.isWriting('b2', 'b2_r1'), isFalse);
      expect(next.isComplete, isTrue);
      expect(await AudioCache.ready('b2', 'b2_r1'), isNotNull);
      expect(rig.harness.order, <String>['b2_r1']);
    });
  });

  test('连续失败到 kDownloadAbortAfter 就中止整本，别硬下三百集', () async {
    final state = _stateWith();
    final rig = _rig(state);
    final harness = rig.harness
      ..busted.addAll(List<String>.generate(6, (i) => 'b1_r${i + 1}'));
    final manager = rig.manager;

    await manager.start('b1');

    expect(harness.order.length, kDownloadAbortAfter);
    final task = manager.taskOf('b1')!;
    expect(task.aborted, isTrue);
    expect(task.failed, kDownloadAbortAfter);
    expect(task.done, 0);
    expect(task.running, isFalse);
    expect(task.lastError, isNotNull);
    expect(task.statusText, startsWith('已中止 · '));
  });

  test('取消立刻停：已下完的留在盘上，正在收的那一集连半截都不留', () async {
    final state = _stateWith();
    final rig = _rig(state, holdAt: 2);
    final harness = rig.harness;
    final manager = rig.manager;

    final run = manager.start('b1');
    await harness.reached(2);
    expect(harness.order.length, 2);

    manager.cancel('b1');
    harness.gate.complete();
    await run;

    final task = manager.taskOf('b1')!;
    expect(task.canceled, isTrue);
    expect(task.running, isFalse);
    expect(task.done, 1);
    // 第三集不该再开始：循环每集之前都看一眼 canceled。
    expect(harness.order.length, 2);
    expect(await AudioCache.ready('b1', 'b1_r1'), isNotNull);
    expect(await AudioCache.ready('b1', 'b1_r2'), isNull);
    final second = await AudioCache.fileFor('b1', 'b1_r2');
    expect(await File('${second.path}.part').exists(), isFalse);
  });

  test('全部暂停：在跑和排队的任务都停住', () async {
    final state = _stateWith();
    final rig = _rig(state, holdAt: 2);
    final harness = rig.harness;
    final manager = rig.manager;
    // 第二本先塞进库，才能 start。
    state.db['b2'] = _book('b2', 3);
    state.dbReady = true;

    final run1 = manager.start('b1');
    await harness.reached(2);
    final run2 = manager.start('b2');
    manager.cancelAll();
    harness.gate.complete();
    await run1;
    await run2;

    expect(manager.taskOf('b1')!.canceled, isTrue);
    expect(manager.taskOf('b2')!.canceled, isTrue);
  });

  test('删除任务：连本地已下载文件一起删掉', () async {
    final state = _stateWith();
    for (var i = 1; i <= 6; i++) {
      await _markCached('b1', 'b1_r$i');
    }
    final rig = _rig(state);
    final manager = rig.manager;
    await manager.start('b1');
    expect(manager.taskOf('b1'), isNotNull);
    expect(await AudioCache.ready('b1', 'b1_r1'), isNotNull);

    await manager.deleteTasks(<String>['b1']);
    expect(manager.taskOf('b1'), isNull);
    for (var i = 1; i <= 6; i++) {
      expect(await AudioCache.ready('b1', 'b1_r$i'), isNull);
    }
  });

  test('整本都在盘上时直接收尾，不发一次请求', () async {
    final state = _stateWith();
    for (var i = 1; i <= 6; i++) {
      await _markCached('b1', 'b1_r$i');
    }
    final rig = _rig(state);
    final harness = rig.harness;
    final manager = rig.manager;

    await manager.start('b1');

    expect(harness.order, isEmpty);
    final task = manager.taskOf('b1')!;
    expect(task.total, 0);
    expect(task.prepared, isTrue);
    expect(task.progress, 0.0);
    expect(task.running, isFalse);
  });

  test('进度文案：下完是「总数/总数 · 体积」，中途也是同一套格式', () async {
    final state = _stateWith();
    final rig = _rig(state, holdAt: 1);
    final harness = rig.harness;
    final manager = rig.manager;

    final run = manager.start('b1');
    await harness.reached(1);
    final task = manager.taskOf('b1')!;
    // 第一集卡在闸门上：清点已跑完（6 集待下），一个字节都还没落盘。
    expect(task.total, 6);
    expect(task.statusText, '0/6 · 0 B');
    expect(task.progress, 0.0);

    harness.gate.complete();
    await run;

    expect(task.progress, 1.0);
    expect(task.statusText, matches(RegExp(r'^6/6 · \d+ (B|KB|MB|GB)$')));
  });

  test('同一时刻只跑一本：第二本排队，等第一本收尾才动', () async {
    final state = _stateWith();
    state.db['b2'] = _book('b2', 6);
    final rig = _rig(state, holdAt: 1);
    final harness = rig.harness;
    final manager = rig.manager;

    final first = manager.start('b1');
    await harness.reached(1);
    final second = manager.start('b2');
    await Future<void>.delayed(Duration.zero);

    // b2 已经接单，但连清点都还没开始，更没碰网络。
    expect(manager.isRunning('b2'), isTrue);
    expect(manager.taskOf('b2')!.prepared, isFalse);
    expect(harness.order.where((rid) => rid.startsWith('b2')), isEmpty);

    harness.gate.complete();
    await Future.wait(<Future<void>>[first, second]);

    expect(harness.order.length, 12);
    expect(
      harness.order.take(6).every((rid) => rid.startsWith('b1')),
      isTrue,
      reason: '两本书的集交替出现说明下载没有串行',
    );
  });

  test('排队中被取消的任务原地收尾，不占着队列', () async {
    final state = _stateWith();
    state.db['b2'] = _book('b2', 6);
    final rig = _rig(state, holdAt: 1);
    final harness = rig.harness;
    final manager = rig.manager;

    final first = manager.start('b1');
    await harness.reached(1);
    final second = manager.start('b2');
    manager.cancel('b2');
    harness.gate.complete();
    await Future.wait(<Future<void>>[first, second]);

    expect(harness.order.where((rid) => rid.startsWith('b2')), isEmpty);
    final queued = manager.taskOf('b2')!;
    expect(queued.canceled, isTrue);
    expect(queued.running, isFalse);
    expect(harness.order.length, 6);
  });

  test('别人正在写的回目这一轮跳过，不算失败', () async {
    final state = _stateWith();
    // 模拟预加载 / 边播边缓存留下的新鲜半截：只有 .part，没有 .done。
    final file = await AudioCache.fileFor('b1', 'b1_r1');
    final part = File('${file.path}.part');
    await part.writeAsBytes(List<int>.filled(1024, 1), flush: true);
    addTearDown(() async {
      if (await part.exists()) await part.delete();
    });

    final rig = _rig(state);
    final harness = rig.harness;
    final manager = rig.manager;

    await manager.start('b1');

    expect(harness.order, <String>[
      'b1_r2',
      'b1_r3',
      'b1_r4',
      'b1_r5',
      'b1_r6',
    ]);
    final task = manager.taskOf('b1')!;
    expect(task.total, 6);
    expect(task.done, 5);
    expect(task.skipped, 1);
    expect(task.failed, 0);
    // 半截文件不能被当成整集，也不该被这一轮删掉（别人还在写）。
    expect(await AudioCache.ready('b1', 'b1_r1'), isNull);
    expect(await part.exists(), isTrue);
  });

  test('同一本书重复点开始不会起第二条队列', () async {
    final state = _stateWith();
    final rig = _rig(state, holdAt: 1);
    final harness = rig.harness;
    final manager = rig.manager;

    final first = manager.start('b1');
    await harness.reached(1);
    final task = manager.taskOf('b1');
    final again = manager.start('b1');

    harness.gate.complete();
    await Future.wait(<Future<void>>[first, again]);

    expect(identical(manager.taskOf('b1'), task), isTrue);
    expect(harness.order, <String>[
      'b1_r1',
      'b1_r2',
      'b1_r3',
      'b1_r4',
      'b1_r5',
      'b1_r6',
    ]);
  });

  test('批量下载：整张歌单只生成一条任务', () async {
    final state = _stateWith();
    final rig = _rig(state);
    final manager = rig.manager;
    final run = manager.startBatch(
      key: 'batch:1',
      title: '测试歌单',
      books: <BookAudio>[_book('b1', 4)],
    );
    await run;
    expect(manager.tasks, hasLength(1));
    final task = manager.taskOf('batch:1')!;
    expect(task.isBatch, isTrue);
    expect(task.done, 4);
    expect(task.isComplete, isTrue);
  });

  test('单集任务按「已收字节/总字节」算进度', () {
    final task =
        DownloadTask(
            bookId: 'b1#b1_r1',
            title: '单曲',
            single: const <Episode>[
              Episode(index: 1, rid: 'b1_r1', name: '单曲', duration: 0),
            ],
          )
          ..prepared = true
          ..total = 1
          ..running = true
          ..expectedBytes = 1000
          ..receivedBytes = 500;
    expect(task.progressRatio, 0.5);
    expect(task.statusText, '500 B / 1000 B');
  });

  test('体积文案', () {
    expect(formatDownloadBytes(0), '0 B');
    expect(formatDownloadBytes(999), '999 B');
    expect(formatDownloadBytes(2048), '2 KB');
    expect(formatDownloadBytes(5 * 1024 * 1024), '5 MB');
    expect(formatDownloadBytes(3 * 1024 * 1024 * 1024), '3.0 GB');
  });

  group('单集下载', () {
    test('只下这一回，落盘在整本的书目录下，不建整本任务', () async {
      final state = _stateWith();
      final rig = _rig(state);
      await rig.manager.startSingle(
        bookId: 'b1',
        rid: 'b1_r3',
        title: '第3回 试音',
      );

      expect(rig.harness.order, <String>['b1_r3']);
      final task = rig.manager.taskOf('b1#b1_r3')!;
      expect(task.isSingle, isTrue);
      // 任务键带 #，但真正写盘用的是书 id —— 否则播放器找不到这份缓存。
      expect(task.storageBookId, 'b1');
      expect(task.done, 1);
      expect(task.isComplete, isTrue);
      expect(await AudioCache.ready('b1', 'b1_r3'), isNotNull);
      expect(await AudioCache.ready('b1', 'b1_r1'), isNull);
      expect(rig.manager.taskOf('b1'), isNull);
    });

    test('书里没有这个 rid 也能下（造一条合成回目）', () async {
      final state = _stateWith();
      final rig = _rig(state);
      await rig.manager.startSingle(bookId: 'b1', rid: 'b1_x9', title: '番外');

      expect(rig.harness.order, <String>['b1_x9']);
      expect(rig.manager.taskOf('b1#b1_x9')!.title, '番外');
      expect(await AudioCache.ready('b1', 'b1_x9'), isNotNull);
    });

    test('下完再点不重复发请求', () async {
      final state = _stateWith();
      final rig = _rig(state);
      await rig.manager.startSingle(bookId: 'b1', rid: 'b1_r1', title: 'x');
      final before = rig.harness.order.length;
      await rig.manager.startSingle(bookId: 'b1', rid: 'b1_r1', title: 'x');
      expect(rig.harness.order.length, before);
    });

    test('episodeCached：盘上没有是 false，下完变 true', () async {
      final state = _stateWith();
      final rig = _rig(state);
      expect(await rig.manager.episodeCached('b1', 'b1_r2'), isFalse);
      await _markCached('b1', 'b1_r2');
      expect(await rig.manager.episodeCached('b1', 'b1_r2'), isTrue);
    });
  });

  group('HTTP 层回归（#9）', () {
    test('服务端忽略 Range 回 200 OK 时 total 不重复加 resumeAt', () async {
      final prev = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prev);

      final full = List<int>.filled(96 * 1024, 9);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));
      server.listen((req) async {
        // 故意无视 Range，直接回 200 OK + 完整长度。
        req.response.statusCode = HttpStatus.ok;
        req.response.contentLength = full.length;
        req.response.add(full);
        await req.response.close();
      });

      final state = _stateWith(count: 1);
      final manager = DownloadManager(
        state: state,
        sources: _router(),
        resolve: (rid, {exclude}) async =>
            Resolved('http://127.0.0.1:${server.port}/$rid', _spec, 1),
      );
      addTearDown(() {
        manager.cancelAll();
        manager.dispose();
      });

      // 预先留下半截 .part，触发带 Range 的续传请求。
      final part = await AudioCache.fileFor('b1', 'b1_r1');
      await part.writeAsBytes(List<int>.filled(1024, 9), flush: true);

      await manager.startSingle(bookId: 'b1', rid: 'b1_r1', title: 'x');
      final task = manager.taskOf('b1#b1_r1')!;
      expect(task.isComplete, isTrue);
      expect(task.expectedBytes, full.length);
    });

    test('网络异常触发连接池重置（不再吞死 _resetHttpClient）', () async {
      var created = 0;
      var closed = 0;
      final prev = HttpOverrides.current;
      HttpOverrides.global = _SocketFailOverrides(
        onCreate: () => created++,
        onClose: () => closed++,
      );
      addTearDown(() => HttpOverrides.global = prev);

      final state = _stateWith(count: 1);
      final manager = DownloadManager(
        state: state,
        sources: _router(),
        resolve: (rid, {exclude}) async =>
            Resolved('http://127.0.0.1:1/$rid', _spec, 1),
      );
      addTearDown(() {
        manager.cancelAll();
        manager.dispose();
      });

      await manager.startSingle(bookId: 'b1', rid: 'b1_r1', title: 'x');
      expect(closed, greaterThan(0), reason: 'SocketException 必须丢弃旧连接池');
      final createdAfterFirst = created;
      final closedAfterFirst = closed;
      await manager.startSingle(bookId: 'b1', rid: 'b1_r2', title: 'y');
      expect(created, greaterThan(createdAfterFirst), reason: '重建了新连接池');
      expect(closed, greaterThan(closedAfterFirst));
    });
  });
}

class _SocketFailOverrides extends HttpOverrides {
  _SocketFailOverrides({required this.onCreate, required this.onClose});
  final void Function() onCreate;
  final void Function() onClose;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    onCreate();
    return _SocketFailClient(onClose);
  }
}

class _SocketFailClient implements HttpClient {
  _SocketFailClient(this.onClose);
  final void Function() onClose;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter) return null;
    if (invocation.memberName == #getUrl || invocation.memberName == #openUrl) {
      return Future<HttpClientRequest>.error(
        const SocketException('forced network failure'),
      );
    }
    if (invocation.memberName == #close) {
      onClose();
      return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}
