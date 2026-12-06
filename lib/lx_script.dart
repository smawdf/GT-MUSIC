import 'dart:convert';

import 'package:crypto/crypto.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 一条 LX 音源脚本（洛雪社区格式）。
///
/// 为什么要有这个文件：GT 的音源链路分两类 —— 签名型（酷我 MD5、B 站 WBI、
/// 回声 token）必须跑在进程里，已经写成 Dart；另一类是「一个接口换个直链」，
/// 但接口在变、参数在变，跟着改就是一直发版。洛雪生态把这一类做成了脚本：
/// 同一份脚本在桌面版洛雪、手机版 LX-N 里都能跑，靠的是一层固定的契约
/// （globalThis.lx，见 assets/lx/lx-preload.js）。
///
/// 这里只负责**元数据**：脚本头部那段块注释里写着名字、版本、作者、主页，
/// 界面要靠它列表格、落盘要靠它算 id。真正执行在 lx_sandbox.dart。
///
/// 头部格式（社区通行的写法，注释符与缩进都不固定）：
///     /*!
///      * @name 某源
///      * @description 支持 kg/wy
///      * @version 1.2.0
///      * @author somebody
///      * @repository https://github.com/...
///      */
/// ─────────────────────────────────────────────────────────────────────────────

/// 脚本契约里取直链的动作名（与 preload 的 supportActions 一致）。
const String kLxActionMusicUrl = 'musicUrl';

final class LxScript {
  const LxScript({
    required this.id,
    required this.name,
    required this.raw,
    this.description = '',
    this.version = '',
    this.author = '',
    this.homepage = '',
    this.enabled = true,
    this.sourceUrl = '',
  });

  /// 落盘身份。**不能**用脚本内容的 md5：用户改一行注释就会变成另一条脚本，
  /// 原来的启用状态、排序、已解析记录全部对不上。用「名字 + 作者」算，
  /// 脚本升级（版本号变了）仍然是同一条。
  final String id;

  final String name;
  final String description;
  final String version;
  final String author;
  final String homepage;

  /// 脚本源码原文。执行前不做任何裁剪 —— 报错行号要能和用户手里那份对上。
  final String raw;

  final bool enabled;

  /// 脚本来源直链（从链接导入、或按来源链接检查更新时写入）。为空说明是
  /// 本地粘贴/文件导入的脚本，序列化时也不会多占一个字段。
  final String sourceUrl;

  static final RegExp _tagPattern = RegExp(
    r'@([A-Za-z][A-Za-z0-9_]*)[ \t]+([^\r\n]*)',
  );

  /// 是不是 HTML 页面（而不是脚本直链）。只看开头 512 字符的小写副本。
  static bool looksLikeHtml(String raw) {
    final trimmed = raw.trimLeft();
    final head = trimmed
        .substring(0, trimmed.length > 512 ? 512 : trimmed.length)
        .toLowerCase();
    return head.contains('<!doctype html') ||
        head.contains('<html') ||
        head.contains('<head') ||
        head.contains('<body');
  }

  /// 没有 `@name` 头注释时，用「LX 运行时绑定 + 契约标记」双重条件识别
  /// 无头（headerless）LX 脚本。只靠其中一条会把普通 JS 或 README 误收进来。
  static bool looksLikeLxScript(String raw) {
    if (raw.trim().isEmpty || looksLikeHtml(raw)) return false;
    final binding = raw.contains('globalThis.lx') ||
        raw.contains('window.lx') ||
        raw.contains('self.lx') ||
        RegExp(r'\blx\.(EVENT_NAMES|on|send|request)\b').hasMatch(raw);
    if (!binding) return false;
    return raw.contains('EVENT_NAMES') ||
        raw.contains('inited') ||
        raw.contains('musicUrl');
  }

