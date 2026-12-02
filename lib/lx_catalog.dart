import 'dart:convert';

import 'lx_script.dart';

/// 在线公益音源目录（订阅）。
///
/// 只做「免费 / 公益」源的发现、下载、去重、更新，不碰付费源：
///   - 判定：名字 / 描述里带「赞助 / 付费 / 收费 / SVIP / VIP / 卡密 / 会员 / 购买」
///     的一律当付费，直接排除；manifest 里显式 free:false 也排除。
///   - 下载：条目可带主链 + 镜像链（GitHub raw 常被墙，走 gh-proxy 兜底）；
///     正文超过 [kLxCatalogScriptMaxBytes] 直接跳过。
///   - 去重 / 更新：按 [LxScript.id]（名字 + 作者）判身份，同一条源升级不丢开关。
///
/// 「拉下来能不能用」不在这里判，交给既有的音源体检（SourceAuditService）统一跑，
/// 跑完一条都没成功的脚本按 deadSourceIds 删掉。

/// 单条脚本体积上限，与手工导入保持一致。
const int kLxCatalogScriptMaxBytes = 512 * 1024;

/// 内置公益目录（订阅 manifest 的默认值）。
///
/// 来源：pdone/lx-music-source 里**非赞助/SVIP**、确有可执行正文的源（fish、ikun、
/// changqing 等赞助 / SVIP / 已知会崩 QuickJS 的都已剔除）。用户可以在「订阅地址」
/// 里换成自己的清单；拉下来跑不通的，靠随后的音源体检按托管集合清掉。
const String kDefaultLxCatalogJson = r'''
{
  "name": "内置公益目录",
  "updated": "2026-11-12",
  "sources": [
    {
      "key": "hyw",
      "name": "HYWmusic_公益版",
      "version": "v1.2.0",
      "url": "https://raw.githubusercontent.com/pdone/lx-music-source/main/hyw/latest.js",
      "mirror": "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/hyw/latest.js",
      "free": true
    },
    {
      "key": "helloworld",
      "name": "helloworld",
      "version": "260925",
      "url": "https://raw.githubusercontent.com/pdone/lx-music-source/main/helloworld/latest.js",
      "mirror": "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/helloworld/latest.js",
      "free": true
    },
    {
      "key": "feichangdao",
      "name": "非常刀",
      "version": "v5",
      "url": "https://raw.githubusercontent.com/pdone/lx-music-source/main/feichangdao/latest.js",
      "mirror": "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/feichangdao/latest.js",
      "free": true
    },
    {
      "key": "flower",
      "name": "野花",
      "version": "1",
      "url": "https://raw.githubusercontent.com/pdone/lx-music-source/main/flower/latest.js",
      "mirror": "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/flower/latest.js",
      "free": true
    },
    {
      "key": "huanyin",
      "name": "幻音音源",
      "version": "v3",
      "url": "https://raw.githubusercontent.com/pdone/lx-music-source/main/huanyin/latest.js",
      "mirror": "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/huanyin/latest.js",
      "free": true
    },
    {
      "key": "huibq",
      "name": "Huibq_lxmusic源",
      "version": "v1.2.0",
      "url": "https://raw.githubusercontent.com/pdone/lx-music-source/main/huibq/latest.js",
      "mirror": "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/huibq/latest.js",
      "free": true
    },
    {
      "key": "jiexiang",
      "name": "杰翔聚合音源",
      "version": "2.3.0",
      "url": "https://raw.githubusercontent.com/pdone/lx-music-source/main/jiexiang/latest.js",
      "mirror": "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/jiexiang/latest.js",
      "free": true
    },
    {
      "key": "qingliang",
      "name": "轻量音源",
      "version": "2.1.0",
      "url": "https://raw.githubusercontent.com/pdone/lx-music-source/main/qingliang/latest.js",
      "mirror": "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/qingliang/latest.js",
      "free": true
    },
    {
      "key": "suyin",
      "name": "溯音音源",
      "version": "v1",
      "url": "https://raw.githubusercontent.com/pdone/lx-music-source/main/suyin/latest.js",
      "mirror": "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/suyin/latest.js",
      "free": true
    },
    {
      "key": "xinglan",
      "name": "星澜聚合音源",
      "version": "v4.0.2",
      "url": "https://raw.githubusercontent.com/pdone/lx-music-source/main/xinglan/latest.js",
      "mirror": "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/xinglan/latest.js",
      "free": true
    }
  ]
}
''';

/// 判定「付费」的关键词。命中任意一个即视为付费源，不导入。
const List<String> kLxPaidKeywords = <String>[
  '赞助',
  '付费',
  '收费',
  'svip',
  'vip',
  '卡密',
  '会员',
  '购买',
];

bool _containsAny(String text, List<String> keys) {
  final t = text.toLowerCase();
  for (final k in keys) {
    if (t.contains(k.toLowerCase())) return true;
  }
  return false;
}

/// 一段「名字 + 描述」是不是付费源。
bool lxTextIsPaid(String name, String desc) =>
    _containsAny('$name $desc', kLxPaidKeywords);

/// 已安装脚本是不是付费源（用于「不要付费的」时清掉旧的赞助版）。
bool lxScriptIsPaid(LxScript script) =>
    lxTextIsPaid(script.name, script.description);

/// 目录里的一条源。
final class LxCatalogEntry {
  const LxCatalogEntry({
    required this.key,
    required this.name,
    required this.url,
    this.author = '',
    this.version = '',
    this.mirror = '',
    this.sha256 = '',
    this.desc = '',
    this.free,
  });

  final String key;
  final String name;
  final String author;
  final String version;

  /// 主下载地址（GitHub raw 之类）。
  final String url;

