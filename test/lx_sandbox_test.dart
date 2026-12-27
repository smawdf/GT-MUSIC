// LX 沙箱的协议层契约（不真起 JS 引擎）。
//
// 四条不许悄悄变坏的：
//   1. 脚本只拿得到「自己声明过的平台与档位」—— 没声明的档必须被宿主拦在门外；
//   2. 脚本要的 HTTP 一定经过宿主，头/方法一个字不改地送出去；
//   3. 脚本不给话时宿主必须自己超时收场，不能把播放链路吊死；
//   4. 释放之后的调用一律 closed，不允许半死状态继续接活。
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_sandbox.dart';

const String kUserRaw = '''
globalThis.lx.on('request', async () => 'http://from-script.test/a.mp3')
''';

LxScript userScript() =>
    LxScript.parse('/* @name 测试源\n * @author 本地 */\n$kUserRaw')!;

/// 记账用的假引擎：把宿主发进来的指令当消息处理，并按模式回话。
///
/// 它不执行任何 JS —— 被测的是 lx_sandbox 的协议与时序，不是 QuickJS。
final class FakeEngine implements LxEngine {
  FakeEngine({
    this.sources = const <String, Object?>{
      'kg': {
        'actions': ['musicUrl'],
        'qualitys': ['128k', '320k', 'flac', 'hires', 'master'],
      },
    },
    this.initStatus = true,
    this.mode = 'direct',
    this.failMessage = '平台没有版权',
    this.httpTimeoutMs = 3000,
    this.deferredAnswers = const <int>{},
  });

  /// 由 engineFactory 在造沙箱时接上（真实实现里这是 flutter_js 的通道）。
  late void Function(Map<String, Object?> message) onMessage;
  final Map<String, Object?> sources;
  final bool initStatus;

  /// direct：脚本直接给链；http：脚本先发一次 HTTP 再给链；
  /// error：脚本报错；never：永不回话；httpHold：HTTP 请求发出后挂住。
  final String mode;
  final String failMessage;

  /// httpHold：发完 HTTP 请求后不回包，也不给直链（模拟在途请求挂住）。
  /// null = 脚本不写 timeout 选项，交给沙箱用调用方预算兜底。
  final int? httpTimeoutMs;

  /// 第 N 次（从 1 计）取链请求要等 pump() 才回话，模拟脚本里的
  /// Promise/setTimeout —— 只有沙箱的周期性 pump 还活着才会完成。
  final Set<int> deferredAnswers;

  final List<String> evaluated = <String>[];
  final List<Map<String, Object?>> requests = <Map<String, Object?>>[];
  final Set<String> _deferredKeys = <String>{};
  final Map<String, int> _pumpsAtDefer = <String, int>{};
  bool destroyed = false;
  int pumps = 0;

  @override
  String evaluate(String code) {
    evaluated.add(code);
    if (code.startsWith('lx_setup(')) return 'undefined';
    final call = RegExp(r'^__lx_native__\("(.*?)", "(.*?)", "(.*)"\)$')
        .firstMatch(code);
    if (call == null) {
      // 用户脚本：跑起来的第一件事就是上报能力表。
      onMessage(<String, Object?>{
        'action': 'init',
        'data': initStatus
            ? <String, Object?>{
                'status': true,
                'info': <String, Object?>{'sources': sources},
              }
            : <String, Object?>{'status': false, 'errorMessage': '脚本拒绝初始化'},
      });
      return 'undefined';
    }
    final action = call.group(2)!;
    final payload = jsonDecode(jsonDecode('"${call.group(3)!}"') as String);
    switch (action) {
      case 'request':
        _onRequest(
          payload is Map
              ? Map<String, Object?>.from(payload)
              : const <String, Object?>{},
        );
        break;
      case 'response':
        _onHttpResult(
          payload is Map
              ? Map<String, Object?>.from(payload)
              : const <String, Object?>{},
        );
        break;
      case 'destroy':
        destroyed = true;
        break;
    }
    return 'undefined';
  }

