import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_js/flutter_js.dart';

import 'lx_script.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// LX 脚本沙箱：把一条社区音源脚本跑起来的全部胶水。
///
/// 三层结构，各自可替换，也各自可测：
///   1. [LxEngine]  —— JS 引擎的最小面（同步求值 + 泵微任务 + 释放）。真实实现是
///                     flutter_js（Android/Windows 上跑 QuickJS），单测换成假引擎。
///   2. [LxFetcher] —— 脚本里的 lx.request 落到哪个 HTTP 客户端。默认走 dart:io
///                     的 HttpClient（和 GT 其它接口一套），单测注入假的。
///   3. [LxSandbox] —— 上面两者 + assets/lx/lx-preload.js 的协议胶水：
///                     灌 preload → 灌脚本 → 收 init 能力表 → 收发 request/response。
///
/// 为什么要这层胶水：社区脚本只认 lx 契约（globalThis.lx.request / send / on /
/// utils），本身没有任何网络与加密能力。preload 把这份契约补出来，并把「必须由
/// 宿主做的事」（发 HTTP、上报能力）变成消息丢给 Dart。协议细节见
/// assets/lx/lx-preload.js 顶部的时序图。
///
/// 两个必须守住的时序铁律：
///   - **绝不在 JS→Dart 的回调里再调 evaluate**。flutter_js 的通道是同步回调，
///     从回调里重入引擎会打乱它的栈。回灌消息先入队，evaluate 返回后再 drain。
///   - **能力表以脚本自己上报的 init 为准**。脚本说支持 kg 的 master，才给它挂
///     master；没声明的档在宿主这层就该被挡掉（见 musicUrl 的前置校验）。
/// ─────────────────────────────────────────────────────────────────────────────

/// preload 在 Flutter assets 里的位置（pubspec.yaml 的 assets 段要声明）。
const String kLxPreloadAsset = 'assets/lx/lx-preload.js';

/// 从脚本「检查更新」接口的 JSON 回包里抠 `updateUrl`。认两种形状：
/// `{data:{updateUrl}}`（聆澜/ikun 的 checkUpdate 回包都长这样）和顶层的
/// `{updateUrl}`。拿不到返回 null —— 调用方据此当「没有更新」。
String? lxUpdateUrlOfBody(String body) {
  final text = body.trim();
  if (text.isEmpty || !text.startsWith('{')) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final direct = decoded['updateUrl'];
  if (direct is String && direct.isNotEmpty) return direct;
  final data = decoded['data'];
  if (data is Map) {
    final nested = data['updateUrl'];
    if (nested is String && nested.isNotEmpty) return nested;
  }
  return null;
}

/// 沙箱能报出来的几类失败。上层（SourceRouter）按类别决定是「换条链路重试」
/// 还是「这条脚本先别再用了」。
enum LxErrorKind {
  /// 脚本没跑起来 / 没上报能力表（语法错、缺 lx.send('inited')）。
  init,

  /// 脚本自己抛了错，或返回的东西不合契约（不是 http 链接、超长）。
  script,

  /// 脚本要的 HTTP 请求失败了（DNS、连接超时；5xx 由脚本自己判）。
  http,

  /// 等太久没有回话。
  timeout,

  /// 沙箱已经释放。
  closed,
}

final class LxScriptError implements Exception {
  const LxScriptError(this.message, {this.kind = LxErrorKind.script});

  final String message;
  final LxErrorKind kind;

  @override
  String toString() => 'LxScriptError(${kind.name}): $message';
}

/// 一条脚本对某个平台的自述能力。字段照抄 preload 的 init 回包。
final class LxSourceCapability {
  const LxSourceCapability({
    required this.source,
    required this.actions,
    required this.qualitys,
  });

  /// LX 的平台代号：wy / kg / tx / mg / kw / git / local。
  final String source;

  /// 支持的动作，目前社区脚本只会用 musicUrl。
  final List<String> actions;

  /// 支持的音质档位，已按 preload 的 SUPPORT_QUALITYS 过滤过。
  final List<String> qualitys;

  bool get canMusicUrl => actions.contains(kLxActionMusicUrl);

  @override
  String toString() => '$source{${actions.join(',')}|${qualitys.join(',')}}';
}

/// ── 引擎面 ──────────────────────────────────────────────────────────────────

