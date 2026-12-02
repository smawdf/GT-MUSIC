import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 规则源：把「一条链路」写成 JSON，而不是一段 Dart 闭包。
///
/// 现状是 [SourceSpec.fetch] 收一个闭包，加一条接口型链路要改代码、重编译、
/// 重打包。真正需要改代码的只有签名型源（酷我的 MD5、B 站的 WBI、回声的
/// token），它们的签名器必须跑在进程里。剩下那类 —— 「GET 一个 URL，从 JSON
/// 里按路径取一个地址」—— 没有任何逻辑，却占着一次发版。
///
/// 这个文件把后者抽成数据：模板拼 URL → 可选地 GET 一次 → 按点分路径取值
/// （命中数组时可按数值字段取最大）→ 交给调度器。本文件不依赖 source.dart，
/// 只产出一个字符串或抛 [SourceRuleError]；把错误映射成
/// [SourceErrorKind] 并决定算不算失败，是调度器的事。
///
/// 边界说清楚：随包的规则文件改完仍要重新打包才能生效，省掉的是**改 Dart
/// 代码 + 处理编译错误 + 复查逻辑**，不是全部发版流程。
///
/// 要连打包都省，就得让规则运行时下发 —— 远程可改 = 远程可投毒，所以那条路
/// 不是「把文件换成 URL」而是一套三道闸的信任模型（版本号更高才认、目标
/// host 必须在内置白名单里、任何一步不合规就回落到上一份好规则），见
/// [loadSourceRules]。默认关闭：仓库里没有可信任的托管点，凭空指向某个域名
/// 比没有这个功能更糟。
/// ─────────────────────────────────────────────────────────────────────────────

/// 规则文件的资产路径。改这个目录下的 JSON 即可增删链路。
const String kSourceRuleAsset = 'assets/sources/rules.json';

/// 规则出错的性质。[RuleErrorKind.risk] 与 [RuleErrorKind.network] 在调度器
/// 眼里属于「源站这一轮抽风」，不进权重分母。
enum RuleErrorKind { parse, invalidUrl, network, risk }

class SourceRuleError implements Exception {
  const SourceRuleError(
    this.message, {
    this.kind = RuleErrorKind.parse,
    this.retryAfter,
  });

  final String message;
  final RuleErrorKind kind;

  /// 源站 `Retry-After` 给的时间。有它就让调度器按它冷却，而不是按默认值猜。
  final Duration? retryAfter;

  @override
  String toString() => message;
}

/// 读一次 URL 拿响应体。抽成参数是为了单测不联网，也让调度器能复用自己
/// 那个配好超时的 HttpClient。
typedef RuleGetter = Future<String> Function(
  Uri uri,
  Map<String, String> headers,
);

/// 一条声明式链路。
class SourceRule {
  const SourceRule({
    required this.id,
    required this.platform,
    required this.name,
    required this.desc,
    required this.url,
    this.seed = 50,
    this.accepts,
    this.requestHeaders = const {},
    this.playHeaders = const {},
    this.path,
    this.urlField,
    this.pickMaxBy,
    this.timeout = const Duration(seconds: 6),
    this.trustedMaster = false,
  });

  /// 稳定标识，权重按它持久化（改名会丢历史统计）。
  final String id;
  final String platform;
  final String name;
  final String desc;

  /// URL 模板，支持 `{rid}` 与 `{rid0}`/`{rid1}`…（按 `:` 拆段）。
  final String url;

  final int seed;

  /// 这条链路认哪些 rid。为空表示都认 —— 但那样会把别家的失败记到自己账上，
  /// 所以真实规则几乎都该写。
  final RegExp? accepts;

  /// 拉 JSON 时附带的头（Referer / UA 一类）。
  final Map<String, String> requestHeaders;

  /// 交给播放器的头。B 站那类「地址绑申请身份」的源必须填。
  final Map<String, String> playHeaders;

  /// 响应里取地址的点分路径（`data.url`、`result.list.0.playUrl`）。
  /// 为空表示模板拼出来的 URL 本身就是直链，只做一次字符串替换。
  final String? path;

  /// [path] 命中对象时取哪个字段。默认 `url`。
  final String? urlField;

  /// [path] 命中数组时按这个字段取最大项（例如按 `bandwidth` 选最高码率）。
  final String? pickMaxBy;

  final Duration timeout;

  /// 是否信任它给整段母带（true 时跳过 300ms 字节探测，见 [SourceSpec]）。
  final bool trustedMaster;

