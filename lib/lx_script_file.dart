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

/// 只认这几个后缀。txt 放进来是因为有人把脚本存成 .txt 再从聊天里翻出来。
const List<String> kLxScriptExtensions = <String>['js', 'mjs', 'txt'];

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

/// 把一批文件并进脚本表。纯函数：不碰文件系统、不碰 UI、不抛异常。
///
/// 规则和手工导入完全一致 —— 身份是 [LxScript.id]（名字 + 作者），同一条脚本
/// 再导一次是升级不是重复；[LxScriptStore.upsert] 会保留原来的开关状态。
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

    for (final file in files) {
      final name = file.fileName;
      final dot = name.lastIndexOf('.');
      final fallbackName = dot > 0 ? name.substring(0, dot) : name;
      if (!acceptsName(name)) {
        skipped.add(LxImportSkip(name, '不是脚本文件（只认 .js / .mjs / .txt）'));
        continue;
      }
      final bytes = file.bytes;
      if (bytes.isEmpty) {
        skipped.add(LxImportSkip(name, '空文件，或者读不出来'));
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
        continue;
      }
      // 有的脚本注释是 GBK 的，坏字节只影响那段说明文字，正文照旧能解析。
      final script = LxScript.parse(
        utf8.decode(bytes, allowMalformed: true),
        fallbackName: fallbackName,
      );
      if (script == null) {
        skipped.add(LxImportSkip(name, '没找到 @name 注释，不像是 LX 脚本'));
        continue;
      }
      final existed = table.any((s) => s.id == script.id);
      table = LxScriptStore.upsert(table, script);
      final bucket = existed ? updated : added;
      if (!bucket.contains(script.name)) bucket.add(script.name);
    }

    return LxImportResult(
      scripts: List<LxScript>.unmodifiable(table),
      added: List<String>.unmodifiable(added),
      updated: List<String>.unmodifiable(updated),
      skipped: List<LxImportSkip>.unmodifiable(skipped),
      total: files.length,
    );
  }

  static String _kb(int bytes) => '${(bytes / 1024).round()} KB';
}
