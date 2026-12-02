import 'pinyin_search.dart';

/// 搜索词的归一化、拆词、拼音扩展与相关度打分。
///
/// 为什么需要这一层：源站搜索只接受**一个**查询串，做的是整串子串匹配。
/// 输入「三国 单田芳」它当一整串去找，一条都不回；输入「sxj」更是直接空。
/// 所以客户端先拆词、先把拼音翻回汉字、再分别去问源站，最后按相关度重排。
///
/// 这一层只做字符串运算，不碰网络，因此可以单测。
class Query {
  /// 一次最多发几个词。每多一个词就多打一次源站，3 个是实测的平衡点：
  /// 再往上请求数线性涨，召回却几乎不增。
  static const maxTerms = 3;

  /// 全角转半角、去标点空白、转小写。
  ///
  /// 源站对全角括号/书名号/空格的处理并不一致（同一本书会因此出现两条），
  /// 先去干净，去重和打分才稳。
  static String normalize(String s) {
    final buf = StringBuffer();
    for (final r in s.runes) {
      if (r >= 0xFF01 && r <= 0xFF5E) {
        buf.writeCharCode(r - 0xFEE0); // ！～ → !~
      } else if (r == 0x3000) {
        buf.write(' '); // 全角空格
      } else {
        buf.writeCharCode(r);
      }
    }
    return buf.toString().replaceAll(_noise, '').toLowerCase();
  }

  // 破折号与省略号也当标点：源站标题里「单田芳—白眉大侠」「白眉大侠……」
  // 很常见，不归一的话同一条内容会长出两个去重键。
  static final _noise = RegExp(
    r'''[\s\-_·、,，。.．…—–:：;；!！?？"“”'‘’《》()（）\[\]【】/\\|~]+''',
  );

  static final _splitter = RegExp(r'''[\s,，、;；/|·．.。]+''');

  /// 拆词：按空白与常见标点切开，丢空碎片，最多 [maxTerms] 个。
  ///
  /// 保留原样（不 normalize）：源站按原文匹配更准，归一化只用于去重与打分。
  static List<String> terms(String s) {
    final out = <String>[];
    final seen = <String>{};
    for (final part in s.split(_splitter)) {
      final t = part.trim();
      if (t.isEmpty) continue;
      if (!seen.add(t.toLowerCase())) continue;
      out.add(t);
      if (out.length >= maxTerms) break;
    }
    return out;
  }

  /// 拼音扩展：从 [dictionary] 里挑出拼音/首字母能被 [s] 命中的词。
  ///
  /// 只对「中文包含关系命中不了」的情况出手：用户打「sxj」时，字典里的
  /// 《三侠剑》中文并不包含 sxj，但首字母命中，于是它被翻成汉字再去搜。
  /// 反过来用户打「三国」时不会被扩展成「三国演义」—— 原词已经能搜到，
  /// 多扩一个词只是白多一次请求。
  static List<String> expand(String s, Iterable<String> dictionary) {
    final q = normalize(s);
    if (q.isEmpty) return const [];
    final hits = <String>[];
    final seen = <String>{};
    for (final word in dictionary) {
      if (word.isEmpty) continue;
      final w = normalize(word);
      // 中文已经包含 / 前缀命中：说明原词本身就够（搜「单田」能搜到单田芳），
      // 扩展只是白多一次请求 —— 除非是拼音那种中文完全命不中的情况。
      if (w.contains(q)) continue;
      if (!matchesQuery(word, q)) continue;
      if (seen.add(word)) hits.add(word);
    }
    return hits;
  }

  /// 跨源去重键：归一化后的书名 + 演播者。
  ///
  /// 源站同一本书会因全角/半角括号、空格、书名号出现两次（实测《单田芳：
  /// 水浒全传（150回）》与《单田芳：水浒全传(150回)》），拿原串当键去不掉。
  static String bookKey(String title, String artist) =>
      '${normalize(title)}|${normalize(artist)}';

  /// 相关度：标题命中给高分，演播者命中次之，拼音命中再次之。
  ///
  /// 数值本身没有含义，只用于同一次搜索内的排序 —— 别把它当「匹配度百分比」。
  static int score(String title, String artist, List<String> terms) {
    if (terms.isEmpty) return 0;
    final t = normalize(title);
    final a = normalize(artist);
    var hit = 0;
    for (final raw in terms) {
      final q = normalize(raw);
      if (q.isEmpty) continue;
      if (t == q) {
        hit += 100;
      } else if (t.contains(q)) {
        hit += 40;
      } else if (a.contains(q)) {
        hit += 25;
      } else if (matchesQuery(title, q)) {
        hit += 20;
      }
    }
    return hit;
  }

  /// 把几路已经各自排好序的结果并成一张表 —— 倒数排名融合（RRF）。
  ///
  /// 为什么不直接拿一个公式给所有条目打分：几路的分数口径根本不可比。有声书
  /// 有播放量（`heat`）和回数，网易云的歌一个都没有；实测拿 score+heat 混排时，
  /// 搜「周杰伦」的 10 首歌会被 16 部有声书整段压到列表末尾 —— 明明都在结果里，
  /// 用户却以为「歌没搜到」。
  ///
  /// RRF 只看名次：每路第 1 名同权，第 2 名同权……于是两路交替往下走，谁在本
  /// 路更靠前谁就更靠前，没人被另一路的量级埋掉。`k` 是平滑项，取 60 是这套
  /// 算法的惯例值：它让「第 1 名与第 2 名」的差距大于「第 11 名与第 12 名」，
  /// 靠前的名次更值钱，但不会垄断前几名。
  static List<T> rankFuse<T>(List<List<T>> lists, {double k = 60}) {
    final scored = <({T item, double score, int tie})>[];
    var tie = 0;
    for (final list in lists) {
      for (var i = 0; i < list.length; i++) {
        scored.add((item: list[i], score: 1 / (k + i), tie: tie++));
      }
    }
    // 同分（两路同名次）时按入参顺序、同路内按原名次，保证结果可重现。
    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.tie.compareTo(b.tie);
    });
    return <T>[for (final s in scored) s.item];
  }
}
