import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'lx_script.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// LX 脚本的落盘与增删。
///
/// 存 SharedPreferences 而不是分包存放：脚本是纯文本、数量在个位数到几十条，
/// 一个 JSON 数组足够；而且它天然跟着设置备份走（见
/// lib/core/settings_backup.dart 的白名单，键名已在其中）。
///
/// 编解码抽成纯函数（encode / decode / upsert），是为了让「坏数据不炸」
/// 这件事能被单测钉住：用户从论坛抄来的脚本会带 BOM、会被聊天软件插入
/// 不可见字符、旧版本的字段会缺。
/// ─────────────────────────────────────────────────────────────────────────────

const String kLxScriptsKey = 'set.lxScripts';

final class LxScriptStore {
  const LxScriptStore._();

  /// 读全部脚本。任何解析失败都当成空列表，绝不让设置页因为一条坏数据打不开。
  static Future<List<LxScript>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return decode(prefs.getString(kLxScriptsKey));
  }

  static Future<void> save(List<LxScript> scripts) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kLxScriptsKey, encode(scripts));
  }

  static String encode(List<LxScript> scripts) {
    return jsonEncode(<Object?>[for (final s in scripts) s.toJson()]);
  }

  /// 读回列表。单条坏掉只丢这一条，其余照读。
  static List<LxScript> decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const <LxScript>[];
    Object? parsed;
    try {
      parsed = jsonDecode(raw);
    } on FormatException {
      return const <LxScript>[];
    }
    if (parsed is! List) return const <LxScript>[];
    final out = <LxScript>[];
    for (final item in parsed) {
      if (item is! Map) continue;
      try {
        final script = LxScript.fromJson(Map<String, Object?>.from(item));
        if (script.name.isEmpty || script.raw.isEmpty) continue;
        if (out.any((e) => e.id == script.id)) continue;
        out.add(script);
      } on Object {
        continue;
      }
    }
    return List<LxScript>.unmodifiable(out);
  }

  /// 导入或更新一条脚本：同 id 覆盖（保留原来的启用状态），否则追加。
  ///
  /// 保留启用状态的理由：用户升级脚本（同一个名字 + 作者）时不该被顺手关掉。
  static List<LxScript> upsert(List<LxScript> list, LxScript script) {
    final index = list.indexWhere((e) => e.id == script.id);
    if (index < 0) {
      return List<LxScript>.unmodifiable(<LxScript>[...list, script]);
    }
    final old = list[index];
    final next = <LxScript>[...list];
    next[index] = script.copyWith(
      enabled: old.enabled,
      sourceUrl: script.sourceUrl.isEmpty && old.sourceUrl.isNotEmpty
          ? old.sourceUrl
          : script.sourceUrl,
    );
    return List<LxScript>.unmodifiable(next);
  }

  /// 原位替换一条脚本（供更新升级时兼容 oldId -> newId 迁移，例如无头脚本补齐 @author）。
  ///
  /// 保留旧条目的启用状态与（新条目为空时的）sourceUrl，保持列表顺序，
  /// 并去除其它位置可能已存在的同 `script.id` 条目，避免列表出现重复 id。
  static List<LxScript> replace(
    List<LxScript> list,
    String oldId,
    LxScript script,
  ) {
    if (oldId == script.id) return upsert(list, script);
    final oldIndex = list.indexWhere((e) => e.id == oldId);
    if (oldIndex < 0) return upsert(list, script);
    final old = list[oldIndex];
    final replacement = script.copyWith(
      enabled: old.enabled,
      sourceUrl: script.sourceUrl.isEmpty && old.sourceUrl.isNotEmpty
          ? old.sourceUrl
          : script.sourceUrl,
    );
    return List<LxScript>.unmodifiable(<LxScript>[
      for (var i = 0; i < list.length; i++)
        if (i == oldIndex)
          replacement
        else if (list[i].id != script.id)
          list[i],
    ]);
  }

  static List<LxScript> remove(List<LxScript> list, String id) {
    return List<LxScript>.unmodifiable(list.where((e) => e.id != id));
  }

  static List<LxScript> setEnabled(
    List<LxScript> list,
    String id,
    bool enabled,
  ) {
    return List<LxScript>.unmodifiable(<LxScript>[
      for (final s in list) s.id == id ? s.copyWith(enabled: enabled) : s,
    ]);
  }
}
