import 'music_feed.dart';

/// 首页「音乐推荐」可以取数的三个平台。
///
/// 为什么要有这个枚举，而不是继续让 [MusicFeed] 只认网易云：用户 2026-10-30
/// 的要求是「首页推荐能按平台切换、也能三平台一起排」，那就必须有一个地方
/// 说明「哪些平台存在、它们各自擅长什么」，否则 UI 里会出现第二份平台清单，
/// 与数据层慢慢走岔。
///
/// [id] 是落盘值（SharedPreferences 与设置备份都用它），**改名会丢用户偏好**，
/// 所以只加不改。它同时是播放链路的 rid 前缀（见 [MusicPlatform.ridPrefix]）：
/// 一首歌从哪来，决定了要用哪条链路去换直链。
enum MusicPlatform {
  netease(id: 'wy', label: '网易云', desc: '每日推荐 · 个性化歌单 · 榜单', ridPrefix: 'wy:'),
  qq(id: 'qq', label: 'QQ音乐', desc: '巅峰榜 · 歌单广场', ridPrefix: 'qq:'),
  kugou(id: 'kg', label: '酷狗', desc: 'TOP500 · 精选歌单', ridPrefix: 'kg:'),

  /// 酷我音乐。
  ///
  /// 它不在首页推荐的取数平台里（[feed] 为 false）：酷我的榜单/推荐要
  /// kw_token，我们只拿到了不需要 token 的那条检索口。加进来是因为**播放**
  /// —— 搜索页搜到的酷我单曲要能像别的平台一样入队、播放、显示来源。
  ///
  /// [ridPrefix] 是真的前缀，不是占位：酷我搜索出来的 id 本身是裸数字，而
  /// 听书那七条链路（source.dart 的 `kuwoRid = ^\d+$`）收的正是裸数字 ——
  /// 两套曲库同名同形，不加前缀必然串味（实测：音乐 id 走评书口只拿得到
  /// 128K，评书号走音乐口直接 404）。所以 [MusicSong.playRid] 一律补 `kw:`，
  /// 听书侧保持裸数字。有了前缀，[fromRid] / MusicQualityPrefs.forRid 就能
  /// 按平台解析档位，酷我音乐也才有了真正可用的音质偏好。
  kuwo(
    id: 'kw',
    label: '酷我音乐',
    desc: '单曲检索 · 与 QQ 共用直链',
    ridPrefix: 'kw:',
    feed: false,
  ),

  /// 咪咕音乐。rid 形如 `mg:<contentId>:<copyrightId>`，播放链路用这两个值
  /// 换 302 直链。它同样只有检索口，没有匿名榜单。
  migu(
    id: 'mg',
    label: '咪咕音乐',
    desc: '单曲检索 · 专辑 / 歌单详情',
    ridPrefix: 'mg:',
    feed: false,
  );

  const MusicPlatform({
    required this.id,
    required this.label,
    required this.desc,
    required this.ridPrefix,
    this.feed = true,
  });

  /// 落盘标识，也是 [RemoteBook.sourceId] 取值。
  final String id;

  /// 界面上的名字（一行能放下的短名）。
  final String label;

  /// 来源选择页里的一句说明：这个平台首页给的是什么。
  final String desc;

  /// 该平台歌曲的 rid 前缀。
  final String ridPrefix;

  /// 首页推荐能不能从这个平台取数（榜单 / 歌单 / 每日推荐）。
  ///
  /// 不是「能不能搜」也不是「能不能播」：酷我搜得到、播得了，但没有匿名榜单。
  /// MusicSources 那一圈（首页来源页、顺序表、默认全开）只看这个字段，
  /// 免得首页拿着一家没有取数口的平台去请求。
  final bool feed;

  /// 首页推荐真的会取数的平台，顺序即界面顺序。
  static const List<MusicPlatform> feedPlatforms = <MusicPlatform>[
    netease,
    qq,
    kugou,
  ];

  /// 这个音乐平台在「账号平台」里的 id（AccountPlatform.id）。
  ///
  /// 两套 id 不是一回事：音乐侧是 wy / qq / kg（落盘兼 rid 前缀），账号侧是
  /// netease / qq / kugou。曾经直接拿 `a.id == p.id` 对，结果网易云和酷狗的
  /// cookie 在首页永远读不到，个性化推荐静默退化成游客榜单。要按映射走。
  String? get accountId => switch (this) {
    MusicPlatform.netease => 'netease',
    MusicPlatform.qq => 'qq',
    MusicPlatform.kugou => 'kugou',
    MusicPlatform.kuwo || MusicPlatform.migu => null,
  };

