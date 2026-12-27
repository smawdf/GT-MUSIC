import 'dart:async';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import 'mf_sandbox.dart';

/// 供单测注入 worker 启动行为的钩子；默认即 [Isolate.spawn]。
typedef MfIsolateSpawner = Future<Isolate?> Function(
  void Function(Map<String, Object?> message) entry,
  Map<String, Object?> message, {
  SendPort? onExit,
  String? debugName,
});

/// 供单测注入引擎工厂的回调；默认即 [QuickJsMfEngine.create]。
typedef MfWorkerEngineFactory = MfEngine Function(
  void Function(Map<String, Object?>) onMessage,
);

/// 在独立后台 [Isolate] 中运行 QuickJS 听书插件沙箱，彻底避免重度混淆 JS 的
/// 编译、解密和 JSON/HTML 解析阻塞 Flutter UI 主线程。
///
/// 关键保障：
/// - 单个常驻 worker Isolate 按需懒启动，空闲自动回收沙箱，显式 [dispose] 杀掉 Isolate。
/// - worker 内部维护带 **在途引用计数保护** 的 LRU 沙箱池：正在执行搜索/拉集表/取链的
///   沙箱绝不会被驱逐，避免并发搜索 >4 个插件时「边建边杀、反复重建」。
/// - 预加载脚本在主 Isolate 读取一次后传入 worker，worker 侧纯 `dart:ffi` + `dart:io`，
///   零 MethodChannel / ServicesBinding 依赖。
final class MfIsolateWorker {
  MfIsolateWorker({
    this.maxActiveSandboxes = 4,
    this.sandboxIdleTtl = const Duration(minutes: 5),
    String? preload,
    @visibleForTesting MfIsolateSpawner? spawnIsolate,
    @visibleForTesting this._engineFactory,
  })  : _preloadOverride = preload,
        _spawnIsolate = spawnIsolate ?? _defaultIsolateSpawner;

  static Future<Isolate?> _defaultIsolateSpawner(
    void Function(Map<String, Object?> message) entry,
    Map<String, Object?> message, {
    SendPort? onExit,
    String? debugName,
  }) =>
      Isolate.spawn(
        entry,
        message,
        onExit: onExit,
        debugName: debugName,
      );

  final int maxActiveSandboxes;
  final Duration? sandboxIdleTtl;
  final String? _preloadOverride;
  final MfWorkerEngineFactory? _engineFactory;
  final MfIsolateSpawner _spawnIsolate;

  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _responsePort;
  StreamSubscription<Object?>? _responseSub;
  ReceivePort? _exitPort;
  StreamSubscription<Object?>? _exitSub;
  Future<SendPort>? _starting;
  int _nextId = 1;
  bool _disposed = false;

  final Map<int, Completer<Map<String, Object?>>> _pending =
      <int, Completer<Map<String, Object?>>>{};

  bool get isRunning => _workerPort != null && !_disposed;

  Future<SendPort> _ensureStarted() {
    if (_disposed) {
      return Future<SendPort>.error(
        const MfSandboxError('插件工作线程已释放', kind: MfErrorKind.closed),
      );
    }
    final existing = _workerPort;
    if (existing != null) return Future<SendPort>.value(existing);
    final inflight = _starting;
    if (inflight != null) return inflight;
    final future = _spawn();
    _starting = future;
    return future;
  }

