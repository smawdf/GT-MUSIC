/// 曲目级多源聚合：同一首歌在不同平台上的副本。
///
/// 和 `lib/failover.dart` 的分工，一句话说清：
/// * **failover（链路级）**：同一个 rid，换一条接口去解析。酷我的两条签名口
///   挂了一条，另一条还能出地址 —— 用户点的是同一首歌，他没换歌。
/// * **track_group（曲目级）**：同一个曲目，换一个平台去拿。网易云这首下架了，
///   酷我上还有对面那张专辑 —— 对用户来说还是「同一首歌」，但 rid 全变了。
///
/// 为什么不合并成一个东西：链路级的候选**一定是同一段音频**（同 rid，能对时长），
/// 曲目级的候选**是另一段音频**（不同母带、不同时长，可能差两秒）。混在一个
/// 列表里排序，就会拿「网易云的 3:41」去对「酷我的 3:39」判同一段，然后按
/// 权重选一个把用户听到一半的歌切走。两个概念必须分层，哪怕它们都叫「换源」。
///
/// 归一化规则是这套东西里最容易出错的地方：`（Live版）`、`[Remastered]`、
/// `feat. XX` 这些后缀会让同一首歌在三个平台上变成三个 key。所以 [trackKeyOf]
/// 先剥括号内容、再去标点、全角转半角，最后统一小写 —— 宁可把两首同名歌并成
/// 一组（用户在副本列表里一眼能看出来选错），也不要让同一首歌散成三份。
library;

/// 归一化后的曲目键：`title|artist`。
String trackKeyOf(String title, String artist) =>
    '${_normTitle(title)}|${_normArtist(artist)}';

String _normTitle(String raw) {
  var s = _base(raw);
  // 括号里的东西基本都是版本说明，不是歌名的一部分。
  s = s.replaceAll(RegExp(r'\([^)]*\)|（[^）]*）|\[[^\]]*\]|【[^】]*】'), ' ');
  // 歌名里常见的「- Live」「- Remastered」尾巴。
  s = s.replaceAll(RegExp(r'\s+-\s+.*$'), ' ');
  return _squeeze(s);
}

String _normArtist(String raw) {
  var s = _base(raw);
  // 多位歌手的分隔符在三个平台各写各的，统一按「第一歌手」比对：
  // 合唱曲目只有第一歌手稳定，后面的顺序会变。
  // 注意顺序：写成 \bft\.\b 时，尾部那个边界在「ft. 王菲」里落不到（. 和空格
  // 都不是 word char），整条分支就废了，结果是「陈奕迅ft王菲」这种残字被当成歌手名。
  s = s
      .split(RegExp(r'[/、,，&;；]|\b(?:feat|ft)\b\.?', caseSensitive: false))
      .first;
  return _squeeze(s);
}

String _base(String raw) {
  final sb = StringBuffer();
  for (final r in raw.trim().runes) {
    // 全角 ASCII 段（！到～）压回半角，中文标点原样留着交给下一步删掉。
    sb.writeCharCode(r >= 0xFF01 && r <= 0xFF5E ? r - 0xFEE0 : r);
  }
  return sb.toString().toLowerCase();
}

String _squeeze(String s) =>
    s.replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '').trim();

/// 一条候选：某平台上「可能是这首歌」的那一条。
class TrackCandidate {
  const TrackCandidate({
    required this.sourceId,
    required this.rid,
    required this.title,
    required this.artist,
    this.quality = '',
    this.seconds = 0,
  });

  final String sourceId;
  final String rid;
  final String title;
  final String artist;

  /// 音质标签（`flac` / `320k` / `128k`），空表示源站没说。
  final String quality;

  /// 源站报的时长（秒），0 = 不知道。聚合时不拿它判同一首歌 —— 不同母带
  /// 差一两秒是常态，拿它当判据会把正版专辑和翻唱版判成两首。
  final int seconds;
}

/// 一个曲目副本。
class TrackCopy {
  const TrackCopy({
    required this.sourceId,
    required this.rid,
    required this.quality,
  });

