import 'music_feed.dart';
import 'music_platform.dart';

/// 搜索页的四个类型卡（第五格是「听书」，见 `lib/ui/music_search_view.dart`）。
///
/// 换类型换的是**数据结构**，不是在同一个列表上过滤：歌名和专辑名会撞
/// （《范特西》既是专辑也是歌），在客户端拿关键字去筛只会得到一张两边都不像
/// 的表。所以每个类型各自打一次源站接口，行模型也不一样
/// （[MusicSearchRow.song] / [MusicSearchRow.playlist] 各自可空）。
///
/// 2026-11-04 实测（UA Chrome/120、不带 cookie）：这四类五家全通 —— QQ 歌单走
/// musicu DoSearchForQQMusicDesktop + search_type:3，咪咕没有关键词歌单口、退到
/// 「歌单广场」。MV 整个下掉了：只有网易云/QQ/酷狗有，酷我还要 kw_token，留着
/// 它等于在分段上摆一个半残的格子。
enum MusicSearchKind {
  song('歌曲'),
  playlist('歌单'),
  album('专辑'),
  artist('艺术家');

  const MusicSearchKind(this.label);

  /// 类型卡上的两三个字。
  final String label;
}

/// 搜索页能问的五家源站。
///
/// 和 [MusicPlatform] 分开是有意的：那个枚举是**首页推荐**的取数平台，
/// 只加不改地背着落盘值；搜索能问的源比它能取数的源多一家（咪咕），而咪咕
/// 连试听地址都不给。两者只在「这一行能不能播」这一点上相交，见 [platform]。
enum MusicSearchSource {
  netease('wy', '网易云', MusicPlatform.netease),
  qq('qq', 'QQ音乐', MusicPlatform.qq),
  kuwo('kw', '酷我音乐', MusicPlatform.kuwo),
  kugou('kg', '酷狗音乐', MusicPlatform.kugou),
  migu('mg', '咪咕音乐', null);

  const MusicSearchSource(this.id, this.label, this.platform);

  /// 与 [MusicPlatform.id] 对齐的短标识（用于行数据、日志）。
  final String id;

  /// 平台胶囊上的名字。
  final String label;

  /// 播放链路上的平台身份；null = 只能检索、不能播放。
  final MusicPlatform? platform;

  /// 这一家的结果能不能进播放队列。
  bool get playable => platform != null;

  /// 从落盘的短 id（'wy'/'qq'…）反查搜索源；认不出来返回 null。
  static MusicSearchSource? tryOfId(String id) {
    for (final s in values) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// 从播放平台反查搜索源；认不出来返回 null。
  static MusicSearchSource? tryOfPlatform(MusicPlatform platform) {
    for (final s in values) {
      if (s.platform == platform) return s;
    }
    return null;
  }

  /// 取不到时回落到网易云 —— 只在「解析出来的歌没有来源」这种坏数据上发生。
  static MusicSearchSource ofPlatform(MusicPlatform platform) =>
      tryOfPlatform(platform) ?? MusicSearchSource.netease;
}

/// 搜索页的一行。
///
/// 五种类型共用一个行模型，是因为列表长得一样（封面 + 标题 + 副标题 + 右侧
/// 小字），不一样的只有「点下去干什么」：[song] 非空就能播，[playlist] 非空
/// 就能直接打开；专辑/歌手行没有 playlist，靠 [detailable] 现包一张（见
/// [detailPlaylist]）。能点开的是网易云/酷狗/QQ 的专辑、网易云/酷狗/QQ 的
/// 歌手，以及网易云/酷狗/QQ 的歌单；酷我、咪咕的歌单与专辑行只有名字封面。
class MusicSearchRow {
  const MusicSearchRow({
    required this.kind,
    required this.source,
    required this.id,
    this.mid = '',
    required this.title,
    this.subtitle = '',
    this.cover = '',
    this.meta = '',
    this.quality = '',
    this.song,
    this.playlist,
    this.popularity,
    this.isOriginal,
    this.versionNote = '',
    this.platformRank,
  });

  final MusicSearchKind kind;
  final MusicSearchSource source;

  /// 源站 id 的字符串形式（歌 id / 歌单 id / 专辑 id / 歌手 id）。
  final String id;

  /// QQ 的 mid（albumMid / singerMid）。QQ 的曲目接口只认 mid，不认数字 id。
  final String mid;

  final String title;

  /// 歌手 / 创建者 / 曲目数那一行。
  final String subtitle;

  final String cover;

  /// 右侧小字：时长 / N 首 / 播放量。
  final String meta;

  /// 音质标签（只有 QQ / 酷狗 / 酷我给得出来，其余留空）。
  final String quality;

  /// 能直接播的一手。
  final MusicSong? song;

  /// 能打开的整张歌单（目前只有网易云与酷狗给匿名曲目接口）。
  final MusicPlaylist? playlist;

  /// 0..100 归一化平台热度；null = 平台没给。
  final int? popularity;

  /// true = 平台明确标注原唱，false = 明确标注翻唱，null = 未知。
  final bool? isOriginal;

  /// 平台给的副标题 / 别名 / 版本提示（如 "(Live)"、"伴奏"、"DJ版"）。
  final String versionNote;

