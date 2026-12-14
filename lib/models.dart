import 'dart:ui' show Color;

/// 一部书的权威音源数据（来自 assets/audio_db.json，逆向自飞鸟听书 163 号云端配置）。
class BookAudio {
  final String id; // b1..b7
  final int albumId; // 酷我专辑 id，权威锚点
  final String title;
  final String artist;
  final int total;
  final String cover; // kuwo albumcover 500px
  final CoverPalette? palette; // 离线预计算，切换瞬间先上色
  final List<Episode> episodes;

  /// 点开这本书时应当从第几回起播。
  ///
  /// 默认 1。B 站搜到的是一条视频，而它往往躺在某个几十集的合集里 —— 摊平
  /// 之后的第 1 回不是用户点的那条，所以由目录层把「被点的那条」在第几回写
  /// 进来。断点续听（pending / resumeOf / 历史）仍然优先于它。
  final int startIndex;

  const BookAudio({
    required this.id,
    required this.albumId,
    required this.title,
    required this.artist,
    required this.total,
    required this.cover,
    required this.palette,
    required this.episodes,
    this.startIndex = 1,
  });

  Episode? at(int index) {
    if (index < 1 || index > episodes.length) return null;
    return episodes[index - 1];
  }

  factory BookAudio.fromJson(String id, Map<String, dynamic> j) {
    final raw = (j['episodes'] as List?) ?? const [];
    return BookAudio(
      id: id,
      albumId: int.tryParse('${j['albumId']}') ?? 0,
      title: '${j['title'] ?? ''}',
      artist: '${j['artist'] ?? ''}',
      total: (j['total'] as num?)?.toInt() ?? raw.length,
      cover: '${j['cover'] ?? ''}',
      palette: CoverPalette.fromJson(j['palette'] as Map<String, dynamic>?),
      startIndex: (j['startIndex'] as num?)?.toInt() ?? 1,
      episodes: _finishEpisodes(
        raw
            .map((e) => Episode.fromJson(e as Map<String, dynamic>))
            .toList(growable: false),
      ),
    );
  }

  /// 一次算出全部回次，再依次完成「倒序摆正 → 显示回次判定」。
  ///
  /// 原先 [_normalizeOrder] 与 [_resolveShownNumbers] 各自 `map(chapterNo)`，
  /// 500 集的书会把同一串正则跑两遍；这里把 O(N) 的解析只做一次。倒序摆正时
  /// 连同 [nums] 一起反转，保证「回次」与「摆正后的集」逐一对齐。
  static List<Episode> _finishEpisodes(List<Episode> eps) {
    final nums = eps.map((e) => e.chapterNo).toList(growable: false);
    final ordered = _normalizeOrder(eps, nums);
    final orderedNums = identical(ordered, eps)
        ? nums
        : nums.reversed.toList(growable: false);
    return _resolveShownNumbers(ordered, orderedNums);
  }

  /// 把倒序上传的册子摆正。
  ///
  /// 上游有一部分专辑是倒着传的：文件序号 1 装的是最后一回、序号 N 才是第 1 回。
  /// 不摆正的话「第 1 回」那一行播出来是结局 —— 用户看到的就是集数和内容反着。
  ///
  /// 只在回次能读全、且两两不相同时重排。相声那种「桃花女破周公2」的尾巴数字
  /// 不成序列，一律不动：宁可保留上游顺序，也不臆造一个自己排的序。
  static List<Episode> _normalizeOrder(List<Episode> eps, List<int?> nums) {
    if (eps.length < 2) return eps;
    if (nums.contains(null)) return eps;
    if (nums.toSet().length != nums.length) return eps;
    // 只认「严格单调下降」这一种情况，并且整册反转发回去 —— 不排序。
    // 排序会把「桃花女破周公2 / 白宗巍坠楼4 / 大保镖1」这种段名尾巴数字
    // 当成回次重排，相声的顺序就毁了；反转发是安全的，它只调方向不动内容。
    for (var i = 1; i < nums.length; i++) {
      if (nums[i]! >= nums[i - 1]!) return eps;
    }
    final flipped = eps.reversed.toList(growable: false);
    return [
      for (var i = 0; i < flipped.length; i++) flipped[i].withIndex(i + 1),
    ];
  }

