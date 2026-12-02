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

  static final RegExp _tagPattern = RegExp(
    r'@([A-Za-z][A-Za-z0-9_]*)[ \t]+([^\r\n]*)',
  );

  /// 从源码里读头部注解。读不到 name 就不算一条合法脚本（返回 null）——
  /// 让界面把「粘贴错了」挡在导入那一步，而不是执行到一半才炸。
  static LxScript? parse(String raw) {
    final header = readHeader(raw);
    final name = (header['name'] ?? '').trim();
    if (name.isEmpty) return null;
    final author = (header['author'] ?? '').trim();
    final homepage =
        (header['repository'] ?? header['homepage'] ?? header['home'] ?? '')
            .trim();
    return LxScript(
      id: idOf(name: name, author: author),
      name: name,
      description: (header['description'] ?? '').trim(),
      version: (header['version'] ?? '').trim(),
      author: author,
      homepage: homepage,
      raw: raw,
    );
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
      if (value.endsWith('*'))
        value = value.substring(0, value.length - 1).trim();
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
    );
  }

  LxScript copyWith({bool? enabled, String? raw}) {
    return LxScript(
      id: id,
      name: name,
      description: description,
      version: version,
      author: author,
      homepage: homepage,
      raw: raw ?? this.raw,
      enabled: enabled ?? this.enabled,
    );
  }

  /// 列表里的第二行：作者 · 版本，缺哪个就少念哪个。
  String get subtitle {
    final parts = <String>[
      if (author.isNotEmpty) author,
      if (version.isNotEmpty) 'v$version',
    ];
    return parts.join(' · ');
  }
}
