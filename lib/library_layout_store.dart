/// 音乐库首页入口的显隐与顺序（Task 17）。
///
/// 只存 `MusicListKind.name` 字符串：布局是「界面偏好」，与收藏内容
/// （`library.v1`）是两件事，新的枚举项上线时这份数据也不会变成无效项 ——
/// [LibraryEntriesLayout.resolveVisible] 会把没记录过的新项补在末尾。
///
/// 约定：`order` 是**全部**枚举项的顺序（包括隐藏的），`hidden` 是被藏起来的
/// 名字集合。这样「隐藏 → 再显示」能回到原来的位置，而不是每次都掉到末尾。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一份入口布局。不可变：编辑态每次勾选/拖拽都生成新对象后落盘。
@immutable
class LibraryEntriesLayout {
  const LibraryEntriesLayout({
    required this.order,
    required this.hidden,
  });

  /// 全默认：顺序为空（由调用方补全枚举原序）、没有隐藏项。
  static const LibraryEntriesLayout defaults = LibraryEntriesLayout(
    order: <String>[],
    hidden: <String>{},
  );

  /// 完整顺序（含隐藏项）。
  final List<String> order;

  /// 被隐藏的入口名字。
  final Set<String> hidden;

  Map<String, Object?> toJson() => <String, Object?>{
    'order': order.toList(growable: false),
    'hidden': hidden.toList(growable: false),
  };

  factory LibraryEntriesLayout.fromJson(Object? raw) {
    if (raw is! Map) return LibraryEntriesLayout.defaults;
    final map = Map<String, Object?>.from(raw);
    final rawOrder = map['order'];
    final rawHidden = map['hidden'];
    final order = <String>[];
    if (rawOrder is List) {
      for (final item in rawOrder) {
        if (item is String && item.isNotEmpty && !order.contains(item)) {
          order.add(item);
        }
      }
    }
    final hidden = <String>{};
    if (rawHidden is List) {
      for (final item in rawHidden) {
        if (item is String && item.isNotEmpty) hidden.add(item);
      }
    }
    return LibraryEntriesLayout(order: order, hidden: hidden);
  }

  /// 把一串名字按记录顺序排列；没记录过的名字按 [allNames] 原序补在末尾。
  static List<String> orderNames(List<String> order, List<String> allNames) {
    final remaining = <String>[...allNames];
    final out = <String>[];
    for (final name in order) {
      if (remaining.remove(name)) out.add(name);
    }
    out.addAll(remaining);
    return out;
  }

  /// 按记录顺序排列全部条目；没记录过的新枚举项按 [all] 原序补在末尾。
  List<T> resolveAllOrdered<T extends Enum>(List<T> all) {
    final names = [for (final item in all) item.name];
    final byName = <String, T>{for (final item in all) item.name: item};
    return [for (final name in orderNames(order, names)) byName[name]!];
  }

  /// 可见条目：排序后过滤隐藏项。
  ///
  /// 兜底：若全被藏了，仍保留排序后的第一项，不让页面变成一张空表。
  List<T> resolveVisible<T extends Enum>(List<T> all) {
    final ordered = resolveAllOrdered(all);
    if (ordered.isEmpty) return <T>[];
    final visible = ordered.where((item) => !hidden.contains(item.name)).toList();
    if (visible.isEmpty) return <T>[ordered.first];
    return visible;
  }
}

/// 入口布局的本地读写。键固定，坏数据一律退回默认值（界面偏好不该让库页打不开）。
class LibraryLayoutStore {
  LibraryLayoutStore._();

  static const String prefsKey = 'library.entries.layout.v1';

  static Future<LibraryEntriesLayout> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return LibraryEntriesLayout.defaults;
      return LibraryEntriesLayout.fromJson(jsonDecode(raw));
    } catch (_) {
      return LibraryEntriesLayout.defaults;
    }
  }

  static Future<void> save(LibraryEntriesLayout layout) async {
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setString(prefsKey, jsonEncode(layout.toJson()));
    if (!ok) throw StateError('音乐库入口布局保存失败');
  }

  static Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsKey);
  }

  /// 切换某一条的显隐。全部名字由调用方给（一般是 `MusicListKind.values`），
  /// 保证顺序表覆盖全部枚举项。
  ///
  /// 仅剩一条可见时拒绝再隐藏它：返回原对象，调用方据此弹「至少保留一个入口」。
  static LibraryEntriesLayout toggleVisibility(
    LibraryEntriesLayout current,
    String name,
    List<String> allNames,
  ) {
    if (!allNames.contains(name)) return current;
    final ordered = LibraryEntriesLayout.orderNames(current.order, allNames);
    final hidden = Set<String>.from(current.hidden);
    final hiding = !hidden.contains(name);
    if (hiding) {
      final visibleCount = allNames.where((n) => !hidden.contains(n)).length;
      if (visibleCount <= 1) return current;
      hidden.add(name);
    } else {
      hidden.remove(name);
    }
    return LibraryEntriesLayout(order: ordered, hidden: hidden);
  }

  /// 把 [oldIndex] 的条目拖到 [newIndex]。两个下标都是「全部条目」的下标，
  /// 由编辑态的 `ReorderableListView` 给出；越界时原样返回。
  static LibraryEntriesLayout reorder(
    LibraryEntriesLayout current,
    int oldIndex,
    int newIndex,
    List<String> allNames,
  ) {
    final ordered = LibraryEntriesLayout.orderNames(current.order, allNames);
    if (oldIndex < 0 ||
        oldIndex >= ordered.length ||
        newIndex < 0 ||
        newIndex >= ordered.length ||
        oldIndex == newIndex) {
      return LibraryEntriesLayout(order: ordered, hidden: current.hidden);
    }
    final moved = ordered.removeAt(oldIndex);
    ordered.insert(newIndex, moved);
    return LibraryEntriesLayout(order: ordered, hidden: current.hidden);
  }
}
