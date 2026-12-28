import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'core/anim_scope.dart';
import 'lyric_fallback.dart';
import 'lyric_script.dart';
import 'music_kugou.dart';
import 'music_kuwo.dart';
import 'music_lyrics.dart';
import 'music_migu.dart';
import 'music_netease.dart';
import 'music_platform.dart';
import 'music_qq.dart';
import 'subsonic.dart';

/// 把 B 站视频标题洗成可用于歌词搜索 / 换源检索的歌名。
///
/// 搜索结果常见「【Hi-Res】《晴天》现场版 MV」「【4K】｜《晴天》- 周杰伦」这类
/// 前缀，直接拿去查词或换源会被 UP 主名和画质标签污染。规则与迷你条共用：
/// 先剥方括号，再优先取书名号里的歌名；没有书名号时取竖线前的第一段。
///
/// 放在这里而不是 `lyrics_view.dart`：查询参数的构造是
/// [ActiveLyricController] 的职责，界面只负责画。`lyrics_view.dart` 会把它
/// 原样 `export` 出去，老的 `import 'lyrics_view.dart' show cleanBiliTitle;`
/// 一行都不用改。
String cleanBiliTitle(String raw) {
  var t = raw.replaceAll(RegExp(r'【[^】]*】'), ' ');
  final book = RegExp(r'《([^》]+)》').firstMatch(t);
  if (book != null) return book.group(1)!.trim();
  t = t.split(RegExp(r'[|｜]')).first;
  t = t.replaceAll(RegExp(r'[“”‘’”’]'), ' ');
  return t.trim();
}

/// 当前播放曲目的**唯一**歌词状态。
///
/// 一份快照同时喂给播放页的 [LyricsPane] 与播放条第二行 [MiniLyricLine]：
/// 同一份 [Lrc]、同一份繁简、同一份时间轴偏移、同一个 [activeIndex]。
///
/// 以前两处各建一条取词链路：缓存命中不同步、繁简各转一遍、偏移各算一次，
/// 最要命的是**切行时刻不同**——播放条已经换到下一句，播放页还停在上一句，
/// 看起来像两首歌。现在只有一个时钟：见 [ActiveLyricController]。
@immutable
class ActiveLyricSnapshot {
  const ActiveLyricSnapshot({
    this.queryKey = '',
    this.rawLrc = Lrc.empty,
    this.lrc = Lrc.empty,
    this.source = '',
    this.sourceLabel = '',
    this.loading = false,
    this.failed = false,
    this.activeIndex = -1,
    this.revision = 0,
    this.syncSeq = 0,
    this.playing = false,
    this.position = Duration.zero,
    this.simplified = true,
  });

  /// [LyricQuery.key]：换歌 / 换集时它一定变。
  final String queryKey;

  /// 源站原样的词（已掐抬头，**未**套偏移、**未**转繁简）。
  final Lrc rawLrc;

  /// 界面直接画的那一份：已套偏移、已掐抬头、按需转成简体。
  final Lrc lrc;

  /// 原始来源键（`netease` / `kugou` / `lrclib` / `qq` / `lunabeat` / 空串）。
  final String source;

  /// 给人看的来源名。
  final String sourceLabel;

  /// 正在取词。
  final bool loading;

  /// 取词失败（「这次没连上」），与「确实没收录」是两句话。
  final bool failed;

  /// 当前该亮第几行；还没唱到第一行时是 -1。
  final int activeIndex;

  /// 歌词内容的修订号：换词 / 重新繁简 / 改偏移才会 +1，切行不会。
  ///
  /// 界面拿它判断「要不要重新量行高」，而不是每次通知都重量一遍。
  final int revision;

  /// 位置强对齐序号：行内 seek 或缓冲恢复跳变时递增，驱动逐字扫光即时对齐。
  final int syncSeq;

  final bool playing;

  /// 这份快照发布时的时间轴位置（已含播放器上报，不含倍速）。
  final Duration position;

  /// 当前是否已转成简体。
  final bool simplified;

  bool get isEmpty => lrc.isEmpty;

  bool get isNotEmpty => lrc.isNotEmpty;

  /// 当前行的那一句；还没唱到 / 空歌词时为 null。
  LyricLine? get line {
    if (activeIndex < 0 || activeIndex >= lrc.lines.length) return null;
    return lrc.lines[activeIndex];
  }

