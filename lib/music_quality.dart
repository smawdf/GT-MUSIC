import 'music_platform.dart';

/// 音质档位。
///
/// 为什么是枚举而不是几个散字符串：档位要能比较高低（[rank]）——「首选无损，
/// 取不到退 320k」这句话本身就是一次排序，散着写字符串迟早把顺序写反。
///
/// [id] 是落盘值，**改名会同时弄丢用户偏好与换链结果**，只加不改。
///
/// 枚举的顺序是**从高到低**，界面上的呈现顺序另由 [tiersOf] 负责（从低到高）：
/// 一个是能力表，一个是控件的排列，别混。
enum MusicQuality {
  master(id: 'master', code: 'Master', label: '母带', rank: 7),
  hires(id: 'hires', code: 'Hi-Res', label: 'Hi-Res', rank: 6),
  flac24bit(id: 'flac24bit', code: '24Bit', label: '24Bit', rank: 5),
  atmos(id: 'atmos', code: 'Atmos', label: '全景声', rank: 4),
  flac(id: 'flac', code: 'FLAC', label: '无损', rank: 3),
  k320(id: '320k', code: '320K', label: '320k', rank: 2),
  k128(id: '128k', code: '128K', label: '128k', rank: 1);

  const MusicQuality({
    required this.id,
    required this.code,
    required this.label,
    required this.rank,
  });

  /// 落盘标识 + 换链参数。
  final String id;

  /// 音质表左侧那枚小牌上的写法（Master / Atmos / Hi-Res / 24Bit / FLAC /
  /// 320K / 128K）。与 [label] 分开而不是复用它：label 是句子里的词（设置页
  /// 摘要写「网易云 无损」），code 是招牌 —— 招牌要一眼看出「这是哪一档」，
  /// 不认中文的人也认得出 FLAC 与 320K 的差别。
  final String code;

  /// 界面上的一行字（弹出菜单里也就两三个字符的宽度）。
  final String label;

  /// 档位高低：数字越大越好。降级只往下走，见 [ladderFor]。
  final int rank;

  static MusicQuality? tryOf(String? id) {
    for (final q in values) {
      if (q.id == id) return q;
    }
    return null;
  }

  /// 每个平台真实能取到的档位，**从低到高**（也就是控件的排列顺序）。
  ///
  /// - 网易云：ikun 换链原生收 `quality`，128k / 320k / flac / **atmos** /
  ///   **master** 五档实测可拿。`master` 是**真母带**（实测 FLAC STREAMINFO
  ///   192kHz / 2ch / 24bit，一首 5 分钟的谱面 213MB）。`atmos` 是 6ch/16bit 的
  ///   5.1 flac、没有 Atmos 元数据、MIME 还错标成 octet-stream —— 但它进了表：
  ///   在 Android 14 的模拟器上实测，平台 FLAC 解码器（`c2.android.flac.decoder`）
  ///   按 44100 Hz / 6 channels 配置后能正常播完，ExoPlayer 在写 AudioTrack 之前
  ///   就把 6ch 下混成立体声（audio_flinger 里活跃 track 是 `Chn mask 00000003`），
  ///   不报错。代价是体积：一首 2 分 43 秒的 5.1 flac 就有 30MB（实测 1.5 Mbps），
  ///   比同曲无损大三倍，所以默认不选，退档时也不拿它垫背（见 [ladderFor]）。
  /// - QQ：官方 vkey 直连（lib/music_qq_direct.dart）。匿名只给**免费歌的
  ///   128K**（filename `M500`）；320K(`M800`) / FLAC(`F000`) 与会员歌一律
  ///   回 `result:104003`、purl 空串。三档仍留在表里（登录后按会员身份能取），
  ///   默认档因此定在 128K —— 否则每次播放都先白跑一次 320K 再退。
  /// - 酷狗：`playInfo` 的 `extra` 里一次给出四档 hash（`128hash`/`320hash`/
  ///   `sqhash`/`highhash`），换 hash 走 trackercdn 就是换档 —— 四档都有，
  ///   最高那档 highhash 是 24bit flac（实测 bitRate≈1.82 Mbps），登记为
  ///   **flac24bit（24Bit）** 档；同时保留 Hi-Res 档名（脚本声明的 hires 也取
  ///   highhash），两者实测都按 24Bit 回报。官方的
  ///   「蝰蛇母带」不在这两个匿名接口里出现（`playInfo.extra` 与
  ///   `search/song.trans_param` 都没有母带 hash），所以 Hi-Res 就是匿名顶点。
  ///
  /// 档位是**上限不是保证**：版权曲匿名一律 `status=2`，照样退到更低档、退不动
  /// 就抛错换源。
  /// 全平台统一档位（低 → 高）：app 现有的这七档，五家一样可选。
  ///
  /// 这不是“每家都真能取到七档”，而是“每家都给同样的选择面”：选到该平台拿
  /// 不到的档时，取链沿 [ladderFor] 往下退，界面显示的始终是**实际拿到的档**
  /// （见 Resolved.quality）。以前按家裁剪（QQ 只到无损、酷我只三档）会让用户
  /// 在不同平台看到不同的表，同一个设置项却少几行，体验不一致。
  static const List<MusicQuality> appTiers = <MusicQuality>[
    k128,
    k320,
    flac,
    atmos,
    flac24bit,
    hires,
    master,
  ];