  /// 认不出来返回 null。
  static MusicPlatform? tryOf(String id) {
    for (final p in values) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// 取不到就回落到网易云 —— 调用方永远拿到一个能用的平台，不用写 try。
  static MusicPlatform of(String id) => tryOf(id) ?? netease;

  /// 从 rid 反查平台；认不出来返回 null（不是「网易云」—— 宁可让调用方
  /// 显式处理未知，也别把别的源错标成网易云）。
  static MusicPlatform? fromRid(String rid) {
    for (final p in values) {
      if (rid.startsWith(p.ridPrefix)) return p;
    }
    return null;
  }
}

/// 首页推荐的来源偏好：哪些平台开着、按什么顺序排。
///
/// 单独抽成值对象是为了可测：排序与过滤的规则（顺序里缺的要补、关掉的要滤、
/// 至少要留一个）全是纯函数，不必起 widget。UI 只负责把用户的点击翻译成
/// 两个 id 列表丢给 [AppState][save]。
class MusicSources {
  const MusicSources({required this.enabled, required this.order});

  /// 开着的平台，已按 [order] 排好。
  final List<MusicPlatform> enabled;

  /// 全部平台的显示顺序（含关掉的），给来源选择页用。
  final List<MusicPlatform> order;

  /// 默认：三个平台全开，顺序即枚举顺序。
  static const MusicSources defaults = MusicSources(
    enabled: <MusicPlatform>[
      MusicPlatform.netease,
      MusicPlatform.qq,
      MusicPlatform.kugou,
    ],
    order: <MusicPlatform>[
      MusicPlatform.netease,
      MusicPlatform.qq,
      MusicPlatform.kugou,
    ],
  );

  /// 从落盘的两个字符串列表还原。
  ///
  /// 三条容错，都是「旧数据/手改数据」会撞上的：
  /// 1. [orderIds] 里认不出的 id 直接丢（平台下线过，旧值必须能读）；
  /// 2. 顺序里漏掉的平台补在末尾（新增平台后老用户的顺序表里没有它）；
  /// 3. [enabledIds] 为空 = 从没设置过 → 全开；非空但一个都对不上 → 也全开,
  ///    否则用户会看到一整个空白首页却找不到原因。
  factory MusicSources.resolve({
    Iterable<String> enabledIds = const <String>[],
    Iterable<String> orderIds = const <String>[],
  }) {
    final order = <MusicPlatform>[];
    for (final id in orderIds) {
      final p = MusicPlatform.tryOf(id);
      if (p != null && !order.contains(p)) order.add(p);
    }
    for (final p in MusicPlatform.feedPlatforms) {
      if (!order.contains(p)) order.add(p);
    }
    final wanted = <MusicPlatform>{};
    for (final id in enabledIds) {
      final p = MusicPlatform.tryOf(id);
      if (p != null) wanted.add(p);
    }
    final on = wanted.isEmpty ? order : order.where(wanted.contains).toList();
    return MusicSources(
      enabled: List<MusicPlatform>.unmodifiable(on),
      order: List<MusicPlatform>.unmodifiable(order),
    );
  }

  bool isOn(MusicPlatform p) => enabled.contains(p);

  /// 能不能关掉 [p]：至少留一个来源，否则首页没有推荐可看。
  bool canTurnOff(MusicPlatform p) =>
      !(enabled.contains(p) && enabled.length == 1);

  /// 打开/关闭 [p]，返回新值（关最后一个时原样返回）。
  MusicSources toggle(MusicPlatform p) {
    if (enabled.contains(p)) {
      if (!canTurnOff(p)) return this;
      return MusicSources(
        enabled: List<MusicPlatform>.unmodifiable(enabled.where((e) => e != p)),
        order: order,
      );
    }
    // 新打开的按 [order] 的位次插回去，而不是排到最后 —— 用户看到的是
    // 「顺序表里那个位置」，不是「我最后点的那个」。
    final next = [...enabled, p]
      ..sort((a, b) => order.indexOf(a).compareTo(order.indexOf(b)));
    return MusicSources(
      enabled: List<MusicPlatform>.unmodifiable(next),
      order: order,
    );
  }

  /// 拖动重排后落账：[newOrder] 是拖完的完整列表。
  MusicSources reorder(List<MusicPlatform> newOrder) {
    final order2 = <MusicPlatform>[];
    for (final p in newOrder) {
      if (!order2.contains(p)) order2.add(p);
    }
    for (final p in MusicPlatform.feedPlatforms) {
      if (!order2.contains(p)) order2.add(p);
    }
    final on = order2.where(enabled.contains).toList();
    return MusicSources(
      enabled: List<MusicPlatform>.unmodifiable(on),
      order: List<MusicPlatform>.unmodifiable(order2),
    );
  }

  List<String> get enabledIds => [for (final p in enabled) p.id];
  List<String> get orderIds => [for (final p in order) p.id];

