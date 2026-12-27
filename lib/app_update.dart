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

/// 蓝奏云首选下载页。后续 release 可以在更新说明中写入
/// `蓝奏云下载：https://...`，应用会优先使用该版本的地址。
/// 常量用于旧版 release 没有携带镜像信息时的兼容入口。
const String kAppUpdateLanzouShareUrl =
    'https://wwbfc.lanzoue.com/isVeY4k9dxwh';

/// 当前蓝奏云分享页的提取码。只在应用内传给蓝奏云页面，不显示在更新界面。
const String kAppUpdateLanzouPassword = '6p1t';

/// 一次拉 15 条：既够「最新正式版」用，也够更新日志翻一阵子。
const String kAppUpdateReleasesApi =
    'https://api.github.com/repos/smawdf/GT-MUSIC/releases?per_page=15';

/// 免 API 限流的备用通道：GitHub 自己发布的 Atom feed + 展开后的附件片段。
/// 两者都是普通网页，不占 api.github.com 的 60 次/小时配额。
const String kAppUpdateReleasesAtom =
    'https://github.com/smawdf/GT-MUSIC/releases.atom';
const String kAppUpdateExpandedAssetsPrefix =
    'https://github.com/smawdf/GT-MUSIC/releases/expanded_assets/';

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
    this.tagName,
    required this.version,
    required this.title,
    required this.notes,
    required this.publishedAt,
    required this.htmlUrl,
    required this.prerelease,
    required this.draft,
    required this.assets,
    this.lanzouUrl,
  });

  final String tag;

  /// 发布标签的「原始」写法，兼容需求里使用的 `tagName` 名称。
  /// 未显式提供时与 [tag] 相同。
  final String? tagName;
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

  /// 蓝奏云分享页。分享页不是 APK 直链，供 UI 首选打开浏览器。
  final String? lanzouUrl;

  String get titleOrTag => title.trim().isEmpty ? tag : title.trim();

  /// 自动挑中的 APK 附件（优先 arm64）。
  AppAsset? get apk => AppAsset.pickBestApk(assets);

  /// Only expose a cloud link that belongs to this exact release.
  String? get preferredLanzouUrl =>
      lanzouUrl?.trim().isNotEmpty == true ? lanzouUrl!.trim() : null;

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
      tagName: tag,
      version: version,
      title: '${json['name'] ?? ''}',
      notes: '${json['body'] ?? ''}',
      publishedAt: DateTime.tryParse('${json['published_at'] ?? ''}'),
      htmlUrl: '${json['html_url'] ?? kAppUpdateReleasesPageUrl}',
      prerelease: json['prerelease'] == true,
      draft: json['draft'] == true,
      assets: List<AppAsset>.unmodifiable(assets),
      lanzouUrl: _extractLanzouUrl('${json['body'] ?? ''}'),
    );
  }

  static String? _extractLanzouUrl(String body) {
    // 原始 HTML 中 <a href="https://...lanzou...">蓝奏云...</a>：
    // 优先认 URL 本身含 lanzou 的下载链接，避免误抓“蓝奏云说明文档”等非下载页。
    String? textMatch;
    for (final m in RegExp(
      r"""<a\b[^>]*href\s*=\s*["'](https?://[^"']+)["'][^>]*>(.*?)</a\s*>""",
      dotAll: true,
      caseSensitive: false,
    ).allMatches(body)) {
      final url = _decodeHtmlEntities(m.group(1) ?? '').trim();
      final text = m.group(2) ?? '';
      if (url.toLowerCase().contains('lanzou')) {
        return url;
      }
      if (textMatch == null &&
          (text.contains('蓝奏云') || text.toLowerCase().contains('lanzou'))) {
        textMatch = url;
      }
    }
    if (textMatch != null) return textMatch;
    final match = RegExp(
      r"""(?:蓝奏云|lanzou)[^\r\n]{0,30}(https?://[^\s)"'<>]+)""",
      caseSensitive: false,
    ).firstMatch(body);
    return match?.group(1)?.replaceFirst(RegExp(r'[，。；;,]+$'), '');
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

  /// 解析 GitHub `releases.atom` feed（免 API 限流的备用通道）。
  ///
  /// 只依赖字符串/正则，不引任何 XML 包：feed 的 `<entry>` 结构是 GitHub 固定
  /// 输出的。取 tag（优先 release tag 链接，其次 `<id>`）、标题、发布时间、
  /// 把 `<content>` 里的 HTML 转成整洁纯文本作更新说明。按 version 倒序，
  /// 与 [parseList] 的排序口径一致。
  static List<AppRelease> parseAtomFeed(String xml) {
    final out = <AppRelease>[];
    final entryPattern = RegExp(
      r'<entry\b[^>]*>(.*?)</entry\s*>',
      dotAll: true,
      caseSensitive: false,
    );
    for (final entry in entryPattern.allMatches(xml)) {
      final block = entry.group(1) ?? '';
      final tag = _atomTag(block);
      if (tag.isEmpty || AppReleaseVersion.tryParse(tag) == null) continue;
      final title = _atomText(block, 'title');
      final updated = _atomText(block, 'updated');
      final contentMatch = RegExp(
        r'<content\b[^>]*>(.*?)</content\s*>',
        dotAll: true,
        caseSensitive: false,
      ).firstMatch(block);
      final rawHtml =
          contentMatch == null ? '' : _decodeHtmlEntities(contentMatch.group(1) ?? '');
      final notes = _htmlToPlainText(rawHtml);
      final lanzouUrl = _extractLanzouUrl(rawHtml) ?? _extractLanzouUrl(notes);
      final htmlUrl =
          '$kAppUpdateRepoUrl/releases/tag/${Uri.encodeComponent(tag)}';
      out.add(
        AppRelease(
          tag: tag,
          tagName: tag,
          version: AppReleaseVersion.parse(tag),
          title: title.isEmpty ? tag : title,
          notes: notes,
          publishedAt: DateTime.tryParse(updated.trim()),
          htmlUrl: htmlUrl,
          prerelease: _isPrereleaseTag('$tag $title'),
          draft: false,
          assets: const <AppAsset>[],
          lanzouUrl: lanzouUrl,
        ),
      );
    }
    out.sort((a, b) => b.version.compareTo(a.version));
    return List<AppRelease>.unmodifiable(out);
  }

  /// 识别 Atom 标签/标题里的预发布标记；不能误伤 `v1.2.0-4200` 这类纯数字构建号。
  static bool _isPrereleaseTag(String text) => RegExp(
        r'(?:^|[^\w])(?:alpha|beta|rc|pre|prerelease|预发布|测试版)(?:[^\w]|$)'
            r'|-alpha\b|-beta\b|-rc\b|-pre\b',
        caseSensitive: false,
      ).hasMatch(text);

  static String _atomTag(String block) {
    // 优先 <link ... href=".../releases/tag/<tag>" .../>，其次 <id>.../<tag></id>。
    // Match href=".../releases/tag/<tag>" (single or double quotes).
    final hrefPattern = RegExp(
      r'''href\s*=\s*["']([^"']*?/releases/tag/([^"'/ #?]+))["']''',
      caseSensitive: false,
    );
    for (final m in hrefPattern.allMatches(block)) {
      final tag = _decodeHtmlEntities(m.group(2) ?? '').trim();
      if (tag.isNotEmpty) return tag;
    }
    final id = _atomText(block, 'id');
    if (id.isEmpty) return '';
    final marker = '/releases/tag/';
    final idx = id.lastIndexOf(marker);
    if (idx >= 0) return id.substring(idx + marker.length).trim();
    // Atom 的 <id> 也可能是 tag:github.com,2008:Repository/.../<tag>。
    final parts = id.split('/');
    if (parts.isNotEmpty) return parts.last.trim();
    return '';
  }

  static String _atomText(String block, String name) {
    final m = RegExp(
      '<$name\\b[^>]*>(.*?)</$name\\s*>',
      dotAll: true,
      caseSensitive: false,
    ).firstMatch(block);
    if (m == null) return '';
    return _decodeHtmlEntities(m.group(1) ?? '').trim();
  }

  /// 把 Atom `<content>` 里的 HTML 转成整洁换行文本：
  /// - `<h2>/<h3>/<p>/<li>` 起新行；`<br>` 换行；
  /// - 其余标签直接丢掉；HTML 实体反转义。
  static String _htmlToPlainText(String html) {
    var s = _decodeHtmlEntities(html);
    s = s.replaceAll(RegExp(r'<\s*br\s*/?\s*>', caseSensitive: false), '\n');
    s = s.replaceAll(
      RegExp(
        r'</?\s*(?:h[1-6]|p|li|ul|ol|div|tr)\b[^>]*>',
        caseSensitive: false,
      ),
      '\n',
    );
    s = s.replaceAll(RegExp(r'<[^>]+>'), '');
    final lines = s
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    return lines.join('\n');
  }

  static String _decodeHtmlEntities(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#039;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&');
}

/// 一个可下载附件（Release asset）。
///
/// 需求里把附件解析器的入口命名为 `AppReleaseAsset.parseExpandedAssetsHtml`；
/// 这里保留 [AppAsset] 作为唯一实现类，用 [AppReleaseAsset] 做兼容 façade。
class AppReleaseAsset {
  const AppReleaseAsset._();

  static List<AppAsset> parseExpandedAssetsHtml(
    String html, {
    required String tagName,
  }) => AppAsset.parseExpandedAssetsHtml(html, tagName: tagName);
}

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

  /// 解析 GitHub `expanded_assets/<tag>` HTML 片段里的下载链接。
  ///
  /// 按 `<li ...>...</li>` 分块，只取指向
  /// `/smawdf/GT-MUSIC/releases/download/<tag>/<filename>` 的链接（Source code
  /// zip/tar.gz 指向的是 `/archive/`，自然被排除），文件名做 URI 解码；
  /// 同块里的 `29.1 MB` / `512 KB` / `1.2 GB` 文本估算成近似字节数。
  static List<AppAsset> parseExpandedAssetsHtml(
    String html, {
    required String tagName,
  }) {
    final out = <AppAsset>[];
    final prefix = '/$kAppUpdateRepo/releases/download/$tagName/';
    final liPattern = RegExp(
      r'<li\b[^>]*>(.*?)</li\s*>',
      dotAll: true,
      caseSensitive: false,
    );
    for (final li in liPattern.allMatches(html)) {
      final block = li.group(1) ?? '';
      final hrefMatch = RegExp(
        r'href\s*=\s*["'
        ']([^"'
        ']+)["'
        ']',
        caseSensitive: false,
      ).firstMatch(block);
      if (hrefMatch == null) continue;
      final href = hrefMatch.group(1) ?? '';
      final idx = href.indexOf(prefix);
      if (idx < 0) continue;
      String encodedName;
      try {
        encodedName = Uri.decodeComponent(href.substring(idx + prefix.length));
      } catch (_) {
        encodedName = href.substring(idx + prefix.length);
      }
      encodedName = encodedName.trim();
      if (encodedName.isEmpty) continue;
      final size = _estimateAssetSize(block);
      out.add(
        AppAsset(
          name: encodedName,
          downloadUrl:
              '$kAppUpdateRepoUrl/releases/download/'
              '${Uri.encodeComponent(tagName)}/${Uri.encodeComponent(encodedName)}',
          sizeBytes: size,
          contentType: encodedName.toLowerCase().endsWith('.apk')
              ? 'application/vnd.android.package-archive'
              : '',
        ),
      );
    }
    return List<AppAsset>.unmodifiable(out);
  }

  static int _estimateAssetSize(String block) {
    final m = RegExp(
      r'(\d+(?:\.\d+)?)\s*(B|KB|MB|GB|KiB|MiB|GiB)\b',
      caseSensitive: false,
    ).firstMatch(block);
    if (m == null) return 0;
    final value = double.tryParse(m.group(1) ?? '') ?? 0;
    final unit = (m.group(2) ?? '').toUpperCase();
    final multiplier = switch (unit) {
      'GB' || 'GIB' => 1024 * 1024 * 1024,
      'MB' || 'MIB' => 1024 * 1024,
      'KB' || 'KIB' => 1024,
      _ => 1,
    };
    return (value * multiplier).round();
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
    this.contentType = '',
  });

  final Stream<List<int>> bytes;
  final int statusCode;
  final int totalBytes;
  final String contentType;
}

