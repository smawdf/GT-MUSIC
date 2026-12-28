import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 音频边缘缓存：播过一集就留一份文件，回听 / 切回 / 断网都能直接放。
///
/// 目录口径跟 [CoverCache] 一致 —— 应用临时目录下的自建子目录。它是加速层，
/// 不是离线库：系统清缓存时被一起清掉也不影响播放，下次重新拉一遍而已。
///
/// 缓存键刻意不用 URL：直链带签名，酷我二十分钟就换一版，按 URL 命名等于每
/// 播一次存一份。[fileNameFor] 用 `bookId + rid` 的 md5 —— 内容和回目才是身份。
class AudioCache {
  AudioCache._();

  /// 总量上限。一集评书 20–30MB，512MB 大约二十集的余量。
  static const int budgetBytes = 512 << 20;

  /// **当前生效**的总量上限（设置页「缓存上限」写它：0 = 不限 / 手动管理）。
  ///
  /// 与 [budgetBytes] 的分工：那个是出厂默认值（const，测试与老调用方照用），
  /// 这个是运行期可变的一份 —— `AppState.markAudioCacheBudgetMb` 会把用户选的
  /// MB 数换算成字节写进来，[trim] 不带参数时就按它淘汰。
  static int maxBudgetBytes = budgetBytes;

  /// 小于这个体积的缓存文件当「没写完」，不拿去播。
  static const int minBytes = 64 << 10;

  static Directory? _dir;

  /// 持久化离线下载目录（`getApplicationSupportDirectory()/gt_downloads`）。
  ///
  /// 用户主动发起的离线下载写这里，系统清临时缓存不会把它带走；边播边缓存、
  /// 预加载仍留在 [_directory] 的临时目录。惰性解析一次并缓存，拿不到插件
  /// （单测 / 桌面 / MissingPluginException）时回退到缓存目录。
  static Directory? _offlineDir;
  static Directory? _offlineDirOverride;
  static Future<Directory>? _offlineDirFuture;

  /// 测试专用：指定持久化离线目录，传 null 复位。
  ///
  /// 与 [useDirectory] 分开：useDirectory 仍只管临时缓存目录，使已有测试
  /// 的隔离契约保持不变；需要验证离线目录时单独调用本方法。
  @visibleForTesting
  static void useOfflineDirectory(Directory? dir) {
    _offlineDirOverride = dir;
    _offlineDir = null;
    _offlineDirFuture = null;
  }

  /// 用户主动离线下载应写入的持久化目录。
  ///
  /// `_dirOverride` 存在时（测试隔离）直接复用它，避免把测试流量写到真实
  /// 的 support 目录；否则尝试 path_provider，失败则安全回退到临时缓存目录。
  static Future<Directory> offlineDirectory() async {
    final known = _offlineDir;
    if (known != null) return known;
    return _offlineDirFuture ??= _resolveOfflineDirectory();
  }

  static Future<Directory> _resolveOfflineDirectory() async {
    Directory dir;
    final override = _offlineDirOverride;
    if (override != null) {
      dir = override;
    } else if (_dirOverride != null) {
      // 测试用 useDirectory 隔离了临时缓存：离线目录也收进同一测试根，
      // 否则离线下载会漏到真实应用支持目录。
      dir = Directory('${_dirOverride!.path}/gt_downloads');
    } else {
      try {
        final support = await getApplicationSupportDirectory();
        dir = Directory('${support.path}/gt_downloads');
      } catch (_) {
        // MissingPluginException / 无插件环境：退回临时缓存目录。
        dir = await _directory();
      }
    }
    try {
      if (!await dir.exists()) await dir.create(recursive: true);
    } catch (_) {
      dir = await _directory();
    }
    _offlineDir = dir;
    return dir;
  }

  /// 离线下载文件路径（持久化目录）。
  static Future<File> offlineFileFor(String bookId, String rid) async {
    final dir = await offlineDirectory();
    return File('${dir.path}/${fileNameFor(bookId, rid)}');
  }