  static const Map<MusicPlatform, List<MusicQuality>> byPlatform =
      <MusicPlatform, List<MusicQuality>>{
        MusicPlatform.netease: appTiers,
        MusicPlatform.qq: appTiers,
        MusicPlatform.kugou: appTiers,
        MusicPlatform.kuwo: appTiers,
        MusicPlatform.migu: appTiers,
      };

  /// 每个平台**真实能请求到的上限**（低 → 高），[ladderFor] 只在这张表里退档。
  ///
  /// 与 [byPlatform] 分工：[byPlatform] 是**界面选择面**（七档全摆，人人可选）；这张
  /// 是**链路能力面**，决定「该不该向一个平台要某一档」，不向它索要拿不到的档。
  ///
  /// 取值来自两份主力社区音源 ikun音源 v26 / 聆澜音源 v8.7.0 的 `MUSIC_QUALITY`
  /// 声明取并集，再按 preload 白名单（`assets/lx/lx-preload.js` 的 SUPPORT_QUALITYS）
  /// 收敛：
  ///   · 网易云 / QQ / 酷狗：两个脚本都声明齐七档（QQ 多出的 atmos_plus 不在七档闭集，丢弃）；
  ///   · 酷我：两个脚本都只到 Hi-Res，无全景声、无母带；
  ///   · 咪咕：只有聆澜声明；已在 preload 白名单放开 24Bit —— 128k/320k/无损/24Bit/Hi-Res。
  static const Map<MusicPlatform, List<MusicQuality>> capabilities =
      <MusicPlatform, List<MusicQuality>>{
        MusicPlatform.netease: appTiers,
        MusicPlatform.qq: appTiers,
        MusicPlatform.kugou: appTiers,
        MusicPlatform.kuwo: <MusicQuality>[k128, k320, flac, flac24bit, hires],
        MusicPlatform.migu: <MusicQuality>[k128, k320, flac, flac24bit, hires],
      };

  /// 音质表从上到下的排列：**招牌顺序**，不是 [rank] 的高低顺序。
  ///
  /// MeiloX 那张「播放音质」表就是这七行：母带 → 全景声 → 高解析 → 24Bit →
  /// 无损 → 320K → 128K。Atmos 排在 Hi-Res 前、24Bit 后，因为宣传口径里它是
  /// 「空间音频」这一档（比码率更值钱），但 [rank] 里它低于 Hi-Res —— rank 只管
  /// 「降级往哪走」，两件事别混。
  static const List<MusicQuality> displayOrder = <MusicQuality>[
    master,
    atmos,
    hires,
    flac24bit,
    flac,
    k320,
    k128,
  ];