  /// 首页「来源」那一行显示的短标签。
  ///
  /// 单平台时只说名字（「网易云」）；多平台时**必须**把首选平台念出来
  /// （「网易云优先 · 3源」）—— 只写「三平台」时，用户把 QQ 拖到第一位后
  /// 那一行毫无变化，排序就像没生效一样。拖完一看标签就知道谁在前面。
  String get chipLabel {
    if (enabled.isEmpty) return '未选择来源';
    final first = enabled.first.label;
    if (enabled.length == 1) return first;
    return '$first优先 · ${enabled.length}源';
  }
}

/// 把图床地址统一升到 https，并顺手修掉酷我老图床的域名。
///
/// 酷我有一半封面走 http://img*.sycdn.kuwo.cn/...：这个域名 **只有 http**，
/// 直接把协议换成 https 之后 DNS 根本不解析（2026-11-06 实测 img1/img3
/// 的 https 全部 fetch failed，而同一路径换成 img*.kuwo.cn 立刻 200）。
/// 表现就是酷我专辑页、单曲行的封面全是占位块。先把主机名搬回 *.kuwo.cn
/// 再升级协议即可。
String secureImageUrl(String url) {
  if (url.isEmpty) return '';
  var u = url;
  if (u.startsWith('//')) u = 'https:' + u;
  // img*.kwcdn.kuwo.cn 是同一台机器的另一个名字，也只有 http。
  final sycdn = RegExp(
    r'^(https?)://([a-z0-9-]+)\.(?:sycdn|kwcdn)\.kuwo\.cn/',
    caseSensitive: false,
  );
  final m = sycdn.firstMatch(u);
  if (m != null) {
    final host = m.group(2)!;
    u = '${m.group(1)}://$host.kuwo.cn/${u.substring(m.end)}';
  }
  if (u.startsWith('http://')) u = 'https://' + u.substring(7);
  return u;
}

/// 按显示尺寸向图床要一张「够用就好」的图。
///
/// 列表缩略图（44–64dp）此前一律拉原图（网易云常见 1000×1000、上百 KB）：
/// 解码虽然按 memCacheWidth 缩了，但下载字节与握手都白付，滚动一串卡片时
/// 尤其明显。这里按目标物理像素在各家图床的尺寸口子上就近取一档（只往大取，
/// 避免糊），把下载量压下来，封面自然出得快。
///
/// 只对「能改尺寸」的几家动手；未知域名与自建库（Subsonic 的 size 参数）
/// 原样返回。分档刻意取各家**真实存在**的尺寸，乱填会 404（酷我 / 酷狗尤其）。
String coverRequestUrl(String url, {required int px}) {
  if (url.isEmpty || px <= 0) return url;
  var u = secureImageUrl(url);

  int pick(List<int> allowed) {
    for (final a in allowed) {
      if (a >= px) return a;
    }
    return allowed.last;
  }

  if (u.contains('music.126.net')) {
    final p = pick(const [120, 200, 300, 400, 600, 800, 1024]);
    if (u.contains('param=')) {
      u = u.replaceAll(RegExp(r'param=[^&]*'), 'param=${p}y$p');
    } else {
      u = u.contains('?') ? '$u&param=${p}y$p' : '$u?param=${p}y$p';
    }
    return u;
  }
  if (u.contains('kugou.com')) {
    // softhead（歌手头像）只有 480/1024 两档，乱填 240 会 404；
    // stdmusic（歌曲封面）才有 240。
    if (u.contains('/softhead/')) {
      final p = pick(const [480, 1024]);
      return u.replaceAllMapped(
        RegExp(r'/softhead/\d+/'),
        (m) => '/softhead/$p/',
      );
    }
    final p = pick(const [240, 480, 1024]);
    if (u.contains('{size}')) {
      u = u.replaceAll('{size}', '$p');
    }
    return u.replaceAllMapped(
      RegExp(r'/stdmusic/\d+/'),
      (m) => '/stdmusic/$p/',
    );
  }
  if (u.contains('kuwo.cn')) {
    final p = pick(const [120, 240, 500, 1000]);
    return u.replaceAllMapped(
      RegExp(r'/(starheads|albumcover)/\d+/'),
      (m) => '/${m.group(1)}/$p/',
    );
  }
  if (u.contains('gtimg.cn') || u.contains('qq.com')) {
    // QQ 的图床按资源类型分档：T001（歌手头像）、T002（专辑）有 800×800；
    // T003（歌单 / 榜单封面）最大只到 500×500 —— 请求 800 会直接 404，
    // 表现就是「高分屏上发现页的榜单封面全是占位」。所以 T003 只往 500 取。
    final isPlaylistCover = u.contains('T003R');
    final p = pick(
      isPlaylistCover ? const [150, 300, 500] : const [150, 300, 500, 800],
    );
    return u.replaceAllMapped(
      RegExp(r'(T00[0-9])R\d+x\d+M000'),
      (m) => '${m.group(1)}R${p}x${p}M000',
    );
  }
  return u;
}

/// 酷我的文本字段带着网页实体和一层多余的转义（实测 Six&nbsp;Degrees、
/// 派伟俊\u0026周杰伦、派伟俊\&周杰伦），原样摆进标题就是乱码。
///
/// 酷我三个解析层（搜索 / 单曲 / 专辑详情）原来各写一份，漏一个字段就漏一处
/// 乱码，所以收成这一个函数，谁都别再自己写。
String decodeKuwoText(String raw) {
  if (raw.isEmpty) return '';
  var text = raw;
  const map = <String, String>{
    '&nbsp;': ' ',
    '&amp;': '&',
    '&lt;': '<',
    '&gt;': '>',
    '&quot;': '"',
    '&#39;': "'",
    '&apos;': "'",
    r'\u0026': '&',
    r'\&': '&',
  };
  map.forEach((k, v) => text = text.replaceAll(k, v));
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}
