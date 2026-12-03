/// GitHub 检查更新 / 下载安装包 / 更新日志的全部非 UI 逻辑。
///
/// 设计约束（与这一版的需求一一对应）：
///
/// - **零新增第三方依赖**：只用 `dart:io` 的 `HttpClient` 与 `MethodChannel`。
///   项目里已有 `path_provider` 吗？没有 —— 所以下载目录由原生侧给出
///   （`cacheDir/updates`），Dart 侧只经手路径字符串。
/// - **纯 Dart 可单测**：版本解析 / 比较、release 列表解析、APK 附件挑选
///   全是静态纯函数；网络与平台能力都从构造参数注入（[AppUpdateService] 的
///   `jsonFetcher` / `downloadOpener` / `channel` / `updatesDir`）。
/// - **一次请求服务两件事**：`releases?per_page=15` 的同一份响应既是「检查
///   最新正式版」的输入，也是「更新日志」时间线的数据源。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'app_info.dart';

/// 仓库与接口。仓库名按需求固定，不跟随 `kAppName` —— 发布的地方只有一个。
const String kAppUpdateRepo = 'smawdf/GT-MUSIC';
const String kAppUpdateRepoUrl = 'https://github.com/smawdf/GT-MUSIC';
const String kAppUpdateReleasesPageUrl =
    'https://github.com/smawdf/GT-MUSIC/releases';

/// 一次拉 15 条：既够「最新正式版」用，也够更新日志翻一阵子。
const String kAppUpdateReleasesApi =
    'https://api.github.com/repos/smawdf/GT-MUSIC/releases?per_page=15';

/// 直连 GitHub 的下载在部分网络下会被重置。失败后换这个公共代理再试一次，
/// 仍然失败就只剩「浏览器打开」这条兜底（见 UI 层）。
const String kAppUpdateProxyPrefix = 'https://gh-proxy.com/';

/// 与 MainActivity 里的 MethodChannel 名一致。
const String kAppUpdateChannelName = 'com.yg.gt_listen/app_update';

/// 应用内更新通道。用 `const` 是为了让测试可以直接换一个 mock messenger。
const MethodChannel kAppUpdateChannel = MethodChannel(kAppUpdateChannelName);

// ── 版本号 ────────────────────────────────────────────────────────────────

/// 发布标签的语义版本 + build 号。
///
/// 支持的写法（需求里点名的三种都在）：
/// - `v1.0.0-4051`（本仓 CI 的 tag 形状）
/// - `1.0.0+4051`
/// - `v1.2.3`（没有 build，按 0 处理）
///
/// 「按语义版本 → build 号精准比较」的意思是：先比 major/minor/patch，
/// 三者都相等时才比 build。本地版本由 `kAppVersion` + `kAppBuild` 拼出来，
/// 所以 `1.0.0+4051` 不会被误判成比 `1.0.0+4050` 新，也不会把 `1.0.1+1`
/// 判成旧版本。
class AppReleaseVersion implements Comparable<AppReleaseVersion> {
  const AppReleaseVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.build,
  });

  final int major;
  final int minor;
  final int patch;

  /// 发布 build 号；null = 标签里没写（比较时按 0 处理）。
  final int? build;

  static final RegExp _pattern = RegExp(
    r'^[vV]?\s*(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:\s*[-+]\s*(\d+))?$',
  );

  /// 解析失败返回 null（release 列表里遇到不认识的标签就跳过，不炸整张表）。
  static AppReleaseVersion? tryParse(String? tag) {
    if (tag == null) return null;
    final m = _pattern.firstMatch(tag.trim());
    if (m == null) return null;
    return AppReleaseVersion(
      major: int.tryParse(m.group(1) ?? '') ?? 0,
      minor: int.tryParse(m.group(2) ?? '') ?? 0,
      patch: int.tryParse(m.group(3) ?? '') ?? 0,
      build: m.group(4) == null ? null : int.tryParse(m.group(4)!),
    );
  }

  static AppReleaseVersion parse(String tag) {
    final v = tryParse(tag);
    if (v == null) {
      throw FormatException('无法识别的版本号：$tag');
    }
    return v;
  }

  /// 与 [kAppVersion] + [kAppBuild] 拼出来的本地版本。
  static AppReleaseVersion get local => parse('$kAppVersion+$kAppBuild');

  /// 只含语义版本的那一段（`1.2.3`）。
  String get short => '$major.$minor.$patch';

  /// 给界面看的一整串：有 build 时写出来，免得两个 `1.0.0` 分不清谁新。
  String get label => build == null ? short : '$short ($build)';

  /// 更新日志时间线里的徽章文案：`v1.2.3` / `v1.2.3 · 4051`。
  String get badge => build == null ? 'v$short' : 'v$short · $build';

  @override
  int compareTo(AppReleaseVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    return (build ?? 0).compareTo(other.build ?? 0);
  }

  bool isNewerThan(AppReleaseVersion other) => compareTo(other) > 0;

  bool operator >(AppReleaseVersion other) => compareTo(other) > 0;

  bool operator <(AppReleaseVersion other) => compareTo(other) < 0;

  bool operator >=(AppReleaseVersion other) => compareTo(other) >= 0;

  bool operator <=(AppReleaseVersion other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      other is AppReleaseVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch &&
      other.build == build;

  @override
  int get hashCode => Object.hash(major, minor, patch, build);

  @override
  String toString() => label;
}