  /// 决定每一行印「第几回」。
  ///
  /// 名字里的编号只在**本册内自洽**时才算数。b5《岳飞传》上游缺第 13 回：
  /// 名字是 1..200 的连续序列，文件只有 199 个，所以 index 13 要印成第 14 回。
  /// 反过来，相声的段名（「桃花女破周公2」「白宗巍坠楼4」）尾巴上的数字是段名
  /// 的一部分，整册不递增 —— 那种情况必须退回文件序号，否则第一行就印成第 2 回。
  static List<Episode> _resolveShownNumbers(List<Episode> eps, List<int?> nums) {
    var consistent = nums.isNotEmpty && !nums.contains(null);
    if (consistent) {
      for (var i = 1; i < nums.length; i++) {
        if (nums[i]! < nums[i - 1]!) {
          consistent = false;
          break;
        }
      }
    }
    if (consistent) {
      // 单调不减之外，还要跟文件数对得上：允许整体错开 1（缺一集）或正好相等。
      final span = nums.last! - nums.first!;
      consistent = span >= nums.length - 1 && span <= nums.length;
    }
    if (!consistent) {
      return eps.map((e) => e.withDisplayNo(e.index)).toList(growable: false);
    }
    return eps
        .asMap()
        .entries
        .map((it) => it.value.withDisplayNo(nums[it.key]))
        .toList(growable: false);
  }
}

class Episode {
  /// 回次解析的三段正则与通知标题的纯数字正则都是无状态的，提到静态字段避免
  /// 每集每次访问都重新编译（500 集 × 4 次是实打实的主线程开销）。
  static final RegExp _chapterCn = RegExp(r'第\s*(\d{1,4})\s*[回集]');
  static final RegExp _chapterTail = RegExp(r'[\u4e00-\u9fff]\s*(\d{1,4})\s*$');
  static final RegExp _chapterHead = RegExp(r'^\s*(\d{1,4})\s*[\u4e00-\u9fff]');
  static final RegExp _numericTitle = RegExp(r'^[0-9]+$');

  String get displayTitle => name.isNotEmpty ? name : '第$index回';
  String get title => displayTitle;

  /// 通知 / 锁屏 / 超级岛的大标题。
  ///
  /// 回声不少专辑的上游回目名本身就是「1」「2」，[displayTitle] 会原样返回，
  /// 系统就把这张卡片渲染成一个孤零零的大号「1」，用户看不出在听什么。
  /// 纯数字补成「第N回」；「第13回」「01 白眉大侠」这类本身有内容的原样不动。
  String get notifyTitle {
    final t = displayTitle;
    return _numericTitle.hasMatch(t) ? '第$t回' : t;
  }

  /// 上游自己标的回次（「第 13 回」「第13集」「白眉大侠0013」→ 13）。
  ///
  /// [index] 是「库里第几个文件」，回次来自上游名字，两者并不总是相等：
  /// 岳飞传上游缺第 13 回（rid 188/189 是同一回重复上传），库里 index 13
  /// 起的文件其实是第 14 回。凡是要对用户说「第几回」的地方都必须用它，
  /// 否则数字会从缺口处开始整体少 1，听感就是「选集和内容对不上」。
  int? get chapterNo {
    final cn = _chapterCn.firstMatch(name);
    if (cn != null) return int.tryParse(cn.group(1)!);
    final tail = _chapterTail.firstMatch(name);
    if (tail != null) return int.tryParse(tail.group(1)!);
    final head = _chapterHead.firstMatch(name);
    if (head != null) return int.tryParse(head.group(1)!);
    return null;
  }

  /// 对外显示的回次。
  ///
  /// [displayNo] 由 [BookAudio] 在整册层面判定后写入：递增自洽的那一册用它，
  /// 不自洽的（相声段名）写文件序号。单独构造的 Episode 没有判定结果，
  /// 退回名字里的编号，再退回文件序号。
  int get shownIndex => displayNo ?? chapterNo ?? index;

  /// 整册判定后的回次；null 表示还没有判定过。
  final int? displayNo;

  Episode withIndex(int i) => Episode(
    displayNo: displayNo,
    index: i,
    rid: rid,
    name: name,
    duration: duration,
  );

  Episode withDisplayNo(int? n) => Episode(
    index: index,
    rid: rid,
    name: name,
    duration: duration,
    displayNo: n,
  );