  /// 当前行的正文（已 trim）；没有再退回空串。
  String get activeText => line?.text.trim() ?? '';

  ActiveLyricSnapshot copyWith({
    String? queryKey,
    Lrc? rawLrc,
    Lrc? lrc,
    String? source,
    String? sourceLabel,
    bool? loading,
    bool? failed,
    int? activeIndex,
    int? revision,
    int? syncSeq,
    bool? playing,
    Duration? position,
    bool? simplified,
  }) => ActiveLyricSnapshot(
    queryKey: queryKey ?? this.queryKey,
    rawLrc: rawLrc ?? this.rawLrc,
    lrc: lrc ?? this.lrc,
    source: source ?? this.source,
    sourceLabel: sourceLabel ?? this.sourceLabel,
    loading: loading ?? this.loading,
    failed: failed ?? this.failed,
    activeIndex: activeIndex ?? this.activeIndex,
    revision: revision ?? this.revision,
    syncSeq: syncSeq ?? this.syncSeq,
    playing: playing ?? this.playing,
    position: position ?? this.position,
    simplified: simplified ?? this.simplified,
  );

  @override
  String toString() =>
      'ActiveLyricSnapshot(q=$queryKey, src=$sourceLabel, lines=${lrc.lines.length}, '
      'idx=$activeIndex, rev=$revision, loading=$loading, failed=$failed)';
}

/// 当前播放曲目的歌词状态机：**取词 + 繁简 + 偏移 + 切行**只有这一份。
///
/// 设计要点：
///
/// 1. **极轻量切行**：只在 `playing && lrc.isNotEmpty` 时挂一枚 [Timer]，按
///    「下一行时间戳 − 当前位置」除以 `speed` 定时。绝不跑 60fps Ticker ——
///    切行本来就只有几十次，逐帧跑一整首是白烧电（Issue #9）。
/// 2. **同一份词**：[LyricsPane] 与 [MiniLyricLine] 都读 [snapshot]，谁都不
///    自己联网、自己转繁简、自己套偏移。
/// 3. **后台升级无感同步**：行级先上屏，逐字晚到时 [findLyrics] 会悄悄升级
///    缓存并广播 [lyricCacheUpgrades]；这里收到自己的键就重读缓存换词，
///    不重新联网、不闪空态。
///
/// 线程模型：全部在主 isolate、主线程。没有 isolate、没有 isolate 通讯开销。
class ActiveLyricController extends ChangeNotifier {
  ActiveLyricController({
    bool simplified = true,
    int offsetMs = 0,
    double speed = 1.0,
    this.chain,
    this.neteaseLoader,
    this.qqLyricLoader,
    this.kugouLyricLoader,
    this.kuwoLyricLoader,
    this.miguLyricLoader,
    // ignore: prefer_initializing_formals
  }) : _simplified = simplified,
       // ignore: prefer_initializing_formals
       _offsetMs = offsetMs,
       _speed = speed <= 0 ? 1.0 : speed {
    _upgradeSub = lyricCacheUpgrades.listen(_onCacheUpgrade);
    appInForeground.addListener(_onForegroundChanged);
  }

  /// 注入点：兜底链。null 走 [defaultLyricChain]。
  final List<LyricFetcher>? chain;

  /// 注入点：网易云按 id 取词（单测不联网）。
  final Future<Lrc> Function(int id)? neteaseLoader;

  /// 注入点：QQ 直连歌词口（按 mid）。null 时走 [QqMusicClient]。
  final Future<Lrc> Function(String mid)? qqLyricLoader;

  /// 注入点：酷狗直连歌词口（按音频指纹 hash）。null 时走 [KugouFetcher.fetchByHash]。
  final Future<Lrc> Function(String hash, Duration? duration)? kugouLyricLoader;

  /// 注入点：酷我直连歌词口（按 musicId）。null 时走 [KuwoMusicClient.lyric]。
  final Future<Lrc> Function(String musicId)? kuwoLyricLoader;

  /// 注入点：咪咕官方歌词口（按 `mg:<contentId>[:<copyrightId>]` rid）。
  /// null 时走 [MiguMusicClient.lyric]。
  final Future<Lrc> Function(String rid)? miguLyricLoader;