// ── Release / 附件 ────────────────────────────────────────────────────────

/// 一条 GitHub Release 里我们真正用得到的字段。
class AppRelease {
  const AppRelease({
    required this.tag,
    required this.version,
    required this.title,
    required this.notes,
    required this.publishedAt,
    required this.htmlUrl,
    required this.prerelease,
    required this.draft,
    required this.assets,
  });

  final String tag;
  final AppReleaseVersion version;

  /// Release 标题；为空时退回 tag。
  final String title;

  /// 更新说明（Markdown 原文，UI 层只做条目化排版，不渲染 Markdown）。
  final String notes;

  /// 发布时间（UTC）。解析不出来就是 null，界面显示「发布时间未知」。
  final DateTime? publishedAt;

  final String htmlUrl;
  final bool prerelease;
  final bool draft;
  final List<AppAsset> assets;

  String get titleOrTag => title.trim().isEmpty ? tag : title.trim();

  /// 自动挑中的 APK 附件（优先 arm64）。
  AppAsset? get apk => AppAsset.pickBestApk(assets);

  /// `2026-01-02`。统一用本地时区显示 —— 用户看到的日期该和他手机一致。
  String get publishedLabel {
    final t = publishedAt?.toLocal();
    if (t == null) return '发布时间未知';
    final mm = t.month.toString().padLeft(2, '0');
    final dd = t.day.toString().padLeft(2, '0');
    return '${t.year}-$mm-$dd';
  }

  /// `2026-01-02 18:30`：更新弹窗里信息多一点，时间线里只用日期。
  String get publishedDateTimeLabel {
    final t = publishedAt?.toLocal();
    if (t == null) return '发布时间未知';
    final hh = t.hour.toString().padLeft(2, '0');
    final mi = t.minute.toString().padLeft(2, '0');
    return '$publishedLabel $hh:$mi';
  }

  /// 更新说明按行拆成「条目」，空行与纯分隔线丢掉。
  ///
  /// 不引 Markdown 渲染器：需求要的是「清晰渲染的更新日志内容」，把
  /// `- xxx` / `* xxx` 的符号剥掉、按条目逐行排版，比塞一坨原始 Markdown
  /// 好读得多，也不会把 `**粗体**` 的星号印在屏幕上。
  List<String> get noteLines {
    final out = <String>[];
    for (final raw in notes.split(RegExp(r'\r?\n'))) {
      var line = raw.trimRight();
      if (line.trim().isEmpty) continue;
      line = line.trimLeft();
      // 章节标题（### 新增）保留文字、去掉井号，并单独成条。
      final heading = RegExp(r'^#{1,6}\s*').firstMatch(line);
      if (heading != null) {
        final text = line.substring(heading.end).trim();
        if (text.isNotEmpty) out.add(text);
        continue;
      }
      // 列表符号：- / * / + / 1. / 1、
      line = line.replaceFirst(RegExp(r'^[-*+]\s+'), '');
      line = line.replaceFirst(RegExp(r'^\d+[.)、]\s*'), '');
      // 纯分隔线（--- / ***）没有信息量。
      if (RegExp(r'^[-*_]{3,}$').hasMatch(line.trim())) continue;
      final text = _stripInlineMarkdown(line.trim());
      if (text.isNotEmpty) out.add(text);
    }
    return out;
  }