  final int index;
  final String rid; // 酷我 musicrid，用于实时换取直链
  final String name; // 原始回目名，可能只是「白眉大侠0001」
  final int duration; // 秒

  const Episode({
    this.displayNo,
    required this.index,
    required this.rid,
    required this.name,
    required this.duration,
  });

  factory Episode.fromJson(Map<String, dynamic> j) => Episode(
    index: (j['index'] as num?)?.toInt() ?? 0,
    rid: '${j['rid'] ?? ''}',
    name: '${j['name'] ?? ''}',
    duration: (j['duration'] as num?)?.toInt() ?? 0,
  );

  /// 干净的回目标题。原始 name 常带书名前缀/序号（如「白眉大侠0001」、
  /// 「001 八义集结逢虎山」「《岳飞传》 第3回 大帅府岳飞献艺」），剥掉这些壳
  /// 后若没有独立标题则返回空串 —— 不编造回目名。
  ///
  /// 「第N回」这种回次壳必须剥掉：界面本身已经写了「第3回」，留着就会显示成
  /// 「第3回 第3回 大帅府岳飞献艺」。
  String cleanTitle(String bookTitle) {
    var s = name;
    // 多轮剥离：书名可能藏在序号后面（「002龙虎风云会」「薛家将101集」），
    // 只剥一遍会把书名本身当成回目名吐出去，所以各种壳循环剥到不再变化为止。
    for (var round = 0; round < 3; round++) {
      final before = s;
      // 【…】/［…］前缀与《书名》前缀
      s = s.replaceFirst(RegExp(r'^\s*[【\[][^】\]]*[】\]]\s*'), '');
      s = s.replaceFirst(RegExp(r'^\s*《[^》]*》\s*'), '');
      // 前导序号「001 」「1.」「012、」
      s = s.replaceFirst(RegExp(r'^\s*\d{1,4}\s*[-—_.、．:：]?\s*'), '');
      // 书名前缀
      if (bookTitle.isNotEmpty && s.startsWith(bookTitle)) {
        s = s.substring(bookTitle.length);
      }
      // 「第N回 / 第N集 / 第N讲」回次壳
      s = s.replaceFirst(
        RegExp(r'^\s*第\s*\d{1,4}\s*[回集讲]\s*[-—_.、．:：]?\s*'),
        '',
      );
      // 裸「N集 / N回」（无「第」字）
      s = s.replaceFirst(RegExp(r'^\s*\d{1,4}\s*[集回讲]\s*[-—_.、．:：]?\s*'), '');
      // （上）（中）（下）（完）
      s = s.replaceFirst(RegExp(r'^\s*[（(][上中下完][）)]\s*'), '');
      if (s == before) break;
    }
    s = s.trim();
    // 汉字后面的裸尾号（「大唐女侠02」）属于序号，不是回目名的一部分
    final trailingNum = RegExp(r'^(.*[\u4e00-\u9fff])\s*\d{1,4}\s*$')
        .firstMatch(s);
    if (trailingNum != null) s = trailingNum.group(1)!.trim();
    if (s.isEmpty) return '';
    // 剥壳后只剩壳字残渣：「集」「集（完）」这类不是标题
    if (RegExp(r'^[集回讲]').hasMatch(s)) return '';
    // 只剩括号补语（（完）、（上）…）
    final bare = s.replaceAll(RegExp(r'[（(][^（()）]*[)）]'), '').trim();
    if (bare.isEmpty) return '';
    // 运营语，不是回目
    if (RegExp(r'订阅|未完待续|收听').hasMatch(bare)) return '';
    // 至少两个汉字才算独立标题；纯数字/纯标点也在此落空
    if (RegExp(r'[\u4e00-\u9fff]').allMatches(bare).length < 2) return '';
    // 剥完还是书名本身（含错字/乱序变体）→ 没有独立标题
    if (_isBookNameEcho(bare, bookTitle)) return '';
    return bare.replaceAll(RegExp(r'[\s,，。;；:：\-—]+$'), '');
  }