  /// 读取入口：优先持久化离线目录，未命中再回落临时缓存目录（存量兼容）。
  ///
  /// 两处都按同一口径校验：`.done` 标记存在 + 文件存在 + 体积达标。
  static Future<File?> _readyFile(String bookId, String rid) async {
    final name = fileNameFor(bookId, rid);
    final dirs = <Directory>[await offlineDirectory(), await _directory()];
    for (final dir in dirs) {
      final file = File('${dir.path}/$name');
      try {
        if (!await (await _markerFor(file)).exists()) continue;
        if (!await file.exists()) continue;
        if (await file.length() < minBytes) continue;
        return file;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// trim() 的最近一次全量扫描结果与预算快照。写入口都同步维护，
  /// 明显没超预算时就不必每集都全目录 list + stat。
  static int? _cachedTotalBytes;
  static int? _trimmedBudget;
  static DateTime? _lastTrimAt;
  static const Duration _trimScanInterval = Duration(seconds: 30);

  static void _invalidateTrimScan() {
    _cachedTotalBytes = null;
    _trimmedBudget = null;
    _lastTrimAt = null;
  }

  /// 当前正在播放的缓存文件。trim() 不允许淘汰它 —— 正在播的文件被删掉，
  /// just_audio 的句柄会断在半路，用户听到的是「放着放着突然没声」。
  static String? _protectedPath;

  /// 登记/取消当前正在播放的缓存文件（传 null 取消保护）。
  static void protectFile(File? file) => _protectedPath = file?.path;

  /// 测试专用：把缓存根目录换掉，传 null 复位。
  ///
  /// 起因是实测的串扰：`flutter test` 一起跑几十个文件，它们共用系统临时目录，
  /// 于是 preload_test 的 setUp 里一次 `clear()` 会把 player_service_test 刚写好
  /// 的那集删掉，后者只好去走边听边缓存，断言 `file://` 当场红 —— 报出来的错
  /// 和真正的原因毫无关系。每个文件指一个自己的子目录，各清各的。
  @visibleForTesting
  static void useDirectory(Directory? dir) {
    _dirOverride = dir;
    _dir = null;
    _offlineDir = null;
    _offlineDirFuture = null;
    _invalidateTrimScan();
  }

  static Directory? _dirOverride;

  static Future<Directory> _directory() async {
    final known = _dir;
    if (known != null) return known;
    final dir =
        _dirOverride ?? Directory('${Directory.systemTemp.path}/gt_audio');
    if (!await dir.exists()) await dir.create(recursive: true);
    _dir = dir;
    return dir;
  }

  /// 纯函数：bookId + rid → 文件名。给测试用，也免得各处自己拼路径。
  static String fileNameFor(String bookId, String rid) =>
      '${md5.convert(utf8.encode('$bookId|$rid'))}.audio';

  /// 这一集的缓存文件（无论下没下完）。
  static Future<File> fileFor(String bookId, String rid) async {
    final dir = await _directory();
    return File('${dir.path}/${fileNameFor(bookId, rid)}');
  }

  /// 完成标记。边播边缓存写的是一个持续增长的文件，进程被杀就留半截，
  /// 只有这个标记在，才敢把文件当成「整集已就绪」直接播。
  static Future<File> _markerFor(File f) async => File('${f.path}.done');

  /// 已完整缓存的路径；没有就返回 null。
  static Future<String?> ready(String bookId, String rid) async {
    final file = await _readyFile(bookId, rid);
    return file?.path;
  }

  /// 一次扫出这本书里哪些回目已经完整缓存。
  ///
  /// 打开几百集的选集抽屉时，逐集 [ready] 会做 N 次 md5 + 2N 次 stat。这里
  /// 只列一次目录：没有 `.done` 标记就直接返回空集（连 md5 都不算）；有标记
  /// 时才按文件名命中，并对命中的那一集复核文件体积，口径与 [ready] 一致。
  static Future<Set<String>> readyRids(
    String bookId,
    Iterable<String> rids,
  ) async {
    final list = rids.toList(growable: false);
    if (list.isEmpty) return <String>{};
    final done = <String>{};
    final dirs = <Directory>[await offlineDirectory(), await _directory()];
    final byRid = <String, String>{};
    for (final rid in list) {
      byRid[fileNameFor(bookId, rid)] = rid;
    }
    for (final dir in dirs) {
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          const suffix = '.audio.done';
          if (!entity.path.endsWith(suffix)) continue;
          final slash = entity.path.lastIndexOf('/');
          final bslash = entity.path.lastIndexOf(r'\');
          final cut = slash > bslash ? slash : bslash;
          final name = cut >= 0 ? entity.path.substring(cut + 1) : entity.path;
          final audioName = name.substring(0, name.length - '.done'.length);
          final rid = byRid[audioName];
          if (rid == null || done.contains(rid)) continue;
          final file = File('${dir.path}/$audioName');
          try {
            if (!await file.exists()) continue;
            if (await file.length() < minBytes) continue;
          } catch (_) {
            continue;
          }
          done.add(rid);
        }
      } catch (_) {
        // 单个目录不存在 / 扫不动，继续看下一个。
      }
    }
    return done;
  }

  /// 下载进度到 1.0 时补写完成标记。
  static Future<void> markDone(File file) async {
    try {
      if (!await file.exists()) return;
      // 只读一次文件大小：同一集写入完成后不会变，却能省一次系统调用。
      final len = await file.length();
      if (len < minBytes) return;
      final marker = await _markerFor(file);
      await marker.writeAsString('ok', flush: true);
      if (_cachedTotalBytes != null) {
        _cachedTotalBytes = _cachedTotalBytes! + len;
      }
    } catch (_) {
      // 标记写不进去只是下次多走一次网络，不该冒到播放链路上。
    }
  }

  /// 丢掉一集的缓存（播放失败时用，避免半截文件被当成命中）。
  ///
  /// [forcePart] 为 false 时，若这一集正在被写入（[isWritingPath]），`.part`
  /// 不动 —— 下载器自己会在收尾时把它 rename 成正式文件；提前删掉只会让
  /// 它写好的整集凭空消失。显式取消下载并自己收尾的调用方传 true。
  static Future<void> drop(File file, {bool forcePart = false}) async {
    try {
      final marker = await _markerFor(file);
      if (await marker.exists()) await marker.delete();
      final mime = File('${file.path}.mime');
      if (await mime.exists()) await mime.delete();
      final part = File('${file.path}.part');
      if (await part.exists() && (forcePart || !isWritingPath(file.path))) {
        await part.delete();
      }
      if (await file.exists()) await file.delete();
      _invalidateTrimScan();
    } catch (_) {
      // 删不掉也无所谓：下次命中前还有体积和标记两道判断。
    }
  }

  /// 按 bookId + rid 同时清理持久化离线目录与临时缓存目录里的这一集。
  ///
  /// 存量离线下载可能躺在旧临时目录里，只删一个目录会留下「已下载」幽灵文件。
  static Future<void> dropEpisode(String bookId, String rid,
      {bool forcePart = false}) async {
    final name = fileNameFor(bookId, rid);
    final dirs = <Directory>[await offlineDirectory(), await _directory()];
    for (final dir in dirs) {
      await drop(File('${dir.path}/$name'), forcePart: forcePart);
    }
  }

  /// 当前缓存占用：多少集、多少字节。
  ///
  /// 判定口径与 [ready] 完全一致（有完成章 + 体积达标），所以数出来的每一集
  /// 都是能离线直接播的。只读统计默认吞掉扫描错误，避免把设置页带崩；
  /// 清理后的核验要传 [strict]，免得把扫描失败误报成「已经清空」。
  static Future<CacheUsage> usage({bool strict = false}) async {
    var bytes = 0;
    var count = 0;
    try {
      final dir = await _directory();
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.audio')) continue;
        if (!await (await _markerFor(entity)).exists()) continue;
        final length = await entity.length();
        if (length < minBytes) continue;
        bytes += length;
        count += 1;
      }
    } catch (_) {
      if (strict) rethrow;
      return const CacheUsage(0, 0);
    }
    return CacheUsage(bytes, count);
  }

  /// 持久化离线下载占用（与 [usage] 口径一致，仅统计离线目录）。
  static Future<CacheUsage> offlineUsage({bool strict = false}) async {
    var bytes = 0;
    var count = 0;
    try {
      final dir = await offlineDirectory();
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.audio')) continue;
        if (!await (await _markerFor(entity)).exists()) continue;
        final length = await entity.length();
        if (length < minBytes) continue;
        bytes += length;
        count += 1;
      }
    } catch (_) {
      if (strict) rethrow;
      return const CacheUsage(0, 0);
    }
    return CacheUsage(bytes, count);
  }

