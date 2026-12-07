import 'dart:io';

import 'echo_categories.dart';
import 'echo_home.dart';
import 'kuwo_catalog.dart';
import 'models.dart';
import 'remote_catalog.dart';

/// 首页的数据来源。
///
/// 首页不再读内置 `audio_db.json`（那只有十几本），而是按关键词去源站现拉：
/// 检索词命中给热播榜，几位演播者给名家区。拉到的书目连同封面 URL 一起记在
/// [covers] / [remotes] 里，点开时再按 [adopt] 现取整本集表。
class HomeFeed {
  HomeFeed._({
    required this.keywords,
    required this.ranked,
    required this.singles,
    required this.categories,
    required this.artists,
    required this.covers,
    required this.remotes,
  });

  /// 热播榜候选（按源站热度降序）：前三进主推卡，其后进热播榜。
  ///
  /// 「热度」是源站自己的统计（[RemoteBook.heat]），不是我编的分；量纲跨源
  /// 不同，所以只做本应用内的排序依据，界面上不印成具体数字。
  final List<BookMeta> ranked;

  /// 单集专辑（源站只挂一条音轨的那些），按热度降序。
  ///
  /// 它们**不进** [ranked]：[minRankEpisodes] 那道门槛挡的就是它们 —— 一本
  /// 1 回的书坐在热播榜前三，点开只有一条音轨，观感是坏的。但它们也不是
  /// 垃圾：实测《郭德纲于谦超清相声伴眠专享》1 回 66 分 49 秒、5796 万播放，
  /// 只是源站把单段音频建成了专辑。所以合集归合集（[ranked]），单集归单集
  /// （这里），各自按热度排。
  ///
  /// 每条的 [BookMeta.trackTitle] 是那一集自己的名字（补不上就是空串）。
  final List<BookMeta> singles;

  /// 检索词 → 被这个词搜出来的书（按热度降序）。首页「热门检索」直接拿它铺格子。
  ///
  /// 键是**本应用挑的检索词**，不是源站栏目 —— 源站栏目要另走
  /// [RemoteBook.category]（只有回声带 classid）。别把这个 map 的键显示成「分类」。
  final Map<String, List<BookMeta>> categories;

  /// 演播者 → 他名下的书（按热度降序）。
  final Map<String, List<BookMeta>> artists;

  /// bookId → 封面 URL（远程书目才有，内置书目仍走本地库封面）。
  final Map<String, String> covers;

  /// bookId → 远程书目原始信息，供 [adopt] 取集表用。
  final Map<String, RemoteBook> remotes;

  /// 这次实际用上的检索词，顺序即源站栏目顺序。
  ///
  /// 词就是源站自己的栏目名（回声首页 flight 的 `initialData.cats`，见
  /// [EchoHome]），不是源码里手挑的常量 —— 「热门检索」那排胶囊点下去，等于
  /// 拿源站栏目名去两站各搜一次。源站加一个栏目，这里自动多一个词。
  ///
  /// 仍要过一道闸：栏目名不等于好查询串。实测「娱乐」「粤语」搜回来的 20 条
  /// 里没有一条真属于该栏目（全是标题撞词的网文），「音乐」只有 7/20，
  /// 「车载专区」回声一条都搜不到。所以每个词先拿回声搜一遍，用「结果里确实
  /// 属于该栏目的比例」判定，见 [groundedIn]。
  final List<String> keywords;

  /// 首页缓存里那批检索词（搜索页的快捷档用）；首页还没加载完时是空的。
  static List<String> get cachedKeywords => _cache?.keywords ?? const [];

  /// 进榜单的最小集数。
  ///
  /// 源站把单段音频也单独做成「专辑」：实测《郭德纲于谦超清相声伴眠专享》
  /// 只有 1 回（66 分 49 秒，内容是《大上寿》带返场），却挂着 5796 万播放；
  /// 《月夜.怪谈》1 回 14 分 6 秒，946 万播放。它们按热度排会占掉主推位，
  /// 点开只有一条音轨。6 个检索词的 143 本候选里低于 3 回的只有 5 本，
  /// 挡掉不损失内容。
  ///
  /// 集数未知（0）的不过滤 —— 「不知道几回」不等于「只有一两回」。
  static const minRankEpisodes = 3;

  /// 这本书够不够格进榜（[minRankEpisodes] 的门槛）。
  static bool keepInRank(RemoteBook rb) =>
      rb.episodeCount == 0 || rb.episodeCount >= minRankEpisodes;