  void _onRequest(Map<String, Object?> payload) {
    requests.add(payload);
    final requestKey = (payload['requestKey'] ?? '').toString();
    switch (mode) {
      case 'direct':
        if (deferredAnswers.contains(requests.length)) {
          // 挂住不答，等 pump() 里补发（见 pump 覆写）。
          _deferredKeys.add(requestKey);
          _pumpsAtDefer[requestKey] = pumps;
          break;
        }
        final info = payload['info'] is Map
            ? Map<String, Object?>.from(payload['info'] as Map)
            : const <String, Object?>{};
        _answer(
          requestKey,
          'http://cdn.test/${payload['source']}/${info['type']}',
          type: (info['type'] ?? '').toString(),
        );
        break;
      case 'http':
        // 脚本要先问一次接口。
        onMessage(<String, Object?>{
          'action': 'request',
          'data': <String, Object?>{
            'requestKey': 'h-$requestKey',
            'url': 'http://api.test/play',
            'options': <String, Object?>{
              'method': 'post',
              'headers': <String, Object?>{'x-src': 'lx'},
              'form': <String, Object?>{'id': '42'},
              if (httpTimeoutMs != null) 'timeout': httpTimeoutMs,
            },
          },
        });
        break;
      case 'error':
        onMessage(<String, Object?>{
          'action': 'response',
          'data': <String, Object?>{
            'requestKey': requestKey,
            'status': false,
            'errorMessage': failMessage,
          },
        });
        break;
      case 'never':
        break;
    }
  }

  void _onHttpResult(Map<String, Object?> payload) {
    final requestKey = (payload['requestKey'] ?? '').toString();
    final response = payload['response'];
    if (response is! Map) return; // 出错分支：脚本会自己抛
    final body = (response['body'] ?? '').toString().trim();
    _answer(requestKey.replaceFirst('h-', ''), body);
  }

  void _answer(String requestKey, String url, {String type = 'flac'}) {
    onMessage(<String, Object?>{
      'action': 'response',
      'data': <String, Object?>{
        'requestKey': requestKey,
        'status': true,
        'result': <String, Object?>{
          'source': 'kg',
          'action': 'musicUrl',
          'data': <String, Object?>{'url': url, 'type': type},
        },
      },
    });
  }

  @override
  void pump() {
    pumps++;
    if (_deferredKeys.isEmpty) return;
    // 挂起后至少要再经历两次 pump 才回话：没有周期性 pump 的沙箱会永远卡住。
    final pendingKeys = _deferredKeys
        .where((key) => pumps - (_pumpsAtDefer[key] ?? pumps) >= 2)
        .toList();
    if (pendingKeys.isEmpty) return;
    _deferredKeys.removeAll(pendingKeys);
    for (final key in pendingKeys) {
      final payload = requests.firstWhere(
        (r) => (r['requestKey'] ?? '') == key,
        orElse: () => const <String, Object?>{},
      );
      final info = payload['info'] is Map
          ? Map<String, Object?>.from(payload['info'] as Map)
          : const <String, Object?>{};
      _answer(
        key,
        'http://cdn.test/${payload['source']}/${info['type']}',
        type: (info['type'] ?? '').toString(),
      );
    }
  }