  /// 半截文件多久算「没人要了」。
  ///
  /// 正在预加载的那一集也是 `.part`，所以孤儿判定不能只看「没有同名正式文件」，
  /// 还得看岁数 —— 进程被杀留下的半截停在旧时间上，在写的那个刚摸过。
  static const Duration stalePartAfter = Duration(hours: 1);

  /// 清空整个缓存目录。
  ///
  /// 正式文件走 [drop]，连完成章与 `.mime` 一起删；没有同名 `.audio` 的孤儿
  /// `.part`（进程被杀时留下的）由 [_sweepStaleParts] 按岁数收走。正在写的
  /// `.part` 和它对应的 `.done`/`.mime` 不动 —— 写手还在，删了就前功尽弃。
  static Future<void> clear() async {
    try {
      final dir = await _directory();
      final files = <File>[];
      await for (final entity in dir.list()) {
        if (entity is File) files.add(entity);
      }
      for (final file in files) {
        if (file.path.endsWith('.audio') && !isWritingPath(file.path)) {
          await drop(file);
        }
      }
      // 没有正式 .audio 的孤儿标记也清掉：它们本来就是上次清缓存/淘汰留下的
      // 残渣，留着只会让下一轮 trim 误判「这一集下完了」。正在写的不能动。
      for (final file in files) {
        final isDone = file.path.endsWith('.done');
        final isMime = file.path.endsWith('.mime');
        if (!isDone && !isMime) continue;
        final base = file.path.substring(0, file.path.length - 5);
        if (isWritingPath(base)) continue;
        final audio = File(base);
        if (await audio.exists()) continue;
        try {
          await file.delete();
        } on PathNotFoundException {
          // drop() 可能已经删掉同一个标记；清缓存不该因此半途而废。
        }
      }
      await _sweepStaleParts(files);
      _invalidateTrimScan();
    } catch (_) {
      // 清不掉就留着，下次超预算还会自动淘汰。
    }
  }

