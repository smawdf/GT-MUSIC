import 'dart:collection';

import 'package:lpinyin/lpinyin.dart';

/// 一条中文压成两串小写拼音键：全拼 + 首字母。
///
/// 只在真正用到时才算，算过就缓存 —— 书库几十本书，首屏搜索不会因此卡顿。
class _PinyinKey {
  _PinyinKey(String text)
    : full = PinyinHelper.getPinyin(text, separator: '').toLowerCase(),
      initials = PinyinHelper.getShortPinyin(text).toLowerCase();

  final String full;
  final String initials;

  bool matches(String needle) =>
      full.contains(needle) || initials.contains(needle);
}

/// 拼音键缓存上限：书库再大也不让这里无限增长。
const int _maxEntries = 600;

/// LinkedHashMap 保留插入顺序：命中时挪到末尾，淘汰时删最久没用的一条。
final LinkedHashMap<String, _PinyinKey> _cache =
    LinkedHashMap<String, _PinyinKey>();

/// 中文原文 / 全拼 / 首字母三路匹配。
///
/// 《三侠剑》能被「三侠」「sanxia」「SAN」「sxj」同时命中；空格会被忽略，
/// 所以「san xia」也等于「sanxia」。空关键词视为匹配（列表不过滤）。
bool matchesQuery(String text, String needle) {
  final q = needle.trim().toLowerCase();
  if (q.isEmpty) return true;
  if (text.toLowerCase().contains(q)) return true;
  final dense = q.replaceAll(RegExp(r'\s+'), '');
  if (dense.isEmpty) return false;
  _PinyinKey? key = _cache[text];
  if (key != null) {
    // LRU 命中：remove + re-insert 把它挪到末尾。
    _cache.remove(text);
    _cache[text] = key;
  } else {
    key = _PinyinKey(text);
    _cache[text] = key;
    if (_cache.length > _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }
  return key.matches(dense);
}