  /// 镜像地址（gh-proxy 之类），主链失败时再试。
  final String mirror;
  final String sha256;
  final String desc;

  /// 显式免费标记；null = 按关键词判。
  final bool? free;

  /// 依次尝试的下载地址。
  List<String> get urls => <String>[url, if (mirror.isNotEmpty) mirror];

  /// 是不是公益（免费）源：显式标记优先，否则「不是付费就是免费」。
  bool get isFree => free ?? !lxTextIsPaid(name, desc);

  factory LxCatalogEntry.fromJson(Map<String, Object?> j) {
    String s(String k) => (j[k] ?? '').toString().trim();
    final rawUrl = s('url');
    final dl = s('download');
    final rw = s('raw');
    final url = rawUrl.isNotEmpty ? rawUrl : (dl.isNotEmpty ? dl : rw);
    final freeRaw = j['free'];
    final keyField = s('key');
    final idField = s('id');
    final nameField = s('name');
    final titleField = s('title');
    final mirrorField = s('mirror');
    final proxyField = s('proxy');
    final shaField = s('sha256');
    final hashField = s('hash');
    final descField = s('desc');
    final descriptionField = s('description');
    return LxCatalogEntry(
      key: keyField.isNotEmpty
          ? keyField
          : (idField.isNotEmpty ? idField : url),
      name: nameField.isNotEmpty ? nameField : titleField,
      author: s('author'),
      version: s('version'),
      url: url,
      mirror: mirrorField.isNotEmpty ? mirrorField : proxyField,
      sha256: shaField.isNotEmpty ? shaField : hashField,
      desc: descField.isNotEmpty ? descField : descriptionField,
      free: freeRaw is bool ? freeRaw : null,
    );
  }
}

/// 解析 manifest。接受 {sources:[...]} 或直接数组；坏条目跳过、不抛。
List<LxCatalogEntry> parseLxCatalog(Object? json) {
  Object? root = json;
  if (root is Map) {
    final map = root;
    for (final k in <String>['sources', 'list', 'items', 'data']) {
      final v = map[k];
      if (v is List) {
        root = v;
        break;
      }
    }
  }
  if (root is! List) return const <LxCatalogEntry>[];
  final out = <LxCatalogEntry>[];
  for (final raw in root) {
    if (raw is! Map) continue;
    final e = LxCatalogEntry.fromJson(raw.cast<String, Object?>());
    if (e.url.isEmpty || e.name.isEmpty) continue;
    out.add(e);
  }
  return out;
}

/// 一次同步的结果。
final class LxSyncOutcome {
  const LxSyncOutcome({
    required this.scripts,
    required this.added,
    required this.updated,
    required this.skipped,
    required this.managedIds,
  });

  /// 同步后的整张脚本表（直接交给 state）。
  final List<LxScript> scripts;
  final List<String> added;
  final List<String> updated;

  /// 下载 / 解析失败，或被跳过（例如同名的脚本是用户手动导入的）的条目名。
  final List<String> skipped;

  /// 本功能托管的脚本 id 集合（只有这些会被自动更新 / 自动删除）。
  final Set<String> managedIds;

  bool get changed => added.isNotEmpty || updated.isNotEmpty;
}

/// 在线目录 -> 脚本表。纯逻辑 + 注入的下载器，方便单测不联网。
final class LxSourceSyncService {
  const LxSourceSyncService({
    required this.fetchText,
    this.maxBytes = kLxCatalogScriptMaxBytes,
  });

  /// 给一个 URL，返回脚本文本正文。
  final Future<String> Function(String url) fetchText;

  final int maxBytes;

  /// 把 manifest 里的公益源同步进 installed。
  ///
  /// 只动「本功能托管的脚本」([managedIds])：
  ///   - 新条目：下载 -> 解析 -> 追加，记进托管集合；
  ///   - 已托管且内容变了：替换正文（保留开关）；
  ///   - **同名但不在托管集合里的（用户手动导入 / 随包播种）：一律不动**，只记跳过。
  /// 全程不删除任何已装脚本 —— 用户手动加的东西不归这个功能管。
  Future<LxSyncOutcome> sync({
    required Object? manifest,
    required List<LxScript> installed,
    Set<String> managedIds = const <String>{},
  }) async {
    final entries = parseLxCatalog(manifest);
    final scripts = List<LxScript>.of(installed);
    final managed = <String>{...managedIds};
    final added = <String>[];
    final updated = <String>[];
    final skipped = <String>[];

    for (final e in entries) {
      if (!e.isFree) continue;
      String? raw;
      for (final u in e.urls) {
        try {
          final t = await fetchText(u);
          if (utf8.encode(t).length > maxBytes) continue;
          raw = t;
          break;
        } catch (_) {
          // 主链失败自动试镜像。
        }
      }
      if (raw == null) {
        skipped.add(e.name);
        continue;
      }
      final parsed = LxScript.parse(raw);
      if (parsed == null) {
        skipped.add(e.name);
        continue;
      }
      final at = scripts.indexWhere((s) => s.id == parsed.id);
      if (at < 0) {
        scripts.add(parsed);
        managed.add(parsed.id);
        added.add(parsed.name);
        continue;
      }
      if (!managed.contains(parsed.id)) {
        // 用户手动导入 / 随包的同名脚本：不动它。
        skipped.add(parsed.name);
        continue;
      }
      final old = scripts[at];
      if (old.raw == parsed.raw) continue;
      scripts[at] = parsed.copyWith(enabled: old.enabled);
      updated.add(parsed.name);
    }

    return LxSyncOutcome(
      scripts: scripts,
      added: added,
      updated: updated,
      skipped: skipped,
      managedIds: managed,
    );
  }
}