abstract class LxEngine {
  /// 同步求值一段 JS，返回结果字符串。脚本抛异常时抛 [LxScriptError]。
  String evaluate(String code);

  /// 泵一次 Promise 微任务队列。引擎不区分这个概念的实现留空即可。
  void pump() {}

  void dispose() {}
}

/// 造引擎的钩子。参数是「引擎往宿主报消息」的出口。
typedef LxEngineFactory = LxEngine Function(
  void Function(Map<String, Object?> message) onMessage,
);

/// flutter_js 的真实实现。
///
/// 关掉 xhr：脚本不该有第二条网络通道（lx.request 是唯一出口，这样请求头、
/// 超时、错误都能被宿主看见）。
final class QuickJsLxEngine implements LxEngine {
  QuickJsLxEngine._(this._runtime);

  static LxEngine create(
    void Function(Map<String, Object?> message) onMessage,
  ) {
    final runtime = getJavascriptRuntime(xhr: false);
    runtime.onMessage('lx_native', (dynamic payload) {
      Object? decoded = payload;
      if (payload is String) {
        try {
          decoded = jsonDecode(payload);
        } on FormatException {
          return;
        }
      }
      if (decoded is! Map) return;
      onMessage(Map<String, Object?>.from(decoded));
    });
    return QuickJsLxEngine._(runtime);
  }

  final JavascriptRuntime _runtime;
  bool _closed = false;

  @override
  String evaluate(String code) {
    if (_closed) throw const LxScriptError('沙箱已释放', kind: LxErrorKind.closed);
    final result = _runtime.evaluate(code);
    if (result.isError) {
      throw LxScriptError(result.stringResult, kind: LxErrorKind.script);
    }
    return result.stringResult;
  }

  @override
  void pump() {
    if (_closed) return;
    // 上限 16 轮：脚本写出死循环时宿主不能跟着卡住。
    for (var i = 0; i < 16; i++) {
      try {
        if (_runtime.executePendingJob() <= 0) return;
      } on Object {
        return;
      }
    }
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    try {
      _runtime.dispose();
    } on Object {
      // 引擎已经坏了也没关系，宿主不留句柄即可。
    }
  }
}

/// ── HTTP 面 ─────────────────────────────────────────────────────────────────

final class LxHttpRequest {
  const LxHttpRequest({
    required this.url,
    this.method = 'get',
    this.headers = const <String, String>{},
    this.body,
    this.form,
    this.timeout = const Duration(seconds: 10),
  });

  final String url;
  final String method;
  final Map<String, String> headers;
  final String? body;
  final Map<String, String>? form;
  final Duration timeout;
}

final class LxHttpResponse {
  const LxHttpResponse({
    required this.statusCode,
    required this.body,
    this.statusMessage = '',
    this.headers = const <String, List<String>>{},
    this.bytes = const <int>[],
  });

  final int statusCode;
  final String statusMessage;
  final Map<String, List<String>> headers;
  final String body;

  /// 原始字节。脚本要算摘要时可能用到（preload 的 binary 选项）。
  final List<int> bytes;

  Map<String, Object?> toJson() => <String, Object?>{
    'statusCode': statusCode,
    'statusMessage': statusMessage,
    'headers': headers,
    'body': body,
  };
}

typedef LxFetcher = Future<LxHttpResponse> Function(LxHttpRequest request);

/// 共用的 keep-alive HTTP client：所有 LX API 调用复用同一只实例，省掉每
/// 次 TCP/TLS 握手（实测一轮省 150-500ms）。惰性创建，连接 25s 空闲才回收，
/// 每主机最多 6 条连接；autoUncompress 让脚本拿到的是明文 body（与之前一致）。
HttpClient? _lxSharedHttpClient;

/// 拿到（必要时创建）共用 client。connectionTimeout 设成 10s 上限 —— 单次
/// 请求用 [Future.timeout] 夹紧，client 本身不需要比那更激进。
HttpClient _lxSharedClient() {
  var c = _lxSharedHttpClient;
  if (c == null) {
    c = HttpClient()
      ..idleTimeout = const Duration(seconds: 25)
      ..maxConnectionsPerHost = 6
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 10);
    _lxSharedHttpClient = c;
  }
  return c;
}