  static String _stripInlineMarkdown(String text) => text
      .replaceAllMapped(RegExp(r'\*\*([^*]+)\*\*'), (m) => m.group(1) ?? '')
      .replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => m.group(1) ?? '')
      .replaceAllMapped(
        RegExp(r'\[([^\]]+)\]\([^)]*\)'),
        (m) => m.group(1) ?? '',
      )
      .replaceAllMapped(RegExp(r'__([^_]+)__'), (m) => m.group(1) ?? '');

  /// 解析单条。标签无法解析成版本号时返回 null（列表里直接跳过）。
  static AppRelease? tryParse(Object? json) {
    if (json is! Map) return null;
    final tag = '${json['tag_name'] ?? ''}'.trim();
    final version = AppReleaseVersion.tryParse(tag);
    if (version == null) return null;
    final rawAssets = json['assets'];
    final assets = <AppAsset>[];
    if (rawAssets is List) {
      for (final a in rawAssets) {
        final asset = AppAsset.tryParse(a);
        if (asset != null) assets.add(asset);
      }
    }
    return AppRelease(
      tag: tag,
      version: version,
      title: '${json['name'] ?? ''}',
      notes: '${json['body'] ?? ''}',
      publishedAt: DateTime.tryParse('${json['published_at'] ?? ''}'),
      htmlUrl: '${json['html_url'] ?? kAppUpdateReleasesPageUrl}',
      prerelease: json['prerelease'] == true,
      draft: json['draft'] == true,
      assets: List<AppAsset>.unmodifiable(assets),
    );
  }

  /// 解析整个 releases 数组：丢掉 draft，按发布时间**从新到旧**。
  ///
  /// 为什么自己排序而不信接口顺序：接口默认就是新在前，但一旦有人在
  /// 网页上把一条老 release 重新发布，顺序会乱；「最新版」这一行不能
  /// 因此指到两年前的包上。
  static List<AppRelease> parseList(Object? json) {
    if (json is! List) return const <AppRelease>[];
    final out = <AppRelease>[];
    for (final item in json) {
      final release = tryParse(item);
      if (release == null || release.draft) continue;
      out.add(release);
    }
    out.sort((a, b) {
      final ta = a.publishedAt;
      final tb = b.publishedAt;
      if (ta == null && tb == null) return b.version.compareTo(a.version);
      if (ta == null) return 1;
      if (tb == null) return -1;
      final byTime = tb.compareTo(ta);
      return byTime != 0 ? byTime : b.version.compareTo(a.version);
    });
    return List<AppRelease>.unmodifiable(out);
  }
}

/// 一个可下载附件（Release asset）。
class AppAsset {
  const AppAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.contentType,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;
  final String contentType;

  /// 落到磁盘时用的文件名：去掉路径分隔符与非法字符。
  ///
  /// 直接用附件名（而不是自己拼 app-release.apk）有一个实际好处：下载完成后
  /// 「浏览器下载」与「应用内下载」得到的是同一个文件名，用户不会在下载目录
  /// 里看到两个体积巨大的重复包。
  String get fileName {
    final cleaned = name
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
        .trim();
    if (cleaned.isEmpty) return 'gt-music-update.apk';
    return cleaned.toLowerCase().endsWith('.apk') ? cleaned : '$cleaned.apk';
  }

  bool get isApk => name.toLowerCase().endsWith('.apk');

  /// `arm64-v8a` 与 `arm64` 都算 —— 不同 CI 的命名不统一。
  bool get isArm64 {
    final lower = name.toLowerCase();
    return lower.contains('arm64-v8a') || lower.contains('arm64');
  }

  String get sizeLabel => formatAppUpdateBytes(sizeBytes);

  /// 自动挑选最佳 APK：先找 arm64，找不到就退回第一个 `.apk`。
  ///
  /// 需求里的「最佳」只有这一条规则：绝大多数在用设备是 arm64，挑错架构的包
  /// 装上去会直接被系统拒绝（INSTALL_FAILED_NO_MATCHING_ABIS），比不给下载更糟。
  static AppAsset? pickBestApk(Iterable<AppAsset> assets) {
    AppAsset? first;
    for (final asset in assets) {
      if (!asset.isApk) continue;
      if (asset.isArm64) return asset;
      first ??= asset;
    }
    return first;
  }

