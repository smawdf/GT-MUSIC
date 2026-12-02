/// 回声（m.mekui.com）的真实栏目树 —— 源站自己的分类，不是本应用编的。
///
/// 数据来源：m.mekui.com 首页 Next.js flight 数据里的 `initialData.cats`
/// （2026-10-23 实测逐字抄录）。12 个顶级栏目的 classid / classname / sonclass
/// 三列都是源站原值，本文件只多做一层「子栏目号 → 顶级栏目名」的索引。
///
/// 能拿到什么、拿不到什么，都在实测里确认过，所以写死在这里：
///
///   · 搜索 `/api/search/ecms` 的每条结果自带 `classid`，但真实值是**子栏目**
///     号（例如 42 是评书辖下的子栏目号），不是顶级栏目号。所以一本书的真实
///     栏目要经过 [nameOf] 反查一次才拿得到。
///   · `classid` 只是回显字段：把它当请求参数传给搜索接口会被忽略（响应里固定
///     回 `"classid":0`，结果一条不变），而 `/api/list/ecms`、`/api/class/ecms`
///     都是 404。也就是「按栏目列书」源站没开放，只有「搜到的书附带它的栏目号」。
///   · 酷我听书（tingshu.kuwo.cn）的搜索响应里没有任何分类字段
///     （albumType 恒 null、contentType 恒 "0"），那边的书一律没有栏目 ——
///     宁可空着，也不拿检索词冒充分类。
library;

class EchoCategories {
  const EchoCategories._();

  /// 顶级栏目号 → (栏目原名, 直属子栏目号)。
  ///
  /// 子栏目号列表来自源站的 `sonclass` 字段（管道分隔的那一串），这里只是把
  /// 它拆成 int 列表；顺序按升序排，值一个没改。
  static const Map<String, ({String name, List<int> children})> tops = {
    '28': (
      name: '有声小说',
      children: [1, 2, 5, 7, 8, 16, 33, 36, 38, 39, 40, 41, 56, 58, 60, 63, 92],
    ),
    '29': (name: '广播剧', children: [10, 12, 51, 54]),
    '30': (
      name: '评书',
      children: [42, 43, 44, 45, 46, 47, 48, 49, 50, 53, 55, 57, 62, 65, 105],
    ),
    '31': (name: '百家讲坛', children: []),
    '34': (name: '养生', children: []),
    '35': (name: '娱乐', children: []),
    '59': (name: '粤语', children: []),
    '66': (
      name: '车载专区',
      children: [67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77],
    ),
    '81': (name: '戏曲', children: [82, 83, 84, 85, 86, 87, 88, 89, 90, 97]),
    '91': (name: '相声小品', children: []),
    '98': (name: '音乐', children: [99]),
    '100': (name: '儿童', children: [101, 102, 103, 104]),
  };

  /// 子栏目号 → 顶级栏目名。首次访问时从 [tops] 展开，之后只读；源站首页
  /// 拉到真实栏目树后由 [install] 整表替换。
  static Map<int, String> _ownerOfChild = _buildOwner();

  /// 运行时装的栏目树（[install] 写入）：顶级号 → 栏目名。空表示还没装。
  static Map<String, String> _runtimeNames = const {};

  /// 运行时装的栏目顺序（按源站返回的 classid 升序）。
  static List<String> _orderedNames = const [];

  /// 用源站首页（m.mekui.com flight 的 `initialData.cats`）拉到的真实栏目树
  /// 覆盖随包的表 —— 源站加栏目、改栏目名都不用重新发版。
  ///
  /// 传空表就等于回退到随包的 [tops]（[resetToBundled] 的语义）。
  static void install(Map<String, ({String name, List<int> children})> tree) {
    final keys = tree.keys.toList(growable: false)
      ..sort((a, b) {
        final ia = int.tryParse(a);
        final ib = int.tryParse(b);
        if (ia == null || ib == null) return a.compareTo(b);
        return ia.compareTo(ib);
      });
    final names = <String, String>{};
    final ordered = <String>[];
    final owner = <int, String>{};
    for (final key in keys) {
      final cat = tree[key]!;
      names[key] = cat.name;
      ordered.add(cat.name);
      for (final child in cat.children) {
        owner.putIfAbsent(child, () => cat.name);
      }
    }
    // 运行时没覆盖到的旧号仍按随包的表认：源站删掉某个栏目，老书不会因此
    // 丢掉分类。
    for (final entry in _buildOwner().entries) {
      owner.putIfAbsent(entry.key, () => entry.value);
    }
    _runtimeNames = Map<String, String>.unmodifiable(names);
    _orderedNames = List<String>.unmodifiable(ordered);
    _ownerOfChild = Map<int, String>.unmodifiable(owner);
  }

  /// 丢掉运行时栏目树，回到随包的表（测试用）。
  static void resetToBundled() {
    _runtimeNames = const {};
    _orderedNames = const [];
    _ownerOfChild = _buildOwner();
  }

  static Map<int, String> _buildOwner() {
    final map = <int, String>{};
    for (final entry in tops.values) {
      for (final child in entry.children) {
        // 一个子栏目号只认第一次出现的父栏目，和源站 sonclass 的实际结构一致。
        map.putIfAbsent(child, () => entry.name);
      }
    }
    return Map<int, String>.unmodifiable(map);
  }

  /// 顶级栏目名，按源站 classid 升序 —— 仅供调试/测试核对，界面上不当作筛选用，
  /// 因为源站没开放「按栏目列书」（见库注释）。
  ///
  /// 装过运行时栏目树（[install]）就回源站的顺序，没装过才用随包的表。
  static List<String> get topNames {
    if (_orderedNames.isNotEmpty) return _orderedNames;
    final entries = tops.entries.toList(growable: false)
      ..sort((a, b) => int.parse(a.key).compareTo(int.parse(b.key)));
    return [for (final e in entries) e.value.name];
  }

  /// 源站栏目号 → 顶级栏目名。传顶级号回顶级名（如 `'30'` → 评书），传子栏目号
  /// 回它所属的顶级名（如 `'42'` → 评书）；两者都不认识（空串、酷我的空分类、
  /// 源站以后新开的栏目）一律回空串 —— 调用方据此选择「不显示分类」。
  static String nameOf(String classid) {
    final raw = classid.trim();
    if (raw.isEmpty) return '';
    // 运行时装的表优先：源站改了栏目名，界面上立刻跟着变。
    final live = _runtimeNames[raw];
    if (live != null) return live;
    final top = tops[raw];
    if (top != null) return top.name;
    final id = int.tryParse(raw);
    if (id == null) return '';
    return _ownerOfChild[id] ?? '';
  }
}