  /// 解析一条规则。字段不全、正则非法、URL 不像话都返回 null —— 一条坏规则
  /// 不该带崩整个清单。
  static SourceRule? tryParse(Object? raw) {
    if (raw is! Map) return null;

    String? str(String key) {
      final v = raw[key];
      if (v is String && v.trim().isNotEmpty) return v.trim();
      return null;
    }

    final id = str('id');
    final platform = str('platform');
    final name = str('name');
    final url = str('url');
    if (id == null || platform == null || name == null || url == null) {
      return null;
    }
    if (!url.startsWith('http')) return null;

    RegExp? accepts;
    final pattern = str('accepts');
    if (pattern != null) {
      try {
        accepts = RegExp(pattern);
      } on FormatException {
        return null;
      }
    }

    var path = str('path');
    var urlField = str('urlField');
    var pickMaxBy = str('pickMaxBy');
    final extract = raw['extract'];
    if (extract is Map) {
      final v = extract['path'];
      if (v is String && v.trim().isNotEmpty) path = v.trim();
      final f = extract['urlField'];
      if (f is String && f.trim().isNotEmpty) urlField = f.trim();
      final m = extract['pickMaxBy'];
      if (m is String && m.trim().isNotEmpty) pickMaxBy = m.trim();
    }

    final seedRaw = raw['seed'];
    final timeoutRaw = raw['timeoutMs'];

    return SourceRule(
      id: id,
      platform: platform,
      name: name,
      desc: str('desc') ?? url,
      url: url,
      seed: seedRaw is int ? seedRaw : 50,
      accepts: accepts,
      requestHeaders: _headers(raw['headers']),
      playHeaders: _headers(raw['playHeaders']),
      path: path,
      urlField: urlField,
      pickMaxBy: pickMaxBy,
      timeout: Duration(
        milliseconds: timeoutRaw is int && timeoutRaw > 0 ? timeoutRaw : 6000,
      ),
      trustedMaster: raw['trustedMaster'] == true,
    );
  }

  static Map<String, String> _headers(Object? raw) {
    if (raw is! Map) return const {};
    final out = <String, String>{};
    raw.forEach((k, v) {
      if (k is String && v is String && k.isNotEmpty) out[k] = v;
    });
    return out;
  }

  /// 模板替换。索引段先换（`{rid0}` 里并不包含 `{rid}` 这个整体，
  /// 但先换索引可以让 `{rid10}` 这类长键不被 `{rid1}` 截断）。
  String buildUrl(String rid) {
    final parts = rid.split(':');
    var out = url;
    for (var i = parts.length - 1; i >= 0; i--) {
      out = out.replaceAll('{rid$i}', Uri.encodeQueryComponent(parts[i]));
    }
    return out.replaceAll('{rid}', Uri.encodeQueryComponent(rid));
  }

  /// 点分路径取值；纯数字段当数组下标。取不到返回 null。
  static Object? pick(Object? root, String path) {
    Object? node = root;
    for (final token in path.split('.')) {
      if (token.isEmpty) continue;
      if (node is Map) {
        node = node[token];
      } else if (node is List) {
        final i = int.tryParse(token);
        if (i == null || i < 0 || i >= node.length) return null;
        node = node[i];
      } else {
        return null;
      }
    }
    return node;
  }

  /// 数组里挑 [field] 最大的那一项（码率、playCount 一类）。非数组原样返回。
  static Object? pickMaxItem(Object? node, String field) {
    if (node is! List || node.isEmpty) return node;
    Object? best;
    num? bestValue;
    for (final item in node) {
      final v = item is Map ? item[field] : null;
      final n = v is num ? v : num.tryParse('$v');
      if (n == null) continue;
      if (bestValue == null || n > bestValue) {
        bestValue = n;
        best = item;
      }
    }
    return best ?? node.first;
  }