  Future<SendPort> _spawn() async {
    ReceivePort? readyPort;
    ReceivePort? responsePort;
    ReceivePort? exitPort;
    try {
      final preload = _preloadOverride ??
          await rootBundle.loadString(kMfPreloadAsset);
      if (_disposed) {
        throw const MfSandboxError('插件工作线程已释放', kind: MfErrorKind.closed);
      }
      readyPort = ReceivePort();
      responsePort = ReceivePort();
      exitPort = ReceivePort();
      final Isolate? isolate = await _spawnIsolate(
        _mfWorkerEntry,
        <String, Object?>{
          'readyPort': readyPort.sendPort,
          'responsePort': responsePort.sendPort,
          'preload': preload,
          'maxActiveSandboxes': maxActiveSandboxes,
          'idleTtlMs': sandboxIdleTtl?.inMilliseconds,
          'engineFactory': _engineFactory,
        },
        onExit: exitPort.sendPort,
        debugName: 'mf_quickjs_worker',
      );

      // 必须在 spawn 返回后立刻同时监听 ready 与 exit：worker 若在发 ready
      // 之前崩溃，只等 readyPort.first 会永久挂死 _starting 并泄漏端口。
      final workerPort = await _awaitStartup(
        isolate: isolate,
        readyPort: readyPort,
        responsePort: responsePort,
        exitPort: exitPort,
      );

      if (_disposed) {
        workerPort.send(const <String, Object?>{'op': 'shutdown'});
        isolate?.kill(priority: Isolate.immediate);
        throw const MfSandboxError('插件工作线程已释放', kind: MfErrorKind.closed);
      }

      _isolate = isolate;
      _workerPort = workerPort;
      _responsePort = responsePort;
      _responseSub = responsePort.listen(_onWorkerMessage);
      _exitPort = exitPort;
      return workerPort;
    } catch (e) {
      _exitSub?.cancel();
      _exitSub = null;
      readyPort?.close();
      responsePort?.close();
      exitPort?.close();
      _starting = null;
      rethrow;
    }
  }

  Future<SendPort> _awaitStartup({
    required Isolate? isolate,
    required ReceivePort readyPort,
    required ReceivePort responsePort,
    required ReceivePort exitPort,
  }) {
    final completer = Completer<SendPort>();
    var ready = false;
    late final StreamSubscription<Object?> readySub;
    late final StreamSubscription<Object?> exitSub;
    exitSub = exitPort.listen((Object? _) {
      if (!ready) {
        ready = true;
        readySub.cancel();
        readyPort.close();
        responsePort.close();
        exitPort.close();
        if (!completer.isCompleted) {
          completer.completeError(const MfSandboxError(
            '插件工作线程启动失败',
            kind: MfErrorKind.closed,
          ));
        }
        return;
      }
      exitPort.close();
      if (!_disposed && identical(_isolate, isolate)) {
        _resetAfterCrash('插件工作线程意外退出');
      }
    });
    readySub = readyPort.listen((Object? message) {
      if (ready || message is! SendPort) return;
      ready = true;
      readySub.cancel();
      readyPort.close();
      // 同一个 exitPort 订阅继续存活，监听后续 worker 崩溃。
      _exitSub = exitSub;
      completer.complete(message);
    });
    return completer.future;
  }

  void _onWorkerMessage(Object? message) {
    if (message is! Map) return;
    final id = message['id'];
    if (id is! int) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    completer.complete(Map<String, Object?>.from(message));
  }