  static AppAsset? tryParse(Object? json) {
    if (json is! Map) return null;
    final name = '${json['name'] ?? ''}'.trim();
    final url = '${json['browser_download_url'] ?? json['downloadUrl'] ?? ''}'
        .trim();
    if (name.isEmpty || url.isEmpty) return null;
    return AppAsset(
      name: name,
      downloadUrl: url,
      sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
      contentType: '${json['content_type'] ?? ''}',
    );
  }
}

// ── 检查结果 ──────────────────────────────────────────────────────────────

/// 一次检查更新的结果。
class AppUpdateCheck {
  const AppUpdateCheck({required this.local, required this.latest});

  /// 本机版本。
  final AppReleaseVersion local;

  /// 最新正式版；没拉到（或全是预发布）时为 null。
  final AppRelease? latest;

  bool get hasUpdate => latest != null && latest!.version.isNewerThan(local);

  AppAsset? get apk => latest?.apk;

  /// 「当前已是最新版本」与「发现新版」这两句话在 UI 层只从这里取。
  String get headline {
    if (latest == null) return '还没取到发布记录';
    return hasUpdate ? '发现新版本 ${latest!.version.label}' : '当前已是最新版本';
  }
}

// ── 下载 ──────────────────────────────────────────────────────────────────

/// 下载进度。速度是滑动窗口算出来的，不是「总量 / 总耗时」——
/// 后者在下载刚开始时会给出一个荒唐的大数。
class AppDownloadProgress {
  const AppDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
    required this.bytesPerSecond,
  });

  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;

  double get fraction {
    if (totalBytes <= 0) return 0;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  String get sizeLabel =>
      '${formatAppUpdateBytes(receivedBytes)} / ${formatAppUpdateBytes(totalBytes)}';

  String get speedLabel => '${formatAppUpdateSpeed(bytesPerSecond)}/s';
}

typedef AppDownloadProgressCallback = void Function(
  AppDownloadProgress progress,
);

/// 取消令牌。下载循环每收一块就查一次，命中即抛 [AppDownloadCancelled]。
class AppDownloadCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;
}

class AppDownloadCancelled implements Exception {
  const AppDownloadCancelled();

  @override
  String toString() => '下载已取消';
}

class AppUpdateException implements Exception {
  const AppUpdateException(this.message);

  final String message;

  @override
  String toString() => '更新失败：$message';
}

/// 一次下载的字节流。把 `HttpClientResponse` 收成这个形状，测试就能用
/// 生成器伪造「慢速分块」来验进度与取消，完全不必碰真实网络。
class AppDownloadStream {
  const AppDownloadStream({
    required this.bytes,
    required this.statusCode,
    this.totalBytes = 0,
  });

  final Stream<List<int>> bytes;
  final int statusCode;
  final int totalBytes;
}

typedef AppUpdateJsonFetcher = Future<String> Function(Uri url);
typedef AppUpdateDownloadOpener = Future<AppDownloadStream> Function(Uri url);
typedef AppUpdateUpdatesDirProvider = Future<String> Function();

// ── 服务 ──────────────────────────────────────────────────────────────────

/// 检查更新 / 下载 / 安装的唯一入口。UI 层只跟它打交道。
class AppUpdateService {
  AppUpdateService({
    AppUpdateJsonFetcher? jsonFetcher,
    AppUpdateDownloadOpener? downloadOpener,
    MethodChannel? channel,
    AppUpdateUpdatesDirProvider? updatesDir,
    String currentVersion = kAppVersion,
    String currentBuild = kAppBuild,
  }) : _jsonFetcher = jsonFetcher ?? _httpJsonFetcher,
       _downloadOpener = downloadOpener ?? _httpDownloadOpener,
       _channel = channel ?? kAppUpdateChannel,
       _updatesDirProvider = updatesDir ?? _channelUpdatesDir,
       localVersion =
           AppReleaseVersion.tryParse('$currentVersion+$currentBuild') ??
           AppReleaseVersion.tryParse(currentVersion) ??
           const AppReleaseVersion(major: 0, minor: 0, patch: 0);

  final AppUpdateJsonFetcher _jsonFetcher;
  final AppUpdateDownloadOpener _downloadOpener;
  final MethodChannel _channel;
  final AppUpdateUpdatesDirProvider _updatesDirProvider;

  /// 本机版本（`kAppVersion` + `kAppBuild`）。
  final AppReleaseVersion localVersion;