/// 丢掉共用 client 及其所有（可能半开的）pooled socket。网络切换 / 后台
/// 唤醒 / 首次可重试网络错误时调用，确保下一次请求走全新连接。
void resetLxSharedHttpClient() {
  final c = _lxSharedHttpClient;
  if (c == null) return;
  _lxSharedHttpClient = null;
  try {
    c.close(force: true);
  } on Object {
    // 已经关掉的 client 无所谓，句柄已经丢弃。
  }
}

/// 默认抓取器：dart:io 的 HttpClient，和 GT 其它接口同一套。
///
/// 不做任何魔法：脚本要什么头就给什么头，失败让异常往上冒，由沙箱包成
/// [LxErrorKind.http] 交回脚本 —— 重试与否是脚本自己的策略。
LxFetcher createLxFetcher({HttpClient? client}) {
  if (client != null) {
    // 注入的 client（含单测假 client）所有权在调用方：不 close、不重试，只做
    // 超时 abort（尽量打断还挂着的 socket），然后原样抛回去。
    return (LxHttpRequest request) async {
      HttpClientRequest? req;
      try {
        final uri = Uri.parse(request.url);
        final isPost = request.method.toLowerCase() == 'post';
        req = await (isPost
                ? client.postUrl(uri)
                : client.getUrl(uri))
            .timeout(request.timeout);
        _fillLxRequest(req, request);
        return await _readLxResponse(req, request.timeout);
      } on TimeoutException {
        try {
          req?.abort();
        } on Object {
          // 已经关掉/假的 request：abort 失败不影响原超时向上抛。
        }
        rethrow;
      }
    };
  }

  return (LxHttpRequest request) async {
    final uri = Uri.parse(request.url);
    final isPost = request.method.toLowerCase() == 'post';
    final hasBody = request.form != null && request.form!.isNotEmpty ||
        request.body != null && request.body!.isNotEmpty;
    final started = DateTime.now();
    var attempt = 0;
    while (true) {
      final http = _lxSharedClient();
      HttpClientRequest? req;
      try {
        req = await (isPost ? http.postUrl(uri) : http.getUrl(uri)).timeout(
          request.timeout,
        );
        // 共用 client 靠 keep-alive 复用 TCP/TLS；单条请求也可以关掉它，
        // 但默认打开才能省掉握手开销。
        req.persistentConnection = true;
        _fillLxRequest(req, request);
        return await _readLxResponse(req, request.timeout);
      } on TimeoutException {
        // 与注入 client 分支对齐：超时后必须 abort，避免挂起请求继续占着
        // 共用 client 的 maxConnectionsPerHost = 6 连接槽。
        try {
          req?.abort();
        } on Object {
          // 已关闭/中止失败不影响原超时向上抛。
        }
        rethrow;
      } on Object catch (error) {
        final retriable = error is SocketException ||
            error is HandshakeException ||
            error is HttpException;
        final remaining = request.timeout -
            DateTime.now().difference(started);
        // 只对无 body/form 的 GET 做一次干净重试；后台冷启动时第一把 DNS /
        // TLS 经常失败，剩下的时间够就立刻换一条全新的 client 再试。
        if (attempt == 0 &&
            !isPost &&
            !hasBody &&
            retriable &&
            remaining > const Duration(milliseconds: 800)) {
          attempt++;
          // 先把可能半开/被污染的 pooled socket 全丢掉，下一轮惰性建新连接。
          resetLxSharedHttpClient();
          continue;
        }
        rethrow;
      }
    }
  };
}

void _fillLxRequest(HttpClientRequest req, LxHttpRequest request) {
  request.headers.forEach((key, value) => req.headers.set(key, value));
  final form = request.form;
  if (form != null && form.isNotEmpty) {
    req.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    req.add(utf8.encode(Uri(queryParameters: form).query));
  } else if (request.body != null && request.body!.isNotEmpty) {
    req.add(utf8.encode(request.body!));
  }
}