  /// 剥完壳的剩余与书名只差一个错字或一处乱序时，视作书名回显而非回目名。
  /// 库里「大唐侠女」的条目标成「大唐女侠02」，不这样判就会显示成
  /// 「第 2 回 大唐女侠」这种把书名当回目名的垃圾。
  static bool _isBookNameEcho(String candidate, String bookTitle) {
    final a = candidate.replaceAll(RegExp(r'[^\u4e00-\u9fff]'), '');
    final b = bookTitle.replaceAll(RegExp(r'[^\u4e00-\u9fff]'), '');
    if (b.isEmpty || a.length < 3 || a.length != b.length) return false;
    if (a == b) return true;
    final ca = a.split('')..sort();
    final cb = b.split('')..sort();
    if (ca.join() == cb.join()) return true;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      if (a.codeUnitAt(i) != b.codeUnitAt(i)) diff++;
    }
    return diff <= 1;
  }
}

/// 单集时长估算值（秒）。mekui 曲目表不带单集时长，导出的 audio_db.json 里
/// 2775 集的 duration 全为 0。真实时长由 just_audio 在播放时测出并回写进
/// AppState；在拿到真实值之前，全站只允许用这一个估算值 —— 否则首页按 25 分
/// 折算、回目表按 26:51 折算，同一部书会出现两个「总时长」。
const int kEpisodeEstimateSeconds = 1500;

/// 封面提取的三色（主色系）。与 web 版 pickColors() 逐字同式，切书不跳色。
///
/// base2/deep2/accent2 是**第二色系**（封面里另一族色相的同一套三档推导），
/// base3/deep3/accent3 是第三色系。封面只有一族色相时为 null —— 此时氛围层
/// 回落到主色系，外观与单色版完全一致。三档公式对每个色系都一样，
/// 所以次色系不会比主色系更"脏"。
class CoverPalette {
  final Color base; // 页面底
  final Color deep; // 渐变末端
  final Color accent; // 强调色
  final Color? base2; // 第二色系：页面底
  final Color? deep2; // 第二色系：渐变末端
  final Color? accent2; // 第二色系：强调色
  final Color? base3; // 第三色系：页面底
  final Color? deep3; // 第三色系：渐变末端
  final Color? accent3; // 第三色系：强调色

  const CoverPalette({
    required this.base,
    required this.deep,
    required this.accent,
    this.base2,
    this.deep2,
    this.accent2,
    this.base3,
    this.deep3,
    this.accent3,
  });

  static const fallback = CoverPalette(
    base: Color(0xFFFAF0E9),
    deep: Color(0xFFE7D6C8),
    accent: Color(0xFFE23A4A),
  );

  static CoverPalette? fromJson(Map<String, dynamic>? j) {
    if (j == null) return null;
    final b = _hex(j['base']);
    final d = _hex(j['deep']);
    final a = _hex(j['accent']);
    if (b == null || d == null || a == null) return null;
    return CoverPalette(
      base: b,
      deep: d,
      accent: a,
      base2: _hex(j['base2']),
      deep2: _hex(j['deep2']),
      accent2: _hex(j['accent2']),
      base3: _hex(j['base3']),
      deep3: _hex(j['deep3']),
      accent3: _hex(j['accent3']),
    );
  }

  static Color? _hex(Object? v) {
    if (v is! String) return null;
    final s = v.replaceFirst('#', '');
    if (s.length != 6) return null;
    final n = int.tryParse(s, radix: 16);
    if (n == null) return null;
    return Color(0xFF000000 | n);
  }
}

/// 一条收听历史。
///
/// App 不再内置书目，运行时库（[AppState.db]）每次冷启动都是空的，所以历史
/// 必须自带书名/演播者/封面/回数，才能在下次启动时不依赖音源重新解析就能显示；
/// 又要带上 sourceId/remoteId，点回来时才说得清「去哪一家、用哪个 id 重新取集表」。
class HistoryEntry {
  final String id; // 本地库 id，带源前缀：e=回声 k=酷我 t=酷我听书
  final String sourceId; // echo / kuwo / kwts
  final String remoteId; // 去掉前缀的源站 id（回声 bookId / 酷我 albumid）
  final String title;
  final String artist;
  final String cover;
  final int total;
  final int ep;
  final int atMillis;

  /// 单曲（一首歌 = 一条音轨）的播放标识；与 RemoteBook/FavMeta 的 'play' 同源。
  /// 默认空串：老历史没有这个键时读成 ''，toJson 也不写它，旧精确断言不受影响。
  final String playRid;

  const HistoryEntry({
    required this.id,
    required this.sourceId,
    required this.remoteId,
    required this.title,
    required this.artist,
    required this.cover,
    required this.total,
    required this.ep,
    required this.atMillis,
    this.playRid = '',
  });