  void _resetAfterCrash(String reason) {
    _workerPort = null;
    _starting = null;
    _isolate = null;
    _responseSub?.cancel();
    _responseSub = null;
    _responsePort?.close();
    _responsePort = null;
    _exitSub?.cancel();
    _exitSub = null;
    _exitPort?.close();
    _exitPort = null;
    final err = MfSandboxError(reason, kind: MfErrorKind.closed);
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(err);
    }
    _pending.clear();
  }

  Future<Map<String, Object?>> _rpc(
    Map<String, Object?> request, {
    required Duration timeout,
  }) async {
    final port = await _ensureStarted();
    if (_disposed) {
      throw const MfSandboxError('插件工作线程已释放', kind: MfErrorKind.closed);
    }
    final id = _nextId++;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    port.send(<String, Object?>{...request, 'id': id});

    Map<String, Object?> reply;
    try {
      reply = await completer.future.timeout(timeout);
    } on TimeoutException {
      _pending.remove(id);
      throw MfSandboxError(
        '插件调用超时（${timeout.inMilliseconds}ms）',
        kind: MfErrorKind.timeout,
      );
    }

    if (reply['ok'] == true) {
      return reply;
    }
    final kindName = '${reply['errorKind'] ?? 'call'}';
    final kind = MfErrorKind.values.firstWhere(
      (k) => k.name == kindName,
      orElse: () => MfErrorKind.call,
    );
    throw MfSandboxError('${reply['error'] ?? '插件执行失败'}', kind: kind);
  }

  /// 在后台 Isolate 校验插件源码并返回元信息，绝不阻塞 UI 线程。
  Future<MfPluginMeta> validatePlugin(
    String code, {
    Map<String, String> userVariables = const <String, String>{},
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final reply = await _rpc(
      <String, Object?>{
        'op': 'validate',
        'code': code,
        'userVariables': userVariables,
      },
      timeout: timeout,
    );
    final rawMeta = reply['meta'];
    if (rawMeta is! Map) {
      throw const MfSandboxError('插件元数据缺失', kind: MfErrorKind.load);
    }
    return MfPluginMeta.fromJson(Map<String, Object?>.from(rawMeta));
  }

  /// 在后台 Isolate 搜索单个插件（自动复用缓存沙箱）。
  Future<({String searchType, MfSearchPage page})> search({
    required String pluginId,
    required String code,
    required Map<String, String> userVariables,
    required String keyword,
    int page = 1,
    String? type,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final reply = await _rpc(
      <String, Object?>{
        'op': 'search',
        'pluginId': pluginId,
        'code': code,
        'userVariables': userVariables,
        'keyword': keyword,
        'page': page,
        'type': type,
        'timeoutMs': timeout.inMilliseconds,
      },
      timeout: timeout + const Duration(milliseconds: 500),
    );
    final rawItems = reply['data'];
    final items = <Map<String, Object?>>[
      if (rawItems is List)
        for (final e in rawItems)
          if (e is Map) Map<String, Object?>.from(e),
    ];
    return (
      searchType: '${reply['searchType'] ?? 'album'}',
      page: MfSearchPage(isEnd: reply['isEnd'] == true, data: items),
    );
  }

  /// 在后台 Isolate 拉取专辑或歌单/播单回目页。
  Future<MfAlbumResult> loadCollection({
    required String pluginId,
    required String code,
    required Map<String, String> userVariables,
    required String kind, // 'a' or 's'
    required Map<String, Object?> item,
    int page = 1,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final reply = await _rpc(
      <String, Object?>{
        'op': 'collection',
        'pluginId': pluginId,
        'code': code,
        'userVariables': userVariables,
        'kind': kind,
        'item': item,
        'page': page,
        'timeoutMs': timeout.inMilliseconds,
      },
      timeout: timeout + const Duration(milliseconds: 500),
    );
    final rawList = reply['musicList'];
    final tracks = <Map<String, Object?>>[
      if (rawList is List)
        for (final e in rawList)
          if (e is Map) Map<String, Object?>.from(e),
    ];
    final rawItem = reply['albumItem'];
    return MfAlbumResult(
      isEnd: reply['isEnd'] == true,
      musicList: tracks,
      albumItem: rawItem is Map ? Map<String, Object?>.from(rawItem) : null,
    );
  }

  /// 在后台 Isolate 解析音频直链与动态请求头。
  Future<MfMediaSource> getMediaSource({
    required String pluginId,
    required String code,
    required Map<String, String> userVariables,
    required Map<String, Object?> item,
    String? quality,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final reply = await _rpc(
      <String, Object?>{
        'op': 'media',
        'pluginId': pluginId,
        'code': code,
        'userVariables': userVariables,
        'item': item,
        'quality': quality,
        'timeoutMs': timeout.inMilliseconds,
      },
      timeout: timeout + const Duration(milliseconds: 500),
    );
    final rawHeaders = reply['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) {
        if (k != null && v != null) headers['$k'] = '$v';
      });
    }
    return MfMediaSource(
      url: '${reply['url'] ?? ''}',
      headers: headers,
      userAgent: reply['userAgent'] is String ? reply['userAgent'] as String : null,
    );
  }

  /// 通知 worker 立即释放指定插件沙箱（停用/删除/更新变量时调用）。
  void evict(String pluginId) {
    final port = _workerPort;
    if (port == null || _disposed) return;
    port.send(<String, Object?>{'op': 'evict', 'pluginId': pluginId});
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final port = _workerPort;
    _workerPort = null;
    _starting = null;
    if (port != null) {
      port.send(const <String, Object?>{'op': 'shutdown'});
    }
    _responseSub?.cancel();
    _responseSub = null;
    _responsePort?.close();
    _responsePort = null;
    _exitSub?.cancel();
    _exitSub = null;
    _exitPort?.close();
    _exitPort = null;
    final iso = _isolate;
    _isolate = null;
    // 给 worker 一点时间自己 dispose QuickJS 句柄，再兜底 kill。
    if (iso != null) {
      Timer(const Duration(milliseconds: 300), () {
        iso.kill(priority: Isolate.immediate);
      });
    }
    const err = MfSandboxError('插件工作线程已释放', kind: MfErrorKind.closed);
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(err);
    }
    _pending.clear();
  }
}

