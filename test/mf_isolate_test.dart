import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/mf_sandbox.dart';
import 'package:gt_listen/mf_isolate.dart';

/// worker 在发 ready 之前即崩溃：触发 onExit，但 readyPort 永远不会有消息。
void _mfStartupCrashEntry(Object? _) {
  throw StateError('simulated startup crash');
}

/// 记账用假引擎：只解析宿主协议里需要的几段调用，不碰 QuickJS。
final class _FakeMfEngine implements MfEngine {
  _FakeMfEngine(this.onMessage, this.disposedIds);

  final void Function(Map<String, Object?> message) onMessage;
  final List<int> disposedIds;
  final int id = nextId++;
  static int nextId = 1;
  String? lastInvoke;

  @override
  String evaluate(String code) {
    if (code.startsWith('__mf_invoke(')) {
      lastInvoke = code;
      // 不主动回包，由测试决定何时完成在途调用。
      return 'undefined';
    }
    lastInvoke = code;
    return '{"ok":true,"meta":{}}';
  }

  @override
  void pump() {}

  void completeCall(String callId, Object? result) {
    onMessage(<String, Object?>{
      'action': 'callResult',
      'data': <String, Object?>{'callId': callId, 'ok': true, 'result': result},
    });
  }

  @override
  void dispose() {
    disposedIds.add(id);
  }
}