  final ValueNotifier<ActiveLyricSnapshot> _snapshot =
      ValueNotifier<ActiveLyricSnapshot>(const ActiveLyricSnapshot());

  /// 给 `ValueListenableBuilder` 用；与 [notifyListeners] 同步发布。
  ValueListenable<ActiveLyricSnapshot> get snapshot => _snapshot;

  ActiveLyricSnapshot get value => _snapshot.value;

  StreamSubscription<String>? _upgradeSub;
  Timer? _boundary;

  String _rid = '';
  String _title = '';
  String _artist = '';
  String _album = '';
  String? _episodeTitle;
  int _episodeCount = 1;
  Duration? _duration;

  LyricQuery? _query;

  Lrc _rawLrc = Lrc.empty;
  Lrc _lrc = Lrc.empty;
  String _source = '';
  bool _loading = false;
  bool _failed = false;
  int _activeIndex = -1;
  int _revision = 0;
  int _syncSeq = 0;

  Duration _position = Duration.zero;
  bool _playing = false;
  bool _buffering = false;
  bool _fetchedWithoutDuration = false;
  bool _deferredFetch = false;
  double _speed;
  int _offsetMs;
  bool _simplified;

  /// 取词请求号：换歌之后上一首的响应必须作废。
  int _token = 0;

  /// 已经销毁。取词是异步的：App 退出（或单测 dispose）时上一首的响应可能还在
  /// 路上，落地后 `_publish()` 会往已经 dispose 的 ValueNotifier 里写 —— 那是
  /// 一条 `A ValueNotifier<...> was used after being disposed` 的崩溃。所有
  /// 异步落地口都先看这一位。
  bool _disposed = false;

  bool get playing => _playing;
  bool get simplified => _simplified;
  int get offsetMs => _offsetMs;
  double get speed => _speed;
  Duration get position => _position;
  LyricQuery? get query => _query;

  /// 当前生效的整首词（已繁简 / 偏移）。界面拿它做分享卡、一次性布局。
  Lrc get lrc => _lrc;

  /// 绑定当前曲目。
  ///
  /// [duration] 是播放器/集表给的时长；为空（或 0）时用 [episodeDuration]
  /// 兜底 —— 酷我集表里的 `Episode.duration` 经常比真实音轨准。
  ///
  /// [episodeCount] > 1 且给了 [episodeTitle] 时，查询标题取**这一集的单集名**
  /// 而不是整本书 / 整个合集的名字（B 站分 P、有声书都是这个形状）。
  ///
  /// 曲目没变就是空操作：父级每 200ms 重建一次，不能每次都重新取词。
  void bindTrack({
    required String rid,
    String title = '',
    String artist = '',
    String album = '',
    Duration? duration,
    Duration? episodeDuration,
    String? episodeTitle,
    int episodeCount = 1,
  }) {
    final nextDuration = _pickDuration(duration, episodeDuration);
    final nextEpisodeTitle = (episodeTitle ?? '').trim().isEmpty
        ? null
        : episodeTitle!.trim();
    final same =
        rid == _rid &&
        title == _title &&
        artist == _artist &&
        album == _album &&
        nextDuration == _duration &&
        nextEpisodeTitle == _episodeTitle &&
        episodeCount == _episodeCount;
    if (same) return;

    final prevDuration = _duration;
    final songChanged = rid != _rid || title != _title || artist != _artist;
    _rid = rid;
    _title = title;
    _artist = artist;
    _album = album;
    _duration = nextDuration;
    _episodeTitle = nextEpisodeTitle;
    _episodeCount = episodeCount;

    if (songChanged) {
      // 换歌：旧词立刻下屏（播放条不能残留上一首的那一句），再重新取。
      _token++;
      _rawLrc = Lrc.empty;
      _lrc = Lrc.empty;
      _source = '';
      _activeIndex = -1;
      _failed = false;
      _fetchedWithoutDuration = false;
      _revision++;
      _query = _buildQuery();
      _publish();
      _fetch();
      return;
    }
    // 同一首只是时长 / 回目名变了：若真实时长刚落定（之前无时长模糊拉词）或与
    // 之前查词时长相差 ≥ 3 秒且当前词时长不符，则按真时长重新校验/重拉，
    // 避免跨源换源或起播未解码时落下的错版词一直钉在屏上。
    _query = _buildQuery();
    final durationShifted =
        nextDuration != null &&
        (prevDuration == null ||
            (nextDuration - prevDuration).abs() >= const Duration(seconds: 3));
    final mismatched =
        _rawLrc.isNotEmpty &&
        nextDuration != null &&
        !lyricFitsDuration(_rawLrc, nextDuration);
    if (_lrc.isEmpty ||
        mismatched ||
        (durationShifted && _fetchedWithoutDuration)) {
      _fetch();
    }
  }

