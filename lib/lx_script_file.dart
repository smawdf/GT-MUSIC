import 'dart:convert';

import 'lx_script.dart';
import 'lx_script_store.dart';

/// 单条脚本的体积上限。
///
/// 社区里的正常脚本是几十 KB 的可读代码（这里手上那六条 3.8 ~ 130 KB）；六百多 KB
/// 那种是 obfuscator 打包出来的，在 QuickJS 里解字符串数组时会把进程整个弄死
/// —— 实测 fish_music 1.9.0：发完 init / request 之后进程直接消失，Dart 侧接不住，
/// 应用跟着闪退。所以这里按体积先挡一道，而不是「导进来试跑一下看看」：
/// 试跑本身就是那次崩溃。
const int kLxScriptMaxBytes = 512 * 1024;

/// JSON 音源合集包的格式标识与版本。
const String kLxBundleFormat = 'gt_listen.lx_bundle';
const int kLxBundleVersion = 1;

/// 合集包本身的上限：允许装下十几条接近单条上限的脚本，再大就先问用户而不是
/// 一口气把整个聊天文件读进内存。
const int kLxBundleMaxBytes = 8 * 1024 * 1024;

/// 只认这几个后缀。txt 放进来是因为有人把脚本存成 .txt 再从聊天里翻出来；
/// json 是应用自己导出的多脚本合集包。
const List<String> kLxScriptExtensions = <String>['js', 'mjs', 'txt', 'json'];

/// 从文件选择器读回来的一个文件：文件名 + 原始字节。
///
/// 不放路径：Android 的 SAF 给出的往往是缓存副本，读完就没意义了，能带走的
/// 只有名字和内容。
final class LxScannedFile {
  const LxScannedFile(this.fileName, this.bytes);

  final String fileName;
  final List<int> bytes;
}

/// 一条被跳过的文件，以及为什么。
final class LxImportSkip {
  const LxImportSkip(this.fileName, this.reason);

  final String fileName;
  final String reason;
}

/// 一次导入的结果。scripts 是「并完之后」的整张表，直接交给 state。
final class LxImportResult {
  const LxImportResult({
    required this.scripts,
    required this.added,
    required this.updated,
    required this.skipped,
    required this.total,
  });

  final List<LxScript> scripts;

  /// 新进来的脚本名（同一批里同名的只记一次）。
  final List<String> added;

  /// 已经存在、被新内容覆盖的脚本名。
  final List<String> updated;

  final List<LxImportSkip> skipped;

  /// 这次给了几个文件。
  final int total;

  int get changed => added.length + updated.length;
}

/// 多条 LX 音源脚本的可分享合集包。
final class LxScriptBundle {
  const LxScriptBundle._();

