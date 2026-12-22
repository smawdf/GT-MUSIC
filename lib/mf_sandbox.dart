import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_js/flutter_js.dart';

/// MusicFree 插件协议预加载脚本。
const String kMfPreloadAsset = 'assets/mf/mf-preload.js';

/// 沙箱能报出来的几类失败。
enum MfErrorKind { load, call, network, timeout, closed }

final class MfSandboxError implements Exception {
  const MfSandboxError(this.message, {this.kind = MfErrorKind.call});

  final String message;
  final MfErrorKind kind;

  @override
  String toString() => 'MfSandboxError(${kind.name}): $message';
}

/// ── 引擎面 ──────────────────────────────────────────────────────────────────

abstract class MfEngine {
  /// 同步求值一段 JS。脚本抛异常时抛 [MfSandboxError]。
  String evaluate(String code);

  /// 泵一次 Promise 微任务队列。
  void pump() {}

  void dispose() {}
}

typedef MfEngineFactory = MfEngine Function(
  void Function(Map<String, Object?>) onMessage,
);

/// flutter_js 的真实实现。关掉 xhr：脚本的网络出口只有宿主桥一条。
final class QuickJsMfEngine implements MfEngine {
  QuickJsMfEngine._(this._runtime);

  static MfEngine create(void Function(Map<String, Object?>) onMessage) {
    final runtime = getJavascriptRuntime(xhr: false);
    runtime.onMessage('mf_native', (dynamic payload) {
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
    return QuickJsMfEngine._(runtime);
  }

  final JavascriptRuntime _runtime;
  bool _closed = false;

  @override
  String evaluate(String code) {
    if (_closed) {
      throw const MfSandboxError('沙箱已释放', kind: MfErrorKind.closed);
    }
    final result = _runtime.evaluate(code);
    if (result.isError) {
      throw MfSandboxError(result.stringResult);
    }
    return result.stringResult;
  }

  @override
  void pump() {
    if (_closed) return;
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

final class MfHttpRequest {
  const MfHttpRequest({
    required this.url,
    this.method = 'GET',
    this.headers = const <String, String>{},
    this.body,
    this.bodyBase64,
    this.timeout = const Duration(seconds: 10),
    this.maxRedirects = 5,
    this.responseType,
  });

  final String url;
  final String method;
  final Map<String, String> headers;
  final String? body;
  final String? bodyBase64;
  final Duration timeout;
  final int maxRedirects;
  final String? responseType;
}

final class MfHttpResponse {
  const MfHttpResponse({
    required this.statusCode,
    this.statusText = '',
    this.headers = const <String, Object?>{},
    this.body,
    this.bodyBase64,
    this.url = '',
  });

  final int statusCode;
  final String statusText;
  final Map<String, Object?> headers;
  final String? body;
  final String? bodyBase64;
  final String url;
}

typedef MfFetcher = Future<MfHttpResponse> Function(MfHttpRequest request);

const Set<String> _mfMethods = <String>{
  'GET', 'POST', 'HEAD', 'PUT', 'DELETE', 'OPTIONS', 'PATCH',
};

Duration _clampMfTimeout(Duration timeout) {
  var ms = timeout.inMilliseconds;
  if (ms < 500) ms = 500;
  if (ms > 60000) ms = 60000;
  return Duration(milliseconds: ms);
}

/// 默认响应体上限（8 MiB）。
const int kMfMaxResponseBytes = 8 * 1024 * 1024;

HttpClient? _mfSharedHttpClient;

/// 所有沙箱共享的 HttpClient 池，避免每个沙箱泄漏一个未关闭的实例。
HttpClient _sharedMfHttpClient() {
  return _mfSharedHttpClient ??= HttpClient()
    ..idleTimeout = const Duration(seconds: 25)
    ..maxConnectionsPerHost = 6
    ..connectionTimeout = const Duration(seconds: 10)
    ..autoUncompress = true;
}

/// 关闭并重置共享 HttpClient（用于测试或全局重建）。
void resetMfSharedHttpClient() {
  final old = _mfSharedHttpClient;
  _mfSharedHttpClient = null;
  old?.close(force: true);
}

/// 默认抓取器：dart:io 的 HttpClient。
MfFetcher createMfFetcher({
  HttpClient? client,
  int maxResponseBytes = kMfMaxResponseBytes,
}) {
  final http = client ?? _sharedMfHttpClient();
  return (MfHttpRequest request) async {
    final uri = Uri.parse(request.url);
    final method = request.method.toUpperCase();
    if (!_mfMethods.contains(method)) {
      throw MfSandboxError('不支持的 HTTP 方法: $method', kind: MfErrorKind.network);
    }
    final effectiveTimeout = _clampMfTimeout(request.timeout);
    HttpClientRequest? req;
    try {
      req = await http
          .openUrl(method, uri)
          .timeout(effectiveTimeout);
      req.followRedirects = request.maxRedirects > 0;
      req.maxRedirects = request.maxRedirects;
      request.headers.forEach((key, value) => req!.headers.set(key, value));
      if (request.bodyBase64 != null && request.bodyBase64!.isNotEmpty) {
        req.add(base64Decode(request.bodyBase64!));
      } else if (request.body != null && request.body!.isNotEmpty) {
        req.add(utf8.encode(request.body!));
      }
      final resp = await req.close().timeout(effectiveTimeout);
      final builder = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in resp.timeout(effectiveTimeout)) {
        total += chunk.length;
        if (total > maxResponseBytes) {
          try {
            req.abort();
          } on Object {
            // 已经关闭的请求：abort 失败不影响超额错误抛出。
          }
          throw MfSandboxError('响应体超过上限', kind: MfErrorKind.network);
        }
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      final headers = <String, Object?>{};
      resp.headers.forEach((name, values) {
        final lower = name.toLowerCase();
        if (lower == 'set-cookie' && values.length > 1) {
          headers[lower] = List<String>.from(values);
        } else {
          headers[lower] = values.join(', ');
        }
      });
      final isBinary = request.responseType == 'arraybuffer';
      return MfHttpResponse(
        statusCode: resp.statusCode,
        statusText: resp.reasonPhrase,
        headers: headers,
        body: isBinary ? null : utf8.decode(bytes, allowMalformed: true),
        bodyBase64: isBinary ? base64Encode(bytes) : null,
        url: uri.toString(),
      );
    } on TimeoutException {
      try {
        req?.abort();
      } on Object {
        // 已经关掉的 request：abort 失败不影响原超时向上抛。
      }
      rethrow;
    }
  };
}

/// ── 数据模型 ────────────────────────────────────────────────────────────────

final class MfPluginMeta {
  const MfPluginMeta({
    this.platform = '',
    this.version = '',
    this.author = '',
    this.srcUrl = '',
    this.supportedSearchType = const <String>[],
    this.defaultSearchType = '',
    this.supportedQualities = const <String>[],
    this.methods = const <String>{},
    this.userVariables = const <Map<String, String>>[],
  });

  final String platform;
  final String version;
  final String author;
  final String srcUrl;
  final List<String> supportedSearchType;
  final String defaultSearchType;
  final List<String> supportedQualities;
  final Set<String> methods;
  final List<Map<String, String>> userVariables;

  bool hasMethod(String m) => methods.contains(m);

  String get preferredBookSearchType {
    for (final candidate in <String>[
      'album', 'sheet', 'playlist', 'music',
      ...supportedSearchType,
    ]) {
      if (supportedSearchType.contains(candidate)) return candidate;
    }
    return supportedSearchType.isEmpty ? '' : supportedSearchType.first;
  }

  static MfPluginMeta fromJson(Map<String, Object?> json) {
    return MfPluginMeta(
      platform: (json['platform'] ?? '').toString(),
      version: (json['version'] ?? '').toString(),
      author: (json['author'] ?? '').toString(),
      srcUrl: (json['srcUrl'] ?? '').toString(),
      supportedSearchType: <String>[
        for (final item in (json['supportedSearchType'] as List? ?? const <Object?>[]))
          item.toString(),
      ],
      defaultSearchType: (json['defaultSearchType'] ?? '').toString(),
      supportedQualities: <String>[
        for (final item in (json['supportedQualities'] as List? ?? const <Object?>[]))
          item.toString(),
      ],
      methods: <String>{
        for (final item in (json['methods'] as List? ?? const <Object?>[]))
          item.toString(),
      },
      userVariables: <Map<String, String>>[
        for (final item in (json['userVariables'] as List? ?? const <Object?>[]))
          if (item is Map)
            <String, String>{
              for (final entry in item.entries)
                entry.key.toString(): entry.value.toString(),
            },
      ],
    );
  }
}

final class MfSearchPage {
  const MfSearchPage({required this.isEnd, this.data = const <Map<String, Object?>>[]});

  final bool isEnd;
  final List<Map<String, Object?>> data;
}

final class MfAlbumResult {
  const MfAlbumResult({
    required this.isEnd,
    this.albumItem,
    this.musicList = const <Map<String, Object?>>[],
  });

  final bool isEnd;
  final Map<String, Object?>? albumItem;
  final List<Map<String, Object?>> musicList;
}

final class MfMediaSource {
  MfMediaSource({
    required this.url,
    Map<String, String>? headers,
    this.userAgent,
    this.quality,
    Map<String, Object?>? raw,
  })  : headers = Map<String, String>.from(headers ?? const <String, String>{}),
        raw = raw ?? const <String, Object?>{} {
    if (userAgent != null && userAgent!.isNotEmpty &&
        !this.headers.containsKey('user-agent') &&
        !this.headers.containsKey('User-Agent')) {
      this.headers['User-Agent'] = userAgent!;
    }
  }

  final String url;
  Map<String, String> headers;
  final String? userAgent;
  final String? quality;
  final Map<String, Object?> raw;

  Map<String, String> get effectiveHeaders => headers;
}

/// ── 沙箱 ────────────────────────────────────────────────────────────────────

final class MfSandbox {
  MfSandbox._(this._engine, this._key, this._fetch);

  final MfEngine _engine;
  final String _key;
  final MfFetcher _fetch;

  MfPluginMeta _meta = const MfPluginMeta();
  MfPluginMeta get meta => _meta;

  final List<Map<String, Object?>> _inbox = <Map<String, Object?>>[];
  final Map<String, Completer<Object?>> _pending = <String, Completer<Object?>>{};
  final Map<String, Timer> _timers = <String, Timer>{};

  Timer? _pumpTimer;
  bool _busy = false;
  bool _draining = false;
  bool _closed = false;
  int _seq = 0;

  bool get isClosed => _closed;

  static Future<MfSandbox> create({
    required String code,
    Map<String, String> userVariables = const <String, String>{},
    MfFetcher? fetch,
    MfEngineFactory? engineFactory,
    String? preload,
    String appVersion = '0.6.0',
    String os = 'android',
  }) async {
    final source = preload ?? await rootBundle.loadString(kMfPreloadAsset);
    final key = 'mf${DateTime.now().microsecondsSinceEpoch}';
    final factory = engineFactory ?? QuickJsMfEngine.create;

    final early = <Map<String, Object?>>[];
    MfSandbox? box;
    final engine = factory((message) {
      final holder = box;
      if (holder == null) {
        early.add(message);
      } else {
        holder._receive(message);
      }
    });
    box = MfSandbox._(engine, key, fetch ?? createMfFetcher());
    for (final message in early) {
      box._receive(message);
    }

    try {
      box._evaluate(source);
      final args = <String>[
        key,
        jsonEncode(userVariables),
        appVersion,
        os,
      ].map(jsonEncode).join(', ');
      box._evaluate('__mf_setup($args);');
      final loadJson = box._evaluate('__mf_load(${jsonEncode(key)}, ${jsonEncode(code)});');
      final parsed = jsonDecode(loadJson) as Map<String, Object?>;
      if (parsed['ok'] != true) {
        throw MfSandboxError(
          (parsed['error'] ?? '插件加载失败').toString(),
          kind: MfErrorKind.load,
        );
      }
      final metaValue = parsed['meta'];
      if (metaValue is Map) {
        box._meta = MfPluginMeta.fromJson(Map<String, Object?>.from(metaValue));
      }
      return box;
    } on Object {
      box.dispose();
      rethrow;
    }
  }

  Future<T> _call<T>(
    String method,
    List<Object?> args,
    Duration timeout,
    T Function(Object? value) convert,
  ) async {
    if (_closed) {
      throw const MfSandboxError('沙箱已释放', kind: MfErrorKind.closed);
    }
    final callId = 'c${++_seq}';
    final completer = Completer<Object?>();
    _pending[callId] = completer;
    _startPumpTimer();
    try {
      _evaluate(
        '__mf_invoke(${jsonEncode(_key)}, ${jsonEncode(callId)}, '
        '${jsonEncode(method)}, ${jsonEncode(args)});',
      );
    } on Object {
      _pending.remove(callId);
      rethrow;
    }
    try {
      final value = await completer.future.timeout(timeout);
      return convert(value);
    } on TimeoutException {
      _pending.remove(callId);
      throw MfSandboxError(
        '方法 $method ${timeout.inSeconds}s 内没有返回',
        kind: MfErrorKind.timeout,
      );
    } finally {
      if (_pending.isEmpty) {
        _pumpTimer?.cancel();
        _pumpTimer = null;
      }
    }
  }

  Future<MfSearchPage> search(
    String query, {
    int page = 1,
    String? type,
    Duration timeout = const Duration(seconds: 12),
  }) {
    return _call(
      'search',
      <Object?>[query, page, type ?? _meta.preferredBookSearchType],
      timeout,
      (value) => _parseSearchPage(value),
    );
  }

  Future<MfAlbumResult> getAlbumInfo(
    Map<String, Object?> albumItem, {
    int page = 1,
    Duration timeout = const Duration(seconds: 12),
  }) {
    return _call(
      'getAlbumInfo',
      <Object?>[albumItem, page],
      timeout,
      (value) => _parseAlbumResult(value, isEndKey: 'isEnd'),
    );
  }

  Future<MfAlbumResult> getMusicSheetInfo(
    Map<String, Object?> sheetItem, {
    int page = 1,
    Duration timeout = const Duration(seconds: 12),
  }) {
    final method = _meta.hasMethod('getMusicSheetInfo')
        ? 'getMusicSheetInfo'
        : 'getPlaylistInfo';
    return _call(
      method,
      <Object?>[sheetItem, page],
      timeout,
      (value) => _parseAlbumResult(value, isEndKey: 'isEnd'),
    );
  }

  Future<MfMediaSource> getMediaSource(
    Map<String, Object?> musicItem, {
    String? quality,
    Duration timeout = const Duration(seconds: 12),
  }) {
    final q = (quality != null && quality.isNotEmpty)
        ? quality
        : (_meta.supportedQualities.isNotEmpty
            ? _meta.supportedQualities.first
            : 'standard');
    return _call(
      'getMediaSource',
      <Object?>[musicItem, q],
      timeout,
      (value) => _parseMediaSource(value),
    );
  }

  Future<Object?> callRaw(
    String method,
    List<Object?> args, {
    Duration timeout = const Duration(seconds: 12),
  }) {
    return _call(method, args, timeout, (value) => value);
  }

  static List<Map<String, Object?>> _mapList(Object? value) {
    if (value is! List) return const <Map<String, Object?>>[];
    return <Map<String, Object?>>[
      for (final item in value)
        if (item is Map) Map<String, Object?>.from(item),
    ];
  }

  static MfSearchPage _parseSearchPage(Object? value) {
    if (value is! Map) return const MfSearchPage(isEnd: true);
    final map = Map<String, Object?>.from(value);
    return MfSearchPage(
      isEnd: map['isEnd'] == true,
      data: _mapList(map['data']),
    );
  }

  static MfAlbumResult _parseAlbumResult(Object? value, {String isEndKey = 'isEnd'}) {
    if (value is! Map) return const MfAlbumResult(isEnd: true);
    final map = Map<String, Object?>.from(value);
    final item = map['albumItem'];
    return MfAlbumResult(
      isEnd: map[isEndKey] == true,
      albumItem: item is Map ? Map<String, Object?>.from(item) : null,
      musicList: _mapList(map['musicList'] ?? map['list']),
    );
  }

  static MfMediaSource _parseMediaSource(Object? value) {
    final map = value is Map
        ? Map<String, Object?>.from(value)
        : <String, Object?>{};
    final headers = <String, String>{};
    final rawHeaders = map['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((key, val) => headers[key.toString()] = val.toString());
    }
    return MfMediaSource(
      url: (map['url'] ?? '').toString(),
      headers: headers,
      userAgent: map['userAgent']?.toString(),
      quality: map['quality']?.toString(),
      raw: map,
    );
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
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(
          const MfSandboxError('沙箱已释放', kind: MfErrorKind.closed),
        );
      }
    }
    _pending.clear();
    _engine.dispose();
  }

  // ── 内部 ──────────────────────────────────────────────────────────────────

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
    if (!_busy) {
      scheduleMicrotask(() {
        if (_closed || _busy) return;
        _engine.pump();
        _scheduleDrain();
      });
    }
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
    final map = data is Map ? Map<String, Object?>.from(data) : const <String, Object?>{};
    final key = (message['key'] ?? map['key'] ?? '').toString();
    if (key.isNotEmpty && key != _key) return;

    switch (action) {
      case 'http':
        _onHttp(map);
        break;
      case 'timerSet':
        _onTimerSet(map);
        break;
      case 'timerClear':
        _onTimerClear(map);
        break;
      case 'callResult':
        _onCallResult(map);
        break;
      default:
        // 未知消息静默丢弃（log 之类）。
        break;
    }
  }

  void _onCallResult(Map<String, Object?> data) {
    final callId = (data['callId'] ?? '').toString();
    final completer = _pending.remove(callId);
    if (completer == null || completer.isCompleted) return;
    if (data['ok'] == false) {
      completer.completeError(
        MfSandboxError(
          (data['error'] ?? '插件调用失败').toString(),
          kind: MfErrorKind.call,
        ),
      );
      return;
    }
    completer.complete(data['result']);
  }

  void _onHttp(Map<String, Object?> data) {
    final reqId = data['reqId'];
    final raw = data['request'] is Map
        ? Map<String, Object?>.from(data['request']! as Map)
        : data;
    final url = (raw['url'] ?? '').toString();
    if (reqId == null || url.isEmpty) return;
    final timeoutMs = raw['timeoutMs'] ?? raw['timeout'];
    final request = MfHttpRequest(
      url: url,
      method: (raw['method'] ?? 'GET').toString(),
      headers: <String, String>{
        for (final entry
            in (raw['headers'] as Map? ?? const <String, Object?>{}).entries)
          entry.key.toString(): entry.value.toString(),
      },
      body: raw['body']?.toString(),
      bodyBase64: raw['bodyBase64']?.toString(),
      timeout: timeoutMs is num
          ? Duration(milliseconds: timeoutMs.toInt())
          : const Duration(seconds: 15),
      maxRedirects: raw['maxRedirects'] is num
          ? (raw['maxRedirects'] as num).toInt()
          : 5,
      responseType: raw['responseType']?.toString(),
    );

    _fetch(request).then((resp) {
      if (_closed) return;
      final payload = <String, Object?>{
        'status': resp.statusCode,
        'statusCode': resp.statusCode,
        'statusText': resp.statusText,
        'headers': resp.headers,
        'body': resp.body,
        'bodyBase64': resp.bodyBase64,
        'url': resp.url,
      };
      _evaluate(_httpResponse(reqId, true, payload));
    }, onError: (Object error) {
      if (_closed) return;
      _evaluate(_httpResponse(reqId, false, <String, Object?>{
        'error': error.toString(),
        'message': error.toString(),
      }));
    });
  }

  String _httpResponse(Object? reqId, bool ok, Object? payload) {
    return '__mf_http_response(${jsonEncode(_key)}, ${jsonEncode(reqId)}, '
        '$ok, ${jsonEncode(payload)});';
  }

  void _onTimerSet(Map<String, Object?> data) {
    final id = data['timerId']?.toString();
    final delay = data['delayMs'] ?? data['delay'];
    if (id == null || id.isEmpty || delay is! num) return;
    _timers[id]?.cancel();
    final ms = delay.toInt() < 0 ? 0 : delay.toInt();
    _timers[id] = Timer(Duration(milliseconds: ms), () {
      if (_closed) return;
      _timers.remove(id);
      _evaluate('__mf_timer_fire(${jsonEncode(_key)}, ${jsonEncode(id)});');
    });
  }

  void _onTimerClear(Map<String, Object?> data) {
    final id = data['timerId']?.toString();
    if (id == null || id.isEmpty) return;
    _timers.remove(id)?.cancel();
  }
}