  /// 清空持久化离线下载目录（仅在用户明确确认「连同离线下载一起清空」时调用）。
  ///
  /// 与 [clear] 分开：清临时缓存绝不误删离线下载；清离线库时两处都要清。
  static Future<void> clearOffline() async {
    try {
      final dir = await offlineDirectory();
      final files = <File>[];
      await for (final entity in dir.list()) {
        if (entity is File) files.add(entity);
      }
      for (final file in files) {
        if (file.path.endsWith('.audio') && !isWritingPath(file.path)) {
          await drop(file);
        }
      }
      for (final file in files) {
        final isDone = file.path.endsWith('.done');
        final isMime = file.path.endsWith('.mime');
        if (!isDone && !isMime) continue;
        final base = file.path.substring(0, file.path.length - 5);
        if (isWritingPath(base)) continue;
        if (await File(base).exists()) continue;
        try {
          await file.delete();
        } on PathNotFoundException {
          // 已由上面的 drop 删掉。
        }
      }
      await _sweepStaleParts(files);
      _invalidateTrimScan();
    } catch (_) {
      // 清不掉就留着，下次核验仍以磁盘为准。
    }
  }

  /// 收走放旧了的 `.part`：孤儿不占统计口径，但确实占地方。
  static Future<void> _sweepStaleParts(List<File> files) async {
    final now = DateTime.now();
    for (final file in files) {
      if (!file.path.endsWith('.part')) continue;
      if (!await file.exists()) continue;
      final stat = await file.stat();
      if (now.difference(stat.modified) < stalePartAfter) continue;
      if (isWritingPath(file.path.substring(0, file.path.length - 5))) {
        continue;
      }
      await file.delete();
    }
  }

  /// 超预算就按「最久没动过」删到预算以内。
  ///
  /// [budget] 缺省用 [maxBudgetBytes]（设置页选的档位）。`<= 0` 表示**不限**：
  /// 用户明确选了「不自动清理」，此时连孤儿 `.part` 的岁数都不看，直接返回 ——
  /// 淘汰这件事一律等他手动点「清空缓存」。
  static Future<void> trim({int? budget}) async {
    final limit = budget ?? maxBudgetBytes;
    if (limit <= 0) return;
    // 预算变严格 / 第一次 / 缓存已超预算：一律全量扫；否则短窗口内直接跳过
    // 昂贵的目录遍历。注意 stale .part 的收走也放到真实扫描分支里，短窗口
    // 跳过扫描不会漏掉它们（下一次真实扫描仍会收走）。
    final now = DateTime.now();
    final recent = _lastTrimAt;
    if (_cachedTotalBytes != null &&
        _trimmedBudget == limit &&
        _cachedTotalBytes! <= limit &&
        recent != null &&
        now.difference(recent) < _trimScanInterval) {
      return;
    }
    try {
      final dir = await _directory();
      final all = <File>[];
      await for (final entity in dir.list()) {
        if (entity is File) all.add(entity);
      }
      // 预加载每跑完一轮都会来这里：顺手把老半截文件收走，它们不会自己消失。
      await _sweepStaleParts(all);
      final files = all.where((f) => f.path.endsWith('.audio')).toList();
      if (files.length < 2) return;

      final entries = <({File file, DateTime at, int size})>[];
      var total = 0;
      for (final file in files) {
        // 正在播的 / 正在写的都不能淘汰：前者会让播放器断流，后者会让下载器
        // 写好后 rename 出一份「凭空复活」的旧缓存。
        if (file.path == _protectedPath || isWritingPath(file.path)) continue;
        final stat = await file.stat();
        total += stat.size;
        entries.add((file: file, at: stat.modified, size: stat.size));
      }
      _cachedTotalBytes = total;
      _trimmedBudget = limit;
      _lastTrimAt = DateTime.now();
      if (total <= limit) return;

      entries.sort((a, b) => a.at.compareTo(b.at));
      for (final entry in entries) {
        if (total <= limit) break;
        await drop(entry.file);
        total -= entry.size;
      }
      // drop() 会让扫描缓存失效（新增/删除文件后必须重扫）；但这次全量扫描
      // 的结果仍然有效，淘汰完之后要把预算快照和 30 秒节流窗口一起恢复，
      // 否则紧接着的每次写入都会再触发一次全目录 list + stat。
      _cachedTotalBytes = total;
      _trimmedBudget = limit;
      _lastTrimAt = DateTime.now();
    } catch (_) {
      // 清理失败只是占点空间，不影响播放。
    }
  }