  static String encode(List<LxScript> scripts, {DateTime? exportedAt}) {
    final stamp = (exportedAt ?? DateTime.now()).toUtc().toIso8601String();
    final obj = <String, Object?>{
      'format': kLxBundleFormat,
      'version': kLxBundleVersion,
      'exportedAt': stamp,
      'scripts': [
        for (final s in scripts)
          <String, Object?>{
            'name': s.name,
            'author': s.author,
            'version': s.version,
            'description': s.description,
            'homepage': s.homepage,
            if (s.sourceUrl.isNotEmpty) 'sourceUrl': s.sourceUrl,
            'raw': s.raw,
          },
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(obj);
  }

  static String suggestedBundleFileName(List<LxScript> scripts) {
    if (scripts.length == 1) {
      return '${_safeFileNamePart(scripts.single.name)}.gtlx.json';
    }
    return 'GT音乐音源包_${scripts.length}条.json';
  }

  static String suggestedScriptFileName(
    LxScript script, {
    Set<String>? used,
  }) {
    final base = '${_safeFileNamePart(script.name)}.js';
    if (used == null) return base;
    final usedLower = used.map((e) => e.toLowerCase()).toSet();
    if (usedLower.add(base.toLowerCase())) {
      used.add(base);
      return base;
    }
    var n = 2;
    while (true) {
      final dot = base.lastIndexOf('.');
      final candidate = dot > 0
          ? '${base.substring(0, dot)}_$n${base.substring(dot)}'
          : '${base}_$n';
      if (usedLower.add(candidate.toLowerCase())) {
        used.add(candidate);
        return candidate;
      }
      n++;
    }
  }

  static String _safeFileNamePart(String raw) {
    final cleaned = raw
        .split('')
        .map((ch) {
          final code = ch.codeUnitAt(0);
          if (code < 0x20 ||
              code == 0x7f ||
              r'/\:*?"<>|'.contains(ch)) {
            return '_';
          }
          return ch;
        })
        .join()
        .trim();
    return cleaned.isEmpty ? '音源' : cleaned;
  }
}

/// 把一批文件并进脚本表。纯函数：不碰文件系统、不碰 UI、不抛异常。
///
/// 规则和手工导入完全一致 —— 身份是 [LxScript.id]（名字 + 作者），同一条脚本
/// 再导一次是升级不是重复；[LxScriptStore.upsert] 会保留原来的开关状态。
/// [total] 的口径是「实际处理的脚本条目数」：普通文件一条算一条，合集包按
/// 其中 unpack 出来的条目数算（解析失败 / 空包本身算一条）。
final class LxScriptImport {
  const LxScriptImport._();

  static bool acceptsName(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return false;
    return kLxScriptExtensions.contains(
      fileName.substring(dot + 1).toLowerCase(),
    );
  }

  static LxImportResult run({
    required List<LxScannedFile> files,
    required List<LxScript> existing,
  }) {
    var table = List<LxScript>.of(existing);
    final added = <String>[];
    final updated = <String>[];
    final skipped = <LxImportSkip>[];
    var total = 0;

    void merge(LxScript script) {
      final existed = table.any((s) => s.id == script.id);
      table = LxScriptStore.upsert(table, script);
      final bucket = existed ? updated : added;
      if (!bucket.contains(script.name)) bucket.add(script.name);
    }

    for (final file in files) {
      final name = file.fileName;
      final dot = name.lastIndexOf('.');
      final fallbackName = dot > 0 ? name.substring(0, dot) : name;
      if (!acceptsName(name)) {
        skipped.add(LxImportSkip(name, '不是脚本文件（只认 .js / .mjs / .txt / .json）'));
        total++;
        continue;
      }
      final bytes = file.bytes;
      if (bytes.isEmpty) {
        skipped.add(LxImportSkip(name, '空文件，或者读不出来'));
        total++;
        continue;
      }
      final isBundle =
          dot >= 0 && name.substring(dot + 1).toLowerCase() == 'json';
      if (isBundle) {
        total += _importBundle(file, name, bytes, merge, skipped);
        continue;
      }
      if (bytes.length > kLxScriptMaxBytes) {
        skipped.add(
          LxImportSkip(
            name,
            '体积 ${_kb(bytes.length)}，超过 512 KB 上限：这种多半是混淆打包，'
            '沙箱里跑会把进程弄死（见 kLxScriptMaxBytes 的注释）',
          ),
        );
        total++;
        continue;
      }
      // 有的脚本注释是 GBK 的，坏字节只影响那段说明文字，正文照旧能解析。
      final script = LxScript.parse(
        utf8.decode(bytes, allowMalformed: true),
        fallbackName: fallbackName,
      );
      if (script == null) {
        skipped.add(LxImportSkip(name, '没找到 @name 注释，不像是 LX 脚本'));
        total++;
        continue;
      }
      merge(script);
      total++;
    }

    return LxImportResult(
      scripts: List<LxScript>.unmodifiable(table),
      added: List<String>.unmodifiable(added),
      updated: List<String>.unmodifiable(updated),
      skipped: List<LxImportSkip>.unmodifiable(skipped),
      total: total,
    );
  }

  /// 处理一个 .json 文件，返回它贡献的条目数（每条脚本或一次整体拒收各算一条）。
  static int _importBundle(
    LxScannedFile file,
    String fileName,
    List<int> bytes,
    void Function(LxScript) merge,
    List<LxImportSkip> skipped,
  ) {
    if (bytes.length > kLxBundleMaxBytes) {
      skipped.add(
        LxImportSkip(
          fileName,
          '音源包体积 ${_kb(bytes.length)}，超过 8 MB 上限',
        ),
      );
      return 1;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes, allowMalformed: false));
    } on Object {
      skipped.add(LxImportSkip(fileName, '音源包不是合法的 UTF-8 JSON'));
      return 1;
    }
    if (decoded is! Map ||
        decoded['format'] != kLxBundleFormat ||
        decoded['scripts'] is! List) {
      skipped.add(
        LxImportSkip(
          fileName,
          '不是 GT Music 音源包（.json 仅支持本应用导出的音源合集包）',
        ),
      );
      return 1;
    }
    final items = decoded['scripts'] as List<Object?>;
    if (items.isEmpty) {
      skipped.add(LxImportSkip(fileName, '音源包里没有可导入的脚本'));
      return 1;
    }
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final label = '第 ${i + 1} 条';
      if (item is! Map) {
        skipped.add(
          LxImportSkip('$fileName · $label', '音源包条目格式不对'),
        );
        continue;
      }
      final raw = item['raw'];
      if (raw is! String || raw.trim().isEmpty) {
        skipped.add(
          LxImportSkip('$fileName · $label', '音源包条目缺少脚本正文'),
        );
        continue;
      }
      if (utf8.encode(raw).length > kLxScriptMaxBytes) {
        skipped.add(
          LxImportSkip(
            '$fileName · $label',
            '脚本体积 ${_kb(utf8.encode(raw).length)}，超过 512 KB 上限',
          ),
        );
        continue;
      }
      final itemName = (item['name'] ?? '').toString();
      final itemSourceUrl = (item['sourceUrl'] ?? '').toString();
      LxScript? script;
      try {
        script = LxScript.parse(
          raw,
          fallbackName: itemName.isEmpty ? null : itemName,
          sourceUrl: itemSourceUrl,
        );
      } on Object {
        script = null;
      }
      if (script == null) {
        skipped.add(
          LxImportSkip('$fileName · $label', '音源包条目不像 LX 脚本'),
        );
        continue;
      }
      merge(script);
    }
    return items.length;
  }

  static String _kb(int bytes) => '${(bytes / 1024).round()} KB';
}