  /// 执行一次解析，返回可直接播放的 http(s) 地址。
  Future<String> resolve(RuleGetter get, String rid) async {
    final uri = Uri.tryParse(buildUrl(rid));
    if (uri == null || !uri.hasScheme) {
      throw const SourceRuleError('规则拼不出合法地址', kind: RuleErrorKind.invalidUrl);
    }
    // 纯拼接型：模板结果就是直链，不花一次请求。
    if (path == null) return uri.toString();

    String body;
    try {
      body = await get(uri, requestHeaders).timeout(timeout);
    } on TimeoutException {
      throw SourceRuleError(
        '规则源超时（${timeout.inMilliseconds}ms）',
        kind: RuleErrorKind.network,
      );
    } on SocketException {
      throw const SourceRuleError('规则源连不上', kind: RuleErrorKind.network);
    } on HttpException {
      throw const SourceRuleError('规则源连接中断', kind: RuleErrorKind.network);
    }

    Object? root;
    try {
      root = jsonDecode(body);
    } on FormatException {
      throw const SourceRuleError('规则源响应不是 JSON', kind: RuleErrorKind.parse);
    }

    var node = pick(root, path!);
    if (pickMaxBy != null) node = pickMaxItem(node, pickMaxBy!);
    final url = _urlOf(node, urlField);
    if (url == null || url.isEmpty) {
      throw SourceRuleError('规则没取到地址：$path', kind: RuleErrorKind.parse);
    }
    if (!url.startsWith('http')) {
      throw const SourceRuleError(
        '规则给出的不是 http 地址',
        kind: RuleErrorKind.invalidUrl,
      );
    }
    return url;
  }

  static String? _urlOf(Object? node, String? field) {
    if (node is String) return node.trim();
    if (node is Map) {
      final v = node[field ?? 'url'];
      if (v is String) return v.trim();
    }
    return null;
  }
}

/// 解析结果：能用的规则 + 被跳过的原因（照原样打进日志，不静默吞）。
class SourceRuleSet {
  const SourceRuleSet(
    this.rules,
    this.errors, {
    this.version = 0,
    this.remote = false,
    this.hosts = const <String>[],
  });

  final List<SourceRule> rules;
  final List<String> errors;

  /// 规则文件版本。远程下发只认「比当前高」的版本 —— 这一条同时是回滚机制：
  /// 远程内容坏了，删掉它（或发一份更低版本的旧文件）就回到上一份。
  final int version;

  /// 这份规则来自远程（含本地缓存），不是随包资产。
  final bool remote;

  /// 允许被远程规则指向的 host。**只从内置资产读**，远程文件改不动它。
  final List<String> hosts;

  static const empty = SourceRuleSet(<SourceRule>[], <String>[]);
}

/// 解析规则文件。接受 `{"rules": [...]}`，也接受裸数组。
SourceRuleSet parseSourceRuleSet(String body) {
  Object? root;
  try {
    root = jsonDecode(body);
  } on FormatException catch (e) {
    return SourceRuleSet(<SourceRule>[], <String>['规则文件不是 JSON：${e.message}']);
  }

  final meta = root is Map ? root : const <String, Object?>{};
  final rawRules = meta['rules'];
  if (rawRules is! List) {
    return const SourceRuleSet(<SourceRule>[], <String>['规则文件缺少 rules 数组']);
  }
  final versionRaw = meta['version'];
  final version = versionRaw is num
      ? versionRaw.toInt()
      : int.tryParse('${versionRaw ?? ''}') ?? 0;
  final hosts = <String>[];
  final rawHosts = meta['hosts'];
  if (rawHosts is List) {
    for (final h in rawHosts) {
      if (h is String && h.trim().isNotEmpty) {
        hosts.add(h.trim().toLowerCase());
      }
    }
  }

  final rules = <SourceRule>[];
  final errors = <String>[];
  for (var i = 0; i < rawRules.length; i++) {
    final rule = SourceRule.tryParse(rawRules[i]);
    if (rule == null) {
      errors.add('第 ${i + 1} 条规则字段不全或正则非法，已跳过');
      continue;
    }
    if (rules.any((r) => r.id == rule.id)) {
      errors.add('规则 id 重复：${rule.id}，已跳过');
      continue;
    }
    rules.add(rule);
  }
  return SourceRuleSet(rules, errors, version: version, hosts: hosts);
}

/// 远程规则能不能被采用 —— 返回拒绝原因，null 表示通过。
///
/// 白名单只从内置资产读。远程文件能改自己的 rules，但改不动「哪些域名算
/// 自己人」，否则「远程可改」就等于「远程可把 App 引到任意域名上拉音频」。
String? ruleHostProblem(SourceRuleSet candidate, List<String> allow) {
  if (allow.isEmpty) {
    return '内置规则没有声明 hosts 白名单，远程规则一律不采用';
  }
  for (final r in candidate.rules) {
    final host = Uri.tryParse(r.buildUrl('0'))?.host.toLowerCase() ?? '';
    if (host.isEmpty) return '规则 ${r.id} 拼不出带 host 的地址';
    if (!allow.contains(host)) return '规则 ${r.id} 指向白名单外的 $host';
  }
  return null;
}