  static Duration? _pickDuration(Duration? a, Duration? b) {
    if (a != null && a > Duration.zero) return a;
    if (b != null && b > Duration.zero) return b;
    return null;
  }

  /// 统一构造 [LyricQuery]：B 站洗标题、多集取单集名、时长兜底、网易云 id。
  ///
  /// 非音乐 rid（听书 `kw:` / `qtfm:` / `t78:`…）返回 null —— 有声书没有配套
  /// 歌词，不该拿书名去别人家撞运气。
  LyricQuery? _buildQuery() {
    final platform = MusicPlatform.fromRid(_rid);
    final isBili = _rid.startsWith('bili:');
    // 本地曲目与自建库（sub:）也是音乐，只是播放器不归平台枚举管；它们照样
    // 走按歌名/歌手/时长的兜底取词。听书 rid（qtfm: / t78: / 裸数字…）依旧拒绝。
    final musicRid =
        _rid.startsWith('local:') || SubsonicRid.accepts(_rid);
    if (platform == null && !isBili && !musicRid) return null;
    final id = neteaseIdOf(_rid);
    final rawTitle = _episodeCount > 1 && (_episodeTitle ?? '').isNotEmpty
        ? _episodeTitle!
        : _title;
    final queryTitle = isBili ? cleanBiliTitle(rawTitle) : rawTitle;
    final queryArtist = isBili ? '' : _artist;
    if (id == null && queryTitle.trim().isEmpty) return null;
    return LyricQuery(
      title: queryTitle,
      artist: queryArtist,
      album: _album,
      duration: _duration,
      neteaseId: id,
    );
  }

  /// 播放位置变化（播放器 200ms 一次的上报，或切行定时器自己钉的边界）。
  ///
  /// 顺播不换行的 200ms 上报不重建界面；但发生行内 seek（回退 >120ms 或单次
  /// 前跳 >600ms）时递增 [_syncSeq] 立即发布，让逐字扫光时钟马上对齐到新位置。
  void setPosition(Duration position) {
    final prev = _position;
    final before = _activeIndex;
    _position = position;
    if (!appInForeground.value) return;
    _activeIndex = _lrc.isEmpty ? -1 : _lrc.indexAt(position);
    final jumped =
        _lrc.isNotEmpty &&
        (position < prev - const Duration(milliseconds: 120) ||
            position > prev + const Duration(milliseconds: 600));
    if (jumped) _syncSeq++;
    _reschedule();
    if (before != _activeIndex || jumped) _publish();
  }

  /// 播放 / 暂停。暂停时立刻撤掉切行定时器（不留悬挂 timer）。
  void setPlaying(bool playing) {
    if (_playing == playing) return;
    _playing = playing;
    _reschedule();
    _publish();
  }

  /// 缓冲态：音频缓冲卡顿时冻住切行定时器与逐字时钟，恢复后再按真实位置继续。
  void setBuffering(bool buffering) {
    if (_buffering == buffering) return;
    _buffering = buffering;
    if (!buffering) _syncSeq++;
    _reschedule();
    _publish();
  }

  bool get _effectivePlaying => _playing && !_buffering;

  /// 播放倍速：切行定时器按它折算成墙钟。
  void setSpeed(double speed) {
    final next = speed <= 0 ? 1.0 : speed;
    if (next == _speed) return;
    _speed = next;
    _reschedule();
  }

  /// 整条歌词时间轴的校正量（毫秒，正数=歌词延后）。
  void setOffsetMs(int offsetMs) {
    if (offsetMs == _offsetMs) return;
    _offsetMs = offsetMs;
    _rebuildLrc();
    _activeIndex = _lrc.isEmpty ? -1 : _lrc.indexAt(_position);
    _revision++;
    _reschedule();
    _publish();
  }