Future<LxHttpResponse> _readLxResponse(
  HttpClientRequest req,
  Duration timeout,
) async {
  final resp = await req.close().timeout(timeout);
  final buffer = await resp
      .fold<BytesBuilder>(
        BytesBuilder(copy: false),
        (acc, chunk) => acc..add(chunk),
      )
      .timeout(timeout);
  final raw = buffer.takeBytes();
  final headers = <String, List<String>>{};
  resp.headers.forEach((name, values) => headers[name] = values);
  return LxHttpResponse(
    statusCode: resp.statusCode,
    statusMessage: resp.reasonPhrase,
    headers: headers,
    // 沙箱只换直链，不搬运媒体流；音频本体由播放器自己拉。
    body: utf8.decode(raw, allowMalformed: true),
    bytes: raw,
  );
}

/// ── 沙箱 ────────────────────────────────────────────────────────────────────

final class LxSandbox {
  LxSandbox._(this._engine, this._key, this._fetch, {required this.script});

  /// 把一条脚本跑起来并把能力表读出来。
  ///
  /// [preload] 与 [engineFactory] 只在测试里替换（省掉 rootBundle、不真起引擎）。
  /// 任一步失败都会 dispose 引擎再抛 —— 别把半死的沙箱留给人回收。
  static Future<LxSandbox> create({
    required LxScript script,
    LxFetcher? fetch,
    String? preload,
    LxEngineFactory engineFactory = QuickJsLxEngine.create,
    Duration initTimeout = const Duration(seconds: 10),
  }) async {
    final source = preload ?? await rootBundle.loadString(kLxPreloadAsset);
    final key = 'gt${DateTime.now().microsecondsSinceEpoch}';

    final early = <Map<String, Object?>>[];
    LxSandbox? box;
    final engine = engineFactory((message) {
      final holder = box;
      if (holder == null) {
        early.add(message);
      } else {
        holder._receive(message);
      }
    });
    box = LxSandbox._(engine, key, fetch ?? createLxFetcher(), script: script);
    for (final message in early) {
      box._receive(message);
    }

    try {
      box._evaluate(source);
      final args = <String>[
        key,
        script.id,
        script.name,
        script.description,
        script.version,
        script.author,
        script.homepage,
        script.raw,
      ].map(jsonEncode).join(', ');
      box._evaluate('lx_setup($args);');
      // 脚本自己在顶层调 lx.on / lx.send('inited')，跑完就该知道它认了哪些源。
      box._evaluate(script.raw);
      await box._initDone.future.timeout(
        initTimeout,
        onTimeout: () => throw LxScriptError(
          '脚本 ${initTimeout.inSeconds}s 内没有上报支持的平台',
          kind: LxErrorKind.init,
        ),
      );
      final failure = box._initError;
      if (failure != null) {
        throw LxScriptError(failure, kind: LxErrorKind.init);
      }
      return box;
    } on Object {
      box.dispose();
      rethrow;
    }
  }

  final LxEngine _engine;
  final String _key;
  final LxFetcher _fetch;

  final LxScript script;

  /// 脚本上报的能力表，键是 LX 平台代号。
  Map<String, LxSourceCapability> _capabilities =
      const <String, LxSourceCapability>{};
  Map<String, LxSourceCapability> get capabilities => _capabilities;

  final Completer<void> _initDone = Completer<void>();
  final List<Map<String, Object?>> _inbox = <Map<String, Object?>>[];
  final Map<String, Completer<({String url, String type})>> _pending =
      <String, Completer<({String url, String type})>>{};
  final Set<String> _cancelled = <String>{};

  /// flutter_js 的 setTimeout 回调里 settle 的 Promise 不会主动通知宿主；
  /// 每 15ms 泵一次微任务作为兜底（真正的快路径是 microtask 即时泵）。
  Timer? _pumpTimer;

  /// 当前 musicUrl 调用的最长等待时间；脚本自己报的 10s HTTP 默认值不能
  /// 比调用方给的 6s 还长，出请求时按它夹紧。
  Duration? _activeRequestTimeout;
  int _httpSeq = 0;
  String? _inFlightHost;
  String? _inFlightStage;
  String? _lastHttpError;
  int? _lastHttpStatus;

  String? _initError;
  bool _busy = false;
  bool _draining = false;
  bool _closed = false;
  int _seq = 0;

  bool get isClosed => _closed;

  /// 脚本自带的「检查更新」结果：updateUrl（新脚本下载地址）与提示文案。
  /// 聆澜走 `send(updateAlert)` 事件（preload 转成 `showUpdateAlert`）；ikun 不发事件，
  /// 只在 checkUpdate 的 HTTP 回包里给 `data.updateUrl`，两条路都在这里汇合。
  String? _updateUrl;
  String? _updateLog;

