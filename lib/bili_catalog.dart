import 'dart:io';

import 'bili.dart';
import 'models.dart';
import 'remote_catalog.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// B 站远程目录：把一个视频 / 一个合集当成一本书。
///
///   GET x/web-interface/wbi/search/type?search_type=video&keyword=KW&page=1
///       -> data.result[]：bvid / title / author / pic / play / duration / tag
///   GET x/web-interface/view?bvid=BV
///       -> data.pages[]（分 P：cid / part / duration）
///          data.ugc_season.sections[].episodes[].pages[]（合集，一次拿全）
///
/// B 站没有「有声书」这个类目，同一句关键词底下混着剪辑、漫推、游戏实况
/// 和真正的连播。所以搜索必须过滤：标题带听书特征词才留，噪音词直接丢，
/// 时长兜底（短片基本都是切片）。四档放行规则见 [isAudiobook]。
///
/// 分 P 就是回目：一个 P 一条音轨（一个 cid），rid 拼成 `bili:BV号:cid`。
/// 合集不翻页 —— view 一次返回全部小节，按 sections → episodes → pages 的
/// 原始顺序摊平就是正确书序，别自己排序。
/// ─────────────────────────────────────────────────────────────────────────────

class BiliCatalog {
  /// 分 P 的占位名（P1 / 1 / 正片 / …）要退回视频标题，不是回目名。
  /// 文件名形态（上传产生的 `lv_0_…` / `.mp4`）同理：都不能当曲名用。
  /// 搜索高亮标签。三者都是无状态正则，提到静态字段避免在几百条结果的
  /// 解析循环里反复编译。
  static final RegExp _genericPartName =
      RegExp(r'^(?:[Pp]\d{1,3}|\d{1,3}|正片|合集|完整版)$');
  static final RegExp _fileExtension =
      RegExp(r'\.(mp4|mov|m4v|mkv|flv|avi|wmv)$');
  static final RegExp _htmlTag = RegExp(r'<[^>]*>');

  BiliCatalog(HttpClient client) : _api = BiliEndpoints(client);

  final BiliEndpoints _api;

  /// 单次搜索最多收几条（一条请求 20 条里能用的通常只有个位数）。
  // B 站搜索接口实测支持到 page_size=50（20 条时热门词一页只剩几条能过「像书」
  // 过滤，看起来就「只有二十首」）。一页要 50 条，过滤后才有足够结果。
  static const _pageSize = 50;

  /// 标题里出现这些词就不是「书」，是剪辑/解说/切片。
  static const noiseWords = <String>[
    '一口气看完',
    '漫推',
    '漫画',
    '解说',
    '讲解',
    '解读',
    '动画',
    '鬼畜',
    '混剪',
    '沙雕',
    '速看',
    'reaction',
    '预告',
    '游戏实况',
    '配音秀',
  ];

  /// 标题（或简介/标签）里出现这些词，才像「能连着听的书」。
  static const audiobookWords = <String>[
    '有声小说',
    '有声书',
    '有声剧',
    '有声读物',
    '有声',
    '听书',
    '评书',
    '相声',
    '广播剧',
    '演播',
    '朗读',
    '诵读',
    '长书',
    '连播',
    '说书',
    '单口',
    '播讲',
    '多人剧',
    '小说剧',
  ];

  /// 搜索词本身就是题材时，结果可以放宽（搜「评书」的人要的就是评书合集）。
  static const categoryWords = <String>[
    '评书',
    '相声',
    '广播剧',
    '听书',
    '演播',
    '朗读',
    '诵读',
    '长书',
    '连播',
    '说书',
    '单口',
    '播讲',
  ];

