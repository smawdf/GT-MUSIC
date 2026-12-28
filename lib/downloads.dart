import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'audio_cache.dart';
import 'core/anim_scope.dart';
import 'download_notify.dart';
import 'downloaded_library.dart';
import 'models.dart';
import 'music_platform.dart';
import 'music_quality.dart';
import 'network_type.dart';
import 'source.dart';
import 'state.dart';
import 'remote_catalog.dart';

/// 连续失败多少回就放弃整本。
///
/// 源站整体挂掉时，320 回一集一集地失败要跑满五分钟、烧掉一整轮重试和日志，
/// 用户还只能看着「0/320」发呆。连续 5 回没有一回成功，基本可以断定不是「某
/// 一集坏了」而是「这一家现在不行」，停下来把原因留在界面上更有用。
const int kDownloadAbortAfter = 5;

/// 「rid → 直链」。默认走 [SourceRouter.resolveForCache]，测试里换成假实现。
///
/// 用 resolveForCache 而不是普通 resolve：整本下载是纯流量活，不该参与源站
/// 计权（见 SourceRouter 的注释）—— 下 300 集把某一家刷成「冠军」毫无意义。
typedef DownloadResolve = Future<Resolved> Function(
  String rid, {
  Set<String>? exclude,
});

/// 一次真实下载：把内容写进 [part]，返回落盘字节数（放弃或失败返回 0）。
///
/// 与 Preloader 的同名回调形状一致，默认实现是裸 HTTP。
typedef DownloadFetch = Future<int> Function(
  Uri uri,
  Map<String, String> headers,
  File part,
  bool Function() canceled, [
  void Function(int received, int? total)? onProgress,
]);

/// 体积文案：900 B / 46 KB / 46 MB / 1.2 GB。
///
/// 不复用 lib/ui/cache_page.dart 的 formatCacheBytes：下载器是数据层，反向依赖
/// 一个 import material 的界面文件会把整套 UI 拖进后台逻辑，也让这份代码没法
/// 在纯 Dart 测试里用。
String formatDownloadBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.round()} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.round()} MB';
  return '${(mb / 1024).toStringAsFixed(1)} GB';
}

/// 一本书的下载任务。字段由 [DownloadManager] 写入，界面只读。

/// 批量下载里的一条：要下哪本书的哪一回。
class BatchItem {
  const BatchItem(this.bookId, this.episode);
  final String bookId;
  final Episode episode;
}

class DownloadTask {
  DownloadTask({
    required this.bookId,
    required this.title,
    this.single,
    this.batch,
  });

  final String bookId;
  final String title;

  /// 批量下载（一张歌单/专辑）：一条任务覆盖多本书的多回。
  final List<BatchItem>? batch;

  bool get isBatch => batch != null;

  /// 单集下载时带的那一回；null = 整本。
  ///
  /// 播放页的「下载本回」和整本下载共用同一个任务管道（排队、清点、.part
  /// 契约、失败计数都在 DownloadManager 里），差别只有「要下哪几集」。
  /// 单独立一个类会把这条已验证过的写入链路抄一遍，正是最容易抄错的地方。
  final List<Episode>? single;

  bool get isSingle => single != null;

  /// 落到磁盘用的书 id。单集任务的 bookId 是 'bookId#rid' 这种复合键，
  /// 拿它去拼缓存目录会建出一个多出来的文件夹，所以单独取回前半段。
  String get storageBookId => isSingle ? bookId.split('#').first : bookId;

  /// 队列总集数。`start` 清点完「还没缓存的」之后才定下来，之前是 0。
  int total = 0;
  int done = 0;
  int failed = 0;
  int skipped = 0;
  int bytes = 0;

  /// 单集下载时的「当前这一首」字节进度（整本任务不用）。
  int receivedBytes = 0;
  int? expectedBytes;

  bool running = false;
  bool canceled = false;
  bool aborted = false;

