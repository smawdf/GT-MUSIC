import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'lx_script.dart';
import 'lx_script_store.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 随包播下社区音源脚本。
///
/// 为什么要有这一层：LX 脚本是用户在设置页「导入」进来的，纯 SharedPreferences
/// 落盘。但用户手上已经有一份收集好的脚本（D:/kaifa/音乐/tools/sources 那六个，
/// 加上 2026-10-31 的「优质音源」一批），每次装新机都要用剪贴板倒一遍，纯属浪费。
/// 这些文件体积不大（3.8KB–625KB），打进 assets 随包走，首次启动播一次即可。
///
/// 四条边界：
///   1. 每个清单版本只播一次（[kLxSeedDoneKey]，改清单要升版本号）—— 用户删掉
///      某条脚本是他的决定，不该在下次启动又长回来；
///   2. 按 [LxScript.id]（名字 + 作者）去重，没见过的才追加到尾部，不动顺序；
///   3. 同 id 但正文变了的（内置脚本发了新版），换掉正文、沿用用户的启用状态 ——
///      老用户才能收到升级；内容一样就一个字都不碰，省一次写盘；
///   4. 单个资产读失败只跳过它，绝不让启动流程炸掉。
/// ─────────────────────────────────────────────────────────────────────────────

/// 随包脚本所在目录（pubspec.yaml 的 assets 里单独声明了子目录）。
const String kLxBundledScriptsDir = 'assets/lx/scripts';

/// 随包的十二个脚本，顺序即列表里的初始顺序。
///
/// 名字与作者由脚本头部注释决定（见 [LxScript.parse]），这里只列文件名。
const List<String> kLxBundledScriptFiles = <String>[
  'changqing-svip.js',
  'fish-music.js',
  'ikun-music-source.js',
  'lx-music-source-paid.js',
  'molan-aggregate.js',
  'nianxin.js',
  // 2026-10-31「优质音源」那批：墨澜升到 2.3.5（同 id 覆盖），另六条是新增。
  'kulao-svip-v3.js',
  'huibi-aggregate.js',
  'anni-exclusive-v5.js',
  'helloworld-v1.js',
  'dujia-v7.js',
  'hywmusic-public-v1.js',
];

/// 播种完成标记。改脚本清单要升版本号，否则老用户看不到新加的那几条。
/// v1 = 最初六条；v2 = 加上 2026-10-31「优质音源」那批（含墨澜 2.3.5 升级）。
const String kLxSeedDoneKey = 'lx.seed.v2';

final class LxSeed {
  const LxSeed._();

  /// 把 [bundled] 并进 [current]。纯函数，方便单测钉住
  /// 「新 id 追加、同 id 换正文、内容没变不动、顺序不变」四条。
  static List<LxScript> merge(List<LxScript> current, List<LxScript> bundled) {
    final index = <String, int>{
      for (var i = 0; i < current.length; i++) current[i].id: i,
    };
    final out = <LxScript>[...current];
    var changed = false;
    for (final s in bundled) {
      final at = index[s.id];
      if (at == null) {
        index[s.id] = out.length;
        out.add(s);
        changed = true;
        continue;
      }
      final old = out[at];
      if (old.raw == s.raw) continue;
      // 内置脚本发了新版：正文换成新的，但用户关掉的开关不该被强行打开。
      out[at] = LxScript(
        id: s.id,
        name: s.name,
        description: s.description,
        version: s.version,
        author: s.author,
        homepage: s.homepage,
        raw: s.raw,
        enabled: old.enabled,
      );
      changed = true;
    }
    return changed ? List<LxScript>.unmodifiable(out) : current;
  }

  /// 读 assets 里的脚本。解析不出名字（头部没有 @name）的直接丢掉。
  static Future<List<LxScript>> readBundled({AssetBundle? bundle}) async {
    final b = bundle ?? rootBundle;
    final out = <LxScript>[];
    for (final file in kLxBundledScriptFiles) {
      try {
        final raw = await b.loadString('$kLxBundledScriptsDir/$file');
        final script = LxScript.parse(raw);
        if (script != null) out.add(script);
      } on Object {
        // 少一个资产不该影响启动；设置页里本来就允许手动导入。
        continue;
      }
    }
    return out;
  }

  /// 首次启动播一次，返回是否真的写盘了。
  static Future<bool> seedIfNeeded({
    SharedPreferences? prefs,
    AssetBundle? bundle,
  }) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    if (p.getBool(kLxSeedDoneKey) == true) return false;
    final bundled = await readBundled(bundle: bundle);
    final current = await LxScriptStore.load();
    final next = merge(current, bundled);
    final changed = !identical(next, current);
    if (changed) await LxScriptStore.save(next);
    await p.setBool(kLxSeedDoneKey, true);
    return changed;
  }
}