  /// 这个栏目名够不够格当检索词。
  ///
  /// 判据是回声搜索结果里**确实属于该栏目**的比例（`classid` 反查栏目名），
  /// 不是「有没有搜到东西」—— 搜「娱乐」照样回 196 条，但前 20 条里没有一条
  /// 属于「娱乐」栏目，全是标题撞词的网文；「有声小说」则是 20/20。
  /// 样本不足 3 条时不判：那种栏目（车载专区回声 0 条）本来就该交给听书站，
  /// 不能因为回声没收录就把词丢掉。
  /// 公开只为了单测能直接验这道闸（[load] 里没有别的入口碰它）。
  static bool groundedIn(String name, List<RemoteBook> probe) {
    if (probe.length < 3) return true;
    var own = 0;
    for (final rb in probe) {
      if (rb.category == name) own++;
    }
    return own * 2 >= probe.length;
  }

  /// 跨检索词去重用的键。
  ///
  /// 源站同一本书会因全角/半角括号、空格、书名号差异出现两次（实测
  /// 《单田芳：水浒全传（150回）》与《单田芳：水浒全传(150回)》同演播者、
  /// 同热度、同集数），所以键只留汉字、字母、数字。
  static String dedupKey(RemoteBook rb) =>
      '${_keyOf(rb.title)}|${_keyOf(rb.artist)}';

  static final _nonKey = RegExp(r'[^\u4e00-\u9fa5A-Za-z0-9]');

  static String _keyOf(String s) => s.replaceAll(_nonKey, '').toLowerCase();

  /// 榜单候选：跨检索词去重，并踢掉单集（[keepInRank] 的门槛）。
  ///
  /// 分流必须在这里真的做掉：榜单和单集区共用同一批搜索结果，只把单集收进
  /// [singles]、却没从榜单里剔掉，一本 1 回 66 分钟的书照样能靠热度坐上主推
  /// 位 —— 真机上出现过「1 回 · 约 0 小时」就出在这儿。
  static List<List<RemoteBook>> sectionsForRank(
    List<List<RemoteBook>> sections,
  ) {
    final seen = <String>{};
    final out = <List<RemoteBook>>[];
    for (final list in sections) {
      final bucket = <RemoteBook>[];
      for (final rb in list) {
        if (!keepInRank(rb)) continue;
        if (!seen.add(dedupKey(rb))) continue;
        bucket.add(rb);
      }
      out.add(bucket);
    }
    return out;
  }

  /// 单集区最多展示几条。每条都要多打一次 albuminfo 才拿得到曲目名，
  /// 所以限量：8 条并发实测 0.6s 内回来。
  static const singleRowLimit = 8;

  /// 听书站里混着的「不是书」的名字特征：戏曲唱段、歌曲、晚会合集。
  ///
  /// 源站把《打金枝(唱段2)》这种豫剧折子、《历年春晚》这类合集也建成单集
  /// 专辑，而且热度比评书折子还高 —— 真机上「单段精选」第一屏就被它们占满，
  /// 用户原话是「怎么歌曲都有啊」。
  ///
  /// 判据只用源站给的字段（书名 / 曲目名 / 栏目名），不猜音频内容：命中就判弃，
  /// 宁可少一条，也不把音乐摆进听书区。词表刻意只收**确定性高**的标签词，
  /// 「相声」「大鼓」「二人转」这些曲艺本身是听书内容，不收。
  static const nonBookWords = [
    // 戏曲唱段
    '唱段', '选段', '唱腔', '折子戏', '选场', '戏曲', '梆子',
    // 戏种：京评越黄是主干，后面一串是上线后实测漏进来的地方戏
    // （「淮剧名家经典」曾带着「陈明矿最新专辑系列唱段」坐进单段精选）。
    '京剧', '豫剧', '越剧', '黄梅戏', '评剧', '昆曲', '川剧', '吕剧', '晋剧',
    '粤剧', '沪剧', '淮剧', '绍剧', '汉剧', '赣剧', '湘剧', '桂剧', '潮剧',
    '滇剧', '琼剧', '闽剧', '扬剧', '锡剧', '甬剧', '庐剧', '徽剧', '楚剧',
    '花鼓戏', '采茶戏', '二人台', '皮影戏', '木偶戏', '秧歌戏', '评弹',
    // 歌曲与伴奏
    '歌曲', '单曲', '伴奏', '铃声', '彩铃', '舞曲', '电音', 'dj版',
    // 影视晚会
    '春晚', '主题曲', '片头曲', '片尾曲', '插曲', '原声带',
  ];

  /// 这条源站结果像不像「一本书」。公开只为了单测能直接验这道闸。
  static bool looksLikeBook(RemoteBook rb) {
    final hay = '${rb.title}|${rb.trackTitle}|${rb.category}'
        .toLowerCase()
        .replaceAll(' ', '');
    for (final w in nonBookWords) {
      if (hay.contains(w)) return false;
    }
    return true;
  }