  /// 这个平台的档位表，从低到高。认不出的平台按最保守的三档给。
  static List<MusicQuality> tiersOf(MusicPlatform platform) =>
      byPlatform[platform] ?? const <MusicQuality>[k128, k320, flac];

  /// 这个平台给不给这一档（落盘值校验要用：`qq:hires` 是坏数据）。
  static bool supports(MusicPlatform platform, MusicQuality q) =>
      capabilities[platform]?.contains(q) ?? false;

  /// 这个平台的最高档（「每个厂商的最高的」就是它）。
  static MusicQuality highestOf(MusicPlatform platform) {
    final tiers = tiersOf(platform);
    return tiers.isEmpty ? k128 : tiers.last;
  }

  /// 从 [wanted] 往下的降级顺序（含自己，不含更高的档，也不含该平台拿不到的
  /// 档），**从高到低**，第一个就是先试的那一档。
  ///
  /// 只要「往下退」不要「往上试」：用户选 320k 是嫌无损费流量，链路悄悄给他
  /// 换回 flac 属于违背偏好，流量账单会替用户记住这件事。
  ///
  /// [exact] = 只给这一档，不往下退。跨平台换源（`lib/cross_source.dart`）把
  /// 档位放在外层——它要的是「这一档在所有平台上都问过之后才许降」，链路内部
  /// 再自己退档，顺序就变成「在第一个平台上先退到 128k」，跟用户说的相反。
  static List<MusicQuality> ladderFor(
    MusicPlatform platform,
    MusicQuality wanted, {
    bool exact = false,
    List<MusicQuality>? capability,
  }) {
    if (exact) return List<MusicQuality>.unmodifiable(<MusicQuality>[wanted]);
    // 默认按平台的真实能力面退；单条内置链路可以传 [capability] 收窄到自己那一套
    // （比如内置网易云换链 API 没有 Hi-Res / 24Bit，不必替它白问两档）。
    final tiers =
        capability ??
        capabilities[platform] ??
        const <MusicQuality>[k128, k320, flac];
    final out = <MusicQuality>[];
    for (final q in tiers.reversed) {
      if (q.rank > wanted.rank) continue;
      // 全景声只在自己被选中时才试。母带取不到就拿它顶，换回来的是一份三倍
      // 体积、还要被下混成立体声的 16bit 文件 —— 比直接退无损更差。
      if (q == atmos && wanted != atmos) continue;
      out.add(q);
    }
    return List<MusicQuality>.unmodifiable(out);
  }
}

/// 每个平台的首选音质。**这就是「按平台默认音质」的全部实现。**
///
/// 默认档按「代价 / 收益」挑，不按「哪个最响」挑：
/// - 网易云：ikun 换链原生收 `quality`，默认无损；
/// - QQ：官方直连匿名只到免费歌的 128K（320K/无损要会员），默认 128K；登录
///   以后想听更高档，在设置里自己选 —— 选了就按选的试，拿不到再退回来；
/// - 酷狗：四档都能拿，但 Hi-Res 一首歌 58MB、无损 32MB，默认 320k；要更高
///   自己在设置里选，选了就按选的来。
///
/// 值对象而不是往 [AppState] 里塞三个字段：解析规则（认不出的 id 丢掉、缺项补
/// 默认）全是纯函数，可以不起 widget 直接测。
class MusicQualityPrefs {
  const MusicQualityPrefs(this._byPlatform);

  /// 只存「与默认档不同」的那些平台，没动过的平台永远跟着新默认走。
  final Map<MusicPlatform, MusicQuality> _byPlatform;

  static const Map<MusicPlatform, MusicQuality> defaults =
      <MusicPlatform, MusicQuality>{
        MusicPlatform.netease: MusicQuality.flac,
        MusicPlatform.qq: MusicQuality.flac,
        MusicPlatform.kugou: MusicQuality.k320,
        MusicPlatform.kuwo: MusicQuality.k320,
        // 咪咕没有匿名链路也没有可播曲目，先跟酷我同档；缺这一项
        // [of] 的 `defaults[p]!` 会对 `mg:` rid 直接抛 null 断言。
        MusicPlatform.migu: MusicQuality.k320,
      };