  String? get updateUrl => _updateUrl;
  String? get updateLog => _updateLog;

  /// 等脚本把检查更新结果报上来（脚本 init 后顺手发 checkUpdate，HTTP 常比 init 慢
  /// 半拍）。超时返回当前值（可能为 null）。
  Future<String?> waitUpdateUrl(Duration timeout) async {
    const step = Duration(milliseconds: 100);
    final maxSteps = (timeout.inMilliseconds / step.inMilliseconds).ceil();
    for (var i = 0; i < maxSteps; i++) {
      final u = _updateUrl;
      if (u != null && u.isNotEmpty) return u;
      await Future<void>.delayed(step);
    }
    return _updateUrl;
  }

  /// 取一条直链。
  ///
  /// [quality] 用 LX 的档位词汇（128k / 320k / flac / hires / atmos / master），
  /// 与 MusicQuality.id 完全一致，不需要翻译。[info] 是脚本要的曲目信息，由调用方
  /// 按平台填（songmid / hash / musicId…）。
  ///
  /// 返回值带上脚本自报的档位（回包里的 data.type）—— 脚本有权给低一档
  /// （上游没货时），宿主必须如实转述，否则界面会谎报音质。
  Future<({String url, String type})> musicUrl({
    required String source,
    required String quality,
    Map<String, Object?> info = const <String, Object?>{},
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (_closed) throw const LxScriptError('沙箱已释放', kind: LxErrorKind.closed);
    final capability = _capabilities[source];
    if (capability == null || !capability.canMusicUrl) {
      throw LxScriptError('脚本没有声明支持 $source 的取链动作');
    }
    if (capability.qualitys.isNotEmpty &&
        !capability.qualitys.contains(quality)) {
      throw LxScriptError('脚本不支持 $source 的 $quality 档');
    }

    final requestKey = 'q${++_seq}';
    final completer = Completer<({String url, String type})>();
    _pending[requestKey] = completer;
    _startPumpTimer();
    final prevTimeout = _activeRequestTimeout;
    _activeRequestTimeout =
        prevTimeout == null || timeout < prevTimeout ? timeout : prevTimeout;
    final httpSeqSnapshot = _httpSeq;
    try {
      try {
        _evaluate(
          _invoke('request', <String, Object?>{
            'requestKey': requestKey,
            'source': source,
            'action': kLxActionMusicUrl,
            // LX 脚本的入参是 { type, musicInfo }：社区脚本普遍写
            // info.musicInfo.songmid / .hash / .musicId。顶层也平铺一份，
            // 好让只读顶层字段的老脚本照样能跑。
            'info': <String, Object?>{
              ...info,
              'type': quality,
              'musicInfo': info,
            },
          }),
        );
      } on Object {
        _pending.remove(requestKey);
        rethrow;
      }

      try {
        return await completer.future.timeout(timeout);
      } on TimeoutException {
        _pending.remove(requestKey);
        throw LxScriptError(
          '脚本 ${timeout.inSeconds}s 内没有给出直链${_timeoutContext(httpSeqSnapshot)}',
          kind: LxErrorKind.timeout,
        );
      }
    } finally {
      _activeRequestTimeout = prevTimeout;
      if (_pending.isEmpty) {
        _pumpTimer?.cancel();
        _pumpTimer = null;
      }
    }
  }

  /// 超时时把「脚本到底有没有发请求、卡在哪一步」附在错误后面，省得只看到
  /// 一句「没有给出直链」却分不清是脚本没发、HTTP 卡住还是回包后没回调。
  String _timeoutContext(int seqSnapshot) {
    if (_httpSeq == seqSnapshot) return '（脚本未发请求）';
    final stage = _inFlightStage;
    if (stage != null) {
      return '（HTTP $stage超时 ${_inFlightHost ?? ""}）';
    }
    final error = _lastHttpError;
    if (error != null && error.isNotEmpty) {
      return '（HTTP异常: $error）';
    }
    return '（HTTP ${_lastHttpStatus ?? ""}已回包，待脚本回调）';
  }

  void _startPumpTimer() {
    if (_closed || _pumpTimer != null) return;
    _pumpTimer = Timer.periodic(const Duration(milliseconds: 15), (_) {
      if (_closed) {
        _pumpTimer?.cancel();
        _pumpTimer = null;
        return;
      }
      if (_pending.isEmpty) {
        _pumpTimer?.cancel();
        _pumpTimer = null;
        return;
      }
      if (!_busy) {
        _engine.pump();
        _scheduleDrain();
      }
    });
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _pumpTimer?.cancel();
    _pumpTimer = null;
    try {
      _engine.evaluate(_invoke('destroy', null));
    } on Object {
      // 引擎已经不在状态了，直接拆。
    }
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(
          const LxScriptError('沙箱已释放', kind: LxErrorKind.closed),
        );
      }
    }
    _pending.clear();
    _engine.dispose();
  }

  // ── 内部 ──────────────────────────────────────────────────────────────────

  String _invoke(String action, Object? data) {
    final payload = jsonEncode(data);
    return '__lx_native__(${jsonEncode(_key)}, ${jsonEncode(action)}, ${jsonEncode(payload)})';
  }

  String _evaluate(String code) {
    _busy = true;
    try {
      return _engine.evaluate(code);
    } finally {
      _busy = false;
      _engine.pump();
      _scheduleDrain();
    }
  }

  void _receive(Map<String, Object?> message) {
    _inbox.add(message);
    _scheduleDrain();
    _pumpNow();
  }

  /// 在同一个事件循环 turn 内立刻泵一次 QuickJS 微任务队列，让 Promise 链
  /// 当场 settle —— 不必再等 15ms 的定时器。定时器只是脚本根本不回话时的
  /// 兜底；有消息进来 / HTTP 回包灌回 JS 时都走这条快路径。
  void _pumpNow() {
    if (_closed || _busy) return;
    scheduleMicrotask(() {
      if (_closed || _busy) return;
      _engine.pump();
      _scheduleDrain();
    });
  }

  void _scheduleDrain() {
    if (_busy || _draining || _inbox.isEmpty) return;
    _draining = true;
    try {
      while (_inbox.isNotEmpty) {
        _handle(_inbox.removeAt(0));
      }
    } finally {
      _draining = false;
    }
  }

  void _handle(Map<String, Object?> message) {
    final action = (message['action'] ?? '').toString();
    final data = message['data'];
    switch (action) {
      case 'init':
        _onInit(
          data is Map
              ? Map<String, Object?>.from(data)
              : const <String, Object?>{},
        );
        break;
      case 'request':
        if (data is Map) _onHttpRequest(Map<String, Object?>.from(data));
        break;
      case 'cancelRequest':
        if (data is String) _cancelled.add(data);
        break;
      case 'response':
        if (data is Map) _onScriptResponse(Map<String, Object?>.from(data));
        break;
      case 'showUpdateAlert':
        if (data is Map) {
          final m = Map<String, Object?>.from(data);
          final u = (m['updateUrl'] ?? '').toString();
          if (u.isNotEmpty) _updateUrl = u;
          final log = (m['log'] ?? '').toString();
          if (log.isNotEmpty) _updateLog = log;
        }
        break;
      default:
        // log 之类：宿主没有对应 UI，静默丢弃。
        break;
    }
  }

  void _onInit(Map<String, Object?> data) {
    if (data['status'] != true) {
      _initError = (data['errorMessage'] ?? '脚本上报能力失败').toString();
      if (!_initDone.isCompleted) _initDone.complete();
      return;
    }
    final info = data['info'];
    final sources = info is Map ? info['sources'] : null;
    if (sources is Map) {
      final parsed = <String, LxSourceCapability>{};
      sources.forEach((source, value) {
        if (value is! Map) return;
        parsed[source.toString()] = LxSourceCapability(
          source: source.toString(),
          actions: <String>[
            for (final item in (value['actions'] as List? ?? const <Object?>[]))
              item.toString(),
          ],
          qualitys: <String>[
            for (final item
                in (value['qualitys'] as List? ?? const <Object?>[]))
              item.toString(),
          ],
        );
      });
      _capabilities = Map<String, LxSourceCapability>.unmodifiable(parsed);
    }
    if (!_initDone.isCompleted) _initDone.complete();
  }

  void _onHttpRequest(Map<String, Object?> data) {
    final requestKey = (data['requestKey'] ?? '').toString();
    final url = (data['url'] ?? '').toString();
    final options = data['options'] is Map
        ? Map<String, Object?>.from(data['options'] as Map)
        : const <String, Object?>{};
    if (requestKey.isEmpty || url.isEmpty) return;

    final timeoutMs = options['timeout'];
    final active = _activeRequestTimeout;
    // 脚本没写 timeout 时按调用方给的取链预算来（后台可能 18s），但上限 60s；
    // 显式写的 timeout 仍夹到 active，请求不会比取链调用还活得久。
    var timeout = timeoutMs is num
        ? Duration(milliseconds: timeoutMs.clamp(500, 60000).toInt())
        : (active != null && active > const Duration(seconds: 10)
            ? active
            : const Duration(seconds: 10));
    if (active != null && timeout > active) {
      timeout = active >= const Duration(milliseconds: 500)
          ? active
          : const Duration(milliseconds: 500);
    }
    final request = LxHttpRequest(
      url: url,
      method: (options['method'] ?? 'get').toString(),
      headers: _stringMap(options['headers']),
      form: options['form'] == null ? null : _stringMap(options['form']),
      body: _stringBody(options),
      timeout: timeout,
    );

    _httpSeq++;
    try {
      _inFlightHost = Uri.parse(url).host;
    } on FormatException {
      _inFlightHost = '';
    }
    _inFlightStage = 'connect';
    unawaited(_dispatch(requestKey, request));
  }

  Future<void> _dispatch(String requestKey, LxHttpRequest request) async {
    if (_cancelled.remove(requestKey)) return;
    try {
      final response = await _fetch(request);
      _inFlightStage = null;
      _lastHttpStatus = response.statusCode;
      if (_closed || _cancelled.remove(requestKey)) return;
      _captureUpdate(response.body);
      _deliver(<String, Object?>{
        'requestKey': requestKey,
        'error': null,
        'response': response.toJson(),
      });
    } on Object catch (error) {
      _inFlightStage = null;
      _lastHttpError = '$error';
      if (_closed || _cancelled.remove(requestKey)) return;
      _deliver(<String, Object?>{
        'requestKey': requestKey,
        'error': error.toString(),
        'response': null,
      });
    }
  }

  /// ikun 那类脚本不发 updateAlert，只在 checkUpdate 的 JSON 回包里给 updateUrl；
  /// 抓到这里存下来（已经有值就不覆盖 —— 事件/首次请求先到的为准）。
  void _captureUpdate(String body) {
    final current = _updateUrl;
    if (current != null && current.isNotEmpty) return;
    final u = lxUpdateUrlOfBody(body);
    if (u != null) _updateUrl = u;
  }

  void _deliver(Map<String, Object?> payload) {
    try {
      _evaluate(_invoke('response', payload));
    } on Object {
      // 引擎已经死了；调用方会靠自己的 timeout 收场。
    }
    // 回包已灌回 JS：立刻泵一次，让脚本的 await / Promise 链当轮 resolve。
    _pumpNow();
  }

  void _onScriptResponse(Map<String, Object?> data) {
    final requestKey = (data['requestKey'] ?? '').toString();
    final completer = _pending.remove(requestKey);
    if (completer == null || completer.isCompleted) return;
    if (data['status'] != true) {
      completer.completeError(
        LxScriptError((data['errorMessage'] ?? '脚本没有给出直链').toString()),
      );
      return;
    }
    final result = data['result'];
    final payload = result is Map ? result['data'] : null;
    final url = payload is Map ? (payload['url'] ?? '').toString() : '';
    if (url.isEmpty) {
      completer.completeError(const LxScriptError('脚本返回的直链为空'));
      return;
    }
    final type = payload is Map ? (payload['type'] ?? '').toString() : '';
    completer.complete((url: url, type: type));
  }

  static Map<String, String> _stringMap(Object? value) {
    if (value is! Map) return const <String, String>{};
    final out = <String, String>{};
    value.forEach((key, item) {
      if (item == null) return;
      out[key.toString()] = item.toString();
    });
    return out;
  }

  static String? _stringBody(Map<String, Object?> options) {
    final body = options['body'];
    if (body == null) return null;
    if (body is String) return body;
    return jsonEncode(body);
  }
}