  static const artistNames = [
    '单田芳',
    '袁阔成',
    '田连元',
    '刘兰芳',
    '连丽如',
    '王玥波',
    '郭德纲',
    '刘宝瑞',
  ];

  static HomeFeed? _cache;

  /// 测试钩子：置上后 [load] 直接返回它，不打网络。
  static Future<HomeFeed> Function()? loader;

  /// 测试用：手工拼一份首页数据。
  factory HomeFeed.fixture({
    List<String> keywords = const [],
    List<BookMeta> ranked = const [],
    List<BookMeta> singles = const [],
    Map<String, List<BookMeta>> categories = const {},
    Map<String, List<BookMeta>> artists = const {},
    Map<String, String> covers = const {},
    Map<String, RemoteBook> remotes = const {},
  }) => HomeFeed._(
    keywords: keywords,
    ranked: ranked,
    singles: singles,
    categories: categories,
    artists: artists,
    covers: covers,
    remotes: remotes,
  );

  /// 进程内缓存：首页每次重建（切 tab、返回）都重新打六个请求太浪费。
  static HomeFeed? get cached => _cache;

  static void invalidate() => _cache = null;

  static Future<HomeFeed> load() async {
    final override = loader;
    if (override != null) {
      // fixture 也进缓存：搜索页的快捷档读的就是这份缓存（cachedKeywords），
      // 测试里 load 一次就该跟真实路径同一个效果。
      final feed = await override();
      _cache = feed;
      return feed;
    }
    final kuwo = KuwoCatalog(HttpClient());
    final echo = RemoteCatalog(HttpClient());
    try {
      // ① 词表来自源站首页的真实栏目树，不是源码常量。
      final home = await EchoHome.load();
      if (home != null) EchoCategories.install(home.tree);
      final pool = home != null && home.cats.isNotEmpty
          ? home.categoryNames
          : EchoCategories.topNames;

      // ② 每个栏目名先拿去回声搜一遍：回声每条结果自带 classid，能反查它到底
      //    属于哪个栏目，这份数据只用来判「这个词是不是好查询串」。听书站那侧
      //    没有分类字段（albumType 恒 null），判不了。
      final probes = await Future.wait([
        for (final name in pool)
          echo
              .search(name, pageSize: 20)
              .catchError((Object _) => const <RemoteBook>[]),
      ]);
      final words = <String>[];
      final probed = <String, List<RemoteBook>>{};
      for (var i = 0; i < pool.length; i++) {
        if (!groundedIn(pool[i], probes[i])) continue;
        words.add(pool[i]);
        probed[pool[i]] = probes[i];
      }

      // ③ 书单主力是听书站：回声搜索结果不带集数（episodeCount 恒 0），放进
      //    榜单会把一批书显示成「1 回」，所以榜单候选只从带集数的那一侧来。
      final sections = await Future.wait([
        for (final kw in words) kuwo.searchTingshu(kw, limit: 24),
      ]);
      final seen = <String>{};
      final all = <RemoteBook>[];
      // 单集不丢，另开一桶：见 singles 字段。
      final tooShort = <RemoteBook>[];
      void take(RemoteBook rb) {
        if (!seen.add(dedupKey(rb))) return;
        // 戏曲唱段 / 歌曲 / 晚会合集在这条链路上就直接掉头：它们既不该进榜，
        // 也不该以「单段精选」的名义摆到听书区（见 [looksLikeBook]）。
        if (!looksLikeBook(rb)) return;
        (keepInRank(rb) ? all : tooShort).add(rb);
      }

      for (final list in sections) {
        for (final rb in list) {
          take(rb);
        }
      }
      // 听书站偶尔对某几个词沉默，退回刚才探路时的回声结果；再不行就用源站
      // 首页自己推的书（那批书是源站排的，不是编的）。首页不至于整块空掉。
      if (all.isEmpty) {
        for (final list in probed.values) {
          for (final rb in list) {
            take(rb);
          }
        }
      }
      if (all.isEmpty) {
        for (final rb in home?.books ?? const <RemoteBook>[]) {
          take(rb);
        }
      }

      final artistHits = await Future.wait([
        for (final name in artistNames) kuwo.searchTingshu(name, limit: 6),
      ]);

      final covers = <String, String>{};
      final remotes = <String, RemoteBook>{};
      // 分类一律取源站自己的栏目名（[RemoteBook.category]），拿不到就是空串。
      // 绝不回填检索词：那会让「猜你喜欢」的同题材匹配建立在编出来的分类上。
      BookMeta toMeta(RemoteBook rb) {
        covers[rb.localId] = rb.cover;
        remotes[rb.localId] = rb;
        return BookMeta(
          id: rb.localId,
          title: rb.title,
          artist: rb.artist,
          category: rb.category,
          desc: rb.desc,
          // 回声搜索不带集数：别硬写成 1（原来会把多回评书显示成「1 回」）。
          // 0 交给界面显示「回数未知」，点开时再从 movielist 的 count 拿真值。
          episodesCount: rb.episodeCount,
          heat: rb.heat,
          trackTitle: rb.trackTitle,
          trackSeconds: rb.trackSeconds,
        );
      }

      final ranked = <BookMeta>[];
      final categories = <String, List<BookMeta>>{};
      // 同一本书会被多个检索词命中，只收第一次出现的，否则榜单被同一批书占满。
      final rankSections = sectionsForRank(sections);
      for (var i = 0; i < rankSections.length; i++) {
        final bucket = <BookMeta>[];
        for (final rb in rankSections[i]) {
          final meta = toMeta(rb);
          ranked.add(meta);
          bucket.add(meta);
        }
        // rankSections 与 words 一一对应（都按 pool 的通过顺序来），
        // 所以下标就是对得上的那个栏目名。
        if (bucket.isNotEmpty) categories[words[i]] = bucket;
      }
      sortByHeat(ranked);
      for (final books in categories.values) {
        sortByHeat(books);
      }

      // 单集区：按热度排后只给前几条补曲目名（每条一次 albuminfo），
      // 补不到的仍留在列表里，界面退回专辑名 —— 名字没拿到不等于内容不存在。
      tooShort.sort((a, b) {
        final byHeat = b.heat.compareTo(a.heat);
        if (byHeat != 0) return byHeat;
        return b.episodeCount.compareTo(a.episodeCount);
      });
      final singles = <BookMeta>[];
      if (tooShort.isNotEmpty) {
        final filled = await kuwo.enrichSingles(
          tooShort.take(singleRowLimit).toList(growable: false),
        );
        for (final rb in filled) {
          // 补完曲目名后再过一遍同一道闸：源站把戏曲建成了单集专辑，标题
          // 只写「淮剧名家经典」，真正的线索在曲目名里（…系列唱段…）——
          // 入库那一刻 trackTitle 还是空的，[take] 里的闸看不见它。
          if (!looksLikeBook(rb)) continue;
          singles.add(toMeta(rb));
        }
        sortByHeat(singles);
      }

      final artists = <String, List<BookMeta>>{};
      for (var i = 0; i < artistNames.length; i++) {
        final name = artistNames[i];
        final books = <BookMeta>[];
        for (final rb in artistHits[i]) {
          books.add(toMeta(rb));
        }
        sortByHeat(books);
        if (books.isNotEmpty) artists[name] = books;
      }

      final feed = HomeFeed._(
        keywords: List<String>.unmodifiable(words),
        ranked: ranked,
        singles: singles,
        categories: categories,
        artists: artists,
        covers: covers,
        remotes: remotes,
      );
      _cache = feed;
      return feed;
    } finally {
      kuwo.dispose();
      echo.dispose();
    }
  }