  /// 清点是否跑完 —— `total` 定下来之前，进度只能显示「准备中」。
  bool prepared = false;

  /// 最后一次失败的原因（中文，可以直接贴在界面上）。
  String? lastError;

  final Completer<void> _settled = Completer<void>();

  /// 这一轮跑完（下完 / 取消 / 中止）就结束，测试用它 await，界面不用。
  Future<void> get settled => _settled.future;

  /// 已经处理过的集数（成功 + 失败 + 让给别人写的）。清点结束后它等于 [total]。
  int get processed => done + failed + skipped;

  /// 0..1。清点没完、或者压根没有要下的，都报 0：宁可空着进度条，也不显示
  /// 一个假装精确的百分比。
  double get progress => total <= 0 ? 0.0 : (done / total).clamp(0.0, 1.0);

  /// 界面进度条用的比例：单集下载按「已收字节 / 总字节」，整本按集数。
  double get progressRatio => isSingle && (expectedBytes ?? 0) > 0
      ? (receivedBytes / expectedBytes!).clamp(0.0, 1.0)
      : progress;

  /// 一整本都下完了（中途没有失败、没有跳过）。
  bool get isComplete =>
      prepared &&
      !running &&
      !canceled &&
      !aborted &&
      (total == 0 || done >= total);

  /// 界面上的状态文案：`12/320 · 46 MB`。
  String get statusText {
    if (!prepared) {
      if (canceled) return '已停';
      if (aborted) return lastError ?? '已中止';
      return '准备中…';
    }
    if (aborted && lastError != null && failed == 0) return lastError!;
    if (total == 0) return '已全部缓存';
    if (failed > 0 && done == 0 && !aborted && !canceled) {
      final why = (lastError ?? '').trim();
      return why.isEmpty ? '失败 · $processed/$total' : '失败 · $why';
    }
    if (isBatch && failed > 0) {
      return '$done/$total · 失败 $failed';
    }
    if (isSingle) {
      if (running) {
        final totalBytes = expectedBytes ?? 0;
        if (totalBytes > 0) {
          return '${formatDownloadBytes(receivedBytes)} / '
              '${formatDownloadBytes(totalBytes)}';
        }
        return receivedBytes > 0 ? formatDownloadBytes(receivedBytes) : '下载中…';
      }
      if (canceled) return '已停 · ${formatDownloadBytes(receivedBytes)}';
      if (aborted) return '已中止 · ${formatDownloadBytes(receivedBytes)}';
      return '已下载 · ${formatDownloadBytes(bytes)}';
    }
    final pass = '$processed/$total';
    if (canceled) return '已停 · $pass';
    if (aborted) return '已中止 · $pass';
    return '$pass · ${formatDownloadBytes(bytes)}';
  }
}

enum _Outcome { ok, failed, busy, canceled }

/// 整本下载：把一本书里还没落盘的回目排队下完。
///
/// 为什么不复用 [Preloader]：预加载是「跟着播放位置往前补几集」的短跑，一次
/// 最多 ahead 集；整本下载是几百集的长跑，要有总进度、失败计数、随时可停、还
/// 要能把「哪一集坏了」留在界面上。两件事的生命周期差太远，塞进同一个类只会
/// 互相拖累。
///
/// 同一时刻只跑一个任务（串行）：下载和播放抢的是同一条带宽，只有一本在跑，
/// 正在听的那一集才不会因为另一本书在灌数据而卡。排队中的任务等前一本收尾。
class DownloadManager extends ChangeNotifier {
  DownloadManager({
    required this.state,
    required this.sources,
    DownloadResolve? resolve,
    DownloadFetch? fetch,
    MusicQuality? Function(String rid)? qualityOf,
  }) : _resolve =
           resolve ??
           ((rid, {exclude}) => sources.resolveForCache(
             rid,
             quality: qualityOf?.call(rid) ??
                 MusicQualityPrefs.decode(state.musicQualitySpec).forRid(rid),
             excludedSourceIds: exclude,
           )) {
    _fetch =
        fetch ??
        ((uri, headers, part, canceled, [onProgress]) =>
            _httpFetchWithPool(this, uri, headers, part, canceled, onProgress));
  }