void main() {
  final hasQuickJs = Platform.isWindows && File('quickjs_c_bridge.dll').existsSync();

  test('MfIsolateWorker 在独立后台 Isolate 跑通 QuickJS validate / search / collection / media', () async {
    final preload = File('assets/mf/mf-preload.js').readAsStringSync();
    final worker = MfIsolateWorker(
      maxActiveSandboxes: 2,
      preload: preload,
    );
    addTearDown(worker.dispose);

    const js = r'''
module.exports = {
  platform: 'isolate-book',
  version: '1.0.0',
  author: 'tester',
  supportedSearchType: ['album'],
  async search(query, page, type) {
    return {
      isEnd: true,
      data: [{ id: 'a1', title: '凡人-' + query, artist: '大灰狼', worksNum: 2 }]
    };
  },
  async getAlbumInfo(album, page) {
    return {
      isEnd: true,
      musicList: [{ id: 't1', title: '第1集', duration: 120 }]
    };
  },
  async getMediaSource(item, quality) {
    return {
      url: 'https://cdn.example.com/' + item.id + '.mp3',
      headers: { Referer: 'https://example.com/' }
    };
  }
};
''';

    final meta = await worker.validatePlugin(js);
    expect(meta.platform, 'isolate-book');
    expect(meta.version, '1.0.0');

    final searched = await worker.search(
      pluginId: 'p1',
      code: js,
      userVariables: const <String, String>{},
      keyword: '修仙',
    );
    expect(searched.searchType, 'album');
    expect(searched.page.data.single['title'], '凡人-修仙');

    final col = await worker.loadCollection(
      pluginId: 'p1',
      code: js,
      userVariables: const <String, String>{},
      kind: 'a',
      item: searched.page.data.single,
    );
    expect(col.musicList.single['title'], '第1集');

    final src = await worker.getMediaSource(
      pluginId: 'p1',
      code: js,
      userVariables: const <String, String>{},
      item: col.musicList.single,
    );
    expect(src.url, 'https://cdn.example.com/t1.mp3');
    expect(src.effectiveHeaders['Referer'], 'https://example.com/');

    // 并发搜 4 个插件超过 maxActiveSandboxes=2 时，在途沙箱绝不被中途杀掉。
    final results = await Future.wait(
      List<Future<Object>>.generate(4, (i) {
        return worker.search(
          pluginId: 'bulk-$i',
          code: js,
          userVariables: const <String, String>{},
          keyword: 'k$i',
        );
      }),
    );
    expect(results, hasLength(4));
  }, skip: hasQuickJs ? false : 'quickjs_c_bridge.dll 不可用');

  test('worker 启动即退出时 _spawn 竞态退出端口，不挂死 _starting', () async {
    final worker = MfIsolateWorker(
      preload: '/* preload */',
      spawnIsolate: (entry, message, {onExit, debugName}) =>
          Isolate.spawn(_mfStartupCrashEntry, null, onExit: onExit),
    );
    addTearDown(worker.dispose);

    Object? err;
    await runZoned(() async {
      try {
        await worker.validatePlugin('module.exports = {};');
      } on Object catch (e) {
        err = e;
      }
    }, zoneSpecification: ZoneSpecification(
      handleUncaughtError: (self, parent, zone, error, stack) {},
    ));

    expect(err, isA<MfSandboxError>());
    final mfErr = err! as MfSandboxError;
    expect(mfErr.kind, MfErrorKind.closed);
    expect(mfErr.message, contains('启动失败'));
    // _starting 已清空，第二次调用立刻再失败而不是永久挂起。
    await expectLater(
      worker.validatePlugin('module.exports = {};'),
      throwsA(isA<MfSandboxError>()),
    ).timeout(const Duration(seconds: 3));
  });

  test('evict/指纹变更不在途提前销毁沙箱，inFlight 归零后再释放', () async {
    final disposed = <int>[];
    final engines = <_FakeMfEngine>[];
    final worker = MfIsolateWorker(
      preload: '/* preload */',
      // 在当前 Isolate 内跑 worker 消息循环，便于观察假引擎释放时机。
      spawnIsolate: (entry, message, {onExit, debugName}) async {
        entry(message);
        return null;
      },
      engineFactory: (onMessage) {
        final engine = _FakeMfEngine(onMessage, disposed);
        engines.add(engine);
        return engine;
      },
    );
    addTearDown(worker.dispose);

    // 先启动 worker（在途之前创建好假引擎注册表）。
    const codeA = 'module.exports = { version: "A" };';
    const codeB = 'module.exports = { version: "B" };';
    final first = worker.search(
      pluginId: 'p1',
      code: codeA,
      userVariables: const <String, String>{},
      keyword: 'k',
    );
    await _pump();
    expect(engines, hasLength(1));
    final boxA = engines.single;

    // 1) evict 发生在途期间：不能立刻 dispose。
    worker.evict('p1');
    await _pump();
    expect(disposed, isEmpty);

    // 2) 指纹变更发生在途期间：旧沙箱仍不销毁，新沙箱独立创建。
    final second = worker.search(
      pluginId: 'p1',
      code: codeB,
      userVariables: const <String, String>{},
      keyword: 'k',
    );
    await _pump();
    expect(engines, hasLength(2));
    expect(disposed, isEmpty);
    final boxB = engines.last;
    expect(boxB, isNot(same(boxA)));

    // 两个在途调用都完成时，旧沙箱被释放；新沙箱保持存活。
    boxA.completeCall(_lastCallId(boxA, 'search'), <String, Object?>{
      'isEnd': true,
      'data': <Object?>[],
    });
    await first;
    await _pump();
    expect(disposed, [boxA.id]);
    boxB.completeCall(_lastCallId(boxB, 'search'), <String, Object?>{
      'isEnd': true,
      'data': <Object?>[],
    });
    await second;
    await _pump();
    expect(disposed, [boxA.id]);

    // 3) shutdown 时连 cache 里的新沙箱一并释放。
    worker.dispose();
    await _pump();
    expect(disposed, contains(boxB.id));
  });
}

Future<void> _pump() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

String _lastCallId(_FakeMfEngine engine, String method) {
  // evaluate 里记录最近一次 __mf_invoke 的 callId。
  final m = RegExp(r'__mf_invoke\([^,]+,\s*"([^"]+)"\s*,\s*"' + method + r'"')
      .firstMatch(engine.lastInvoke!);
  return m!.group(1)!;
}