  /// 关键词搜视频，只留下像书的那几条。
  ///
  /// 失败抛 [RemoteCatalogException]，由调用方降级成「只显示其它源」。
  Future<List<RemoteBook>> search(
    String keyword, {
    int limit = 30,
    int maxPages = 20,
    Duration? budget,
    String order = 'totalrank',
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    return _searchPaged(
      kw,
      limit: limit,
      maxPages: maxPages,
      budget: budget,
      order: order,
      parse: (raw) => parseSearchItem(raw, keyword: kw),
    );
  }

  /// 关键词搜索翻页收集：B 站搜索一页最多 50 条（见 [_pageSize]），但「像书」
  /// 的比例很低，只取第一页常常只剩 3–6 条，所以往后翻几页；[maxPages] 与
  /// [budget] 一起给翻页封顶，避免串行请求把交互搜索拖成十几秒。
  Future<List<RemoteBook>> _searchPaged(
    String keyword, {
    required int limit,
    required RemoteBook? Function(Map<String, dynamic>) parse,
    int maxPages = 20,
    Duration? budget,
    String order = 'totalrank',
  }) async {
    final out = <RemoteBook>[];
    final seen = <String>{};
    final clock = Stopwatch()..start();
    for (var page = 1; page <= maxPages; page++) {
      // 交互搜索的时间预算：翻页是串行请求，20 页叠起来就是十几秒。扫完第一页
      // 之后按预算收手，宁可少收几条也要让界面先出结果；第一页一定发。
      if (budget != null && page > 1 && clock.elapsed >= budget) break;
      Map<String, dynamic> map;
      try {
        map = await _api.api('/x/web-interface/wbi/search/type', {
          'search_type': 'video',
          'keyword': keyword,
          'page': '$page',
          'page_size': '$_pageSize',
          'order': order,
        });
      } catch (_) {
        // 后面几页被风控（B 站常见 412）不该把已经拿到的结果一起扔掉。
        if (out.isNotEmpty) break;
        rethrow;
      }
      final data = map['data'];
      if (data is! Map) break;
      final rows = data['result'];
      if (rows is! List || rows.isEmpty) break;
      var added = 0;
      for (final raw in rows) {
        if (raw is! Map) continue;
        final book = parse(raw.cast<String, dynamic>());
        if (book != null && seen.add(book.id)) {
          out.add(book);
          added++;
          if (out.length >= limit) return out;
        }
      }
      if (rows.length < _pageSize) break; // 最后一页
      if (added == 0) break; // 翻页没带来新条目（风控回同一页）就别再打
      // 隔一下，降低连续翻页触发 412 的概率。
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    return out;
  }

  /// 音乐模式用：同一个搜索接口，但**不做有声书过滤**。
  ///
  /// B 站没有音乐类目，搜歌名回来的常是 MV、现场、翻唱、剪辑 —— 在音乐模式下
  /// 这些正是要的东西（只取音频轨，见 bili.playurl），不该按「是不是书」筛。
  /// 唯一保留的底线：标题全是噪音词（鬼畜/速看/预告）的丢掉，以及 60 秒以下
  /// 的切片丢掉 —— 那是字幕组片段，不是能听的曲子。
  Future<List<RemoteBook>> searchVideos(
    String keyword, {
    int limit = 20,
    int maxPages = 20,
    Duration? budget,
    String order = 'totalrank',
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    return _searchPaged(
      kw,
      limit: limit,
      maxPages: maxPages,
      budget: budget,
      order: order,
      parse: parseVideoItem,
    );
  }

  /// 拉整本集表：分 P 或合集都摊成回目，rid 一条一个 cid。
  ///
  /// 集表照摊：待播清单要能列出每一集。但「用户点的那条」摊在第几回会写进
  /// [BookAudio.startIndex]，起播从那儿开始（见 [bookFromView]）。
  Future<BookAudio> loadBook(RemoteBook book) async {
    final map = await _api.api('/x/web-interface/view', {
      'bvid': book.id,
    }, wbi: false);
    final data = map['data'];
    if (data is! Map<String, dynamic>) {
      throw const RemoteCatalogException('B 站没有返回视频详情');
    }
    return bookFromView(book, data);
  }

  /// 一条搜索结果 → RemoteBook；不像书就返回 null。纯函数，单测直接喂样本。
  static RemoteBook? parseSearchItem(
    Map<String, dynamic> j, {
    String keyword = '',
  }) {
    final bvid = '${j['bvid'] ?? ''}'.trim();
    final title = stripTags('${j['title'] ?? ''}');
    if (bvid.isEmpty || title.isEmpty) return null;
    final seconds = parseDuration('${j['duration'] ?? ''}');
    final desc = stripTags('${j['description'] ?? ''}');
    final tag = stripTags('${j['tag'] ?? ''}');
    final typeid = int.tryParse('${j['typeid'] ?? ''}') ?? 0;
    if (!isAudiobook(
      title: title,
      desc: desc,
      tag: tag,
      typeid: typeid,
      seconds: seconds,
      keyword: keyword,
    )) {
      return null;
    }
    return RemoteBook(
      id: bvid,
      title: title,
      // B 站没有「演播者」，UP 主就是演播者 —— 界面行尾已经标了「B站源」，
      // 不会再被误读成作者。
      artist: prettyArtist('${j['author'] ?? ''}'),
      author: '',
      cover: absoluteUrl('${j['pic'] ?? ''}'),
      desc: desc,
      categoryId: '',
      sourceId: RemoteBook.bili,
      // 搜索接口不报分 P 数（videos 字段只在 view 里），所以这里给 0：
      // 界面就不显示集数，等真正拉集表时才知道有多少回。
      episodeCount: 0,
      // 搜索接口就把整条视频的时长报出来了：写进 trackSeconds，列表行与
      // 单集播放器不用再为「B 站结果没有时长」留一截空位。
      trackSeconds: seconds,
      publishedAt: (j['pubdate'] as num?)?.toInt() ?? 0,
      heat: (j['play'] as num?)?.toInt() ?? 0,
    );
  }

  /// 实测（2026-11-03，dart run 直连 search/type，四个关键词各 20 条）里
  /// **确定不是音乐**的分区：柔术教学(238 运动综合)、手游攻略(172 手机游戏)、
  /// 布袋戏 reaction(169)、英文儿歌(27 动画综合 / 254 亲子)、舞蹈(199)、
  /// F1 直播(21 日常)、ESL 教学(174 其他)。
  /// 反向不成立：130 音乐综合 / 29 音乐现场 / 193 MV / 31 翻唱 / 267 电台 /
  /// 243 乐评盘点 / 242 娱乐粉丝创作 / 183 影视剪辑 都出现过能听的纯享歌单，
  /// 所以这里只做黑名单，别改白名单 —— 白名单会误杀 183 里那条
  /// 「林俊杰歌单，一小时纯享版」（13 万播放，确实是能听的）。
  static const _nonMusicTids = <int>{21, 27, 169, 172, 174, 199, 238, 254};

  /// 音乐模式下额外挡一次标题：这两类在实测里全是盗版电影和钢琴课。
  static const _musicNoiseWords = <String>['无删减', '教程', '教学'];

  /// 一条搜索结果 → RemoteBook，音乐模式的宽松版：挡非音乐分区、噪音词、短片。
  ///
  /// 与 [parseSearchItem] 的区别是**不按「像不像有声书」筛** —— 音乐会要的就是
  /// MV、现场、翻唱。但分区黑名单还是要挡：实测里「Adele」能捞出一条巴西柔术
  /// 教学，靠标题词永远猜不到它。返回的 RemoteBook 仍是「一本书」，集表照样由
  /// [loadBook] 摊分 P。
  static RemoteBook? parseVideoItem(Map<String, dynamic> j) {
    final bvid = '${j['bvid'] ?? ''}'.trim();
    final title = stripTags('${j['title'] ?? ''}');
    if (bvid.isEmpty || title.isEmpty) return null;
    final seconds = parseDuration('${j['duration'] ?? ''}');
    // < 60 秒是字幕组切片；== 0 说明这条根本不是视频卡（实测里钢琴教程那
    // 一类 duration 报空），没有音频轨可拉。
    if (seconds < 60) return null;
    final typeid = int.tryParse('${j['typeid'] ?? ''}') ?? 0;
    if (_nonMusicTids.contains(typeid)) return null;
    final t = title.toLowerCase();
    for (final bad in _musicNoiseWords) {
      if (t.contains(bad)) return null;
    }
    for (final bad in noiseWords) {
      if (t.contains(bad.toLowerCase())) return null;
    }
    return RemoteBook(
      id: bvid,
      title: title,
      artist: prettyArtist('${j['author'] ?? ''}'),
      author: '',
      cover: absoluteUrl('${j['pic'] ?? ''}'),
      desc: stripTags('${j['description'] ?? ''}'),
      categoryId: '',
      sourceId: RemoteBook.bili,
      episodeCount: 0,
      trackSeconds: seconds,
      publishedAt: (j['pubdate'] as num?)?.toInt() ?? 0,
      heat: (j['play'] as num?)?.toInt() ?? 0,
    );
  }

  /// 一条视频 / 合集 → [BookAudio]。纯函数，单测直接喂 view 样本。
  static BookAudio bookFromView(RemoteBook book, Map<String, dynamic> data) {
    final episodes = <Map<String, dynamic>>[];
    final fallbackBvid = '${data['bvid'] ?? book.id}'.trim();
    // 被点的那条视频（view 的 bvid + cid）：它在摊平结果里的位置就是起播点。
    final selfCid = '${data['cid'] ?? ''}'.trim();
    var anchor = 0;
    final dataTitle = stripTags('${data['title'] ?? ''}').trim();
    void addPage(String bvid, Object? raw, {String fallbackName = ''}) {
      if (raw is! Map) return;
      final cid = '${raw['cid'] ?? ''}'.trim();
      if (cid.isEmpty || cid == '0') return;
      final part = '${raw['part'] ?? ''}'.trim();
      // 记住「用户点的那条」摊到第几回 —— 它未必是第 1 回（合集里常在中段）。
      if (anchor == 0 && bvid == fallbackBvid && cid == selfCid) {
        anchor = episodes.length + 1;
      }
      // 「集数名」优先用分P的 part —— B 站合集里 part 就是真正的回目名
      // （如「《清官于成龙》(006)」「于成龙01-05」）。只有 part 是 P1/1/正片
      // 这类占位名时才退回视频标题（ep.title / 视频 title），别把占位名当集名。
      final generic =
          part.isEmpty ||
          _genericPartName.hasMatch(part);
      final name = generic
          ? (fallbackName.isNotEmpty ? fallbackName : part)
          : part;
      episodes.add({
        'index': episodes.length + 1,
        'rid': BiliEndpoints.ridOf(bvid, cid),
        'name': name,
        'duration': (raw['duration'] as num?)?.toInt() ?? 0,
      });
    }

    // 合集优先：sections → episodes → pages，顺序即书序。
    final season = data['ugc_season'];
    if (season is Map) {
      final sections = season['sections'];
      if (sections is List) {
        for (final section in sections) {
          if (section is! Map) continue;
          final eps = section['episodes'];
          if (eps is! List) continue;
          for (final ep in eps) {
            if (ep is! Map) continue;
            final epBvid = '${ep['bvid'] ?? fallbackBvid}'.trim();
            final epTitle = stripTags('${ep['title'] ?? ''}');
            final pages = ep['pages'];
            if (pages is List && pages.isNotEmpty) {
              for (final page in pages) {
                addPage(epBvid, page, fallbackName: epTitle);
              }
            } else {
              // 老合集条目只给 cid，不给 pages。
              addPage(epBvid, ep, fallbackName: epTitle);
            }
          }
        }
      }
    }

    if (episodes.isEmpty) {
      final pages = data['pages'];
      if (pages is List) {
        for (final page in pages) {
          addPage(fallbackBvid, page, fallbackName: dataTitle);
        }
      }
    }

    if (episodes.isEmpty) {
      throw const RemoteCatalogException('B 站这本书没有可取的分 P');
    }

    // 名字口径：起播那一回就是用户搜到的那条视频，所以它的名字用视频标题，
    // 不拿分 P 的 part 顶替（单 P 视频的 part 常是上传文件名，如 `lv_0_…`、
    // `studio_video_….mp4`，与卡面标题对不上）。合集里其余各集各用各的名字。
    if (dataTitle.isNotEmpty && episodes.isNotEmpty) {
      final i = anchor > 0 ? anchor - 1 : 0;
      if (episodes.length == 1 ||
          _fileLikeName('${episodes[i]['name'] ?? ''}')) {
        episodes[i]['name'] = dataTitle;
      }
    }

    final title = dataTitle;
    final owner = data['owner'];
    final artist = owner is Map ? '${owner['name'] ?? ''}'.trim() : '';
    return BookAudio.fromJson(book.localId, {
      'title': title.isNotEmpty ? title : book.title,
      'artist': artist.isNotEmpty ? artist : book.artist,
      'total': episodes.length,
      'startIndex': anchor > 0 ? anchor : 1,
      'cover': absoluteUrl('${data['pic'] ?? book.cover}'),
      'episodes': episodes,
    });
  }

  /// 四档放行规则（阈值来自 abts 的实测：切片段普遍 <5 分钟）。
  ///
  ///   1. 标题带听书特征词，且 ≥300 秒；
  ///   2. typeid 195（动态漫·广播剧），且 ≥600 秒；
  ///   3. 简介或标签带特征词，且 ≥1800 秒（半分钟以上的才是正片）；
  ///   4. 搜索词本身是题材，且 ≥1800 秒。
  ///
  /// 硬门槛之外还有一条否决：标题出现噪音词直接丢 —— 「一口气看完《三体》」
  /// 时长可能够，但它不是书。
  static bool isAudiobook({
    required String title,
    String desc = '',
    String tag = '',
    int typeid = 0,
    int seconds = 0,
    String keyword = '',
  }) {
    final t = title.toLowerCase();
    for (final bad in noiseWords) {
      if (t.contains(bad.toLowerCase())) return false;
    }
    bool has(Iterable<String> words, String hay) {
      final h = hay.toLowerCase();
      for (final w in words) {
        if (h.contains(w.toLowerCase())) return true;
      }
      return false;
    }

    if (has(audiobookWords, title) && seconds >= 300) return true;
    if (typeid == 195 && seconds >= 600) return true;
    if (has(audiobookWords, '$desc $tag') && seconds >= 1800) return true;
    if (keyword.isNotEmpty && has(categoryWords, keyword) && seconds >= 1800) {
      return true;
    }
    return false;
  }

  /// 搜索/简介里带 `<em class="keyword">词</em>` 高亮标签，去掉标签留文字。
  /// 分 P 的 `part` 是不是「上传文件名」形态 —— 那种名字不能当曲名用。
  static bool _fileLikeName(String raw) {
    final t = raw.trim().toLowerCase();
    if (t.isEmpty) return false;
    if (t.contains('lv_0_') || t.contains('studio_video')) return true;
    return _fileExtension.hasMatch(t);
  }

  static String stripTags(String raw) {
    // 搜索/简介绝大多数不含标签；没有 '<' 时 replaceAll 必然是空操作，直接
    // 跳过正则与实体替换之外的开销。实体解码与 trim 照旧执行，语义不变。
    final noTags = raw.contains('<') ? raw.replaceAll(_htmlTag, '') : raw;
    return noTags
      .replaceAll('&quot;', '"')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&#39;', "'")
      .trim();
  }

  /// 搜索结果里 `duration` 是「12:34」或「1:02:03」，换成秒。
  static int parseDuration(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return 0;
    final parts = s.split(':');
    if (parts.length > 3) return 0;
    var total = 0;
    for (final p in parts) {
      final n = int.tryParse(p.trim());
      if (n == null || n < 0) return 0;
      total = total * 60 + n;
    }
    return total;
  }

  /// 源站的图片地址是协议相对的（`//i0.hdslb.com/...`），补成 https。
  static String absoluteUrl(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return '';
    if (s.startsWith('//')) return 'https:$s';
    if (s.startsWith('http://')) return 'https://${s.substring(7)}';
    return s;
  }

  void dispose() {
    try {
      _api.close();
    } catch (_) {
      // flutter_test 注入的 HttpClient 不接受带参数的 close。
    }
  }
}