  final String sourceId;
  final String rid;
  final String quality;

  @override
  String toString() => '$sourceId:$rid${quality.isEmpty ? '' : ' @$quality'}';
}

/// 一组「同一首歌」。
class TrackGroup {
  TrackGroup({
    required this.key,
    required this.title,
    required this.artist,
    required List<TrackCopy> copies,
  }) : copies = List<TrackCopy>.unmodifiable(copies);

  final String key;
  final String title;
  final String artist;
  final List<TrackCopy> copies;

  bool get isEmpty => copies.isEmpty;
  int get length => copies.length;

  @override
  String toString() => 'TrackGroup($title / $artist × ${copies.length})';
}

/// 把候选列表聚成组，保持首次出现的顺序（搜索结果的相关度顺序比字母序有用）。
List<TrackGroup> groupTracks(Iterable<TrackCandidate> items) {
  final order = <String>[];
  final buckets = <String, List<TrackCandidate>>{};
  for (final c in items) {
    if (c.rid.trim().isEmpty) continue;
    final key = trackKeyOf(c.title, c.artist);
    if (key == '|') continue;
    buckets
        .putIfAbsent(key, () {
          order.add(key);
          return <TrackCandidate>[];
        })
        .add(c);
  }
  return <TrackGroup>[
    for (final key in order)
      TrackGroup(
        key: key,
        title: buckets[key]!.first.title,
        artist: buckets[key]!.first.artist,
        copies: <TrackCopy>[
          for (final c in buckets[key]!)
            // 同一平台同一条 rid 出现两次（搜索分页重叠）只留一条。
            if (buckets[key]!
                    .where((o) => o.sourceId == c.sourceId && o.rid == c.rid)
                    .first ==
                c)
              TrackCopy(sourceId: c.sourceId, rid: c.rid, quality: c.quality),
        ],
      ),
  ];
}

/// 挑一条能解析出来的副本。
///
/// 排序口径复用听书那边的「权重 = 可用性」：长期能出地址的链路先试，
/// 冷却中的链路自然排在后面（[availability] 由调用方接 `SourceRouter.stat`）。
/// 解析全部失败时把最后一次的错误原样抛出 —— 让上层显示「全都取不到」，
/// 而不是拿一个空地址去喂播放器（那会静默 404 流、时长恒 0）。
class TrackResolver {
  TrackResolver({
    required this.sourceIds,
    required this.availabilityOf,
    required this.resolve,
  });

  /// 参与聚合的音源（按展示顺序）。
  final List<String> sourceIds;

  /// 某条链路的可用性（0..1）。不做跨平台归一化，只用它排序。
  final double Function(String sourceId) availabilityOf;

  /// 真正去换直链。失败抛异常。
  final Future<String> Function(TrackCopy copy) resolve;

  List<TrackCopy> order(TrackGroup g) {
    final list = List<TrackCopy>.of(g.copies);
    list.sort((a, b) {
      // 先按可用性降序，同分按音质（flac > 320k > 128k > 未知），再按原序。
      final byScore = availabilityOf(b.sourceId)
          .compareTo(availabilityOf(a.sourceId));
      if (byScore != 0) return byScore;
      return _qualityRank(b.quality).compareTo(_qualityRank(a.quality));
    });
    return list;
  }

  static int _qualityRank(String q) {
    final s = q.toLowerCase();
    if (s.contains('flac') || s.contains('lossless')) return 3;
    if (s.contains('320')) return 2;
    if (s.contains('128')) return 1;
    return 0;
  }

  /// 依次尝试，返回第一条成功的地址与该副本。全失败时抛出最后一个错误。
  Future<({String url, TrackCopy copy})> resolveBest(TrackGroup g) async {
    Object? last;
    for (final copy in order(g)) {
      try {
        final url = await resolve(copy);
        if (url.trim().isNotEmpty) return (url: url, copy: copy);
        last = StateError('空地址：$copy');
      } catch (e) {
        last = e;
      }
    }
    throw last ?? StateError('这一组没有任何可用副本');
  }
}