  /// 繁 → 简总开关。
  void setSimplified(bool simplified) {
    if (simplified == _simplified) return;
    _simplified = simplified;
    _rebuildLrc();
    _activeIndex = _lrc.isEmpty ? -1 : _lrc.indexAt(_position);
    _revision++;
    _reschedule();
    _publish();
  }

  /// 手动重取（「歌词没取到，再试一次」）。
  Future<void> refresh() {
    _query = _buildQuery();
    return _fetch();
  }

  void _rebuildLrc() {
    var lrc = _rawLrc;
    if (_simplified) lrc = convertLrcToSimplified(lrc);
    final shift = Duration(milliseconds: _offsetMs);
    _lrc = shift == Duration.zero ? lrc : lrc.shift(shift);
  }

  Future<void> _fetch() async {
    final q = _query;
    if (q == null) {
      _loading = false;
      _failed = false;
      _rawLrc = Lrc.empty;
      _lrc = Lrc.empty;
      _source = '';
      _activeIndex = -1;
      _revision++;
      _reschedule();
      _publish();
      return;
    }

    // 内存里已经有这首词：同步落定，一帧「正在取歌词…」都不摆。
    final cached = peekCachedLyrics(q);
    if (cached != null) {
      _deferredFetch = false;
      _applyFound(cached, q);
      return;
    }

    // 退后台连播切歌时不做无界面消费的多平台网络拉词，回前台立刻补拉。
    if (!appInForeground.value) {
      _deferredFetch = true;
      _loading = false;
      _failed = false;
      _publish();
      return;
    }
    _deferredFetch = false;

    final token = ++_token;
    _loading = true;
    _failed = false;
    _publish();

    try {
      final found = await _pull(q);
      if (token != _token) return;
      _applyFound(found, q);
    } catch (_) {
      if (token != _token) return;
      _loading = false;
      _failed = true;
      _publish();
    }
  }