  /// 需求点名的一次请求同时服务两件事：检查最新版 + 更新日志时间线。
  /// 缓存一份，弹完「检查更新」再点「更新日志」不必再打一次接口。
  List<AppRelease>? _cachedReleases;

  List<AppRelease>? get cachedReleases => _cachedReleases;

  // ── 查询 ────────────────────────────────────────────────────────────────

  /// 拉全部 release（已排序、已去 draft）。`refresh: true` 忽略缓存。
  Future<List<AppRelease>> fetchReleases({bool refresh = false}) async {
    final cached = _cachedReleases;
    if (!refresh && cached != null) return cached;
    final body = await _jsonFetcher(Uri.parse(kAppUpdateReleasesApi))
        .timeout(const Duration(seconds: 20));
    final decoded = jsonDecode(body);
    if (decoded is Map) {
      // GitHub 限流时返回的是对象而不是数组，把 message 原样带出来。
      final message = '${decoded['message'] ?? '接口返回了对象而不是列表'}';
      throw AppUpdateException(message);
    }
    final releases = AppRelease.parseList(decoded);
    _cachedReleases = releases;
    return releases;
  }

  /// 更新日志时间线：所有非 draft 的 release（含预发布，界面上会标出来）。
  Future<List<AppRelease>> fetchChangelog({bool refresh = false}) =>
      fetchReleases(refresh: refresh);

  /// 检查最新**正式版**：跳过 draft 与 prerelease。
  Future<AppUpdateCheck> checkForUpdate({bool refresh = true}) async {
    final releases = await fetchReleases(refresh: refresh);
    AppRelease? latest;
    for (final r in releases) {
      if (r.draft || r.prerelease) continue;
      latest = r;
      break;
    }
    return AppUpdateCheck(local: localVersion, latest: latest);
  }

  // ── 平台能力 ────────────────────────────────────────────────────────────

  /// `cacheDir/updates` 的绝对路径。拿不到时退回系统临时目录，下载仍能进行
  /// （只是 FileProvider 不覆盖它，安装那一步会失败并如实报错）。
  Future<String> updatesDirPath() async {
    try {
      final path = await _updatesDirProvider();
      if (path.isNotEmpty) return path;
    } on MissingPluginException {
      // 桌面 / 单元测试：没有原生侧。
    } on PlatformException {
      // 原生侧报错：同上，走兜底。
    }
    return '${Directory.systemTemp.path}${Platform.pathSeparator}gt_music_updates';
  }

