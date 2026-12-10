import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'audio_cache.dart';
import 'models.dart';
import 'source.dart';

/// 预加载档位上限：设置页的滑块是 0–5。
const int kMaxPreloadAhead = 5;

/// 一条预加载目标：哪一本的哪一回。
///
/// 听书是一本多回；音乐模式下每首歌自成一本（只有 1 回），所以要预加载
/// 「后面 N 首」只能跨多本各取一条 —— 这就是 [Preloader.runTargets] 的用途。
class PreloadTarget {
  const PreloadTarget(this.bookId, this.episode, {this.resolved});
  final String bookId;
  final Episode episode;

  /// 已经解析好的直链：有它就跳过重复解析（例如当前曲旁路缓存）。
  final Resolved? resolved;

  /// 兼容旧调用方的 `ep` 名字。
  Episode get ep => episode;
}

/// 「从 rid 拿到直链」这一步，默认走 [SourceRouter.resolveForCache]，测试里换掉。
typedef PreloadResolve = Future<Resolved> Function(String rid);

/// 带书目 / 回目上下文的解析：让预加载也能走智能换源，并带取消信号。
typedef PreloadResolveTarget = Future<Resolved> Function(
  String bookId,
  Episode episode,
  bool Function() isCancelled,
);

/// 一次真实下载：把 [uri] 落到 [part]。返回落盘字节数，放弃或失败返回 0。
/// [cancelled] 每写一块问一次 —— 换集/关开关时能立刻停手，不必等整集下完。
typedef PreloadFetch = Future<int> Function(
  Uri uri,
  Map<String, String> headers,
  File part,
  bool Function() cancelled,
);

/// 边听边预加载：把当前回之后的 N 回提前下成完整缓存。
///
/// 为什么值得这么做：切集要冷解析直链（实测 1.2–2.9s）再缓冲。预加载把
/// 「解析 + 传输」都挪到用户按下下一回之前，切集就变成命本地文件。
///
/// 三条自我约束：
/// - 串行下载，一次只拉一集，不跟正在播的这集抢带宽；
/// - 换集、换书、关掉开关都会让这一轮作废（[_gen] 递增）；
/// - 失败静默，不写进音源权重，也不在界面上留痕迹 —— 用户点播放时还会
///   重新走完整链路，预加载只是省时间。
class Preloader {
  Preloader({
    PreloadResolve? resolve,
    this._resolveTarget,
    PreloadFetch? fetch,
  })  : _resolve = resolve ?? ((_) async => throw StateError('没有解析入口')),
        _fetch = fetch ?? _httpFetch;

  final PreloadResolve _resolve;
  final PreloadResolveTarget? _resolveTarget;
  final PreloadFetch _fetch;

  /// 轮次代号：每次 [run] / [stop] 都 +1，旧轮次在下一个检查点自行退出。
  int _gen = 0;

  /// 作废当前这一轮（换集、换书、关掉预加载时调）。
  void stop() => _gen++;

  /// 预加载 [episodes] 里 [from] 之后的 [ahead] 集。
  ///
  /// [from] 是当前这一集在集表里的下标；已经是最后一集时自然什么都不下。
  Future<void> run({
    required String bookId,
    required List<Episode> episodes,
    required int from,
    required int ahead,
  }) async {
    final gen = ++_gen;
    if (ahead <= 0 || from < 0 || episodes.isEmpty) return;
    final end = (from + ahead).clamp(from, episodes.length - 1);
    for (var i = from + 1; i <= end; i++) {
      if (gen != _gen) return;
      final ep = episodes[i];
      if (await AudioCache.ready(bookId, ep.rid) != null) continue;
      if (gen != _gen) return;
      await _download(bookId, ep, gen);
    }
    if (gen != _gen) return;
    await AudioCache.trim();
  }

  /// 跨多本按顺序预加载（音乐队列：每首歌是一本、各自 1 回）。
  Future<void> runTargets(List<PreloadTarget> targets) async {
    final gen = ++_gen;
    if (targets.isEmpty) return;
    // 串行下载前，先把「尚未缓存且没有外带直链」的前两首并发解析出来。
    // 这一步只暖 SmartMusicResolver / SourceRouter 的共享结果缓存，不碰文件：
    // 即使下载还没结束、或者用户切歌打断了本轮，下一首的解析也已经提前完成。
    final preResolved = <String, Resolved?>{};
    final warming = <String>{};
    final warm = <Future<void>>[];
    for (final t in targets) {
      if (preResolved.length >= 2) {
        break;
      }
      final rid = t.episode.rid;
      if (t.resolved != null ||
          preResolved.containsKey(rid) ||
          warming.contains(rid)) {
        continue;
      }
      if (await AudioCache.ready(t.bookId, rid) != null) {
        continue;
      }
      if (gen != _gen) return;
      preResolved[rid] = null; // 占住名额，解析结果稍后覆盖。
      warming.add(rid);
      final targetResolver = _resolveTarget;
      final Future<Resolved> future = targetResolver != null
          ? targetResolver(t.bookId, t.episode, () => gen != _gen)
          : _resolve(rid);
      warm.add(future.then((value) {
        if (gen == _gen) preResolved[rid] = value;
      }).catchError((_) {
        // 单条解析失败静默：下载阶段会按需重解析。
        if (gen == _gen) warming.remove(rid);
      }));
    }
    await Future.wait(warm, eagerError: false);
    if (gen != _gen) return;

    for (final t in targets) {
      if (gen != _gen) return;
      if (await AudioCache.ready(t.bookId, t.episode.rid) != null) continue;
      if (gen != _gen) return;
      await _download(
        t.bookId,
        t.episode,
        gen,
        preResolved: t.resolved ?? preResolved[t.episode.rid],
      );
    }
    if (gen != _gen) return;
    await AudioCache.trim();
  }