  /// 统一拉取链路：**各平台先走自己官方歌词口，没有再走其他平台兜底**。
  ///
  /// - 网易云 (`wy:`)：网易云官方（含 yrc 逐字 + 译文 + 罗马音）→ 兜底链
  /// - QQ (`qq:`)：QQ 官方（含译文 + 罗马音）；仅当别家逐字词与 QQ 官方时间轴
  ///   对齐时才合并逐字，否则死守 QQ 官方原词，绝不为逐字牺牲同步 → 兜底链
  /// - 酷狗 (`kg:<hash>`)：酷狗官方按音频指纹 `hash` 精确拉 KRC/LRC → 兜底链
  /// - 酷我 (`kw:<id>`)：酷我官方 `songinfoandlrc` → 兜底链
  /// - 咪咕 (`mg:<contentId>[:<copyrightId>]`)：咪咕官方歌词口 → 兜底链
  /// - B 站 / 本地 / 自建库：直接走兜底链（含 QQ + 酷狗 + ttml-hub + lrclib）
  Future<LyricsFound> _pull(LyricQuery q) async {
    final platform = MusicPlatform.fromRid(_rid);
    final exclude = <String>{};

    // 1. QQ 音乐：优先走 QQ 官方歌词口（按 songMID）。
    if (platform == MusicPlatform.qq &&
        (qqLyricLoader != null || chain == null)) {
      final track = qqTrackOf(_rid);
      if (track != null && track.mid.isNotEmpty) {
        exclude.add('qq');
        Lrc? direct;
        final loader = qqLyricLoader;
        try {
          if (loader != null) {
            direct = await loader(track.mid);
          } else {
            final client = QqMusicClient();
            try {
              direct = await client.lyric(track.mid);
            } finally {
              client.close();
            }
          }
        } catch (_) {
          // 取不到就走其他平台兜底链。
        }
        if (direct != null && !lyricFitsDuration(direct, _duration)) {
          direct = null;
        }
        // QQ 原生是行级 + 译文/罗马音：仅当兜底链有**时间轴完全对齐**的逐字词时
        // 才把译文贴过去升级，偏差超过阈值直接丢弃逐字候选，保住 QQ 官方同步词。
        final allowUpgrade = chain == null || chain!.isNotEmpty;
        if (direct != null &&
            direct.isNotEmpty &&
            !direct.hasWords &&
            allowUpgrade) {
          final worded = await findLyrics(
            q,
            chain: chain,
            netease: neteaseLoader,
            excludeSources: exclude,
          );
          if (worded.lrc.hasWords &&
              LyricParser.alignsInTime(worded.lrc, direct)) {
            direct = LyricParser.attachTranslations(worded.lrc, direct);
          }
        }
        if (direct != null && direct.isNotEmpty) {
          return rememberDirectLyrics(q, LyricsFound(direct, 'qq'));
        }
      }
    }

    // 2. 酷狗：优先按音轨指纹 hash 精确走酷狗官方歌词口（直接拿 KRC 逐字）。
    if (platform == MusicPlatform.kugou &&
        (kugouLyricLoader != null || chain == null)) {
      final hash = kugouHashOf(_rid);
      if (hash != null && hash.isNotEmpty) {
        exclude.add('kugou');
        Lrc? direct;
        try {
          final loader = kugouLyricLoader;
          if (loader != null) {
            direct = await loader(hash, _duration);
          } else {
            direct = await KugouFetcher(
              timeout: const Duration(seconds: 5),
            ).fetchByHash(
              hash,
              duration: _duration,
              title: q.title,
              artist: q.artist ?? '',
            );
          }
        } catch (_) {
          // 取不到就走其他平台兜底链。
        }
        if (direct != null &&
            direct.isNotEmpty &&
            lyricFitsDuration(direct, _duration)) {
          return rememberDirectLyrics(q, LyricsFound(direct, 'kugou'));
        }
      }
    }

    // 3. 酷我：优先走酷我官方 songinfoandlrc 接口。
    if (platform == MusicPlatform.kuwo &&
        (kuwoLyricLoader != null || chain == null)) {
      final id = kuwoIdOf(_rid);
      if (id != null && id.isNotEmpty) {
        exclude.add('kuwo');
        Lrc? direct;
        try {
          final loader = kuwoLyricLoader;
          if (loader != null) {
            direct = await loader(id);
          } else {
            final client = KuwoMusicClient(timeout: const Duration(seconds: 5));
            try {
              direct = await client.lyric(id);
            } finally {
              client.close();
            }
          }
        } catch (_) {
          // 取不到就走其他平台兜底链。
        }
        if (direct != null &&
            direct.isNotEmpty &&
            lyricFitsDuration(direct, _duration)) {
          return rememberDirectLyrics(q, LyricsFound(direct, 'kuwo'));
        }
      }
    }

    // 4. 咪咕：官方歌词口给 lrc/trc 两条轨，拿不到原文（或时间轴对不上）
    //    直接落到下面的兜底链，不让官方口失败变成空词。
    if (platform == MusicPlatform.migu &&
        (miguLyricLoader != null || chain == null)) {
      final idOrRid = _rid.trim();
      if (idOrRid != 'mg' && idOrRid.isNotEmpty) {
        exclude.add('migu');
        Lrc? direct;
        try {
          final loader = miguLyricLoader;
          if (loader != null) {
            direct = await loader(idOrRid);
          } else {
            final client = MiguMusicClient(
              timeout: const Duration(seconds: 5),
            );
            try {
              direct = await client.lyric(idOrRid);
            } finally {
              client.close();
            }
          }
        } catch (_) {
          // 取不到就走其他平台兜底链。
        }
        if (direct != null &&
            direct.isNotEmpty &&
            lyricFitsDuration(direct, _duration)) {
          return rememberDirectLyrics(q, LyricsFound(direct, 'migu'));
        }
      }
    }

    // 5. 网易云（findLyrics 内置优先走 neteaseId 官方口）与其余平台兜底链。
    var found = await findLyrics(
      q,
      chain: chain,
      netease: neteaseLoader,
      excludeSources: exclude,
    );
    if (found.isEmpty && !found.failed && q.duration != null) {
      // 集表时长与真实音轨差几秒的版本：松掉检索时长再问一次，但仍拿真实时长
      // 做底线复核，绝不把长出一大截的现场版/串烧放进时间轴。
      final loose = LyricQuery(
        title: q.title,
        artist: q.artist,
        album: q.album,
        neteaseId: q.neteaseId,
      );
      final retry = await findLyrics(
        loose,
        chain: chain,
        netease: neteaseLoader,
        excludeSources: exclude,
      );
      if (retry.lrc.isNotEmpty && lyricFitsDuration(retry.lrc, q.duration)) {
        found = retry;
      }
    }
    return found;
  }