  /// 正在被写入的「bookId|rid」。
  ///
  /// 预加载、边播边缓存、整本下载三条链路都往同一个 `.part` 里写，各开各的
  /// sink：谁先 rename 谁赢，另一条收到一半的文件会把已经写好的整集盖掉
  /// （表现为「下完了却播不动」，体积还停在中途）。进程内先登记写权，
  /// 拿不到就等下一轮，别硬写。
  static final Set<String> _writing = <String>{};

  /// 正在写入的缓存文件名（`<md5>.audio`，与 [_writing] 同进同出）。
  ///
  /// 用文件名而非绝对路径：不依赖 `_dir` 是否已经异步初始化完，即使
  /// `claimWriting` 抢在首次 `fileFor` 之前调用，`isWritingPath(file.path)`
  /// 依然能同步命中，彻底消除「claim → release 倒序」与冷启动窗口。
  static final Set<String> _writingNames = <String>{};

  static String _writingKey(String bookId, String rid) => '$bookId|$rid';

  static String _basename(String path) {
    final norm = path.replaceAll(r'\', '/');
    final slash = norm.lastIndexOf('/');
    return slash < 0 ? norm : norm.substring(slash + 1);
  }

  /// 抢这一集的写权。返回 false 说明已经有人在写了。
  static bool claimWriting(String bookId, String rid) {
    final key = _writingKey(bookId, rid);
    if (!_writing.add(key)) return false;
    _writingNames.add(fileNameFor(bookId, rid));
    return true;
  }

  static void releaseWriting(String bookId, String rid) {
    _writing.remove(_writingKey(bookId, rid));
    _writingNames.remove(fileNameFor(bookId, rid));
  }

  /// 这一集现在有没有人在写。
  static bool isWriting(String bookId, String rid) =>
      _writing.contains(_writingKey(bookId, rid));

  /// 这个缓存文件路径现在有没有写手在写。
  static bool isWritingPath(String path) =>
      _writingNames.contains(_basename(path));

  /// 这一集现在有没有人在写。
  ///
  /// [isWriting] 只管本进程登记过的；盘上还可能躺着新鲜的 `.part` —— 那是
  /// 别的会话（或刚被杀的进程）留下的，岁数没到 [stalePartAfter] 之前必须当成
  /// 「可能还在写」。宁可这一轮跳过它，也不能把两个 sink 叠到同一个文件上。
  static Future<bool> isBusy(String bookId, String rid) async {
    if (isWriting(bookId, rid)) return true;
    try {
      final name = fileNameFor(bookId, rid);
      for (final dir in <Directory>[await offlineDirectory(), await _directory()]) {
        final part = File('${dir.path}/$name.part');
        if (!await part.exists()) continue;
        final stat = await part.stat();
        if (DateTime.now().difference(stat.modified) < stalePartAfter) {
          return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }
}

/// 缓存占用：一集数、一个字节数。设置页与板块摘要都读它，不各算一遍。
class CacheUsage {
  const CacheUsage(this.bytes, this.count);

  static const CacheUsage empty = CacheUsage(0, 0);

  final int bytes;
  final int count;

  bool get isEmpty => count == 0;
}