  /// Android O+ 是否已允许本应用安装 APK。其它平台恒 true。
  Future<bool> canInstallPackages() async {
    try {
      return await _channel.invokeMethod<bool>('canInstallPackages') ?? true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
  }

  /// 跳到「安装未知应用」的系统授权页。
  Future<bool> openInstallPermissionSettings() async {
    try {
      return await _channel.invokeMethod<bool>(
            'openInstallPermissionSettings',
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 拉起系统安装器。返回 `'ok'` / `'need_permission'` / 其它失败说明。
  Future<String> installApk(String path) async {
    try {
      return await _channel.invokeMethod<String>(
            'installApk',
            <String, Object?>{'path': path},
          ) ??
          '安装器没有响应';
    } on MissingPluginException {
      return '当前平台不支持应用内安装';
    } on PlatformException catch (e) {
      return e.message ?? '安装失败';
    }
  }

  /// 用系统浏览器打开链接（更新日志 / 浏览器下载兜底）。
  Future<bool> openUrl(String url) async {
    if (url.isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('openUrl', <String, Object?>{
            'url': url,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  // ── 下载 ────────────────────────────────────────────────────────────────

  /// 把 [asset] 流式下载到 `<updatesDir>/<fileName>`。
  ///
  /// 细节：
  /// - 先写 `<fileName>.part`，收完再原子重命名 —— 中途被杀进程不会留下一个
  ///   看起来完整、实际截断的 APK（安装器读到坏包只会说「解析失败」）。
  /// - 每收一块回调一次 [onProgress]（已收字节 / 总字节 / 实时速率）。
  /// - [cancelToken] 命中时删掉临时文件并抛 [AppDownloadCancelled]。
  /// - 直连失败（网络异常 / 非 2xx / 传输中断）且 [allowProxyFallback] 时，
  ///   用 [kAppUpdateProxyPrefix] 再试一次；两次都失败才把错误抛给 UI，
  ///   由 UI 提供「浏览器下载」兜底。
  Future<File> downloadAsset(
    AppAsset asset, {
    AppDownloadProgressCallback? onProgress,
    AppDownloadCancelToken? cancelToken,
    bool allowProxyFallback = true,
  }) async {
    final dir = Directory(await updatesDirPath());
    await dir.create(recursive: true);
    await cleanupStaleDownloads(dir);

    final fileName = asset.fileName;
    final target = File('${dir.path}${Platform.pathSeparator}$fileName');
    final part = File('${target.path}.part');

    Object? directError;
    try {
      await _downloadTo(
        Uri.parse(asset.downloadUrl),
        part,
        expectedBytes: asset.sizeBytes,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
      return await _commit(part, target);
    } on AppDownloadCancelled {
      await _deleteQuietly(part);
      rethrow;
    } catch (e) {
      directError = e;
      await _deleteQuietly(part);
    }

    if (!allowProxyFallback || _looksLikeProxyUrl(asset.downloadUrl)) {
      throw _asUpdateException(directError);
    }
    // 回退公共代理再试一次：部分网络能连 GitHub API 却拉不动 objects
    // .githubusercontent.com。
    try {
      await _downloadTo(
        Uri.parse('$kAppUpdateProxyPrefix${asset.downloadUrl}'),
        part,
        expectedBytes: asset.sizeBytes,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
      return await _commit(part, target);
    } on AppDownloadCancelled {
      await _deleteQuietly(part);
      rethrow;
    } catch (e) {
      await _deleteQuietly(part);
      throw AppUpdateException('直连与代理都下载失败：${_asUpdateException(e).message}');
    }
  }

  /// 清掉上一次留下的 `.part`（30 分钟以前的）。
  ///
  /// 为什么要限时：可能同时有另一个下载在跑（用户关掉抽屉又重开、或者上一轮
  /// 的取消还没落地），把它的临时文件删掉就成了「进度条走到一半突然从头开始」。
  /// 30 分钟比「一个几十兆的包在最差网络下所需时间」更保守 —— 宁可多留一会儿
  /// 残骸（下次进来照样会清），也不要误删正在写的文件。
  Future<void> cleanupStaleDownloads(Directory dir) async {
    try {
      if (!dir.existsSync()) return;
      final cutoff = DateTime.now().subtract(const Duration(minutes: 30));
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        if (!entity.path.endsWith('.part')) continue;
        try {
          if (entity.lastModifiedSync().isBefore(cutoff)) {
            await entity.delete();
          }
        } catch (_) {
          // 文件被另一个下载占着：跳过。
        }
      }
    } catch (_) {
      // 清理失败不影响本次下载。
    }
  }

  Future<File> _commit(File part, File target) async {
    try {
      if (await target.exists()) await target.delete();
    } catch (_) {
      // 删不掉就让 rename 自己报错（Windows 上目标存在会失败）。
    }
    return part.rename(target.path);
  }

  Future<void> _downloadTo(
    Uri url,
    File part, {
    required int expectedBytes,
    AppDownloadProgressCallback? onProgress,
    AppDownloadCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) throw const AppDownloadCancelled();
    final stream = await _downloadOpener(url);
    if (stream.statusCode < 200 || stream.statusCode >= 300) {
      throw AppUpdateException('下载地址返回 ${stream.statusCode}');
    }
    final total = stream.totalBytes > 0 ? stream.totalBytes : expectedBytes;

    final sink = part.openWrite();
    var received = 0;
    var windowBytes = 0;
    final clock = Stopwatch()..start();
    var windowStartMs = 0;
    var speed = 0.0;
    try {
      await for (final chunk in stream.bytes) {
        if (cancelToken?.isCancelled ?? false) {
          throw const AppDownloadCancelled();
        }
        sink.add(chunk);
        received += chunk.length;
        windowBytes += chunk.length;
        final elapsed = clock.elapsedMilliseconds;
        // 200ms 一个窗口：太密会让 UI 每块都重建，太疏又看不出速度变化。
        if (elapsed - windowStartMs >= 200) {
          final dt = (elapsed - windowStartMs) / 1000.0;
          if (dt > 0) speed = windowBytes / dt;
          windowBytes = 0;
          windowStartMs = elapsed;
        }
        onProgress?.call(
          AppDownloadProgress(
            receivedBytes: received,
            totalBytes: total,
            bytesPerSecond: speed,
          ),
        );
      }
    } finally {
      try {
        await sink.flush();
      } catch (_) {}
      try {
        await sink.close();
      } catch (_) {}
    }
    if (cancelToken?.isCancelled ?? false) throw const AppDownloadCancelled();
    if (total > 0 && received < total) {
      throw AppUpdateException(
        '下载不完整（${formatAppUpdateBytes(received)} / '
        '${formatAppUpdateBytes(total)}）',
      );
    }
    // 收尾给一个「满格」的进度：最后一块往往不满 200ms 窗口，速度还是旧值。
    onProgress?.call(
      AppDownloadProgress(
        receivedBytes: received,
        totalBytes: total > 0 ? total : received,
        bytesPerSecond: speed,
      ),
    );
  }

  // ── 默认实现 ────────────────────────────────────────────────────────────

  static Future<String> _channelUpdatesDir() async {
    final path = await kAppUpdateChannel.invokeMethod<String>('cacheDir');
    if (path == null || path.isEmpty) {
      throw const AppUpdateException('拿不到下载目录');
    }
    return path;
  }

  /// GitHub API 请求：带需求点名的两个头。
  static Future<String> _httpJsonFetcher(Uri url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(url);
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'GT-Music/$kAppVersion');
      final resp = await req.close();
      final body = await utf8.decodeStream(resp);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        // 限流时 GitHub 会给 `{"message": "API rate limit exceeded …"}`：
        // 把这句原样带给用户，比只报状态码有用得多。
        var detail = 'GitHub 接口返回 ${resp.statusCode}';
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['message'] != null) {
            detail = '${decoded['message']}';
          }
        } catch (_) {
          // 不是 JSON：就用状态码。
        }
        throw AppUpdateException(detail);
      }
      return body;
    } finally {
      try {
        client.close(force: true);
      } catch (_) {
        // flutter_test 的 mock client 不接受带参数的 close。
      }
    }
  }

  static Future<AppDownloadStream> _httpDownloadOpener(Uri url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    final req = await client.getUrl(url);
    req.headers.set(HttpHeaders.userAgentHeader, 'GT-Music/$kAppVersion');
    final resp = await req.close();
    // 用一个生成器把响应包起来：消费者取消（用户点取消 / 抛错）或正常读完时，
    // finally 都会关掉连接。直接把 resp 交出去的话，取消之后这条连接会一直挂着，
    // 下一次下载又开一条 —— 连着取消几次就会看到「连接数只增不减」。
    Stream<List<int>> bytes() async* {
      try {
        await for (final chunk in resp) {
          yield chunk;
        }
      } finally {
        try {
          client.close(force: true);
        } catch (_) {}
      }
    }

    return AppDownloadStream(
      bytes: bytes(),
      statusCode: resp.statusCode,
      totalBytes: resp.contentLength,
    );
  }

  static bool _looksLikeProxyUrl(String url) =>
      url.startsWith(kAppUpdateProxyPrefix);

  static AppUpdateException _asUpdateException(Object? error) {
    if (error is AppUpdateException) return error;
    if (error is TimeoutException) return const AppUpdateException('请求超时');
    if (error is SocketException) return const AppUpdateException('网络连接失败');
    if (error is HttpException) {
      return AppUpdateException('网络请求失败：${error.message}');
    }
    return AppUpdateException('$error');
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

// ── 展示用的格式化 ────────────────────────────────────────────────────────

/// 附件大小 / 已下载量。1024 进制，与 Android 设置里的显示口径一致。
String formatAppUpdateBytes(int bytes) {
  if (bytes <= 0) return '未知大小';
  const units = <String>['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = unit == 0 ? 0 : (value >= 100 ? 0 : (value >= 10 ? 1 : 2));
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// 下载速率。不足 1 KB/s 时按 B/s 写，免得一直显示「0.00 MB/s」。
String formatAppUpdateSpeed(double bytesPerSecond) {
  if (!bytesPerSecond.isFinite || bytesPerSecond <= 0) return '0 B/s';
  if (bytesPerSecond < 1024) return '${bytesPerSecond.round()} B/s';
  if (bytesPerSecond < 1024 * 1024) {
    return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
  }
  return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(2)} MB/s';
}