  void _applyFound(LyricsFound found, LyricQuery q) {
    _query = q;
    _rawLrc = stripLyricMeta(found.lrc, q);
    _source = found.source;
    _fetchedWithoutDuration = q.duration == null && _rawLrc.isNotEmpty;
    _loading = false;
    _failed = found.failed;
    _rebuildLrc();
    _activeIndex = _lrc.isEmpty ? -1 : _lrc.indexAt(_position);
    _revision++;
    _reschedule();
    _publish();
  }

  void _onCacheUpgrade(String key) {
    final q = _query;
    if (q == null || key != q.key) return;
    final upgraded = peekCachedLyrics(q);
    if (upgraded == null || upgraded.lrc.isEmpty) return;
    // 只接受「升级」：已有逐字时，别被一条更晚到的行级结果顶掉。
    if (_lrc.isNotEmpty && !upgraded.lrc.hasWords) return;
    if (_rawLrc.isNotEmpty && !LyricParser.alignsInTime(upgraded.lrc, _rawLrc)) {
      return;
    }
    if (identical(upgraded.lrc, _rawLrc)) return;
    _applyFound(upgraded, q);
  }

  /// 下一行的起点；末行或空词返回 null。前奏阶段返回首行时间。
  Duration? get _nextBoundary {
    if (_lrc.isEmpty) return null;
    if (_activeIndex < 0) return _lrc.lines.first.at;
    final i = _activeIndex + 1;
    return i < _lrc.lines.length ? _lrc.lines[i].at : null;
  }

  void _onForegroundChanged() {
    if (_disposed) return;
    if (!appInForeground.value) {
      _boundary?.cancel();
      _boundary = null;
      return;
    }
    if (_deferredFetch) {
      _deferredFetch = false;
      unawaited(_fetch());
      return;
    }
    final before = _activeIndex;
    _activeIndex = _lrc.isEmpty ? -1 : _lrc.indexAt(_position);
    _syncSeq++;
    _reschedule();
    if (before != _activeIndex || _lrc.isNotEmpty) _publish();
  }

  /// 排下一枚切行定时器。只在 `前台 && playing && !buffering && 有词` 时排。
  void _reschedule() {
    _boundary?.cancel();
    _boundary = null;
    if (_disposed) return;
    if (!appInForeground.value || !_effectivePlaying || _lrc.isEmpty) return;
    final next = _nextBoundary;
    if (next == null) return;
    final delta = next - _position;
    final micros = delta <= Duration.zero ? 0 : delta.inMicroseconds;
    final wall = (micros / _speed).round();
    _boundary = Timer(Duration(microseconds: math.max(wall, 0)), _onBoundary);
  }

  void _onBoundary() {
    _boundary = null;
    if (!_effectivePlaying || _lrc.isEmpty) return;
    final target = _nextBoundary;
    if (target != null && target > _position) _position = target;
    final before = _activeIndex;
    _activeIndex = _lrc.indexAt(_position);
    _reschedule();
    if (before != _activeIndex) _publish();
  }

  void _publish() {
    // 已销毁：在路上的取词响应回来时什么都不做（见 [_disposed]）。
    if (_disposed) return;
    _snapshot.value = ActiveLyricSnapshot(
      queryKey: _query?.key ?? '',
      rawLrc: _rawLrc,
      lrc: _lrc,
      source: _source,
      sourceLabel: _labelOf(_source),
      loading: _loading,
      failed: _failed,
      activeIndex: _activeIndex,
      revision: _revision,
      syncSeq: _syncSeq,
      playing: _effectivePlaying,
      position: _position,
      simplified: _simplified,
    );
    notifyListeners();
  }

  static String _labelOf(String source) => switch (source) {
    'netease' => '网易云音乐',
    'qq' => 'QQ 音乐',
    'kugou' => '酷狗音乐',
    'kuwo' => '酷我音乐',
    'migu' => '咪咕音乐',
    'lrclib' => 'lrclib',
    'lunabeat' => 'ttml-hub',
    _ => source,
  };

  @override
  void dispose() {
    _disposed = true;
    appInForeground.removeListener(_onForegroundChanged);
    _upgradeSub?.cancel();
    _upgradeSub = null;
    _boundary?.cancel();
    _boundary = null;
    _snapshot.dispose();
    super.dispose();
  }
}