  /// 该行在自身平台返回结果里的 0 基名次；null = 非平台检索结果。
  final int? platformRank;

  bool get playable => song != null;

  bool get openable => playlist != null;

  /// 复制一行并覆盖指定字段（全部可选，兼容旧调用）。
  MusicSearchRow copyWith({
    MusicSearchKind? kind,
    MusicSearchSource? source,
    String? id,
    String? mid,
    String? title,
    String? subtitle,
    String? cover,
    String? meta,
    String? quality,
    MusicSong? song,
    MusicPlaylist? playlist,
    int? popularity,
    bool? isOriginal,
    String? versionNote,
    int? platformRank,
  }) => MusicSearchRow(
    kind: kind ?? this.kind,
    source: source ?? this.source,
    id: id ?? this.id,
    mid: mid ?? this.mid,
    title: title ?? this.title,
    subtitle: subtitle ?? this.subtitle,
    cover: cover ?? this.cover,
    meta: meta ?? this.meta,
    quality: quality ?? this.quality,
    song: song ?? this.song,
    playlist: playlist ?? this.playlist,
    popularity: popularity ?? this.popularity,
    isOriginal: isOriginal ?? this.isOriginal,
    versionNote: versionNote ?? this.versionNote,
    platformRank: platformRank ?? this.platformRank,
  );

  /// 这一行点下去能不能打开曲目页（专辑 / 歌手）。
  ///
  /// 要求源站给了匿名曲目接口。2026-11-04 实测：网易云 / 酷狗 / QQ /
  /// 酷我 / 咪咕 的**专辑**都给得出来；歌手仍只有网易云 / 酷狗 / QQ 有口。
  bool get detailable {
    if (kind != MusicSearchKind.album && kind != MusicSearchKind.artist) {
      return false;
    }
    // QQ 的专辑走 mid（2026-11-04 实测：fcg_v8_album_detail_cp 匿名可取，
    // 曲目在 data.getSongInfo[]；musicu 的 GetAlbumSongList 反而不给）。
    if (source == MusicSearchSource.qq) {
      // 专辑：albumMid 在 mid 里（smartbox 那几条 id 是数字，只有 mid 能用）；
      // 歌手：只有 smartbox 给了 singerMid，拿它问 GetSingerSongList。
      if (kind == MusicSearchKind.album && mid.isNotEmpty) return true;
      if (kind == MusicSearchKind.artist && mid.isNotEmpty) return true;
    }
    // 2026-11-04：酷我 albuminfo / 咪咕 queryAlbumSong 都实测可取曲目；
    // 歌手的酷我/咪咕仍没有匿名口，只有专辑能开。
    if ((source == MusicSearchSource.kuwo ||
            source == MusicSearchSource.migu) &&
        kind == MusicSearchKind.album) {
      return int.tryParse(id) != null;
    }
    final numeric =
        (source == MusicSearchSource.netease ||
            source == MusicSearchSource.kugou) &&
        int.tryParse(id) != null;
    return numeric;
  }

  /// 把专辑/歌手行包成 [MusicPlaylist]，复用歌单详情页那条渲染与播放链路
  /// （封面 + 标题 + 「播放全部」+ 序号行都现成，不另造一页）。
  ///
  /// kind 写 'album' / 'artist'，`MusicFeed.songsOf` 据此选接口。曲目数从 meta
  /// 的「11 首」里抠，抠不到就留 0 —— 页面只是少一行小字，不影响取歌。
  MusicPlaylist? detailPlaylist() {
    if (!detailable) return null;
    // 咪咕在搜索源里 platform 是 null（它不能播），但专辑/歌单详情是有的，
    // 所以这里单独补回 MusicPlatform.migu，只给详情页取曲目用。
    final platform =
        source.platform ??
        (source == MusicSearchSource.migu ? MusicPlatform.migu : null);
    final n = int.tryParse(id) ?? 0;
    final numeric = n > 0;
    if (platform == null || (!numeric && id.isEmpty)) return null;
    final count = RegExp(r'^(\d+)\s*首').firstMatch(meta);
    // QQ 一律把 mid 带下去：数字 id 在它的曲目接口里没用。
    final qqMid = mid.isNotEmpty ? mid : (numeric ? '' : id);
    return MusicPlaylist(
      id: numeric ? n : 0,
      mid: qqMid,
      name: title,
      cover: cover,
      desc: subtitle,
      quality: quality,
      trackCount: count == null ? 0 : int.parse(count.group(1)!),
      source: platform,
      kind: kind == MusicSearchKind.album ? 'album' : 'artist',
    );
  }
}

/// 播放量 / 曲目数的紧凑写法：37180939 → 3718 万。
///
/// 搜索页的右侧只有 60dp 宽，写全数字会把标题挤成省略号；而这里要回答的是
/// 「这张专辑值不值得点」，量级对了就够。
String compactCount(int n) {
  if (n <= 0) return '';
  if (n >= 100000000) {
    final v = n / 100000000;
    return '${v.toStringAsFixed(v >= 10 ? 0 : 1)}亿';
  }
  if (n >= 10000) {
    final v = n / 10000;
    return '${v.toStringAsFixed(v >= 100 ? 0 : 1)}万';
  }
  return '$n';
}