  /// 从直链里取一个可读的兜底名字：host + 最后 1~2 段路径，不带 query
  /// （`?key=...` 是密钥，绝不能进名字或报错列表）。
  static String nameFromUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) return '自定义 LX 音源';
    final host = uri.host;
    var segments = uri.pathSegments
        .where((s) => s.isNotEmpty)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isEmpty) return host;
    final last = _stripScriptExtension(segments.last);
    if (_looksDescriptive(last)) return last;
    segments = [...segments.sublist(0, segments.length - 1), last];
    final tail = segments.length > 2
        ? segments.sublist(segments.length - 2)
        : segments;
    return '$host · ${tail.join('/')}';
  }

  static String _stripScriptExtension(String s) {
    for (final ext in const <String>['.js', '.mjs', '.txt']) {
      if (s.toLowerCase().endsWith(ext)) {
        return s.substring(0, s.length - ext.length);
      }
    }
    return s;
  }

  static bool _looksDescriptive(String s) {
    if (s.length < 8) return false;
    final lower = s.toLowerCase();
    if (lower == 'lx' || lower == 'index' || lower == 'main') return false;
    return lower.contains('lx') ||
        lower.contains('music') ||
        lower.contains('source') ||
        lower.contains('音源');
  }

  static String? _stringConstant(String raw, List<String> names) {
    final head = raw.length > 8192 ? raw.substring(0, 8192) : raw;
    for (final name in names) {
      final re = RegExp(
        "(?:const|let|var)\\s+$name\\s*=\\s*(['\"])(.*?)\\1",
        dotAll: true,
      );
      final match = re.firstMatch(head);
      if (match != null) {
        final value = match.group(2)!.trim();
        if (value.isNotEmpty) return value;
      }
    }
    return null;
  }

  /// 从源码里读头部注解；没有 `@name` 时再尝试无头脚本的元数据推断。
  /// 普通 JS / HTML 依旧返回 null，挡在导入那一步，而不是执行到一半才炸。
  static LxScript? parse(
    String raw, {
    String? fallbackName,
    String sourceUrl = '',
  }) {
    final header = readHeader(raw);
    String? name = (header['name'] ?? '').trim();
    var author = (header['author'] ?? '').trim();
    final homepage =
        (header['repository'] ?? header['homepage'] ?? header['home'] ?? '')
            .trim();
    String version = (header['version'] ?? '').trim();
    String description = (header['description'] ?? '').trim();
    final source = sourceUrl.trim();

    if (name.isEmpty) {
      if (!looksLikeLxScript(raw)) return null;
      final head = raw.length > 8192 ? raw.substring(0, 8192) : raw;
      name = _stringConstant(raw, const <String>[
            'SCRIPT_NAME',
            'SCRIPT_BRAND',
            'SOURCE_NAME',
            'API_NAME',
          ]) ??
          fallbackName?.trim() ??
          '';
      if (name.isEmpty && source.isNotEmpty) name = nameFromUrl(source);
      if (name.isEmpty) name = _hostFromApiUrl(head) ?? '';
      if (name.isEmpty) name = '自定义 LX 音源';
      if (version.isEmpty) {
        for (final key in const <String>[
          'SCRIPT_VER',
          'SCRIPT_VERSION',
          'API_VERSION',
          'VERSION',
        ]) {
          final candidate = _stringConstant(raw, <String>[key]) ?? '';
          if (RegExp(r'^v?\d[\w.\-+]{0,23}$').hasMatch(candidate)) {
            version = candidate;
            break;
          }
        }
      }
      if (author.isEmpty) {
        for (final key in const <String>['SCRIPT_AUTHOR', 'AUTHOR']) {
          final candidate = _stringConstant(raw, <String>[key]);
          if (candidate != null) {
            author = candidate;
            break;
          }
        }
      }
    }

    return LxScript(
      id: idOf(name: name, author: author),
      name: name,
      description: description,
      version: version,
      author: author,
      homepage: homepage,
      raw: raw,
      sourceUrl: source,
    );
  }

  static String? _hostFromApiUrl(String head) {
    final m = RegExp(
      r"""(?:const|let|var)\s+API_URL\s*=\s*(['"])(.*?)\1""",
      dotAll: true,
    ).firstMatch(head);
    if (m == null) return null;
    final uri = Uri.tryParse(m.group(2)!);
    return (uri != null && uri.host.isNotEmpty) ? uri.host : null;
  }

  /// 稳定的落盘 id：名字 + 作者。
  static String idOf({required String name, String author = ''}) {
    return md5
        .convert(utf8.encode('${name.trim()}|${author.trim()}'))
        .toString();
  }

  /// 解析头部注解块。只认**第一段**块注释，且必须出现在前 4KB ——
  /// 社区脚本偶有把版权注释放在最前面的，多找几段容易把正文里的 jsdoc
  /// 当成元数据。
  static Map<String, String> readHeader(String raw) {
    final head = raw.length > 4096 ? raw.substring(0, 4096) : raw;
    final close = head.indexOf('*/');
    if (close < 0) return const <String, String>{};
    final open = head.lastIndexOf('/*', close);
    if (open < 0) return const <String, String>{};
    final body = head.substring(open + 2, close);
    final out = <String, String>{};
    for (final m in _tagPattern.allMatches(body)) {
      final key = m.group(1)!.toLowerCase();
      var value = m.group(2)!.trim();
      // 行尾常带注释符残渣。
      if (value.endsWith('*')) {
        value = value.substring(0, value.length - 1).trim();
      }
      out.putIfAbsent(key, () => value);
    }
    return out;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'description': description,
    'version': version,
    'author': author,
    'homepage': homepage,
    'raw': raw,
    'enabled': enabled,
    if (sourceUrl.isNotEmpty) 'sourceUrl': sourceUrl,
  };

  /// 读旧数据要宽松：缺字段给默认值，id 缺失就按名字重算。
  factory LxScript.fromJson(Map<String, Object?> json) {
    final name = (json['name'] ?? '').toString();
    final author = (json['author'] ?? '').toString();
    return LxScript(
      id: (json['id'] ?? idOf(name: name, author: author)).toString(),
      name: name,
      description: (json['description'] ?? '').toString(),
      version: (json['version'] ?? '').toString(),
      author: author,
      homepage: (json['homepage'] ?? '').toString(),
      raw: (json['raw'] ?? '').toString(),
      enabled: json['enabled'] as bool? ?? true,
      sourceUrl: (json['sourceUrl'] ?? '').toString(),
    );
  }

  LxScript copyWith({bool? enabled, String? raw, String? sourceUrl}) {
    return LxScript(
      id: id,
      name: name,
      description: description,
      version: version,
      author: author,
      homepage: homepage,
      raw: raw ?? this.raw,
      enabled: enabled ?? this.enabled,
      sourceUrl: sourceUrl ?? this.sourceUrl,
    );
  }

  /// [candidate] 是否可视为当前脚本的合法升级版本。
  ///
  /// 同 id 直接放行；兼容无头（headerless）脚本升级：旧脚本缺 `@author`（author 为空）
  /// 而新版本补齐了 `@author` 且同名时允许升级。反方向（已有作者变成另一作者或空作者）
  /// 一律拒绝，防止无关脚本冒充覆盖。
  bool canUpdateTo(LxScript candidate) {
    if (candidate.id == id) return true;
    return author.trim().isEmpty &&
        candidate.author.trim().isNotEmpty &&
        candidate.name.trim() == name.trim();
  }

  /// 规范化后的版本展示文案：避免原本带 `v` 前缀的版本拼成 `vv1.5.6`。
  String get versionLabel {
    final v = version.trim();
    if (v.isEmpty) return '';
    return (v.startsWith('v') || v.startsWith('V')) ? v : 'v$v';
  }

  /// 比较两个语义化版本号（如 `1.5.7` vs `v1.5.6`）。
  /// 返回正数表示 [a] 更新、负数表示 [a] 更旧、0 表示相同；任一侧无法解析返回 null。
  static int? compareVersion(String a, String b) {
    final pa = _parseNumericVersion(a);
    final pb = _parseNumericVersion(b);
    if (pa == null || pb == null) return null;
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  static List<int>? _parseNumericVersion(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1).trim();
    }
    final match = RegExp(r'^(\d+(?:\.\d+)*)').firstMatch(s);
    if (match == null) return null;
    final parts = match.group(1)!.split('.');
    final nums = <int>[];
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null) return null;
      nums.add(n);
    }
    return nums;
  }

  /// 列表里的第二行：作者 · 版本，缺哪个就少念哪个。
  String get subtitle {
    final parts = <String>[
      if (author.isNotEmpty) author,
      if (versionLabel.isNotEmpty) versionLabel,
    ];
    return parts.join(' · ');
  }
}