/// 从资产里读规则。资产没打进去就返回空集合 —— 缺规则文件不该拦住启动。
Future<SourceRuleSet> _loadAssetRuleSet(
  AssetBundle? bundle,
  String assetKey,
) async {
  try {
    final body = await (bundle ?? rootBundle).loadString(assetKey);
    return parseSourceRuleSet(body);
  } catch (_) {
    return SourceRuleSet.empty;
  }
}

/// 上一次校验通过的远程规则（原样 JSON）。放本地是为了冷启动不走网络也能
/// 用上最新规则 —— 只靠网络的话，地铁里打开 App 就退回半年前的源。
abstract class RuleCacheStore {
  Future<String?> read();
  Future<void> write(String body);
}

class PrefsRuleCache implements RuleCacheStore {
  const PrefsRuleCache();

  static const String key = 'src.rules.remote';

  @override
  Future<String?> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String body) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, body);
    } catch (_) {
      // 写不进去只是下次多重下一遍，不该影响这次启动。
    }
  }
}

/// 远程规则地址。构建期注入，默认空 = 不启用：
/// `flutter build apk --dart-define=SRC_RULES_URL=https://…/rules.json`
const String kSourceRuleRemoteUrl = String.fromEnvironment('SRC_RULES_URL');

/// 用裸 HttpClient 拉一次远程规则文件（只是取字符串，不解析）。
Future<String> fetchRuleFile(
  String url, {
  HttpClient? client,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme) {
    throw FormatException('远程规则地址不合法：$url');
  }
  final own = client == null;
  final c =
      client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 5));
  try {
    final req = await c.getUrl(uri).timeout(timeout);
    final resp = await req.close().timeout(timeout);
    final body = await resp.transform(utf8.decoder).join().timeout(timeout);
    if (resp.statusCode != 200) {
      throw HttpException('远程规则 HTTP ${resp.statusCode}', uri: uri);
    }
    return body;
  } finally {
    if (own) c.close(force: true);
  }
}

/// 读规则：内置资产打底，再叠一次「版本更高的远程规则」。
///
/// 三道闸，缺一不可：
/// 1. 版本号必须严格高于当前（`version`）—— 不认降级，也就不存在「远程被
///    塞一份旧文件把链路删光」；要回滚，把远程文件改回高版本或删掉即可。
/// 2. 每条远程规则的地址 host 必须在内置 `hosts` 白名单里（[ruleHostProblem]）。
/// 3. 任何一步解析/拉取失败都保持当前规则原样 —— 远程是增量，不是依赖。
Future<SourceRuleSet> loadSourceRules({
  AssetBundle? bundle,
  String assetKey = kSourceRuleAsset,
  Future<String> Function()? fetchRemote,
  RuleCacheStore? cache,
}) async {
  final builtin = await _loadAssetRuleSet(bundle, assetKey);
  if (fetchRemote == null && cache == null) return builtin;

  final allow = builtin.hosts;
  var current = builtin;
  final notes = <String>[...builtin.errors];

  SourceRuleSet adopt(SourceRuleSet parsed) => SourceRuleSet(
    parsed.rules,
    <String>[...notes, ...parsed.errors],
    version: parsed.version,
    remote: true,
    hosts: allow,
  );

  // 1) 先用上次校验通过的那份（离线也有最新规则）。
  if (cache != null) {
    final body = await cache.read();
    if (body != null && body.isNotEmpty) {
      final parsed = parseSourceRuleSet(body);
      final problem = ruleHostProblem(parsed, allow);
      if (problem != null) {
        notes.add('缓存规则被拒：$problem');
      } else if (parsed.version <= current.version) {
        notes.add('缓存规则版本不比内置高（${parsed.version} ≤ ${current.version}），用内置');
      } else {
        current = adopt(parsed);
      }
    }
  }

  // 2) 再拉一次新的。拉不到就保持现状。
  if (fetchRemote != null) {
    try {
      final body = await fetchRemote();
      final parsed = parseSourceRuleSet(body);
      final problem = ruleHostProblem(parsed, allow);
      if (problem != null) {
        notes.add('远程规则被拒：$problem');
      } else if (parsed.version <= current.version) {
        notes.add('远程规则版本不比当前高（${parsed.version} ≤ ${current.version}），忽略');
      } else {
        current = adopt(parsed);
        await cache?.write(body);
      }
    } catch (e) {
      notes.add('远程规则拉取失败：$e');
    }
  }

  if (identical(current, builtin)) {
    return SourceRuleSet(builtin.rules, notes, version: builtin.version);
  }
  return current;
}