  /// 榜单排序：源站热度降序，热度相同再按部头（集数）降序。
  ///
  /// 为什么不是纯按集数：集数只说明「部头长」，说明不了「有人在听」。源站两边
  /// 都给了真实热度字段（回声 onclick、酷我听书 playCnt），用它排才是热播榜。
  /// 热度取不到（=0）的书不会因此消失，只是沉到同集数段的末尾。
  static void sortByHeat(List<BookMeta> books) {
    books.sort((a, b) {
      final byHeat = b.heat.compareTo(a.heat);
      if (byHeat != 0) return byHeat;
      return b.episodesCount.compareTo(a.episodesCount);
    });
  }

  /// 现取整本集表：首页点开的书在本地库里没有，必须先把集表拉回来。
  static Future<BookAudio?> adopt(String bookId) async {
    final rb = _cache?.remotes[bookId];
    if (rb == null) return null;
    // 历史收藏里还可能有 t78 前缀的旧书（x…）；源站已下线，明确告知而不是
    // 拿去撞别家接口。RemoteBook.t78 常量与 'x' 前缀解析保留只为只读兼容。
    if (rb.sourceId == RemoteBook.t78) {
      throw const RemoteCatalogException('该听书源已下线，请改用其他听书源');
    }
    final kuwo = KuwoCatalog(HttpClient());
    final echo = RemoteCatalog(HttpClient());
    try {
      return switch (rb.sourceId) {
        RemoteBook.kuwo => await kuwo.loadBook(rb),
        RemoteBook.kuwoTs => await kuwo.loadTingshuBook(rb),
        _ => await echo.loadBook(rb),
      };
    } finally {
      kuwo.dispose();
      echo.dispose();
    }
  }

  static String? coverOf(String bookId) => _cache?.covers[bookId];
}