  final AppState state;
  final SourceRouter sources;
  final DownloadResolve _resolve;
  late final DownloadFetch _fetch;

  /// 全 App 共用的下载连接池：按 Host 复用 TLS 连接，避免每集都握手。
  /// 惰性创建，断开/TLS 出错时整体换池；[dispose] 负责收尾。
  HttpClient? _httpClient;

  HttpClient get _http => _httpClient ??= _newHttpClient();

  static HttpClient _newHttpClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 25)
    ..maxConnectionsPerHost = 4;

  /// 网络层异常或回前台切换网络时主动清池，避免复用半开 socket。
  void resetHttpClient() => _resetHttpClient();

  /// 网络层异常可能已经把池里的连接搞坏：丢弃旧池，下次请求重新建。
  void _resetHttpClient([Object? error]) {
    final client = _httpClient;
    _httpClient = null;
    if (client == null) return;
    try {
      client.close(force: true);
    } catch (_) {}
  }

  static Future<int> _httpFetchWithPool(
    DownloadManager manager,
    Uri uri,
    Map<String, String> headers,
    File part,
    bool Function() canceled, [
    void Function(int received, int? total)? onProgress,
  ]) async {
    try {
      return await _httpFetch(
        manager._http,
        uri,
        headers,
        part,
        canceled,
        onProgress,
      );
    } on TimeoutException catch (e) {
      manager._resetHttpClient(e);
      return 0;
    } on SocketException catch (e) {
      manager._resetHttpClient(e);
      return 0;
    } on TlsException catch (e) {
      manager._resetHttpClient(e);
      return 0;
    } on HttpException catch (e) {
      manager._resetHttpClient(e);
      return 0;
    }
  }

  final Map<String, DownloadTask> _tasks = <String, DownloadTask>{};
  final List<String> _waiting = <String>[];
  bool _draining = false;
  bool _disposed = false;
  DateTime _lastNativeAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 字节进度专用的节流时钟。状态迁移（开始/完成/取消/中止）不走这条，
  /// 确保界面不会漏掉任何里程碑更新。
  DateTime _lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 这本书当前的任务（下完的任务也留着，界面要拿它显示「已全部缓存」）。
  DownloadTask? taskOf(String bookId) => _tasks[bookId];

  /// 最近的下载任务（设置页「下载与缓存」用它列进度）。按开始顺序，新的在后。
  List<DownloadTask> get tasks =>
      List<DownloadTask>.unmodifiable(_tasks.values);

  bool isRunning(String bookId) => _tasks[bookId]?.running ?? false;

  /// 开始下整本。已有同书任务在跑就直接返回它的 [DownloadTask.settled]。
  ///
  /// 签名写 [Future]（而不是任务要求里的 void）只为让调用方能 await —— 界面
  /// 照旧 fire-and-forget，测试里则能确定地等到收尾，不用轮询。
  Future<void> start(String bookId) {
    final existing = _tasks[bookId];
    if (existing != null && existing.running) return existing.settled;

    final title = state.book(bookId)?.title ?? state.metaOf(bookId).title;
    final task = DownloadTask(bookId: bookId, title: title);
    _tasks[bookId] = task;
    task.running = true;
    _waiting.add(bookId);
    _notify();
    // 不 await：这里是界面点击的入口，返回值给测试用。pump 自己串行排队。
    unawaited(_pump());
    return task.settled;
  }

  /// 批量下载：一张歌单/专辑只生成一条任务，内部按 item 串行下。
  Future<void> startBatch({
    required String key,
    required String title,
    required List<BookAudio> books,
  }) {
    final items = <BatchItem>[
      for (final b in books)
        for (final ep in b.episodes) BatchItem(b.id, ep),
    ];
    if (items.isEmpty) return Future<void>.value();
    final existing = _tasks[key];
    if (existing != null && existing.running) return existing.settled;
    final task = DownloadTask(bookId: key, title: title, batch: items);
    _tasks[key] = task;
    task.running = true;
    _waiting.add(key);
    _notify();
    unawaited(_pump());
    return task.settled;
  }

  /// 暂停后重新排队同一批（歌单批量任务用）。
  void resume(DownloadTask task) {
    if (task.running) return;
    final next = DownloadTask(
      bookId: task.bookId,
      title: task.title,
      single: task.single,
      batch: task.batch,
    );
    _tasks[task.bookId] = next;
    next.running = true;
    _waiting.add(next.bookId);
    _notify();
    unawaited(_pump());
  }

  /// 只下这一回（播放页菜单「下载本回」）。
  ///
  /// 任务键写成 bookId#rid：整本任务是「这本书」的状态，单集任务是「这一回」
  /// 的状态，两者不能互相覆盖 —— 否则下完一集就把整本的进度清零了。
  /// 同一回重复点：还在下就复用，已经下完就直接返回让界面说「已缓存」。
  Future<void> startSingle({
    required String bookId,
    required String rid,
    required String title,
  }) async {
    final key = '$bookId#$rid';
    final existing = _tasks[key];
    // 先同步判 running：await 磁盘检查期间用户 rapid double-tap 也不能起第二条。
    if (existing != null && existing.running) return existing.settled;
    if (existing != null && existing.isComplete) {
      if (await AudioCache.ready(bookId, rid) != null) return;
      // 缓存被删/清掉了：旧任务是过期状态，不能永远挡住重新下载。
      _tasks.remove(key);
    }

    final episodes = state.book(bookId)?.episodes ?? const <Episode>[];
    final hit = episodes.where((e) => e.rid == rid);
    final ep = hit.isEmpty
        ? Episode(index: 1, rid: rid, name: title, duration: 0)
        : hit.first;
    final task = DownloadTask(bookId: key, title: title, single: <Episode>[ep]);
    _tasks[key] = task;
    task.running = true;
    _waiting.add(key);
    _notify();
    // 不让 startSingle 自己 await _pump：调用方可能 fire-and-forget，
    // 这里返回 task.settled 才有确定性的「本任务跑完」语义。
    unawaited(_pump());
    return task.settled;
  }

  /// 这一回是否已经在盘上（界面据此把菜单项叫「已下载」）。
  Future<bool> episodeCached(String bookId, String rid) async =>
      await AudioCache.ready(bookId, rid) != null;

  /// 停。下载循环每集开始前都会看一眼这个标记，正在收的那一集也会在下个数据
  /// 块处断开；已经下完的文件全部保留 —— 取消是「先不下了」，不是「删掉」。
  void cancel(String bookId) {
    final task = _tasks[bookId];
    if (task == null || !task.running) return;
    task.canceled = true;
    _notify();
  }

  /// 全部暂停：把所有在跑/排队的任务都标记取消（已下完的文件保留）。
  void cancelAll() {
    var changed = false;
    for (final task in _tasks.values) {
      if (task.running && !task.canceled) {
        task.canceled = true;
        changed = true;
      }
    }
    if (changed) _notify();
  }

  /// 删除任务 + 它下载到本地的文件（不可恢复）。单集任务只删那一回。
  Future<void> deleteTasks(Iterable<String> keys) async {
    final seen = <String>{};
    final removed = <DownloadTask>[];
    final active = <Future<void>>[];
    for (final key in keys) {
      if (!seen.add(key)) continue;
      final task = _tasks.remove(key);
      if (task == null) continue;
      task.canceled = true;
      task.aborted = true;
      // start() 一创建任务就把 running 置 true，但排队中的任务并不在 _pump 里；
      // 从 _waiting 摘掉后它永远不会收尾，必须在这里亲手 settle。
      final wasQueued = _waiting.remove(key);
      if (wasQueued) {
        // 排队任务不会被 _pump 执行，必须亲手结束它的 settled（但没有文件可删）。
        _settle(task);
        continue;
      }
      if (task.running) {
        active.add(task.settled);
      } else {
        _settle(task);
      }
      removed.add(task);
    }
    if (removed.isEmpty) return;
    _notify();
    // 正在跑的任务先取消并等它退出，才能 drop 文件；_downloadOne 不能在
    // drop 之后又把 .part rename 成正式文件并 record() 回来。
    await Future.wait<void>(active);
    for (final task in removed) {
      if (task.batch != null) {
        for (final item in task.batch!) {
          await AudioCache.dropEpisode(item.bookId, item.episode.rid);
        }
        continue;
      }
      final episodes =
          task.single ?? state.book(task.bookId)?.episodes ?? const <Episode>[];
      for (final ep in episodes) {
        await AudioCache.dropEpisode(task.storageBookId, ep.rid);
      }
    }
    _notify();
  }

  Future<void> deleteTask(String key) => deleteTasks(<String>[key]);

  @override
  void dispose() {
    _disposed = true;
    for (final task in _tasks.values) {
      task.canceled = true;
    }
    _resetHttpClient();
    super.dispose();
  }

  /// 只有字节进度可以选择节流（> 5 次/秒时压到 200ms 一次）。
  /// 状态迁移（done 变化 / 开始 / 完成 / 取消 / 中止）永远立即通知。
  void _notify({bool native = true, bool progress = false}) {
    if (_disposed) return;
    if (progress) {
      final now = DateTime.now();
      if (now.difference(_lastProgressAt) < const Duration(milliseconds: 200)) {
        return;
      }
      _lastProgressAt = now;
    }
    notifyListeners();
    if (!native) return;
    final now = DateTime.now();
    if (now.difference(_lastNativeAt) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastNativeAt = now;
    unawaited(_syncNotification());
  }

  Future<void> _syncNotification() async {
    final active = _tasks.values.where((t) => t.running).toList();
    if (active.isEmpty) {
      await DownloadNotify.clear();
      return;
    }
    final task = active.first;
    final total = task.isSingle ? (task.expectedBytes ?? 0) : task.total;
    final indeterminate = total <= 0;
    final percent = (task.progressRatio * 100).round().clamp(0, 100).toInt();
    await DownloadNotify.progress(
      text: '${task.title} · ${task.statusText}',
      percent: percent,
      indeterminate: indeterminate,
    );
  }

  Future<void> _pump() async {
    if (_draining) return;
    _draining = true;
    try {
      while (_waiting.isNotEmpty) {
        final bookId = _waiting.removeAt(0);
        final task = _tasks[bookId];
        if (task == null) continue;
        try {
          if (!task.canceled) await _drain(task);
        } catch (e) {
          if (!task.canceled) {
            task.aborted = true;
            task.lastError = '下载未完成：$e';
          }
        } finally {
          _settle(task);
        }
      }
    } finally {
      _draining = false;
    }
  }

  Future<void> _drain(DownloadTask task) async {
    final works =
        task.batch ??
        <BatchItem>[
          for (final ep
              in (task.single ??
                  state.book(task.storageBookId)?.episodes ??
                  const <Episode>[]))
            BatchItem(task.storageBookId, ep),
        ];

    // 清点：已经在盘上的回目不进队列。整本下载多半是听了一半才点的，
    // 不清点等于把已经躺着的几百 MB 再下一遍，还把 total 撑成假的。
    final pending = <BatchItem>[];
    for (final item in works) {
      if (task.canceled) break;
      if (await AudioCache.ready(item.bookId, item.episode.rid) != null) {
        continue;
      }
      pending.add(item);
    }
    task
      ..total = pending.length
      ..prepared = true;
    _notify();

    var streak = 0;
    final deferred = <BatchItem>[];

    firstPass:
    for (final item in pending) {
      if (task.canceled || task.aborted) break;
      final outcome = await _downloadOne(task, item.bookId, item.episode);
      switch (outcome) {
        case _Outcome.ok:
          streak = 0;
        case _Outcome.busy:
          // 让给别人写不等于失败：这一轮先记下来，第一遍跑完再来收。
          // 不推进 streak —— 预加载占着的那一集跟源站健不健康无关。
          deferred.add(item);
        case _Outcome.failed:
          streak += 1;
          if (streak >= kDownloadAbortAfter && !task.isBatch) {
            task.aborted = true;
            _notify();
          }
        case _Outcome.canceled:
          break firstPass;
      }
    }

    // 第二遍：刚才被预加载 / 边播边缓存占着的回目。
    //
    // 只补一轮，不循环等：播放中预加载会不停铺新的集，一直等下去等于和它赛跑。
    // 这一轮还占着就记 skipped 放过 —— 用户下次点「下载整本」会重新清点，下完的
    // 跳过、没下完的补上，比在这里空转更省电。
    secondPass:
    for (final item in deferred) {
      if (task.canceled || task.aborted) break;
      final outcome = await _downloadOne(task, item.bookId, item.episode);
      switch (outcome) {
        case _Outcome.ok:
          streak = 0;
        case _Outcome.busy:
          task.skipped += 1;
          _notify();
        case _Outcome.failed:
          streak += 1;
          if (streak >= kDownloadAbortAfter && !task.isBatch) {
            task.aborted = true;
            _notify();
          }
        case _Outcome.canceled:
          break secondPass;
      }
    }
  }

  void _settle(DownloadTask task) {
    task.running = false;
    if (!task._settled.isCompleted) task._settled.complete();
    _notify(native: false);
    final hasMoreRunning =
        _tasks.values.any((t) => t.running) || _waiting.isNotEmpty;
    if (hasMoreRunning) {
      // 队列里还有其他下载任务：刷新为剩余任务进度，避免完成通知误覆盖 ongoing。
      unawaited(_syncNotification());
    } else if (task.isComplete) {
      unawaited(DownloadNotify.done('${task.title} · ${task.statusText}'));
    } else {
      unawaited(DownloadNotify.clear());
    }
  }

  /// 下这一集。写入契约完全照抄 Preloader + AudioCache：先写 `.part`、校验
  /// 体积、rename 成正式文件、最后补 `.done` 标记 —— 只有标记在，[AudioCache.ready]
  /// 才认它是整集。
  Future<_Outcome> _downloadOne(
    DownloadTask task,
    String bookId,
    Episode ep,
  ) async {
    final File file;
    try {
      // 用户主动离线下载写持久化目录，避免被系统清理临时缓存带走。
      file = await AudioCache.offlineFileFor(bookId, ep.rid);
    } catch (e) {
      return _fail(task, '缓存目录不可用：$e');
    }
    final part = File('${file.path}.part');

    // 有人在写这一集（预加载、边播边缓存、上一个进程留下的新鲜半截）就先退开：
    // 两个 sink 叠在同一个 .part 上，后收工的那个 rename 会把先写好的整集盖成
    // 半截，现象是「下完了却播不动」。宁可这一轮跳过。
    if (await AudioCache.isBusy(bookId, ep.rid)) return _Outcome.busy;
    if (task.canceled) return _Outcome.canceled;
    // 检查和抢写之间隔着一次 await，所以还要靠 claim 的原子性兜底。
    if (!AudioCache.claimWriting(bookId, ep.rid)) return _Outcome.busy;

    final heldBgLock = !appInForeground.value;
    if (heldBgLock) {
      await acquireBackgroundResolveLock(timeout: const Duration(seconds: 90));
    }

    try {
      var bytes = 0;
      Object? lastError;
      Resolved? resolved;
      final excluded = <String>{};
      // 某条链路回 404/空体时换下一条：第三方 QQ 换链经常整批 404，不能
      // 让整张歌单都停在「0 B」。最多试 3 条，失败源会被 SourceRouter 冷却。
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          resolved = await _resolve(ep.rid, exclude: excluded);
          if (excluded.contains(resolved.source.id)) break; // 换不到新源，别空转
          if (task.canceled) {
            await _disposePart(part);
            return _Outcome.canceled;
          }
          task
            ..receivedBytes = 0
            ..expectedBytes = null;
          void onProgress(int received, int? total) {
            task
              ..receivedBytes = received
              ..expectedBytes = total;
            // 只更新数据；通知由 manager 级节流决定是否发出。
            // 状态迁移（done/failed/cancel/abort/settle）仍走不带 progress 的
            // _notify()，永远立即通知，测试与 UI 不会漏掉里程碑。
            _notify(progress: true);
          }

          bytes = await _fetch(
            Uri.parse(resolved.url),
            resolved.headers,
            part,
            () => task.canceled,
            onProgress,
          );
          if (task.canceled) {
            await _disposePart(part);
            return _Outcome.canceled;
          }
          if (bytes >= AudioCache.minBytes) break;
          lastError = 'HTTP 空体';
          excluded.add(resolved.source.id);
          sources.markAudioFailed(
            resolved.source.id,
            ep.rid,
            '下载只收到 ${formatDownloadBytes(bytes)}',
          );
        } catch (e) {
          lastError = e;
          if (resolved != null) {
            excluded.add(resolved.source.id);
            sources.markAudioFailed(resolved.source.id, ep.rid, '$e');
          }
        }
        await _disposePart(part);
      }

      if (bytes < AudioCache.minBytes) {
        await _disposePart(part);
        return _fail(task, '第 ${ep.shownIndex} 回：${lastError ?? '没有能下的源'}');
      }

      var renamed = false;
      try {
        await part.rename(file.path);
        renamed = true;
        await AudioCache.markDone(file);
        // 顺手记进「已下载」索引：这条链路绝不能被索引写盘拖住或带崩。
        try {
          final isMusic =
              MusicPlatform.tryOf(RemoteBook.sourceOfLocalId(bookId) ?? '') !=
              null;
          final book = state.book(bookId);
          final t = task;
          await DownloadedLibraryStore.shared.record(
            DownloadedEntry(
              bookId: bookId,
              rid: ep.rid,
              epIndex: ep.index,
              title: ep.name.isNotEmpty ? ep.name : book?.title ?? t.title,
              artist: book?.artist ?? '',
              album: book?.title ?? t.title,
              cover: book?.cover ?? '',
              durationSec: ep.duration,
              sizeBytes: bytes,
              downloadedAtMs: DateTime.now().millisecondsSinceEpoch,
              isMusic: isMusic,
            ),
          );
        } catch (_) {}
        if (await AudioCache.ready(bookId, ep.rid) == null) {
          throw FileSystemException('缓存完成标记未写入', file.path);
        }
      } on FileSystemException catch (e) {
        await _disposePart(part);
        if (renamed) await AudioCache.drop(file);
        return _fail(task, '第 ${ep.shownIndex} 回写入缓存失败：${e.message}');
      }
      task
        ..done += 1
        ..bytes += bytes;
      _notify();
      return _Outcome.ok;
    } finally {
      AudioCache.releaseWriting(bookId, ep.rid);
      if (heldBgLock) {
        await releaseBackgroundResolveLock();
      }
    }
  }

  _Outcome _fail(DownloadTask task, String reason) {
    task
      ..failed += 1
      ..lastError = reason;
    _notify();
    return _Outcome.failed;
  }

  static Future<void> _disposePart(File part) async {
    try {
      if (await part.exists()) await part.delete();
    } catch (_) {
      // 半截文件删不掉也有 trim 兜底，别让它把下载链路的错误吞掉。
    }
  }

  /// 默认下载器：裸 HTTP 拉整段，边收边写。
  ///
  /// 请求头从 [Resolved.headers] 透传（B 站这类要带 referer / cookie 的源）；
  /// 超时给到 10s —— 整本下载多在后台跑，没必要像播放那样 8s 就放弃。
  static Future<int> _httpFetch(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
    File part,
    bool Function() canceled, [
    void Function(int received, int? total)? onProgress,
  ]) async {
    // .part 是上一轮留下的未完成块：告诉服务端从断点续传。claimWriting 已在
    // 外层拿到原子写权，这里独占同一个文件，不会把别人的半截覆盖掉。
    var existingBytes = 0;
    try {
      if (await part.exists()) existingBytes = await part.length();
    } catch (_) {
      existingBytes = 0;
    }
    for (var resumed = false;;) {
      IOSink? sink;
      var bytes = 0;
      HttpClientRequest? request;
      HttpClientResponse? response;
      try {
        request = await client.getUrl(uri);
        headers.forEach(request.headers.set);
        // 很多音频 CDN 会把 Dart 默认 UA（Dart/x.y）和缺少 Accept 的请求当成
        // 非浏览器流量直接 403；这里补一个常见播放器 UA，别让整批下载全变 0 B。
        if (request.headers.value(HttpHeaders.userAgentHeader) == null) {
          request.headers.set(
            HttpHeaders.userAgentHeader,
            'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
            'Chrome/131.0.0.0 Mobile Safari/537.36',
          );
        }
        request.headers.set(HttpHeaders.acceptHeader, '*/*');
        final resumeAt = existingBytes > 0 ? existingBytes : 0;
        if (resumeAt > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$resumeAt-');
        }
        response = await request.close().timeout(const Duration(seconds: 15));
        if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
            resumeAt > 0 &&
            !resumed) {
          // 文件比服务端内容还长（换链后资源变短）：丢弃 stale .part，重试一次。
          await response.drain<void>().timeout(const Duration(seconds: 5));
          resumed = true;
          existingBytes = 0;
          try {
            if (await part.exists()) await part.delete();
          } catch (_) {}
          continue;
        }
        if (response.statusCode != HttpStatus.ok &&
            response.statusCode != HttpStatus.partialContent) {
          return 0;
        }
        final partial =
            response.statusCode == HttpStatus.partialContent && resumeAt > 0;
        // 服务端忽略 Range 时直接回 200 OK，contentLength 就是完整长度，
        // 不能再加上 resumeAt（否则进度分母翻倍）。
        final total = response.contentLength > 0
            ? (partial ? resumeAt + response.contentLength : response.contentLength)
            : null;
        onProgress?.call(partial ? resumeAt : 0, total);
        sink = part.openWrite(mode: partial ? FileMode.append : FileMode.write);
        bytes = partial ? resumeAt : 0;
        // 每个分片带 25s 读超时：后台切网/Doze 造成半开 TCP 时立刻中止并换池重试，
        // 绝不永久锁死下载队列与 AudioCache.claimWriting。
        await for (final chunk in response.timeout(const Duration(seconds: 25))) {
          if (canceled()) break;
          sink.add(chunk);
          bytes += chunk.length;
          onProgress?.call(bytes, total);
        }
        return canceled() ? 0 : bytes;
      } on TimeoutException {
        try {
          request?.abort();
        } catch (_) {}
        rethrow;
      } on SocketException {
        rethrow;
      } on TlsException {
        rethrow;
      } on HttpException {
        rethrow;
      } catch (_) {
        // 其他异常都当「这一集没下成」，交给连续失败计数去判断整本。
        return 0;
      } finally {
        try {
          await sink?.close();
        } catch (_) {
          // 关流失败不影响已经落盘的字节数。
        }
        // 非 206 的响应必须排空，连接才能回到共享池复用。
        if (sink == null && response != null) {
          try {
            await response.drain<void>().timeout(const Duration(seconds: 3));
          } catch (_) {}
        }
      }
    }
  }
}