  HistoryEntry copyWith({int? ep, int? atMillis, String? playRid}) => HistoryEntry(
    id: id,
    sourceId: sourceId,
    remoteId: remoteId,
    title: title,
    artist: artist,
    cover: cover,
    total: total,
    ep: ep ?? this.ep,
    atMillis: atMillis ?? this.atMillis,
    playRid: playRid ?? this.playRid,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'src': sourceId,
    'rid': remoteId,
    'title': title,
    'artist': artist,
    'cover': cover,
    'total': total,
    'ep': ep,
    'at': atMillis,
    // 只有真的存了播放标识才落键：老版本逐键比对历史的用例必须原样通过。
    if (playRid.isNotEmpty) 'play': playRid,
  };

  static HistoryEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final rid = raw['rid'] as String? ?? '';
    return HistoryEntry(
      id: id,
      sourceId: raw['src'] as String? ?? 'echo',
      remoteId: rid.isNotEmpty ? rid : (id.length > 1 ? id.substring(1) : id),
      title: raw['title'] as String? ?? '',
      artist: raw['artist'] as String? ?? '',
      cover: raw['cover'] as String? ?? '',
      total: (raw['total'] as num?)?.toInt() ?? 0,
      ep: (raw['ep'] as num?)?.toInt() ?? 1,
      atMillis: (raw['at'] as num?)?.toInt() ?? 0,
      playRid: raw['play'] as String? ?? '',
    );
  }
}

class BookMeta {
  final String id;
  final String title;
  final String artist;
  final String category;
  final String desc;
  final int episodesCount;

  /// 源站热度原值（回声点击量 / 酷我听书播放量），取不到为 0。
  ///
  /// 只用来排序，界面上不显示 —— 两个源的量纲不同，把它印成「X 万播放」会
  /// 让人误以为跨源可比。
  final int heat;

  /// 单集专辑里那一集自己的名字，取不到为空串。
  ///
  /// 非空就等于「这条是单集，不是合集」：源站把单段音频也建成专辑，标题是
  /// 编辑起的（《郭德纲于谦超清相声伴眠专享》），真名（《大上寿》带返场）
  /// 只有 albuminfo 里才有。合集恒为空串，所以这个字段同时是单集的判据。
  final String trackTitle;

  /// 单集时长（秒），取不到为 0。
  final int trackSeconds;

  /// 单集还是合集。判据是「有没有曲目名」而不是集数 —— 集数未知的书会被
  /// 兜底成 1 回，拿集数判会把它误认成单集。
  bool get isSingle => trackTitle.isNotEmpty;

  /// 体量说明：单集报「单集 1:06:49」，合集报「320 回」。
  /// 超过一小时就带小时位 —— 那本 66 分 49 秒的单集不能显示成「66:49」。
  String get lengthLabel => isSingle
      ? (trackSeconds > 0 ? '单集 ${formatDuration(trackSeconds)}' : '单集')
      : '$episodesCount 回';

  /// 秒数 → `66:49` / `1:02:03`。
  static String formatDuration(int total) {
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$m:$ss';
  }

  const BookMeta({
    required this.id,
    required this.title,
    required this.artist,
    required this.category,
    required this.desc,
    this.episodesCount = 320,
    this.heat = 0,
    this.trackTitle = '',
    this.trackSeconds = 0,
  });
}

/// 演播者名进界面之前的统一清洗。
///
/// 源站把多个名字用一个 `&` 直接拼在一起（回声的 `player` 会返回
/// 「鞍山广播评书&单田芳」，酷我返回「魏楚沅&闻人听書_」）。中文里 `&` 前后
/// 没有空白，印到卡片上读起来像拼错了；下划线同样不属于中文排版。
///
/// 清洗放在数据入口（各 catalog 建 [RemoteBook] 处）而不是显示处：
/// 「名家」板块按 artist 分组，两边各清一次会把同一个人拆成两组。
/// 分隔符可能连着出现（「甲&&乙_」），所以换成顿号后要再按顿号切开、丢掉空段，
/// 否则会留下「、、」或者以顿号开头的垃圾。
String prettyArtist(String raw) => raw
    .replaceAll(RegExp(r'[&＆_]'), '、')
    .split('、')
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .join('、');