  Future<void> _download(
    String bookId,
    Episode ep,
    int gen, {
    Resolved? preResolved,
  }) async {
    final File file;
    try {
      file = await AudioCache.fileFor(bookId, ep.rid);
    } catch (_) {
      return;
    }
    // 同一集的 .part 只允许一个写入者：整本下载、边播边缓存、预加载三条链路
    // 都会往这里写，两个 sink 叠上去会把已经写好的整集盖坏（「下完却播不动」）。
    if (await AudioCache.isBusy(bookId, ep.rid)) return;
    if (!AudioCache.claimWriting(bookId, ep.rid)) return;
    try {
      // 先写 .part 再改名：半截文件永远不会被 ready() 当成完整一集。
      final part = File('${file.path}.part');
      int bytes;
      try {
        final targetResolver = _resolveTarget;
        final resolved = preResolved ??
            (targetResolver != null
                ? await targetResolver(bookId, ep, () => gen != _gen)
                : await _resolve(ep.rid));
        if (gen != _gen) return;
        bytes = await _fetch(
          Uri.parse(resolved.url),
          resolved.headers,
          part,
          () => gen != _gen,
        );
      } catch (_) {
        await _dispose(part);
        return;
      }
      if (gen != _gen || bytes < AudioCache.minBytes) {
        await _dispose(part);
        return;
      }
      try {
        await part.rename(file.path);
        await AudioCache.markDone(file);
      } catch (_) {
        await _dispose(part);
      }
    } finally {
      AudioCache.releaseWriting(bookId, ep.rid);
    }
  }

  static Future<void> _dispose(File part) async {
    try {
      if (await part.exists()) await part.delete();
    } catch (_) {
      // 删不掉只占点空间，下次 trim 会带走。
    }
  }

  /// 预加载共用的 keep-alive 连接池。每次预加载都新建一个 HttpClient 会反复
  /// 握手，关页面时又 force close 掉别的主机正在复用的连接；这里按
  /// [DownloadManager] 的参数懒建一个共享池，传输层出错才整体换掉。
  static HttpClient? _sharedHttpClient;

  static HttpClient _httpClient() => _sharedHttpClient ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 25)
    ..maxConnectionsPerHost = 4;

  /// 传输层出错后把坏连接连同整个池丢弃，下一次请求重建。
  static void _resetHttpClient() {
    _sharedHttpClient?.close(force: true);
    _sharedHttpClient = null;
  }

  @visibleForTesting
  static void resetHttpClient() => _resetHttpClient();

  /// 默认下载器：裸 HTTP 拉整段。B 站这种绑身份的源要带的头从 [headers] 透传。
  static Future<int> _httpFetch(
    Uri uri,
    Map<String, String> headers,
    File part,
    bool Function() cancelled,
  ) async {
    final client = _httpClient();
    IOSink? sink;
    var bytes = 0;
    try {
      final request = await client.getUrl(uri).timeout(
        const Duration(seconds: 8),
      );
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return 0;
      }
      sink = part.openWrite();
      // 取消时直接 return 会自动 cancel 当前响应流订阅，不影响共享连接池复用。
      await for (final chunk in response.timeout(const Duration(seconds: 15))) {
        if (cancelled()) return 0;
        sink.add(chunk);
        bytes += chunk.length;
      }
      return bytes;
    } on SocketException catch (_) {
      _resetHttpClient();
      return 0;
    } on TlsException catch (_) {
      _resetHttpClient();
      return 0;
    } on HttpException catch (_) {
      _resetHttpClient();
      return 0;
    } catch (_) {
      return 0;
    } finally {
      try {
        await sink?.close();
      } catch (_) {
        // 半截写的 sink 关不上也无所谓，调用方会把 .part 删掉。
      }
      // 共享池不在请求结束时关闭：keep-alive 连接要留给下一次预加载复用。
    }
  }
}