  /// 设置页出控件的平台：只给「真有得选」（≥ 2 档）的平台出一行，免得摆了
  /// 控件却改不动。
  ///
  /// 判据是「平台自己有档位表」（[MusicQuality.byPlatform] 的键），不是
  /// 「tiersOf 能给出几档」：认不出的平台会拿到保守的三档兜底，那样连规则源
  /// 都会被算成有得选，而它的偏好根本无处可落。
  static List<MusicPlatform> get selectable {
    final tiers = MusicQuality.byPlatform;
    return <MusicPlatform>[
      for (final p in MusicPlatform.values)
        if ((tiers[p]?.length ?? 0) > 1) p,
    ];
  }

  /// 从没设置过（也是所有「读不出东西」的落点）。
  static const MusicQualityPrefs initial = MusicQualityPrefs(
    <MusicPlatform, MusicQuality>{},
  );

  MusicQuality of(MusicPlatform p) => _byPlatform[p] ?? defaults[p]!;

  /// 这首歌该按哪一档换链。
  ///
  /// rid 认不出来（听书 `书号:回号`、规则源、自建库）返回 null —— 那些链路
  /// 本来就没有档位可选，硬塞一个档位只会让它们多记一次无意义的失败。
  MusicQuality? forRid(String rid) {
    final p = MusicPlatform.fromRid(rid);
    return p == null ? null : of(p);
  }

  /// 改一个平台的档位，返回新值（原值不可变）。
  MusicQualityPrefs withQuality(MusicPlatform p, MusicQuality q) {
    final next = Map<MusicPlatform, MusicQuality>.of(_byPlatform);
    if (defaults[p] == q) {
      next.remove(p);
    } else {
      next[p] = q;
    }
    return MusicQualityPrefs(next);
  }

  /// 落盘形式：`wy:flac,qq:320k`。与默认档相同的平台不写 —— 改写默认档之后，
  /// 没动过设置的用户会跟着新默认走，而不是被一份旧偏好钉死。
  String encode() {
    final parts = <String>[];
    for (final p in MusicPlatform.values) {
      final q = _byPlatform[p];
      if (q == null || q == defaults[p]) continue;
      parts.add('${p.id}:${q.id}');
    }
    return parts.join(',');
  }

  /// 解析落盘值。认不出的平台 id / 档位 id 一律丢掉，绝不让一个坏值把整条
  /// 偏好读空（[MusicPlatform.tryOf] 同样的理由：旧数据必须能读）。
  ///
  /// **档位不再按平台过滤**：表上七档一律可选（用户要「级别够全」），选了
  /// `wy:hires` 也照存 —— 换链时 [MusicQuality.ladderFor] 只在这个平台自己的
  /// 档位表里挑 ≤ 该档的那几级，拿不到就自然降级，不会白试一档，也不会空表。
  /// 能被丢掉的只剩「认不出的平台 id / 档位 id」这两种真坏值。
  factory MusicQualityPrefs.decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return initial;
    final map = <MusicPlatform, MusicQuality>{};
    for (final part in raw.split(',')) {
      final cut = part.indexOf(':');
      if (cut <= 0) continue;
      final p = MusicPlatform.tryOf(part.substring(0, cut).trim());
      final q = MusicQuality.tryOf(part.substring(cut + 1).trim());
      if (p != null && q != null) map[p] = q;
    }
    return map.isEmpty ? initial : MusicQualityPrefs(map);
  }

  /// 设置页的摘要：`网易云 无损 · QQ音乐 128k · 酷狗 320k · 酷我音乐 320k`。
  String summary() =>
      selectable.map((p) => '${p.label} ${of(p).label}').join(' · ');
}