class AppLanzouSession {
  const AppLanzouSession({required this.url, required this.cookie});

  final String url;
  final String cookie;
}

typedef AppUpdateJsonFetcher = Future<String> Function(Uri url);
typedef AppUpdateDownloadOpener = Future<AppDownloadStream> Function(Uri url);
typedef AppUpdateUpdatesDirProvider = Future<String> Function();
typedef AppUpdateTextFetcher = Future<String> Function(Uri url);
typedef AppUpdateSystemProxyProvider = Future<String?> Function();
typedef AppUpdateLanzouResolver = Future<AppLanzouSession?> Function(
  String url,
  String code,
  AppDownloadCancelToken cancelToken,
);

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
    AppUpdateSystemProxyProvider? systemProxyProvider,
    AppUpdateTextFetcher? textFetcher,
    AppUpdateLanzouResolver? lanzouResolver,
    bool? enableWebFallback,
  }) : _channel = channel ?? kAppUpdateChannel,
       _jsonFetcher =
           jsonFetcher ??
           ((uri) async => _httpJsonFetcher(
             uri,
             await (systemProxyProvider ??
                 (() => _channelSystemProxy(channel ?? kAppUpdateChannel)))(),
           )),
       _downloadOpener =
           downloadOpener ??
           ((uri) async => _httpDownloadOpener(
             uri,
             await (systemProxyProvider ??
                 (() => _channelSystemProxy(channel ?? kAppUpdateChannel)))(),
           )),
       _updatesDirProvider = updatesDir ?? _channelUpdatesDir,
       _textFetcher =
           textFetcher ??
           ((uri) async => _httpTextFetcher(
             uri,
             await (systemProxyProvider ??
                 (() => _channelSystemProxy(channel ?? kAppUpdateChannel)))(),
           )),
       _lanzouResolver =
           lanzouResolver ??
           ((url, code, token) => _channelLanzouResolver(
             channel ?? kAppUpdateChannel,
             url,
             code,
             token,
           )),
       // 兼容规则：生产默认（未注入 jsonFetcher）自动开备用通道；只注入了
       // jsonFetcher 的旧单测不显式开，保持原来的「只打一次 API」行为。
       _enableWebFallback =
           enableWebFallback ?? (jsonFetcher == null || textFetcher != null),
       localVersion =
           AppReleaseVersion.tryParse('$currentVersion+$currentBuild') ??
           AppReleaseVersion.tryParse(currentVersion) ??
           const AppReleaseVersion(major: 0, minor: 0, patch: 0);

  final AppUpdateJsonFetcher _jsonFetcher;
  final AppUpdateDownloadOpener _downloadOpener;
  final MethodChannel _channel;
  final AppUpdateUpdatesDirProvider _updatesDirProvider;
  final AppUpdateTextFetcher _textFetcher;
  final AppUpdateLanzouResolver _lanzouResolver;
  final bool _enableWebFallback;

  static Future<String?> _channelSystemProxy(MethodChannel channel) async {
    try {
      return await channel.invokeMethod<String>('systemProxy');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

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
    Object? primaryError;
    try {
      final body = await _jsonFetcher(Uri.parse(kAppUpdateReleasesApi))
          .timeout(const Duration(seconds: 15));
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        // GitHub 限流时返回的是对象而不是数组，把 message 原样带出来。
        final message = '${decoded['message'] ?? '接口返回了对象而不是列表'}';
        throw AppUpdateException(message);
      }
      final releases = AppRelease.parseList(decoded);
      _cachedReleases = releases;
      return releases;
    } catch (e) {
      primaryError = e;
    }
    if (!_enableWebFallback) throw _asUpdateException(primaryError);

    // 备用通道 1：GitHub 自己的 releases.atom（不占 api.github.com 配额）。
    // Atom 与镜像都失败时同样吞掉，最后统一抛主通道错误。
    final parsed = await (() async {
      try {
        final xml = await _fetchTextWithProxyFallback(
          Uri.parse(kAppUpdateReleasesAtom),
        );
        return AppRelease.parseAtomFeed(xml);
      } catch (_) {
        return <AppRelease>[];
      }
    })();
    if (parsed.isEmpty) throw _asUpdateException(primaryError);
    final releases = List<AppRelease>.from(parsed);
    // 首条（最新）正式版的附件：expanded_assets 页面同样不占 API 配额。
    final latest = releases.first;
    final latestTag = latest.tagName ?? latest.tag;
    try {
      final fragment = await _fetchTextWithProxyFallback(
        Uri.parse(
          '$kAppUpdateExpandedAssetsPrefix'
          '${Uri.encodeComponent(latestTag)}',
        ),
      );
      final assets = AppAsset.parseExpandedAssetsHtml(
        fragment,
        tagName: latestTag,
      );
      if (assets.isNotEmpty) {
        releases[0] = AppRelease(
          tag: latest.tag,
          tagName: latestTag,
          version: latest.version,
          title: latest.title,
          notes: latest.notes,
          publishedAt: latest.publishedAt,
          htmlUrl: latest.htmlUrl,
          prerelease: latest.prerelease,
          draft: latest.draft,
          assets: assets,
          lanzouUrl: latest.lanzouUrl,
        );
      }
    } catch (_) {
      // 资产页面失败但 tag 已知：补一条兜底 APK，用户仍可下载或跳浏览器。
    }
    if (releases.first.apk == null) {
      final fallback = AppAsset(
        name: 'GTMusic-1.0.0-arm64-release.apk',
        downloadUrl:
            '$kAppUpdateRepoUrl/releases/download/'
            '$latestTag/GTMusic-1.0.0-arm64-release.apk',
        sizeBytes: 0,
        contentType: 'application/vnd.android.package-archive',
      );
      releases[0] = AppRelease(
        tag: latest.tag,
        tagName: latestTag,
        version: latest.version,
        title: latest.title,
        notes: latest.notes,
        publishedAt: latest.publishedAt,
        htmlUrl: latest.htmlUrl,
        prerelease: latest.prerelease,
        draft: latest.draft,
        assets: <AppAsset>[fallback],
        lanzouUrl: latest.lanzouUrl,
      );
    }
    _cachedReleases = releases;
    return releases;
  }

  /// 文本请求：直连失败再走 [kAppUpdateProxyPrefix] 镜像。两条路都失败时抛回
  /// 后一个错误，由 [fetchReleases] 转换为对主通道错误的可读描述。
  Future<String> _fetchTextWithProxyFallback(Uri url) async {
    try {
      return await _textFetcher(url).timeout(const Duration(seconds: 15));
    } catch (_) {
      if (_looksLikeProxyUrl(url.toString())) rethrow;
      return _textFetcher(Uri.parse('$kAppUpdateProxyPrefix$url'))
          .timeout(const Duration(seconds: 15));
    }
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

  /// 通过隐藏 WebView 提交内置提取码，取得已通过蓝奏云校验的下载会话。
  Future<AppLanzouSession?> resolveLanzouDownload(
    String url, {
    AppDownloadCancelToken? cancelToken,
  }) async {
    if (url.isEmpty || (cancelToken?.isCancelled ?? false)) return null;
    try {
      return await _lanzouResolver(
        url,
        kAppUpdateLanzouPassword,
        cancelToken ?? AppDownloadCancelToken(),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<File> downloadLanzou(
    AppRelease release, {
    AppDownloadProgressCallback? onProgress,
    AppDownloadCancelToken? cancelToken,
  }) async {
    final apk = release.apk;
    if (apk == null) throw const AppUpdateException('这个版本没有可用的 APK 附件');
    final lanzouUrl = release.preferredLanzouUrl;
    if (lanzouUrl == null) {
      throw const AppUpdateException('这个版本没有配置蓝奏云下载地址');
    }
    final session = await resolveLanzouDownload(
      lanzouUrl,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled ?? false) throw const AppDownloadCancelled();
    if (session == null || session.url.isEmpty) {
      throw const AppUpdateException('蓝奏云未能解析下载地址');
    }
    return downloadAsset(
      AppAsset(
        name: apk.name,
        downloadUrl: session.url,
        sizeBytes: apk.sizeBytes,
        contentType: apk.contentType,
      ),
      onProgress: onProgress,
      cancelToken: cancelToken,
      allowProxyFallback: false,
      requestHeaders: session.cookie.isEmpty
          ? null
          : <String, String>{'Cookie': session.cookie},
    );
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
    Map<String, String>? requestHeaders,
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
        requestHeaders: requestHeaders,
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
        requestHeaders: requestHeaders,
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
    Map<String, String>? requestHeaders,
  }) async {
    if (cancelToken?.isCancelled ?? false) throw const AppDownloadCancelled();
    final stream = requestHeaders == null
        ? await _downloadOpener(url)
        : await _downloadOpenerWithHeaders(url, requestHeaders);
    if (stream.statusCode < 200 || stream.statusCode >= 300) {
      // 启动并立即取消字节流，触发 async* 生成器 finally 里的 client.close(force: true)。
      try {
        await stream.bytes.listen((_) {}).cancel();
      } catch (_) {}
      throw AppUpdateException('下载地址返回 ${stream.statusCode}');
    }
    final total = stream.totalBytes > 0 ? stream.totalBytes : expectedBytes;

    final sink = part.openWrite();
    var received = 0;
    var windowBytes = 0;
    var sawContentType = false;
    var headerProbe = <int>[];
    final clock = Stopwatch()..start();
    var windowStartMs = 0;
    var lastReportMs = -1000;
    var speed = 0.0;
    try {
      await for (final chunk in stream.bytes) {
        if (cancelToken?.isCancelled ?? false) {
          throw const AppDownloadCancelled();
        }
        if (!sawContentType) {
          headerProbe.addAll(chunk.take(512 - headerProbe.length));
          if (headerProbe.length >= 16) {
            sawContentType = true;
            final head = latin1
                .decode(headerProbe, allowInvalid: true)
                .trimLeft()
                .toLowerCase();
            if (head.startsWith('<!doctype html') ||
                head.startsWith('<html') ||
                head.startsWith('<script')) {
              throw const AppUpdateException('下载地址返回了网页而不是 APK');
            }
            // 首 16 字节即可判断 ZIP/APK 魔数 PK\x03\x04，提前中断避免白下大体积错误流。
            if (headerProbe[0] != 0x50 ||
                headerProbe[1] != 0x4B ||
                headerProbe[2] != 0x03 ||
                headerProbe[3] != 0x04) {
              throw const AppUpdateException('下载的文件不是有效的 APK 安装包');
            }
          }
        }
        sink.add(chunk);
        received += chunk.length;
        windowBytes += chunk.length;
        final elapsed = clock.elapsedMilliseconds;
        // 200ms 速度窗口 + 80ms 进度回调节流：避免高速下载时每个 TCP 分片都触发
        // 整张更新抽屉 setState，守住 120Hz 8.33ms 单帧预算；首块与末尾满格仍立即回报。
        if (elapsed - windowStartMs >= 200) {
          final dt = (elapsed - windowStartMs) / 1000.0;
          if (dt > 0) speed = windowBytes / dt;
          windowBytes = 0;
          windowStartMs = elapsed;
        }
        if (lastReportMs < 0 || elapsed - lastReportMs >= 80) {
          lastReportMs = elapsed;
          onProgress?.call(
            AppDownloadProgress(
              receivedBytes: received,
              totalBytes: total,
              bytesPerSecond: speed,
            ),
          );
        }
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
    if (!sawContentType && headerProbe.isNotEmpty) {
      final head = latin1
          .decode(headerProbe, allowInvalid: true)
          .trimLeft()
          .toLowerCase();
      if (head.startsWith('<!doctype html') ||
          head.startsWith('<html') ||
          head.startsWith('<script')) {
        throw const AppUpdateException('下载地址返回了网页而不是 APK');
      }
    }
    // APK 本质是 ZIP：前 4 字节必须是 PK\x03\x04，挡掉 JSON 错误页/纯文本/空响应。
    if (headerProbe.length < 4 ||
        headerProbe[0] != 0x50 ||
        headerProbe[1] != 0x4B ||
        headerProbe[2] != 0x03 ||
        headerProbe[3] != 0x04) {
      throw const AppUpdateException('下载的文件不是有效的 APK 安装包');
    }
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

  /// 把系统代理字符串套用到 [client]。
  ///
  /// 仅接受 `host:port`（或 `[ipv6]:port`）；端口必须是 1..65535。非法输入一律
  /// 忽略（保持直连），避免把用户偏好里的脏字符串变成无效代理指令。
  static void configureHttpClientProxy(HttpClient client, String? proxySpec) {
    final trimmed = proxySpec?.trim() ?? '';
    if (trimmed.isEmpty) return;
    if (!RegExp(r'^[^\s;:/]+:\d{1,5}$').hasMatch(trimmed) &&
        !RegExp(r'^\[[0-9A-Fa-f:]+\]:\d{1,5}$').hasMatch(trimmed)) {
      return;
    }
    final colon = trimmed.lastIndexOf(':');
    final port = int.tryParse(trimmed.substring(colon + 1));
    if (port == null || port < 1 || port > 65535) return;
    client.findProxy = (_) => 'PROXY $trimmed; DIRECT';
  }

  static Future<String> _httpJsonFetcher(Uri url, [String? proxySpec]) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      configureHttpClientProxy(client, proxySpec);
      final req = await client.getUrl(url);
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'GT-Music/$kAppVersion');
      final resp = await req.close();
      final body = await utf8.decodeStream(resp);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        var detail = 'GitHub 接口返回 ${resp.statusCode}';
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['message'] != null) {
            detail = '${decoded['message']}';
          }
        } catch (_) {}
        throw AppUpdateException(detail);
      }
      return body;
    } finally {
      try {
        client.close(force: true);
      } catch (_) {}
    }
  }

  static Future<AppDownloadStream> _httpDownloadOpener(
    Uri url, [
    String? proxySpec,
  ]) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      configureHttpClientProxy(client, proxySpec);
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
    } catch (_) {
      try {
        client.close(force: true);
      } catch (_) {}
      rethrow;
    }
  }

  Future<AppDownloadStream> _downloadOpenerWithHeaders(
    Uri url,
    Map<String, String> requestHeaders,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final proxy = await _channelSystemProxy(_channel);
      configureHttpClientProxy(client, proxy);
      final request = await client.getUrl(url);
      request.headers.set(HttpHeaders.userAgentHeader, 'GT-Music/$kAppVersion');
      requestHeaders.forEach(request.headers.set);
      final response = await request.close();
      Stream<List<int>> bytes() async* {
        try {
          await for (final chunk in response) {
            yield chunk;
          }
        } finally {
          client.close(force: true);
        }
      }

      return AppDownloadStream(
        bytes: bytes(),
        statusCode: response.statusCode,
        totalBytes: response.contentLength,
        contentType:
            response.headers.value(HttpHeaders.contentTypeHeader) ?? '',
      );
    } catch (_) {
      client.close(force: true);
      rethrow;
    }
  }

  static Future<AppLanzouSession?> _channelLanzouResolver(
    MethodChannel channel,
    String url,
    String code,
    AppDownloadCancelToken cancelToken,
  ) async {
    final pending = channel.invokeMethod<Object?>(
      'resolveLanzou',
      <String, Object>{'url': url, 'code': code},
    );
    var cancelled = false;
    Timer? timer;
    timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!cancelToken.isCancelled || cancelled) return;
      cancelled = true;
      timer?.cancel();
      unawaited(channel.invokeMethod<void>('cancelLanzou'));
    });
    try {
      final result = await pending;
      if (cancelToken.isCancelled) return null;
      if (result is Map && result['url'] is String) {
        return AppLanzouSession(
          url: result['url'] as String,
          cookie: '${result['cookie'] ?? ''}',
        );
      }
      return null;
    } finally {
      timer.cancel();
    }
  }

  static bool _looksLikeProxyUrl(String url) =>
      url.startsWith(kAppUpdateProxyPrefix);

  /// 把底层网络异常转成给 UI 看的人话（永远返回非空字符串）。
  static String describeError(Object? error) {
    if (error is AppUpdateException) return error.message;
    if (error is TimeoutException) return '请求超时';
    if (error is HandshakeException || error is TlsException) {
      return 'TLS 证书校验失败（请检查代理设置）';
    }
    if (error is SocketException) return '网络连接失败';
    if (error is HttpException) return '网络请求失败：${error.message}';
    return '网络不可用';
  }

  static AppUpdateException _asUpdateException(Object? error) {
    if (error is AppUpdateException) return error;
    return AppUpdateException(describeError(error));
  }

  /// Atom / expanded_assets 文本请求（系统代理 + UA）。
  static Future<String> _httpTextFetcher(Uri url, [String? proxySpec]) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      configureHttpClientProxy(client, proxySpec);
      final req = await client.getUrl(url);
      req.headers.set(HttpHeaders.userAgentHeader, 'GT-Music/$kAppVersion');
      final resp = await req.close();
      final body = await utf8.decodeStream(resp);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw AppUpdateException('GitHub 页面返回 ${resp.statusCode}');
      }
      return body;
    } finally {
      try {
        client.close(force: true);
      } catch (_) {}
    }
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