  @override
  void dispose() => destroyed = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('跑起来后拿到脚本声明的能力表，并把档位原样递进去', () async {
    final engine = FakeEngine();
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
    );
    expect(box.capabilities.keys, <String>['kg']);
    final capability = box.capabilities['kg']!;
    expect(capability.canMusicUrl, isTrue);
    expect(capability.qualitys, contains('master'));

    final link = await box.musicUrl(
      source: 'kg',
      quality: 'master',
      info: <String, Object?>{'hash': 'ABC'},
    );
    final url = link.url;
    expect(url, 'http://cdn.test/kg/master');
    expect(link.type, 'master');

    final sent = engine.requests.single;
    expect(sent['source'], 'kg');
    expect(sent['action'], 'musicUrl');
    final info = sent['info'] as Map;
    expect(info['hash'], 'ABC');
    expect(info['type'], 'master');
    // LX 脚本读的是 info.musicInfo.xxx，顶层那份只是兼容。
    final musicInfo = info['musicInfo'] as Map;
    expect(musicInfo['hash'], 'ABC');
    box.dispose();
    expect(engine.destroyed, isTrue);
  });

  test('脚本要的 HTTP 经宿主发出，回包再灌回脚本', () async {
    final engine = FakeEngine(mode: 'http');
    final seen = <LxHttpRequest>[];
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
      fetch: (request) async {
        seen.add(request);
        return const LxHttpResponse(
          statusCode: 200,
          body: ' http://real.test/a.flac ',
        );
      },
    );

    final url = (await box.musicUrl(source: 'kg', quality: 'flac')).url;
    expect(url, 'http://real.test/a.flac');
    expect(seen.length, 1);
    expect(seen.single.url, 'http://api.test/play');
    expect(seen.single.method, 'post');
    expect(seen.single.headers['x-src'], 'lx');
    expect(seen.single.form, <String, String>{'id': '42'});
    expect(seen.single.timeout, const Duration(milliseconds: 3000));
    box.dispose();
  });

  test('没声明的档位被宿主拦在门外，一次请求都不发', () async {
    final engine = FakeEngine(
      sources: const <String, Object?>{
        'kg': {
          'actions': ['musicUrl'],
          'qualitys': ['128k'],
        },
      },
    );
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
    );
    await expectLater(
      box.musicUrl(source: 'kg', quality: 'master'),
      throwsA(
        isA<LxScriptError>().having((e) => e.kind, 'kind', LxErrorKind.script),
      ),
    );
    expect(engine.requests, isEmpty);
    box.dispose();
  });

  test('脚本说没有版权时，错误原样透传', () async {
    final engine = FakeEngine(mode: 'error', failMessage: '该曲目为付费歌曲');
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
    );
    await expectLater(
      box.musicUrl(source: 'kg', quality: 'flac'),
      throwsA(
        isA<LxScriptError>()
            .having((e) => e.kind, 'kind', LxErrorKind.script)
            .having((e) => e.message, 'message', '该曲目为付费歌曲'),
      ),
    );
    box.dispose();
  });

  test('脚本不给话时自己超时收场', () async {
    final engine = FakeEngine(mode: 'never');
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
    );
    final watch = Stopwatch()..start();
    await expectLater(
      box.musicUrl(
        source: 'kg',
        quality: 'flac',
        timeout: const Duration(milliseconds: 200),
      ),
      throwsA(
        isA<LxScriptError>().having((e) => e.kind, 'kind', LxErrorKind.timeout),
      ),
    );
    watch.stop();
    expect(watch.elapsedMilliseconds, lessThan(2000));
    box.dispose();
  });

  test('超时错误区分脚本没发请求与 HTTP 在途', () async {
    // 后台恢复超时可能被误报成「脚本没干活」；这两种情形必须能在文案里分开。
    final neverEngine = FakeEngine(mode: 'never');
    final neverBox = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => neverEngine..onMessage = onMessage,
    );
    await expectLater(
      neverBox.musicUrl(
        source: 'kg',
        quality: 'flac',
        timeout: const Duration(milliseconds: 100),
      ),
      throwsA(
        isA<LxScriptError>()
            .having((e) => e.kind, 'kind', LxErrorKind.timeout)
            .having(
              (e) => e.message,
              'message',
              allOf(
                contains('脚本 0s 内没有给出直链'),
                contains('（脚本未发请求）'),
              ),
            ),
      ),
    );
    neverBox.dispose();

    final heldEngine = FakeEngine(mode: 'http');
    final heldBox = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => heldEngine..onMessage = onMessage,
      fetch: (request) => Completer<LxHttpResponse>().future,
    );
    await expectLater(
      heldBox.musicUrl(
        source: 'kg',
        quality: 'flac',
        timeout: const Duration(milliseconds: 400),
      ),
      throwsA(
        isA<LxScriptError>()
            .having((e) => e.kind, 'kind', LxErrorKind.timeout)
            .having(
              (e) => e.message,
              'message',
              allOf(
                contains('脚本 0s 内没有给出直链'),
                contains('（HTTP connect超时 api.test）'),
              ),
            ),
      ),
    );
    heldBox.dispose();
  });

  test('脚本请求的 timeout 被夹到 musicUrl 的超时', () async {
    final engine = FakeEngine(mode: 'http', httpTimeoutMs: 15000);
    final seen = <LxHttpRequest>[];
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
      fetch: (request) async {
        seen.add(request);
        return const LxHttpResponse(statusCode: 200, body: 'http://real.test/a.flac');
      },
    );
    await box.musicUrl(
      source: 'kg',
      quality: 'flac',
      timeout: const Duration(seconds: 2),
    );
    expect(seen, hasLength(1));
    expect(seen.single.timeout <= const Duration(seconds: 2), isTrue);
    box.dispose();
  });

  test('pending 期间定时 pump，完成后停止', () async {
    final engine = FakeEngine(mode: 'never');
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
    );
    final pending = box.musicUrl(
      source: 'kg',
      quality: 'flac',
      timeout: const Duration(milliseconds: 250),
    );
    await Future<void>.delayed(const Duration(milliseconds: 120));
    // 这 120ms 内没有新的 evaluate（脚本一直沉默），pump 必须由内部定时器驱动。
    final afterRequest = engine.evaluated.length;
    final pumpsAfterRequest = engine.pumps;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(engine.evaluated.length, afterRequest);
    expect(engine.pumps, greaterThan(pumpsAfterRequest));
    await expectLater(
      pending,
      throwsA(isA<LxScriptError>().having((e) => e.kind, 'kind', LxErrorKind.timeout)),
    );
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final afterTimeout = engine.pumps;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(engine.pumps, afterTimeout);
    box.dispose();
  });

  test('脚本不上报能力表就是 init 失败', () async {
    final engine = FakeEngine(initStatus: false);
    await expectLater(
      LxSandbox.create(
        script: userScript(),
        preload: '/* preload */',
        engineFactory: (onMessage) => engine..onMessage = onMessage,
      ),
      throwsA(
        isA<LxScriptError>().having((e) => e.kind, 'kind', LxErrorKind.init),
      ),
    );
    expect(engine.destroyed, isTrue, reason: '半死的沙箱要当场拆掉');
  });

  test('检查更新：showUpdateAlert 事件收成 updateUrl / updateLog', () async {
    final engine = FakeEngine();
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
    );
    engine.onMessage(<String, Object?>{
      'action': 'showUpdateAlert',
      'data': <String, Object?>{
        'log': '版本: v8.9.3',
        'updateUrl': 'https://cdn.test/new.js',
        'name': '聆澜',
      },
    });
    expect(box.updateUrl, 'https://cdn.test/new.js');
    expect(box.updateLog, '版本: v8.9.3');
    box.dispose();
  });

  test('检查更新：checkUpdate 回包里的 data.updateUrl 也能收上来（ikun 不发事件）', () async {
    final engine = FakeEngine(mode: 'http');
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
      fetch: (request) async => const LxHttpResponse(
        statusCode: 200,
        body: '{"code":200,"data":{"updateUrl":"https://cdn.test/ik.js"}}',
      ),
    );
    await box.musicUrl(source: 'kg', quality: 'flac');
    expect(box.updateUrl, 'https://cdn.test/ik.js');
    box.dispose();
  });

  test('lxUpdateUrlOfBody 认 data.updateUrl 与顶层 updateUrl', () {
    expect(
      lxUpdateUrlOfBody('{"code":200,"data":{"updateUrl":"https://x/a.js"}}'),
      'https://x/a.js',
    );
    expect(
      lxUpdateUrlOfBody('{"updateUrl":"https://x/b.js"}'),
      'https://x/b.js',
    );
    expect(lxUpdateUrlOfBody('not json'), isNull);
    expect(lxUpdateUrlOfBody('{"data":{}}'), isNull);
  });

  test('释放之后的调用一律 closed', () async {
    final engine = FakeEngine();
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
    );
    box.dispose();
    expect(box.isClosed, isTrue);
    await expectLater(
      box.musicUrl(source: 'kg', quality: 'flac'),
      throwsA(
        isA<LxScriptError>().having((e) => e.kind, 'kind', LxErrorKind.closed),
      ),
    );
  });

  // 真 QuickJS + 真 preload：wy 脚本用别名声明档位，Dart 侧应看到规范名，
  // 而脚本 request 收到的 info.type 必须是它自己当初声明的别名字符串。
  test('wy 别名双向归一：atmos/master 暴露给 Dart，脚本收到 sky/jymaster', () async {
    bool hasQuickJs() {
      if (!Platform.isWindows) return false;
      try {
        DynamicLibrary.open('quickjs_c_bridge.dll');
        return true;
      } on Object {
        return false;
      }
    }

    if (!hasQuickJs()) return; // 没原生库就跳过这层端到端校验。

    const raw = r'''
/* @name 别名源
 * @author gt
 */
lx.on('request', async ({ source, action, info }) => {
  return 'http://cdn.test/' + info.type
})
lx.send('inited', { sources: {
  wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'jyeffect', 'sky', 'jymaster'] },
} })
''';
    final box = await LxSandbox.create(
      script: LxScript.parse(raw)!,
      fetch: (request) async => const LxHttpResponse(statusCode: 200, body: ''),
    );
    final qualities = box.capabilities['wy']!.qualitys;
    expect(qualities, contains('atmos'));
    expect(qualities, contains('master'));
    // 别名本身不该透给 Dart。
    expect(qualities, isNot(contains('sky')));
    expect(qualities, isNot(contains('jymaster')));

    final master = await box.musicUrl(
      source: 'wy',
      quality: 'master',
      info: <String, Object?>{'musicId': 1},
    );
    expect(master.url, 'http://cdn.test/jymaster');
    final atmos = await box.musicUrl(
      source: 'wy',
      quality: 'atmos',
      info: <String, Object?>{'musicId': 1},
    );
    // sky 优先级高于 jyeffect，两个都声明时回传 sky。
    expect(atmos.url, 'http://cdn.test/sky');
    box.dispose();
  });

  test('第二次 musicUrl 仍靠周期性 pump 解出异步回调（_pumpTimer 必须重置）', () async {
    // 回归：第一次取链结束后 finally 里只 cancel() 没置 null，第二次
    // _startPumpTimer() 见 _pumpTimer != null 直接 return，QuickJS 再不 pump，
    // 脚本里靠 Promise/setTimeout 的回调永远不会回来 → 第二次取链超时。
    final engine = FakeEngine(deferredAnswers: const <int>{2});
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
    );

    final first = await box.musicUrl(
      source: 'kg',
      quality: 'flac',
      timeout: const Duration(seconds: 2),
    );
    expect(first.url, 'http://cdn.test/kg/flac');

    final second = await box.musicUrl(
      source: 'kg',
      quality: '320k',
      timeout: const Duration(seconds: 2),
    );
    expect(second.url, 'http://cdn.test/kg/320k');
    expect(engine.pumps, greaterThan(2));
    box.dispose();
  });

  test('自定义 18s 超时透传给脚本 HTTP 请求，不被夹到 6s/10s', () async {
    final engine = FakeEngine(
      mode: 'http',
      // 脚本没写 timeout：沙箱应沿用调用方的 18s，而不是退回默认 10s。
      httpTimeoutMs: null,
    );
    final seen = <LxHttpRequest>[];
    final box = await LxSandbox.create(
      script: userScript(),
      preload: '/* preload */',
      engineFactory: (onMessage) => engine..onMessage = onMessage,
      fetch: (request) async {
        seen.add(request);
        return const LxHttpResponse(statusCode: 200, body: 'http://real.test/a.flac');
      },
    );
    await box.musicUrl(
      source: 'kg',
      quality: 'flac',
      timeout: const Duration(seconds: 18),
    );
    expect(seen, hasLength(1));
    expect(seen.single.timeout, const Duration(seconds: 18));
    box.dispose();
  });

  test('默认共享连接池超时会 abort 挂起请求，不占住连接槽', () async {
    // TestWidgetsFlutterBinding 默认拦截真实 HttpClient；runZoned 里装回真实
    // 实现，才能观察到共享连接池里的 socket 在超时后确实被 abort。
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final accepted = <HttpRequest>[];
    server.listen((req) {
      accepted.add(req);
      // 故意不回包：模拟挂起的上游。
    }, cancelOnError: false);
    addTearDown(() async {
      resetLxSharedHttpClient();
      await server.close(force: true);
    });

    await HttpOverrides.runWithHttpOverrides(() async {
      resetLxSharedHttpClient();
      final fetch = createLxFetcher();
      await expectLater(
        fetch(LxHttpRequest(
          url: 'http://127.0.0.1:${server.port}/hold',
          timeout: const Duration(milliseconds: 150),
        )),
        throwsA(isA<TimeoutException>()),
      );
    }, _PassthroughHttpOverrides());

    expect(accepted, hasLength(1));
    // 若没 abort，服务端这条连接会一直挂着，不会收到 onDone。
    final done = Completer<void>();
    accepted.single.listen((_) {}, onDone: done.complete, cancelOnError: true);
    await done.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () => throw TestFailure('超时后请求未 abort，连接仍挂起'),
    );
  });
}

class _PassthroughHttpOverrides extends HttpOverrides {}