/// 进程级共享校验 worker（给 `MfPluginImporter` 在导入/检查页使用，免主线程卡顿）。
MfIsolateWorker? _sharedValidateWorker;

MfIsolateWorker sharedMfValidateWorker() =>
    _sharedValidateWorker ??= MfIsolateWorker(maxActiveSandboxes: 2);

// ── Worker Isolate 侧实现 ─────────────────────────────────────────────────────

final class _WorkerSandboxEntry {
  _WorkerSandboxEntry(this.fingerprint, this.sandbox);

  final String fingerprint;
  final Future<MfSandbox> sandbox;
}

void _mfWorkerEntry(Map<String, Object?> boot) {
  final readyPort = boot['readyPort'] as SendPort;
  final responsePort = boot['responsePort'] as SendPort;
  final preload = boot['preload'] as String;
  final maxSandboxes = (boot['maxActiveSandboxes'] as int? ?? 4).clamp(1, 16);
  final idleTtlMs = boot['idleTtlMs'] as int?;
  final idleTtl = idleTtlMs == null ? null : Duration(milliseconds: idleTtlMs);
  // 仅单测注入：跨 Isolate 时此字段为 null，走真实 QuickJS 引擎。
  final MfWorkerEngineFactory engineFactory =
      boot['engineFactory'] as MfWorkerEngineFactory? ?? QuickJsMfEngine.create;

  final commandPort = ReceivePort();
  readyPort.send(commandPort.sendPort);

  final cache = <String, _WorkerSandboxEntry>{};
  final inFlight = <String, int>{};
  final sandboxInFlight = <Future<MfSandbox>, int>{};
  final idleTimers = <String, Timer>{};
  /// 已从 cache 移除、但仍有在途调用正在使用的旧沙箱；等该沙箱自身引用归零再释放。
  final retiredSandboxes = <Future<MfSandbox>>{};
  var initGate = Future<void>.value();

  String fingerprintOf(String code, Map<String, String> vars) {
    final keys = vars.keys.toList()..sort();
    final vb = StringBuffer();
    for (final k in keys) {
      vb
        ..write(k)
        ..write('=')
        ..write(vars[k])
        ..write('\u0000');
    }
    return '${code.length}:${code.hashCode}:${vb.toString().hashCode}';
  }

  void disposeSandboxFuture(Future<MfSandbox> future) {
    future.then((box) => box.dispose(), onError: (Object _) {});
  }

  void disposeKey(String key) {
    idleTimers.remove(key)?.cancel();
    final entry = cache.remove(key);
    if (entry == null) return;
    if ((sandboxInFlight[entry.sandbox] ?? 0) > 0) {
      retiredSandboxes.add(entry.sandbox);
      return;
    }
    disposeSandboxFuture(entry.sandbox);
  }

  void evictIdleOverflow() {
    while (cache.length > maxSandboxes) {
      String? victim;
      for (final key in cache.keys) {
        if ((inFlight[key] ?? 0) <= 0) {
          victim = key;
          break;
        }
      }
      if (victim == null) break;
      disposeKey(victim);
    }
  }

  void touchKey(String key) {
    final entry = cache.remove(key);
    if (entry == null) return;
    cache[key] = entry;
    if (idleTtl == null) return;
    idleTimers.remove(key)?.cancel();
    idleTimers[key] = Timer(idleTtl, () {
      if ((inFlight[key] ?? 0) <= 0) {
        disposeKey(key);
      }
    });
  }

  Future<MfSandbox> acquireSandbox(
    String pluginId,
    String code,
    Map<String, String> vars,
  ) {
    final fp = fingerprintOf(code, vars);
    final existing = cache[pluginId];
    if (existing != null && existing.fingerprint == fp) {
      touchKey(pluginId);
      return existing.sandbox;
    }
    // 指纹变更时无论是否还有在途调用都必须把旧条目摘出 cache：空闲则立刻
    // 释放，在途则挂进 pendingDispose，避免旧 QuickJS 句柄失去引用泄漏。
    if (existing != null) disposeKey(pluginId);
    evictIdleOverflow();

    final prevGate = initGate;
    final gateDone = Completer<void>();
    initGate = gateDone.future;

    final future = () async {
      await prevGate;
      try {
        return await MfSandbox.create(
          code: code,
          userVariables: vars,
          engineFactory: engineFactory,
          preload: preload,
        );
      } finally {
        gateDone.complete();
      }
    }();

    final created = _WorkerSandboxEntry(fp, future);
    cache[pluginId] = created;
    future.then(
      (_) {},
      onError: (Object _) {
        idleTimers.remove(pluginId)?.cancel();
        if (identical(cache[pluginId], created)) {
          cache.remove(pluginId);
        }
      },
    );
    touchKey(pluginId);
    return future;
  }

  Future<T> withSandbox<T>(
    String pluginId,
    String code,
    Map<String, String> vars,
    Future<T> Function(MfSandbox box) action,
  ) async {
    inFlight[pluginId] = (inFlight[pluginId] ?? 0) + 1;
    Future<MfSandbox>? sandboxFuture;
    try {
      sandboxFuture = acquireSandbox(pluginId, code, vars);
      sandboxInFlight[sandboxFuture] = (sandboxInFlight[sandboxFuture] ?? 0) + 1;
      final box = await sandboxFuture;
      return await action(box);
    } finally {
      if (sandboxFuture != null) {
        final boxLeft = (sandboxInFlight[sandboxFuture] ?? 1) - 1;
        if (boxLeft <= 0) {
          sandboxInFlight.remove(sandboxFuture);
          if (retiredSandboxes.remove(sandboxFuture)) {
            disposeSandboxFuture(sandboxFuture);
          }
        } else {
          sandboxInFlight[sandboxFuture] = boxLeft;
        }
      }
      final left = (inFlight[pluginId] ?? 1) - 1;
      if (left <= 0) {
        inFlight.remove(pluginId);
      } else {
        inFlight[pluginId] = left;
      }
      touchKey(pluginId);
      evictIdleOverflow();
    }
  }

  Map<String, String> parseVars(Object? raw) {
    final out = <String, String>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        if (k != null && v != null) out['$k'] = '$v';
      });
    }
    return out;
  }

  void sendError(int id, Object e) {
    if (e is MfSandboxError) {
      responsePort.send(<String, Object?>{
        'id': id,
        'ok': false,
        'error': e.message,
        'errorKind': e.kind.name,
      });
    } else {
      responsePort.send(<String, Object?>{
        'id': id,
        'ok': false,
        'error': '$e',
        'errorKind': MfErrorKind.call.name,
      });
    }
  }

  commandPort.listen((Object? raw) async {
    if (raw is! Map) return;
    final op = '${raw['op'] ?? ''}';
    if (op == 'shutdown') {
      for (final k in cache.keys.toList()) {
        disposeKey(k);
      }
      for (final f in retiredSandboxes.toList()) {
        disposeSandboxFuture(f);
      }
      retiredSandboxes.clear();
      sandboxInFlight.clear();
      resetMfSharedHttpClient();
      commandPort.close();
      return;
    }
    if (op == 'evict') {
      final pid = '${raw['pluginId'] ?? ''}';
      if (pid.isNotEmpty) disposeKey(pid);
      return;
    }
    final id = raw['id'];
    if (id is! int) return;

    try {
      switch (op) {
        case 'validate':
          final code = '${raw['code'] ?? ''}';
          final vars = parseVars(raw['userVariables']);
          final box = await MfSandbox.create(
            code: code,
            userVariables: vars,
            engineFactory: engineFactory,
            preload: preload,
          );
          try {
            final meta = box.meta;
            responsePort.send(<String, Object?>{
              'id': id,
              'ok': true,
              'meta': <String, Object?>{
                'platform': meta.platform,
                'version': meta.version,
                'author': meta.author,
                'srcUrl': meta.srcUrl,
                'supportedSearchType': meta.supportedSearchType,
                'supportedQualities': meta.supportedQualities,
                'userVariables': meta.userVariables,
                'methods': meta.methods.toList(),
              },
            });
          } finally {
            box.dispose();
          }
        case 'search':
          final pluginId = '${raw['pluginId'] ?? ''}';
          final code = '${raw['code'] ?? ''}';
          final vars = parseVars(raw['userVariables']);
          final keyword = '${raw['keyword'] ?? ''}';
          final page = (raw['page'] as int?) ?? 1;
          final explicitType = raw['type'] is String ? raw['type'] as String : null;
          final timeout = Duration(
            milliseconds: (raw['timeoutMs'] as int?) ?? 6000,
          );
          final result = await withSandbox(pluginId, code, vars, (box) async {
            final searchType = explicitType ?? box.meta.preferredBookSearchType;
            final res = await box.search(
              keyword,
              page: page,
              type: searchType,
              timeout: timeout,
            );
            return (searchType: searchType, page: res);
          });
          responsePort.send(<String, Object?>{
            'id': id,
            'ok': true,
            'searchType': result.searchType,
            'isEnd': result.page.isEnd,
            'data': result.page.data,
          });
        case 'collection':
          final pluginId = '${raw['pluginId'] ?? ''}';
          final code = '${raw['code'] ?? ''}';
          final vars = parseVars(raw['userVariables']);
          final kind = '${raw['kind'] ?? 'a'}';
          final item = raw['item'] is Map
              ? Map<String, Object?>.from(raw['item'] as Map)
              : <String, Object?>{};
          final page = (raw['page'] as int?) ?? 1;
          final timeout = Duration(
            milliseconds: (raw['timeoutMs'] as int?) ?? 12000,
          );
          final result = await withSandbox(pluginId, code, vars, (box) {
            if (kind == 'a') {
              return box.getAlbumInfo(item, page: page, timeout: timeout);
            }
            return box.getMusicSheetInfo(item, page: page, timeout: timeout);
          });
          responsePort.send(<String, Object?>{
            'id': id,
            'ok': true,
            'isEnd': result.isEnd,
            'musicList': result.musicList,
            'albumItem': result.albumItem,
          });
        case 'media':
          final pluginId = '${raw['pluginId'] ?? ''}';
          final code = '${raw['code'] ?? ''}';
          final vars = parseVars(raw['userVariables']);
          final item = raw['item'] is Map
              ? Map<String, Object?>.from(raw['item'] as Map)
              : <String, Object?>{};
          final quality = raw['quality'] is String ? raw['quality'] as String : null;
          final timeout = Duration(
            milliseconds: (raw['timeoutMs'] as int?) ?? 12000,
          );
          final src = await withSandbox(pluginId, code, vars, (box) {
            return box.getMediaSource(item, quality: quality, timeout: timeout);
          });
          responsePort.send(<String, Object?>{
            'id': id,
            'ok': true,
            'url': src.url,
            'headers': src.headers,
            'userAgent': src.userAgent,
          });
        default:
          sendError(id, MfSandboxError('未知指令：$op', kind: MfErrorKind.call));
      }
    } on Object catch (e) {
      sendError(id, e);
    }
  });
}
