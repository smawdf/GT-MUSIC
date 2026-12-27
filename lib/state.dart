import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'active_lyric_controller.dart';
import 'app_update.dart';
import 'audio_cache.dart';
import 'audio_eq.dart';
import 'core/lyric_style.dart';
import 'fav_store.dart';
import 'lx_script.dart';
import 'lx_script_store.dart';
import 'mf_plugin.dart';
import 'models.dart';
import 'music_platform.dart';
import 'music_quality.dart';
import 'preload.dart';
import 'queue.dart';
import 'remote_catalog.dart';
import 'smart_failover.dart';

/// 全局应用状态。刻意保持极简（ChangeNotifier，不引状态管理库）。
class AppState extends ChangeNotifier {
  AppState() {
    queue.addListener(_onQueueChanged);
  }

  static const String _kPlayQueue = 'play.queue.v1';
  static const int _kMaxPersistedQueueItems = 500;

  bool _queueLoadedFromDisk = false;
  bool _queueModifiedBeforeLoad = false;
  bool _restoringQueue = false;

  final ChangeNotifier _structuralChanges = ChangeNotifier();

  /// Browse pages can skip position-only ticks; playback consumers keep using
  /// this AppState so existing elapsed labels and lyrics receive every update.
  Listenable get structuralChanges => _structuralChanges;

  /// 播放日志单独一条通知通道：记日志不该让整棵 UI 跟着重建。
  final ChangeNotifier _eventLogChanges = ChangeNotifier();

  /// 只关心播放日志的监听者订阅这里，而非 [structuralChanges]。
  Listenable get eventLogChanges => _eventLogChanges;

  @override
  void notifyListeners() {
    super.notifyListeners();
    _structuralChanges.notifyListeners();
  }

  /// 只走进度的那条轻量时钟（播放器 200ms 一次上报）。
  ///
  /// 为什么单开一条：进度是**每 200ms** 变一次的量，而 [AppState] 上的监听
  /// 方里有整页树（播放页 3884 行、设置页、底栏簇）。把它们绑在 [position]
  /// 上，一次播放就是每秒五次全页重建（Issue #9）。进度条、时间标签、播放条
  /// 第二行这些「真的要跟着走」的格子各自 `ValueListenableBuilder` 订阅它；
  /// 其余页面只听 [structuralChanges]，切歌 / 播停 / 改设置才重画。
  ///
  /// 语义与 [position] 完全等价：任何改 [position] 的地方都同步写这里（见
  /// [_writePosition]），旧调用方继续读 `state.position` 也不会看到两份时钟。
  final ValueNotifier<Duration> positionListenable =
      ValueNotifier<Duration>(Duration.zero);

  /// 当前曲目的**唯一**歌词状态（取词 / 繁简 / 偏移 / 切行只有这一份）。
  ///
  /// 挂在 [AppState] 上而不是各页面自己建：播放页的 `LyricsPane` 与播放条的
  /// `MiniLyricLine` 必须同源 —— 同一份词、同一份繁简、同一个毫秒切行
  /// （Issue #6）。零传参共享，谁都不必再往下一层层背一个控制器。
  final ActiveLyricController activeLyrics = ActiveLyricController();

  /// 跨平台换源后实际正在播放的曲目 rid（例如原曲是网易云，智能换源切到了
  /// QQ 的 `qq:...` 或酷狗的 `kg:...`）。空串表示仍在原平台播放。
  /// 歌词控制器优先按此 rid 走实际播放平台的官方歌词，避免跨平台母带前奏差。
  String activePlaybackRid = '';

  /// 当前音频是否正在缓冲/装载：缓冲期间冻住歌词切行定时器与逐字时钟，
  /// 防止声音卡住时歌词独自往前跑偏。
  bool buffering = false;

  void markActivePlaybackRid(String rid) {
    final next = rid.trim();
    if (activePlaybackRid == next) return;
    activePlaybackRid = next;
    _syncActiveLyrics();
  }

  void markBuffering(bool v) {
    if (buffering == v) return;
    buffering = v;
    activeLyrics.setBuffering(v);
  }

  @override
  void dispose() {
    _disposed = true;
    queue.removeListener(_onQueueChanged);
    _playIntent.dispose();
    activeLyrics.dispose();
    positionListenable.dispose();
    _structuralChanges.dispose();
    _eventLogChanges.dispose();
    super.dispose();
  }

  /// 写 [position]。真正的同步在 `position` 的 setter 里（两份时钟一起走），
  /// 留着这个私有入口是为了让「状态层推进度」在调用点上一眼看得出是刻意的。
  void _writePosition(Duration value) => position = value;

  /// 把当前曲目 / 播放态 / 倍速 / 繁简 / 偏移 / 进度同步给 [activeLyrics]。
  ///
  /// [lightweight] 为真时**只**推进度（[markProgress] 每 200ms 走一次）：
  /// 这条路上绝不能重新 `bindTrack` —— 那会在换歌时重复发起取词请求。
  void _syncActiveLyrics({bool lightweight = false}) {
    if (!lightweight) {
      final book = db[bookId];
      final ep = book?.at(epIndex);
      final epTitle = (ep?.name ?? '').trim();
      final total = (book?.total ?? 0) > 0
          ? book!.total
          : (book?.episodes.length ?? 0);
      final effectiveRid = activePlaybackRid.isNotEmpty
          ? activePlaybackRid
          : (ep?.rid ?? '');
      activeLyrics.bindTrack(
        rid: effectiveRid,
        // 多回目（B 站分 P / 有声书）按这一集的标题查词；单集歌沿用书名。
        title: total > 1 && epTitle.isNotEmpty
            ? epTitle
            : (book?.title ?? epTitle),
        artist: book?.artist ?? '',
        duration: duration,
        episodeDuration: (ep?.duration ?? 0) > 0
            ? Duration(seconds: ep!.duration)
            : null,
        episodeTitle: epTitle.isEmpty ? null : epTitle,
        episodeCount: total,
      );
      activeLyrics.setSpeed(speed);
      activeLyrics.setSimplified(lyricSimplified);
      activeLyrics.setOffsetMs(effectiveLyricOffsetMs(ep?.rid ?? ''));
    }
    activeLyrics.setBuffering(buffering);
    activeLyrics.setPlaying(playing);
    activeLyrics.setPosition(position);
  }

  // ── 音源库 ────────────────────────────────────────────────────────────────
  final Map<String, BookAudio> db = {};
  bool dbReady = false;

  /// 不再内置任何书目。库里的每一本书都来自音源（首页/搜索进的远程书），
  /// 运行时经 [adoptRemote] 落进 [db]。
  ///
  /// 保留这个空常量只为兼容既有调用点；任何界面都不会再因为「自带 15 本书」
  /// 而凭空多出内容。要看真实书目请读 [db]。
  static const metas = <BookMeta>[];

  /// 取书目元信息：内置表恒空，于是全部从已入库的音频信息里拼。
  BookMeta metaOf(String id) {
    final b = db[id];
    return BookMeta(
      id: id,
      title: b?.title ?? '',
      artist: b?.artist ?? '',
      category: '',
      desc: '',
      episodesCount: b?.total ?? 0,
    );
  }

  BookAudio? book(String id) => db[id];

  /// 真实总回数（db 已就绪时读 db[id].total，未就绪时回落 meta 真实统计值）。
  int totalOf(String id) {
    final b = db[id];
    if (b != null) {
      if (b.total > 0) return b.total;
      // 总集数字段缺失/为 0 时，用真正拿到的回目数兜底 —— 播放页「选集」
      // 和回次胶囊都读这里，别再退回一个假的 320/0。
      if (b.episodes.isNotEmpty) return b.episodes.length;
    }
    final m = metas.where((m) => m.id == id).firstOrNull;
    if ((m?.episodesCount ?? 0) > 0) return m!.episodesCount;
    // 书不在库里（冷启动 / 收藏页）：收藏快照记着它的真实回数。
    return favMetas[id]?.total ?? 0;
  }

  Episode? episode(String bookId, int index) => db[bookId]?.at(index);

  // ── 单集真实时长（rid → 秒）────────────────────────────────────────────
  /// mekui 曲目表不带单集时长，audio_db.json 里 2775 集的 duration 全为 0。
  /// 播放时向播放器问一次真值并存盘，之后回目表与总时长都用真值。
  final Map<String, int> _epSeconds = {};

  /// 已知的真实时长；未知返回 0（0 只代表「不知道」，不代表「很短」）。
  int epSecondsOf(Episode ep) {
    if (ep.duration > 0) return ep.duration;
    return _epSeconds[ep.rid] ?? 0;
  }

  /// 显示用时长：真实优先，未知回落到全站统一的估算值。
  int epSecondsOrEstimate(Episode ep) {
    final s = epSecondsOf(ep);
    return s > 0 ? s : kEpisodeEstimateSeconds;
  }

  /// 播放器测到真实时长后回写。低于 120 秒的视为提示片，不进库。
  Future<void> recordEpisodeDuration(String rid, int secs) async {
    if (rid.isEmpty || secs < 120) return;
    if (_epSeconds[rid] == secs) return;
    _epSeconds[rid] = secs;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(
        _kEpDur,
        _epSeconds.entries.map((e) => '${e.key}:${e.value}').toList(),
      );
    } catch (_) {}
  }

  // ── 跨源兜底：手动换掉某一回的 rid ───────────────────────────────────────
  /// 用户手动换过源的回报：bookId#epIndex → 换成的 rid。
  ///
  /// 为什么单开一张表，而不是直接改远程集表：远程集表每次开书都会重新拉
  /// （见 [adoptRemote]），改在内存里下一次就被覆盖；而且这份记录跟着**用户**
  /// 走、不跟着源站走 —— 他为一回换过一次，下次开这本书仍然该走那一路。
  final Map<String, _RidOverride> _ridOverrides = {};

  /// 把某一回的 rid 换掉（「换源试试」选中候选后的落点）。
  ///
  /// [epIndex] 1 基，与 [epIndex] 字段、集表里的位置一致。
  /// [title] 只在当前回名是空的或纯回号壳时才采用：用户已经认识的
  /// 「第 12 回 三打白骨精」不该因为换了源站就被对面那种「12」改掉名字。
  /// [duration] 是候选源站报的时长（已按 20 秒容差核过），只在本地还没测到
  /// 真值时才用来填显示，播放器一旦量到真值就覆盖它。
  void swapEpisodeRid(
    String bookId,
    int epIndex,
    String rid, {
    String? title,
    Duration? duration,
  }) {
    final book = db[bookId];
    if (book == null || rid.isEmpty) return;
    if (epIndex < 1 || epIndex > book.episodes.length) return;
    final old = book.episodes[epIndex - 1];
    if (old.rid == rid) return;

    final override = _RidOverride(
      rid: rid,
      title: title,
      seconds: duration?.inSeconds ?? 0,
    );
    _ridOverrides[_ridKey(bookId, epIndex)] = override;
    db[bookId] = _applyOverride(book, epIndex, override);
    // 新 rid 从没播过，[_epSeconds] 里没有它的实测值：先把对面报的时长记下来，
    // 回目表才不会又退回一屏「时长未知」。120 秒的下限与 [recordEpisodeDuration]
    // 对齐 —— 那是提示片阈值，低于它的数字不进库。
    if (override.seconds >= 120) {
      unawaited(recordEpisodeDuration(rid, override.seconds));
    }
    // 单曲换源后历史里的播放标识也要跟着走，否则重启恢复又拿回旧 rid；
    // 多集听书的分集换源走 _ridOverrides，不写进整本历史的 playRid。
    if (book.total == 1) {
      final hIndex = history.indexWhere((h) => h.id == bookId);
      if (hIndex >= 0) {
        history[hIndex] = history[hIndex].copyWith(playRid: rid);
        unawaited(saveHistory());
      }
    }
    notifyListeners();
    unawaited(_saveRidOverrides());
  }

  /// 换源记录的键：书 + 回。放一个函数里是因为它被写、套用两处用到，
  /// 两处各拼一次迟早会有一处漏掉 # 号。
  static String _ridKey(String bookId, int epIndex) => '$bookId#$epIndex';

  /// 把本地记的所有换源回报套回一本书（[adoptRemote] 用）。
  BookAudio _withRidOverrides(BookAudio book) {
    if (_ridOverrides.isEmpty) return book;
    var out = book;
    for (var i = 1; i <= book.episodes.length; i++) {
      final o = _ridOverrides[_ridKey(book.id, i)];
      if (o == null) continue;
      out = _applyOverride(out, i, o);
    }
    return out;
  }

  /// 重建整本书只换一回。BookAudio 全是 final 字段，没法就地改 —— 这也正好
  /// 保证了「换源」只动这一集，别处复用的引用（封面、调色板）原样留着。
  BookAudio _applyOverride(BookAudio book, int epIndex, _RidOverride o) {
    final old = book.episodes[epIndex - 1];
    final keepName = old.name.trim().isEmpty || _isNumberShell(old.name);
    final useName = keepName && (o.title?.trim().isNotEmpty ?? false)
        ? o.title!
        : old.name;
    final seconds = old.duration > 0 ? old.duration : o.seconds;
    if (old.rid == o.rid && old.name == useName && old.duration == seconds) {
      return book;
    }
    final episodes = List<Episode>.of(book.episodes);
    episodes[epIndex - 1] = Episode(
      displayNo: old.displayNo,
      index: old.index,
      rid: o.rid,
      name: useName,
      duration: seconds,
    );
    return BookAudio(
      id: book.id,
      albumId: book.albumId,
      title: book.title,
      artist: book.artist,
      total: book.total,
      cover: book.cover,
      palette: book.palette,
      episodes: episodes,
      startIndex: book.startIndex,
    );
  }

  /// 「12」「第 12 回」这类只剩回号的回名：换成对面给的真名是净收益。
  static bool _isNumberShell(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return true;
    final rest = s
        .replaceAll(RegExp(r'[0-9]+'), '')
        .replaceAll(RegExp(r'[第回集\s\-_.、·]'), '');
    return rest.isEmpty;
  }

  static const _kEpRid = 'data.epRid';

  Future<void> _saveRidOverrides() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(
        _kEpRid,
        _ridOverrides.entries
            .map(
              (e) => jsonEncode({
                'k': e.key,
                'r': e.value.rid,
                't': e.value.title,
                'd': e.value.seconds,
              }),
            )
            .toList(growable: false),
      );
    } catch (e) {
      debugPrint('换源记录保存失败: $e');
    }
  }

  /// 读回换源记录。单条坏了只丢那一条：一条脏数据不该让整张表失效。
  void _loadRidOverrides(SharedPreferences p) {
    final saved = p.getStringList(_kEpRid);
    if (saved == null) return;
    _ridOverrides.clear();
    for (final raw in saved) {
      try {
        final j = jsonDecode(raw);
        if (j is! Map) continue;
        final rawKey = j['k'];
        final rawRid = j['r'];
        final key = rawKey is String ? rawKey : '';
        final rid = rawRid is String ? rawRid : '';
        if (key.isEmpty || rid.isEmpty) continue;
        final t = j['t'];
        _ridOverrides[key] = _RidOverride(
          rid: rid,
          title: t is String && t.isNotEmpty ? t : null,
          seconds: (j['d'] as num?)?.toInt() ?? 0,
        );
      } catch (_) {
        // 单条解析失败：跳过。
      }
    }
  }

  int get totalEpisodes => db.values.fold(0, (s, b) => s + b.episodes.length);

  bool get hasActiveTrack => playing || position > Duration.zero;

  /// 播放队列。听书模式不往里塞东西（长度 ≤ 1 时播放器走「这本书的下一回」
  /// 老逻辑，一行都没改）；音乐模式的待播清单、随机与拖拽重排都落在它上面。
  final PlayQueue queue = PlayQueue();
  bool _disposed = false;
  bool get isDisposed => _disposed;

  // 在播放指令开始时就撤销尚未开播的快捷请求，不能等音频引擎回报状态。
  final ValueNotifier<int> _playIntent = ValueNotifier<int>(0);
  Listenable get playIntentChanges => _playIntent;
  void cancelPendingPlay() {
    if (!_disposed) _playIntent.value++;
  }

  void _onQueueChanged() {
    if (_restoringQueue) return;
    if (!_queueLoadedFromDisk) _queueModifiedBeforeLoad = true;
    // 复用增量写盘通道：没有额外 Timer，测试里 flushPendingPrefs() 即可落盘。
    _queueDirtyPrefs(<String, Object?>{_kPlayQueue: _encodePlayQueue()});
  }

  String _encodePlayQueue() {
    if (queue.isEmpty) return '';
    final savedIndex = queue.index;
    var start = 0;
    if (queue.length > _kMaxPersistedQueueItems) {
      start = savedIndex - _kMaxPersistedQueueItems ~/ 2;
      if (start < 0) {
        start = 0;
      } else if (start + _kMaxPersistedQueueItems > queue.length) {
        start = queue.length - _kMaxPersistedQueueItems;
      }
    }
    final end = math.min(queue.length, start + _kMaxPersistedQueueItems);
    final items = <Map<String, Object?>>[];
    final books = <String, Map<String, Object?>>{};
    for (final it in queue.itemsInRange(start, end)) {
      if (it.bookId.isEmpty || it.epIndex < 1) continue;
      items.add({'b': it.bookId, 'e': it.epIndex});
      final book = db[it.bookId];
      if (book == null || book.total > 1 || book.episodes.length != 1) continue;
      if (books.containsKey(book.id)) continue;
      final ep = book.episodes.first;
      books[book.id] = {
        'id': book.id,
        'albumId': book.albumId,
        'title': book.title,
        'artist': book.artist,
        'total': book.total,
        'cover': book.cover,
        'ep': {'i': ep.index, 'r': ep.rid, 'n': ep.name, 'd': ep.duration},
      };
    }
    if (items.isEmpty) return '';
    final savedQueueIndex = savedIndex - start;
    return jsonEncode({
      'v': 1,
      'index': savedQueueIndex,
      'trimmed': queue.trimmedBookId,
      'items': items,
      'books': books,
    });
  }

  /// 音乐首页「继续聆听 + 每日推荐」那份列表的会话快照。
  ///
  /// 不落盘：它只是「队列里没有下一首时该拿什么顶」的兜底，首页加载完就会重新填。
  /// 为什么要它：冷启动恢复出来的播放是**单曲队列**（[PlayQueue.syncExternal]
  /// 只在已排好的列表里挪指针，没命中就退化成一首），「下一首」于是没有目标。
  final List<BookAudio> musicSeed = <BookAudio>[];

  /// 换一份歌列表：去重、保序、封顶 [musicSeedMax] 首。
  void setMusicSeed(Iterable<BookAudio> books) {
    final seen = <String>{};
    musicSeed
      ..clear()
      ..addAll(books.where((b) => seen.add(b.id)).take(musicSeedMax));
  }

  /// 队列兜底的容量上限。首页一次也就十几首，留 40 足够，也不至于整库驻留。
  static const int musicSeedMax = 40;

  // ── 播放状态 ──────────────────────────────────────────────────────────────
  /// 没有内置书，开屏就是空状态：等用户从首页/搜索里点开一本。
  String bookId = '';
  int epIndex = 1;
  bool playing = false;
  Duration duration = Duration.zero;
  double speed = 1.0;

  Duration _position = Duration.zero;

  /// 播放位置（与 [positionListenable] 严格同源）。
  ///
  /// 刻意写成 getter / setter 而不是裸字段：任何一处 `state.position = …`
  /// （播放器上报、切集归零、断点恢复、单测直写）都会同步给那条轻量时钟，
  /// 于是进度条与时间标签永远读到同一个值 —— 不会出现「界面还停在上一秒」
  /// 的那种两份时钟各说各话。
  Duration get position => _position;

  set position(Duration value) {
    _position = value;
    if (positionListenable.value != value) positionListenable.value = value;
  }

  /// 歌词字号系数：由播放页的整数 sp 滑杆换算而来（见 lyric_style.dart）。
  ///
  /// 只缩放歌词页的三档字号（当前行 28、其它行 20、译文 18），行高与滚动定位
  /// 都按同一系数换算，所以放大不会把格子撑破（size 与 lineHeight 同乘）。
  double lyricScale = 1.0;

  /// 歌词对齐：居中（Apple Music 那种）或靠左（长句换行后左缘齐平）。
  LyricAlign lyricAlign = LyricAlign.center;

  /// 歌词字体：默认（SF Pro）/ 使用系统字体 / 衬线（宋体感）/ 等宽。
  LyricFont lyricFont = LyricFont.system;

  /// 当前行逐字高亮的倍速：0.5–2.0，滑杆步进 0.1。
  ///
  /// 只影响一行内部的扫光进度，不改变行与行之间的切换时间。
  double lyricGlowSpeed = 1.0;

  /// 歌词时间轴校正（毫秒）。正数 = 歌词整体延后，负数 = 提前。
  ///
  /// 源站给的 LRC 时间戳偶尔整首偏半秒（不同压制版本的前奏长度不同），
  /// 这类偏差每个字都对不上，只能整条平移。改的是「歌词相对音频的相位」，
  /// 不动播放位置，也不回写缓存里的 Lrc。
  int lyricOffsetMs = 0;

  /// 按曲记的时间轴校正（毫秒，键是 rid）。
  ///
  /// 全局 [lyricOffsetMs] 是「整批歌都偏」时用的；更多时候只有某几首现场版 /
  /// 翻唱的源站词整首偏半秒，用全局滑杆会把别的歌一起带偏 —— 所以微调按曲落盘。
  final Map<String, int> _lyricOffsetByRid = <String, int>{};
  bool _lyricOffsetByRidModified = false;

  /// 这一首自己的校正量（没调过就是 0）。
  int lyricOffsetForRid(String rid) => _lyricOffsetByRid[rid] ?? 0;

  /// 盘上是否存在任何「按曲」校正（供设置页判断重置键是否该置灰）。
  ///
  /// 只读 `_lyricOffsetByRid`：归零时会整条删掉，所以「非空」就等于「调过」。
  bool get hasPerSongLyricOffsets => _lyricOffsetByRid.isNotEmpty;

  /// 这一首最终生效的校正量 = 全局 + 本曲。
  int effectiveLyricOffsetMs(String rid) =>
      lyricOffsetMs + lyricOffsetForRid(rid);

  /// 改「本曲」的校正，按 rid 记住。夹在 ±3s（与全局滑杆同一套常量）；
  /// 归零时把这条删掉，盘上不留一堆 0。
  void markLyricOffsetForRid(String rid, int ms) {
    final key = rid.trim();
    if (key.isEmpty) return;
    final v = ms.clamp(kLyricOffsetMin, kLyricOffsetMax);
    if (lyricOffsetForRid(key) == v) return;
    if (v == 0) {
      _lyricOffsetByRid.remove(key);
    } else {
      _lyricOffsetByRid[key] = v;
    }
    _lyricOffsetByRidModified = true;
    _syncActiveLyrics();
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{
      _kLyricOffsetByRid: jsonEncode(_lyricOffsetByRid),
    });
  }

  /// 歌词页此刻对着的那一句（**显示时间**，已含校正）；没唱到第一句时是 null。
  ///
  /// 只给「一键对齐」当锚点：用户在「歌词显示」表里点那一下时，把这一句的显示
  /// 时间和点击时刻一减，就得到这一首该平移多少。运行态、不落盘 —— 换了页面或
  /// 重开 App 之后这个锚点没有任何意义。
  Duration? lyricCursorAt;

  /// 歌词页换行时记一笔（[LyricsPane.onLine] 调）。
  ///
  /// 刻意不 `notifyListeners()`：这是给「点一下」现读的锚点，不值得为它驱动
  /// 任何重建（歌词页每换一句都会调一次）。
  void markLyricCursor(Duration? at) => lyricCursorAt = at;

  /// 把歌词页此刻那一句对到 [now]（点击那一刻的播放位置），写进**本曲**校正。
  ///
  /// 返回写入后的本曲校正；没有锚点（还没唱到第一句、或不在歌词页）返回 null，
  /// 调用方据此提示用户。全局那一份不动 —— 它管的是整批歌，对齐单曲只能动本曲。
  int? alignLyricToCursor(String rid, Duration now) {
    final at = lyricCursorAt;
    if (at == null || rid.trim().isEmpty) return null;
    final target = alignLyricOffsetMs(
      tappedAt: now,
      lineAt: at,
      current: effectiveLyricOffsetMs(rid),
    );
    // 本曲 = 合计 − 全局；markLyricOffsetForRid 会再夹一次 ±3s（合计夹过了，
    // 只有全局非零时本曲这一侧才会被二次夹住，此时合计略小于请求值）。
    markLyricOffsetForRid(rid, target - lyricOffsetMs);
    return lyricOffsetForRid(rid);
  }

  /// 播放页「更多操作」表的排序方式（MoreSortOrder 的 id）与自定义行序。
  ///
  /// 这两项是「表怎么排」而不是「表里有什么」：行集合由 [MoreAction] 决定，
  /// 这里只记用户的偏好 —— 默认按常用度排（MeiloX 的默认也是这一档），一旦
  /// 用户拖过顺序就切成 custom 并把 id 列表整条存下来，缺项由
  /// resolveMoreOrder 按声明顺序补齐，所以以后新增的行不会因为盘上旧列表
  /// 而消失。
  String moreSort = 'frequency';
  List<String> moreOrder = const <String>[];

  /// 书架收藏（用户点 ❤️ 才进；不再预置任何内置书）。
  final Set<String> favs = {};

  /// 收藏那一刻的书目快照（bookId → 快照）。
  ///
  /// [favs] 只回答「收没收」，画卡片还需要书名/封面/回数/源站 id —— 书库是
  /// 运行时从源站抓的，冷启动后是空的。以前补库只有首页缓存（本次会话）与
  /// 收听历史（只留一天）两条路，两者都不命中时收藏页就是空的，用户看到的
  /// 是「收藏过后的书，更新之后就没有了」。快照把书目本体钉在收藏里，
  /// 见 `fav_store.dart`。
  final Map<String, FavMeta> favMetas = {};

  FavMeta? favMetaOf(String id) => favMetas[id];

  /// 收藏卡片的书目视图：库里有就用库里的，库里没有就退回收藏快照。
  ///
  /// 收藏页过去只认 [db]，于是「冷启动 + 集表没补回来」的收藏整格消失 ——
  /// 数字还在（favs 里有），界面却说没有。快照让卡片至少画得出来，点开时
  /// 再走 Shell 的补集表那条路。
  BookAudio? favBookOf(String id) {
    final b = db[id];
    if (b != null) return b;
    final meta = favMetas[id];
    if (meta != null) {
      return BookAudio(
        id: meta.id,
        albumId: int.tryParse(meta.remoteId) ?? 0,
        title: meta.title,
        artist: meta.artist,
        total: meta.total,
        cover: meta.cover,
        palette: null,
        episodes: const <Episode>[],
      );
    }
    // 第三条兜底：快照也没有（升级前的老收藏、备份里只有 id 的那些），
    // 但历史里还留着这本书 —— 历史条目自带书名/封面/回数，够画一张卡。
    // 少这一支，用户看到的就是「收藏数 +1，格子里却是空白」。
    for (final h in history) {
      if (h.id != id) continue;
      return BookAudio(
        id: h.id,
        albumId: int.tryParse(h.remoteId) ?? 0,
        title: h.title,
        artist: h.artist,
        total: h.total,
        cover: h.cover,
        palette: null,
        episodes: const <Episode>[],
      );
    }
    return null;
  }

  /// 收藏的 id 顺序：新收藏在前（快照里记着收藏时间）；没有快照的老收藏
  /// 垫在后面，沿用 [favs] 的插入序。
  List<String> get favIds {
    final dated = favMetas.values.where((m) => favs.contains(m.id)).toList()
      ..sort((a, b) => b.atMillis.compareTo(a.atMillis));
    final ids = <String>[for (final m in dated) m.id];
    final listed = ids.toSet();
    for (final id in favs) {
      if (!listed.contains(id)) ids.add(id);
    }
    return ids;
  }

  bool get faved => favs.contains(bookId);
  bool isFaved(String id) => favs.contains(id);

  /// 收听历史（最近听的在前）。自带书名/封面/回数，重启后不依赖音源也能列出来。
  final List<HistoryEntry> history = [];

  /// 收听历史只保留一天：早于这个时长的条目在冷启动载入与每次开播时清掉。
  static const Duration historyTtl = Duration(days: 1);

  /// 定时睡眠（分钟）；0 = 关闭。
  int sleepMinutes = 0;

  // 运行时被用户交互修改过的标记，避免异步 loadSettings 回填时产生存储竞态覆写
  bool _favsModifiedByUser = false;
  bool _speedModifiedByUser = false;
  bool _lyricScaleModifiedByUser = false;
  bool _lyricAlignModifiedByUser = false;
  bool _lyricFontModifiedByUser = false;
  bool _lyricGlowSpeedModifiedByUser = false;
  bool _lyricOffsetModifiedByUser = false;
  bool _moreOrderModifiedByUser = false;
  bool _skipIntroModifiedByUser = false;
  bool _skipOutroModifiedByUser = false;
  bool _autoResumeModifiedByUser = false;
  bool _crossFadeModifiedByUser = false;
  bool _crossFadeSecondsModifiedByUser = false;
  bool _gaplessModifiedByUser = false;
  bool _allowAudioMixingModifiedByUser = false;
  bool _ambientBreathModifiedByUser = false;
  bool _hiTransGlassModifiedByUser = false;
  bool _meshStaticModifiedByUser = false;
  bool _preloadModifiedByUser = false;
  bool _cacheBudgetModifiedByUser = false;
  bool _wifiOnlyPreloadModifiedByUser = false;
  bool _playbackModifiedByUser = false;
  bool _audioFxModifiedByUser = false;

  /// 收编一本「远程搜到的书」。
  ///
  /// [setBook] 会按 db 校验 bookId，未入库的 id 会被静默丢弃 —— 所以点开在线书目
  /// 之前必须先把这本书落进内存库，否则搜索能看见、点了却没反应。
  /// 只进内存不落盘：App 不自带书目，重启后回到空状态，不会残留上次的远程书。
  void adoptRemote(BookAudio book) {
    // 换过源的回报要跟着书一起回来：远程集表只给「原生」rid，用户上一次
    // 手动换到的那一条只记在本地（[_ridOverrides]），不套上去等于每次重新
    // 开书都被静默打回那条已经挂掉的链路。
    db[book.id] = _withRidOverrides(book);
    final backfilled = _backfillFavMeta(book);
    if (backfilled) unawaited(saveFavs());
    notifyListeners();
  }

  /// 批量收编：整张歌单入队时用。逐本调 [adoptRemote] 会喊 300 多次 notify，
  /// 一次建完只通知一遍。
  void adoptMany(Iterable<BookAudio> books) {
    final list = books.toList(growable: false);
    if (list.isEmpty) return;
    var backfilled = false;
    for (final b in list) {
      db[b.id] = _withRidOverrides(b);
      if (_backfillFavMeta(b)) backfilled = true;
    }
    if (backfilled) unawaited(saveFavs());
    notifyListeners();
  }

  /// 从「书目元信息」拍一张收藏快照。
  ///
  /// 首页 / 发现页的长按菜单手里只有 [BookMeta]（那本书还没进 [db]，只是推荐
  /// 卡上的一行数据），封面也不在 meta 里（它在首页缓存，由调用方传进来）。
  /// 收藏时顺手把书名/封面/回数存进快照，否则收藏页只拿到一个 id，画不出
  /// 卡片 —— 这正是「收藏了但收藏页是空的」的一半来源。
  static FavMeta favMetaFrom(BookMeta meta, {String cover = ''}) => FavMeta(
    id: meta.id,
    sourceId: RemoteBook.sourceOfLocalId(meta.id) ?? RemoteBook.echo,
    remoteId: meta.id.length > 1 ? meta.id.substring(1) : meta.id,
    title: meta.title,
    artist: meta.artist,
    cover: cover,
    total: meta.episodesCount,
  );

  /// 收编一本书时，顺手把「已在收藏里但快照缺失/缺字段」的那条补上。
  ///
  /// 为什么必须在收编时补：收藏页只读 [favMetas]。老收藏（本版本之前只存了 id）、
  /// 或从备份恢复时缺标题/封面的那些，即使这次会话把集表拉回来了，也没有任何
  /// 代码会把书目写回快照 —— 用户看到的就是「收藏过，但收藏页里没有」。
  ///
  /// 只补缺、不覆盖：已有标题与封面的快照保持原样（收藏那一刻的书名才是用户
  /// 记忆里的那条）。[FavMeta.atMillis] 沿用旧值，收藏顺序不会因此重排。
  bool _backfillFavMeta(BookAudio book) {
    if (!favs.contains(book.id)) return false;
    final meta = favMetas[book.id];
    if (meta != null && meta.title.isNotEmpty && meta.cover.isNotEmpty) {
      return false;
    }
    favMetas[book.id] = FavMeta.ofBook(book, atMillis: meta?.atMillis);
    return true;
  }

  void setBook(String id, {int ep = 1}) {
    if (!db.containsKey(id)) return;
    _playbackModifiedByUser = true;
    // 用户点了别的书/别的歌：队列要么在已排好的列表里挪指针（顺序听完整张
    // 专辑），要么退回单曲。判定在 PlayQueue.syncExternal 里。
    queue.syncExternal(id, ep);
    // 多回目书走到这里时，队列常常刚被折成单条 —— 从「最近播放 / 继续聆听 /
    // 历史」点进来的那条路不经过 enqueueEpisodes。播放列表于是只剩当前这一
    // 集，而「上一首 / 下一首」还能靠集表继续走，两条语义就此分叉。
    _ensureWholeBookQueue(id, ep);
    bookId = id;
    epIndex = ep;
    activePlaybackRid = '';
    buffering = false;
    _writePosition(Duration.zero);
    duration = Duration.zero;
    touchHistory();
    _syncActiveLyrics();
    notifyListeners();
  }

  void setEpisode(int index) {
    _playbackModifiedByUser = true;
    queue.syncExternal(bookId, index);
    // 同上：选集 / 历史直接跳到某回时，队列可能还是别的列表，被 syncExternal
    // 折成单条之后同样要补回整本。
    _ensureWholeBookQueue(bookId, index);
    epIndex = index;
    activePlaybackRid = '';
    buffering = false;
    _writePosition(Duration.zero);
    duration = Duration.zero;
    touchHistory();
    _syncActiveLyrics();
    notifyListeners();
  }

  /// 队列里只剩一条时，把多回目书的整本回目补回队列。
  ///
  /// 「播放列表」的唯一事实来源是 [queue]（见 `PlayerService._followQueue`）：
  /// 队列长度 ≤ 1 时播放页只画得出当前这一集，播放器却仍会按集表推进回目。
  /// 排队的入口不止一处（开书、历史行、迷你条、选集跳转），漏掉任何一条，
  /// 用户看到的就是「列表里没有别的集，但上下一首还能切」。兜在状态层，
  /// 以后新增的入口不必再记得自己排队列。
  ///
  /// 只补「被折成单条」的情况：长度 > 1 说明用户手里已经是一份列表（可能是
  /// 他拖拽排过的顺序），不覆盖。单集歌（total ≤ 1）保持单曲队列的老语义。
  void _ensureWholeBookQueue(String id, int ep) {
    if (queue.length > 1) return;
    // 用户刚手动清空待播 / 左滑删到只剩一条：这是明确的选择，不铺回来。
    // 队列记的是「哪本书被删空」，换到另一本书时兜底照旧生效。
    if (queue.trimmedBookId == id) return;
    final total = totalOf(id);
    if (total <= 1) return;
    queue.setList(<QueueItem>[
      for (var i = 1; i <= total; i++) QueueItem(id, i),
    ], startAt: ep - 1);
  }

  /// 播放器按队列切到了 [item]：写状态，但不回头去动队列指针。
  ///
  /// 与 [setBook]/[setEpisode] 的区别：那两条是「用户在界面上点了什么」，要让
  /// 队列跟着用户走；这一条是「队列已经决定好了」，反向同步会把索引绕回去，
  /// 表现就是「点了下一首却原地不动」。
  void applyQueueItem(QueueItem item) {
    queue.commitTo(item);
    _playbackModifiedByUser = true;
    bookId = item.bookId;
    epIndex = item.epIndex;
    activePlaybackRid = '';
    buffering = false;
    _writePosition(Duration.zero);
    duration = Duration.zero;
    touchHistory();
    _syncActiveLyrics();
    notifyListeners();
  }

  void markPlaying(bool v) {
    if (playing == v) return;
    if (!v) cancelPendingPlay();
    if (v) _playbackModifiedByUser = true;
    playing = v;
    _syncActiveLyrics(lightweight: true);
    notifyListeners();
  }

  void markProgress(Duration pos, Duration dur) {
    if (pos > Duration.zero) _playbackModifiedByUser = true;
    _writePosition(pos);
    final durationChanged = dur > Duration.zero && dur != duration;
    if (durationChanged) duration = dur;
    // 只推进度：`lightweight` 不会重新取词（换歌时才 bindTrack），200ms 一次
    // 也不会把歌词控制器重新拉网（Issue #9）。时长真的变了才重绑一次 ——
    // 那是取词查询的线索之一（±3 秒匹配），不是每帧都变。
    _syncActiveLyrics(lightweight: !durationChanged);
    if (durationChanged) {
      notifyListeners();
    } else {
      super.notifyListeners();
    }
    unawaited(savePlayback()); // 内部按 10 秒节流
  }

  void markLyricScale(double v) {
    final scale = v.clamp(kLyricScaleMin, kLyricScaleMax);
    if ((lyricScale - scale).abs() < 0.001) return;
    lyricScale = scale;
    _lyricScaleModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kLyricScale: scale});
  }

  /// 改歌词对齐。已经是这一档就直接返回 —— 设置页每次点都调它，
  /// 重复写盘没有意义，还会把「本次已改过」的标记白点亮一次。
  void markLyricAlign(LyricAlign v) {
    if (lyricAlign == v) return;
    lyricAlign = v;
    _lyricAlignModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kLyricAlign: v.id});
  }

  /// 改歌词字体。
  void markLyricFont(LyricFont v) {
    if (lyricFont == v) return;
    lyricFont = v;
    _lyricFontModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kLyricFont: v.id});
  }

  /// 改逐字高亮速度。夹在 0.5–2.0，避免旧备份或手写值把扫光拉飞。
  void markLyricGlowSpeed(double v) {
    final speed = v.clamp(0.5, 2.0);
    if ((lyricGlowSpeed - speed).abs() < 0.001) return;
    lyricGlowSpeed = speed;
    _lyricGlowSpeedModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kLyricGlowSpeed: speed});
  }

  /// 改歌词时间轴校正。夹在 ±3s：再大的偏差已经不是「版本前奏差」，
  /// 而是拿错了别人的歌词，靠滑杆硬凑只会更难听。
  void markLyricOffset(int ms) {
    final v = ms.clamp(kLyricOffsetMin, kLyricOffsetMax);
    if (lyricOffsetMs == v) return;
    lyricOffsetMs = v;
    _lyricOffsetModifiedByUser = true;
    _syncActiveLyrics();
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kLyricOffset: v});
  }

  /// 改首页推荐来源（开着的平台 + 顺序）。
  ///
  /// 两列表一起写：只改一半会出现「顺序里有但开关没开」这种自相矛盾的状态。
  void setHomeRecSources({
    required List<String> enabledIds,
    required List<String> orderIds,
  }) {
    final same =
        enabledIds.join(',') == homeRecEnabledIds.join(',') &&
        orderIds.join(',') == homeRecOrderIds.join(',');
    if (same) return;
    homeRecEnabledIds = List<String>.unmodifiable(enabledIds);
    homeRecOrderIds = List<String>.unmodifiable(orderIds);
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{
      _kHomeRecEnabled: homeRecEnabledIds,
      _kHomeRecOrder: homeRecOrderIds,
    });
  }

  /// 改发现页分类（切 Tab / 重启后仍保留）。
  void markMusicDiscoverCat(String name) {
    if (musicDiscoverCat == name) return;
    musicDiscoverCat = name;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kMusicDiscoverCat: name});
  }

  /// 改某平台的默认音质档（空串 = 全部回到默认档）。
  void markMusicQuality(String spec) {
    if (spec == musicQualitySpec) return;
    musicQualitySpec = spec;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kMusicQuality: spec});
  }

  /// 移动网络省流开关：写偏好文件并通知播放器下次取链时按新规则封顶。
  void markCellularDataSaver(bool value) {
    if (cellularDataSaver == value) return;
    cellularDataSaver = value;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kCellularSaver: value});
  }

  /// 移动网络省流的最高档：写偏好文件（存枚举 name）。
  void markCellularQuality(MusicQuality quality) {
    if (cellularQuality == quality) return;
    cellularQuality = quality;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kCellularQuality: quality.name});
  }

  /// 私密听歌开关：开着时 [touchHistory] 与播放器的统计落账都跳过。
  void markPauseListeningHistory(bool value) {
    if (pauseListeningHistory == value) return;
    pauseListeningHistory = value;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kPauseHistory: value});
  }

  /// 改「脚本先试还是内置先试」。
  ///
  /// 只影响换源先后，不影响任何一条链路的可用性：两条路都会把全部链路试完。
  void markScriptsFirst(bool value) {
    if (scriptsFirst == value) return;
    scriptsFirst = value;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kScriptsFirst: value});
  }

  /// 换一份 LX 音源脚本表（导入 / 删除 / 开关都走这里）。
  ///
  /// 存的是脚本原文而不是解析结果：脚本作者随时改，原文才是唯一真相，
  /// 名字/作者/版本每次都从块注释里重读（见 [LxScript.parse]）。
  void markLxScripts(List<LxScript> next) {
    if (_sameScripts(next, lxScripts)) return;
    lxScripts = List<LxScript>.unmodifiable(next);
    notifyListeners();
    // 不进 savePreferences：脚本动辄上百 KB，跟着「拖一下倍速」一起重编码
    // 一遍全表是白花钱。只有这张表自己变了才写。
    unawaited(LxScriptStore.save(lxScripts));
  }

  /// 换一份 MusicFree 插件表（导入 / 删除 / 开关都走这里）。
  void markMfPlugins(List<MfPluginEntry> next) {
    if (_sameMfPlugins(next, mfPlugins)) return;
    mfPlugins = List<MfPluginEntry>.unmodifiable(next);
    notifyListeners();
    unawaited(MfPluginStore.saveEntries(mfPlugins));
  }

  static bool _sameMfPlugins(List<MfPluginEntry> a, List<MfPluginEntry> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.id != y.id ||
          x.enabled != y.enabled ||
          x.version != y.version ||
          x.updatedAt != y.updatedAt ||
          x.srcUrl != y.srcUrl ||
          !_sameStringMaps(x.userVariableValues, y.userVariableValues)) {
        return false;
      }
    }
    return true;
  }

  static bool _sameStringMaps(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  /// 比对脚本身份、原文、开关与来源链接（任一项变了都必须落盘）。
  static bool _sameScripts(List<LxScript> a, List<LxScript> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].raw != b[i].raw ||
          a[i].enabled != b[i].enabled ||
          a[i].sourceUrl != b[i].sourceUrl) {
        return false;
      }
    }
    return true;
  }

  void markMoreSort(String id) {
    if (id == moreSort) return;
    moreSort = id;
    _moreOrderModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kMoreSort: id});
  }

  void markMoreOrder(List<String> ids) {
    if (_sameList(ids, moreOrder)) return;
    moreOrder = List<String>.unmodifiable(ids);
    _moreOrderModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kMoreOrder: moreOrder});
  }

  static bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void markSpeed(double v) {
    if (v.isNaN || v <= 0) return;
    if ((speed - v).abs() < 0.001) return;
    speed = v;
    _speedModifiedByUser = true;
    _syncActiveLyrics(lightweight: true);
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kSpeed: speed});
  }

  /// 音量 0..1 —— 播放页底部那条滑杆就是它（Apple Music 的音量槽位）。
  double volume = 1.0;

  /// 音量平衡（Sound Check）：自动平衡不同歌曲与音源的响度。
  /// 关闭时 soundCheckGain 恒返回 1.0，既有音量行为与单测不受影响。
  bool soundCheck = false;

  /// 当前 EQ 预设 id（见 [EqPreset]）。
  String eqPreset = 'off';

  /// 5 段 EQ dB 增益。选预设时同步写入这里，拖动滑杆则切到 custom。
  List<double> eqBands = const <double>[0, 0, 0, 0, 0];

  /// 上一次生效的 EQ 预设（不含 `off`）。
  ///
  /// EQ 页那颗主开关现在是**记忆开关**：关掉只是把 [eqPreset] 置为 `off`，
  /// 手上那支预设留在这里；再打开时原样恢复，用户不必每次重选。
  String eqLastPreset = EqPreset.bassBoost.id;

  /// EQ 主开关是否开着（当前预设不是 `off`）。
  bool get eqEnabled => eqPreset != EqPreset.off.id;

  /// 片头/片尾跳过（播放页 ••• 菜单里的两个开关）。
  /// 默认关：开启后载入新回目会跳过片头 15 秒、播到片尾前 20 秒自动续下一回。
  bool skipIntro = false;
  bool skipOutro = false;

  void markVolume(double v) {
    if ((volume - v).abs() < 1e-4) return;
    volume = v;
    super.notifyListeners();
  }

  /// 音量平衡开关。改动立即写盘，播放器监听到 state 变化后会重新下发原生效果。
  void markSoundCheck(bool v) {
    if (soundCheck == v) return;
    soundCheck = v;
    _audioFxModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kSoundCheck: v});
  }

  /// 切换 EQ 预设：同步写入合法 id 与该预设的 5 段 dB 表。
  ///
  /// 非 `off` 的预设同时记进 [eqLastPreset]：主开关关掉再打开要能回到它。
  void markEqPreset(String id) {
    final preset = EqPreset.fromId(id);
    // 「自定义」不是一支写死的曲线：它的真值在用户手上，而
    // `EqPreset.custom.bandsDb` 是全 0 的占位。照着预设表套上去，等于把用户
    // 拖了半天的 5 段清零 —— 切走再切回 custom、或从 EQ 页点一下「自定义」，
    // 曲线就没了。这里只换 id，曲线沿用现有/最近一次的自定义。
    if (preset.id == EqPreset.custom.id) {
      final current = List<double>.of(eqBands, growable: false);
      final List<double> keep;
      if (eqPreset == EqPreset.custom.id && !_isFlatBands(current)) {
        // 已经停在 custom 且曲线不是全 0：用户看到的就是他要的，原样保留。
        keep = current;
      } else if (_eqLastCustomBands != null) {
        // 关过主开关 / 换过预设：把上一次那条自定义曲线找回来。
        keep = List<double>.of(_eqLastCustomBands!, growable: false);
      } else {
        // 从没调过：从当前听到的这条开始调，比从全 0 起手更接近用户预期。
        keep = current;
      }
      if (eqPreset == preset.id &&
          _sameBands(eqBands, keep) &&
          eqLastPreset == preset.id) {
        return;
      }
      eqPreset = preset.id;
      eqBands = keep;
      eqLastPreset = preset.id;
      _audioFxModifiedByUser = true;
      notifyListeners();
      _queueEqPrefs();
      return;
    }
    final bands = List<double>.of(preset.bandsDb, growable: false);
    final remember = preset.id != EqPreset.off.id;
    if (eqPreset == preset.id &&
        _sameBands(eqBands, bands) &&
        (!remember || eqLastPreset == preset.id)) {
      return;
    }
    eqPreset = preset.id;
    eqBands = bands;
    if (remember) eqLastPreset = preset.id;
    _audioFxModifiedByUser = true;
    notifyListeners();
    _queueEqPrefs();
  }

  /// 用户最近一次拖出的自定义 5 段增益：关掉 EQ 主开关做 A/B 对比再打开时，
  /// 能原样找回那条自定义曲线，不会把用户调半天的 5 段抹回全 0。
  ///
  /// 它必须**自己落盘**（`set.eqLastCustomBands`）：主开关关掉时 eqPreset 会变
  /// `off`，重启后 eqBands 归零、`_eqLastCustomBands` 也跟着是 null，用户再打开
  /// EQ 就只剩 bassBoost —— 调了半小时的曲线一夜蒸发。
  List<double>? _eqLastCustomBands;

  /// EQ 主开关。
  ///
  /// 关：把当前预设收进 [eqLastPreset]（自定义时同时留住 5 段 dB），再把
  /// [eqPreset] 置为 `off`（原生侧收到 `off` 就停用所有滤波器）。
  /// 开：恢复 [eqLastPreset]；它若是 `off` 就退回 [EqPreset.bassBoost]。
  void setEqEnabled(bool enabled) {
    if (enabled) {
      if (eqEnabled) return;
      final restore = eqLastPreset == EqPreset.off.id || eqLastPreset.isEmpty
          ? EqPreset.bassBoost.id
          : eqLastPreset;
      if (restore == EqPreset.custom.id && _eqLastCustomBands != null) {
        markEqBands(_eqLastCustomBands!);
        return;
      }
      markEqPreset(restore);
      return;
    }
    if (!eqEnabled) return;
    if (eqPreset == EqPreset.custom.id) {
      _eqLastCustomBands = List<double>.of(eqBands, growable: false);
    }
    if (eqPreset != EqPreset.off.id) eqLastPreset = eqPreset;
    // markEqPreset → savePreferences 会把 `_eqLastCustomBands` 一起写盘
    // （见那里对 `set.eqLastCustomBands` 的处理）。
    markEqPreset(EqPreset.off.id);
  }

  /// 拖动任意一段滑杆：夹到 5 段 [-12, +12] 并自动切到 custom。
  void markEqBands(List<double> bands) {
    final clamped = normalizeBands(bands);
    if (eqPreset == 'custom' && _sameBands(eqBands, clamped)) return;
    eqPreset = 'custom';
    eqLastPreset = 'custom';
    eqBands = clamped;
    _eqLastCustomBands = clamped;
    _audioFxModifiedByUser = true;
    notifyListeners();
    _queueEqPrefs();
  }

  /// 解一条落盘的 5 段 JSON（`set.eqBands` / `set.eqLastCustomBands` 共用）。
  /// 结构不对、段数不对、有非有限数一律返回 null —— 坏数据不该把整段加载搞挂。
  static List<double>? _decodeEqBands(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List || decoded.length != kEqBandCount) return null;
      final parsed = <double>[];
      for (final v in decoded) {
        if (v is! num || !v.isFinite) return null;
        parsed.add(v.toDouble());
      }
      return normalizeBands(parsed);
    } catch (_) {
      return null;
    }
  }

  static bool _sameBands(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() >= 0.001) return false;
    }
    return true;
  }

  /// 5 段是不是「全 0」（= 没有自定义内容，可以放心用最近一次的自定义曲线覆盖）。
  static bool _isFlatBands(List<double> bands) {
    for (final v in bands) {
      if (v.abs() >= 0.001) return false;
    }
    return true;
  }

  /// 片头跳过的**目标值**写入。设置页的开关给的是目标值，播放页菜单给的是
  /// 「切一下」，两个入口对同一个字段，所以只留这一个 setter，toggle 转调它。
  void markSkipIntro(bool v) {
    if (skipIntro == v) return;
    skipIntro = v;
    _skipIntroModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kSkipIntro: v});
  }

  void toggleSkipIntro() => markSkipIntro(!skipIntro);

  void markSkipOutro(bool v) {
    if (skipOutro == v) return;
    skipOutro = v;
    _skipOutroModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kSkipOutro: v});
  }

  void toggleSkipOutro() => markSkipOutro(!skipOutro);

  /// 底部玻璃簇（Dock + 迷你播放条 + 机型安全区）的实测高度，逻辑像素。
  /// 由 Shell 里的 MeasureSize 回填，三页用它算底部留白 —— 实测值天然适配
  /// 所有分辨率/安全区，且播放条出现或消失时会自动更新。
  double bottomClusterHeight = 0;

  void markBottomClusterHeight(double h) {
    if ((h - bottomClusterHeight).abs() < 0.5) return;
    bottomClusterHeight = h;
    notifyListeners();
  }

  void toggleFav() {
    toggleFavOf(bookId);
  }

  void toggleFavOf(String id, {FavMeta? meta}) {
    _favsModifiedByUser = true;
    if (favs.remove(id)) {
      // 取消收藏：快照一起删，别让一个已经不存在的收藏继续占着盘。
      favMetas.remove(id);
    } else {
      favs.add(id);
      // 收藏只发生在播放页，此刻书必然在库里；万一不在（通知栏按的），
      // saveFavs 会用库里的书补一次快照。
      final book = db[id];
      if (book != null) {
        favMetas[id] = FavMeta.ofBook(book);
      } else if (meta != null) {
        // 未入库的书（长按首页/发现页的卡片）：调用方手里有 BookMeta，
        // 直接把它拍成快照，别让这条收藏停在「有 id 没封面」上。
        favMetas[id] = meta;
      }
    }
    notifyListeners();
    unawaited(saveFavs());
  }

  void markSleep(int minutes) {
    sleepMinutes = minutes;
    notifyListeners();
  }

  /// 供 Shell 在批量改动 favs 后手动触发一次刷新并写盘。
  void notifyListenersPublic() {
    _favsModifiedByUser = true;
    notifyListeners();
    unawaited(saveFavs());
  }

  /// 通知 UI 刷新非收藏状态，不触碰收藏持久化。
  void notifyStateChanged() => notifyListeners();

  // ── 设置项（设置页四个开关，全部落到真实行为并持久化）──────────────────────
  static const _kAutoResume = 'set.autoResume';
  static const _kCrossFade = 'set.crossFade';
  static const _kCrossFadeSec = 'set.crossFadeSec';
  static const _kGapless = 'set.gaplessPlayback';
  static const _kAllowAudioMixing = 'set.allowAudioMixing';
  static const _kBreath = 'set.breath';
  static const _kHiTrans = 'set.hiTrans';
  static const _kMeshStatic = 'set.meshStatic';
  static const _kPbBook = 'pb.book';
  static const _kPbEp = 'pb.ep';
  static const _kPbPos = 'pb.pos';
  static const _kBookResume = 'pb.bookResume.v1';
  static const _kFavs = 'fav.books';
  static const _kHistory = 'listen.history';
  static const _kSpeed = 'pref.speed';
  static const _kLyricScale = 'pref.lyricScale';
  static const _kLyricAlign = 'pref.lyricAlign';
  static const _kLyricFont = 'pref.lyricFont';
  static const _kLyricGlowSpeed = 'pref.lyricGlowSpeed';
  static const _kLyricOffset = 'pref.lyricOffset';
  static const _kLyricOffsetByRid = 'pref.lyricOffsetByRid';
  static const _kMoreSort = 'set.moreSort';
  static const _kMoreOrder = 'set.moreOrder';
  static const _kPreloadAhead = 'set.preloadAhead';
  static const _kSkipIntro = 'pref.skipIntro';
  static const _kSkipOutro = 'pref.skipOutro';
  static const _kHomeRecEnabled = 'set.homeRecEnabled';
  static const _kHomeRecOrder = 'set.homeRecOrder';
  static const _kMusicDiscoverCat = 'set.musicDiscoverCat';
  static const _kMusicQuality = 'set.musicQuality';
  static const _kCellularSaver = 'set.cellularSaver';
  static const _kCellularQuality = 'set.cellularQuality';
  static const _kPauseHistory = 'set.pauseHistory';
  static const _kScriptsFirst = 'set.scriptsFirst';

  /// 智能换源配置（JSON 字符串，见 lib/smart_failover.dart）。
  static const _kSmartFailover = 'set.smartFailover';
  static const _kEpDur = 'data.epSeconds';
  static const _kEventLog = 'debug.eventLog';
  static const _kSoundCheck = 'set.soundCheck';
  static const _kEqPreset = 'set.eqPreset';
  static const _kEqBands = 'set.eqBands';
  static const _kLyricTrans = 'set.lyricTrans';
  static const _kLyricRomaji = 'set.lyricRomaji';

  /// 音频缓存总量上限（MB；0 = 不限 / 手动管理）。
  static const String _kCacheBudgetMb = 'set.cacheBudgetMb';

  /// 只在 Wi-Fi 下预加载后面几回。
  static const String _kWifiOnlyPreload = 'set.wifiOnlyPreload';

  /// EQ 主开关关闭前用的那支预设：重新打开时原样恢复。
  static const String _kEqLastPreset = 'set.eqLastPreset';

  /// EQ 主开关关闭前那条自定义 5 段曲线（JSON 数组，5 个 double）。
  ///
  /// 与 `set.eqBands` 分开存：后者是「当前曲线」，主开关关闭时会被清成全 0；
  /// 这一份是「下次打开 EQ 时要还原的那条」，重启后仍然要能读到。
  static const String _kEqLastCustomBands = 'set.eqLastCustomBands';

  /// 断点自动续听：退出时的书目/回目/秒数写盘，下次启动接着播。
  bool autoResume = true;

  /// 每本书各自的断点：bookId → 回目 + 秒数 + 时间。
  ///
  /// 全局的 pb.book 只够冷启动续「最后一本」；从收藏/书库点开另一本书时，
  /// 用户期望它回到自己上次听到的位置，而不是永远第 1 回。
  final Map<String, ({int ep, int seconds, int atMillis})> _bookResume =
      <String, ({int ep, int seconds, int atMillis})>{};

  /// 某本书上次听到哪一回、第几秒。没有记录返回 null。
  ({int ep, int seconds})? resumeOf(String id) {
    final r = _bookResume[id];
    if (r == null) return null;
    return (ep: r.ep, seconds: r.seconds);
  }

  /// 切集淡入淡出：换回目时音量做一次短斜坡（0 → 目标）。
  bool crossFade = true;

  /// 真双轨交叉淡化时长：0 = 关闭（保持原来的单播放器短淡入淡出），
  /// 1–12 秒 = 主轨淡出的同时副轨同步起播、按等功率曲线交叉混音。
  int crossFadeSeconds = 0;

  /// 无缝衔接：交叉淡化关闭时，若下一首已预装载到副轨，瞬间切过去，
  /// 不留解析/装载造成的空档。默认开。
  bool gaplessPlayback = true;

  /// 允许与其他应用同时播放；默认让出音频焦点并暂停。
  bool allowAudioMixing = false;

  /// 首页推荐来源：开着的平台 id、以及全部平台的显示顺序。
  ///
  /// 存字符串而不是枚举，是为了让 state 不依赖 UI 层的平台清单（`MusicPlatform`）。
  /// 空列表 = 用户从没设置过，由 `MusicSources.resolve` 解释成「三个平台全开、
  /// 按枚举顺序」；认不出的 id 也在那一层丢掉。
  List<String> homeRecEnabledIds = const <String>[];
  List<String> homeRecOrderIds = const <String>[];

  /// 发现页当前选中的分类（「华语」「摇滚」…，默认「全部」）。
  /// 之前只存在 DiscoverView 的 State 里，切一次 Tab（页面被销毁重建）就丢回
  /// 「全部」；落到 AppState 后跟其它偏好一起持久化，切走再回来还是刚才那档。
  String musicDiscoverCat = '全部';

  /// 每个平台偏好的音质档，编码形如 `wy:flac,qq:320k`（只写与默认不同的）。
  ///
  /// 与 [homeRecEnabledIds] 同一条铁律：只存字符串。认不出的键和值都在
  /// `MusicQualityPrefs.decode` 那一层丢掉，state 不引用 UI 层的枚举。
  String musicQualitySpec = '';

  /// 移动网络省流：开着时，用蜂窝数据听歌会把实际音质封顶在 [cellularQuality]。
  /// Wi-Fi 下不受影响。默认关（和以前一样，什么网络都按首选档放）。
  bool cellularDataSaver = false;

  /// 移动网络省流时允许的最高音质档。默认 high（320k，对应 MusicQuality.k320）。
  /// 这里存的是 [MusicQuality] 枚举，落盘用 `name`（`k320` / `flac` …）。
  MusicQuality cellularQuality = MusicQuality.k320;

  /// 私密听歌：开着时不写「最近播放」和听歌统计。默认关。
  bool pauseListeningHistory = false;

  /// 社区脚本是否排在内置链路之前（设置 →「音源优先级」）。
  ///
  /// 默认 true，和 [SourceSpec.priority] 的立场一致：用户亲手导入的脚本是
  /// 明示指令。关掉就沉到兜底位 —— 内置链路全试完再轮到它。
  bool scriptsFirst = true;

  /// 智能换源配置：策略顺序 / 平台顺序 / 平台指定脚本 / 三类通知 / 自动下一首。
  ///
  /// 落盘 `set.smartFailover`（JSON）。**平台指定脚本与脚本启用态分开存**：
  /// 用户在「跨脚本顺序」里停用某条脚本时只改 [lxScripts]，绑定保留在原处，
  /// 重新启用后自动恢复生效。
  SmartFailoverConfig smartFailover = SmartFailoverConfig.defaults;

  /// 写一份新的智能换源配置（设置面板每一行都走这里）。
  void markSmartFailover(SmartFailoverConfig next) {
    if (next.encode() == smartFailover.encode()) return;
    smartFailover = next;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kSmartFailover: next.encode()});
  }

  /// 用户导入的 LX 音源脚本（洛雪格式），按导入顺序存。
  ///
  /// 和音频链路的直链缓存一样，这份表是「用户明示」而非「学来的」：
  /// 它排在权重最前面（见 SourceSpec.priority），关掉即彻底不参与调度。
  List<LxScript> lxScripts = const <LxScript>[];

  /// 用户导入的 MusicFree 听书插件，按导入顺序存。
  List<MfPluginEntry> mfPlugins = const <MfPluginEntry>[];

  /// 封面动态环境光晕呼吸：极光层缓慢起伏。
  bool ambientBreath = true;

  /// 高透液态玻璃特效：开启 = 库默认透明液态玻璃；关闭 = 实心雾面（省电）。
  bool hiTransGlass = true;

  /// 动态背景静止模式（源码 `MeshStaticModeKey`）：开着 = 播放页的 mesh 网格
  /// 冻在当前角度不转。默认关（跟着播放慢慢转），给怕晃眼/想省电的人一个开关。
  bool meshStatic = false;

  /// 歌词译文显示开关。默认开，保证既有译文展示零变化。
  bool showLyricTranslation = true;

  /// 歌词发音 / 罗马音显示开关。默认关，需要时再开。
  bool showLyricRomaji = false;

  /// 「歌词自动转简体」的持久化键。
  ///
  /// 与 [showLyricTranslation] 那一批同属「歌词显示」，但它改的是**内容**
  /// 而不是行内附加信息：关掉之后 `ActiveLyricController` 直接把源站原样的
  /// 繁体词交给界面，不再逐行转码。
  static const String keyLyricSimplified = 'set.lyricSimplified';

  /// 繁体歌词自动转简体。默认开（与引入这一项之前的行为一致）。
  bool _lyricSimplified = true;
  bool _lyricSimplifiedModifiedByUser = false;

  /// 繁体歌词是否自动转简体。
  bool get lyricSimplified => _lyricSimplified;

  /// 改繁简开关：同时驱动共享歌词控制器（播放条与播放页当场一起换字）。
  Future<void> setLyricSimplified(bool v) async {
    if (_lyricSimplified == v) return;
    _lyricSimplified = v;
    _lyricSimplifiedModifiedByUser = true;
    activeLyrics.setSimplified(v);
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{keyLyricSimplified: v});
    _flushDirtyPrefs();
    await _prefsWriteChain;
  }

  /// 当前免责声明版本号：未来若条款有重大变更，递增此值即可重新提示用户阅读。
  static const int kDisclaimerVersion = 1;
  static const String keyDisclaimerVersion = 'set.disclaimerVersion';

  int _disclaimerVersion = 0;
  bool _disclaimerModifiedByUser = false;

  /// 用户是否已阅读并同意当前版本的免责声明。
  bool get disclaimerAccepted => _disclaimerVersion >= kDisclaimerVersion;

  /// 记录用户已同意当前免责声明并持久化。
  Future<void> acceptDisclaimer() async {
    if (_disclaimerVersion >= kDisclaimerVersion) return;
    _disclaimerVersion = kDisclaimerVersion;
    _disclaimerModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{
      keyDisclaimerVersion: _disclaimerVersion,
    });
    _flushDirtyPrefs();
    await _prefsWriteChain;
  }

  /// 「启动时自动检查更新」持久化键。
  static const String keyAutoCheckUpdate = 'set.autoCheckUpdate';

  /// 用户选择「跳过此版本」时记录的 GitHub Release tag（如 `v1.0.0-4084`）。
  static const String keyIgnoredUpdateTag = 'set.ignoredUpdateTag';

  bool _autoCheckUpdate = true;
  bool _autoCheckUpdateModifiedByUser = false;
  String _ignoredUpdateTag = '';
  bool _ignoredUpdateTagModifiedByUser = false;

  /// 启动时是否自动静默检查新版本并弹窗提醒。
  bool get autoCheckUpdate => _autoCheckUpdate;

  /// 已被用户跳过的更新版本 tag。
  String get ignoredUpdateTag => _ignoredUpdateTag;

  /// 本会话最近一次检查更新的结果（不落盘，供启动静默检查与设置页共享红点状态）。
  AppUpdateCheck? _latestUpdateCheck;
  AppUpdateCheck? get latestUpdateCheck => _latestUpdateCheck;

  void setLatestUpdateCheck(AppUpdateCheck? check) {
    if (identical(_latestUpdateCheck, check)) return;
    _latestUpdateCheck = check;
    notifyListeners();
  }

  /// 某版本是否应在启动时弹出自动更新提醒。
  bool shouldAutoRemindUpdate(String tag) {
    final normalized = tag.trim();
    if (!_autoCheckUpdate || normalized.isEmpty) return false;
    return normalized != _ignoredUpdateTag;
  }

  Future<void> setAutoCheckUpdate(bool v) async {
    if (_autoCheckUpdate == v) return;
    _autoCheckUpdate = v;
    _autoCheckUpdateModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{keyAutoCheckUpdate: v});
    _flushDirtyPrefs();
    await _prefsWriteChain;
  }

  Future<void> ignoreUpdateTag(String tag) async {
    final normalized = tag.trim();
    if (_ignoredUpdateTag == normalized) return;
    _ignoredUpdateTag = normalized;
    _ignoredUpdateTagModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{keyIgnoredUpdateTag: normalized});
    _flushDirtyPrefs();
    await _prefsWriteChain;
  }

  /// 预加载后面几回（0 = 关闭，上限 [kMaxPreloadAhead]）。
  ///
  /// 默认 2 回：评书一集 20–30MB，2 回就是切两次不卡；嫌费流量可以拖到 0。
  int preloadAhead = 2;

  /// 音频缓存总量上限（MB）。合法档：256 / 512 / 1024 / 2048，0 = 不限。
  ///
  /// 真值落在 [AudioCache.maxBudgetBytes]（字节），这里存的是设置页那一行要
  /// 显示的数字；两处由 [markAudioCacheBudgetMb] 一次写齐。
  int audioCacheBudgetMb = 512;

  /// 只在 Wi-Fi 下预加载（移动网络时不排 [_schedulePreload] 那一轮）。
  ///
  /// 默认关：与引入这一项之前的行为一致（什么网络都会预取）。
  bool wifiOnlyPreload = false;

  // ── 播放故障现场 ──────────────────────────────────────────────────────────
  /// 后台放着放着出错时人不在屏幕前，logcat 也没人捞得到。把关键节点记在
  /// 本地，用户回到设置页就能把这一段原样交出来，不用靠回忆描述症状。
  final List<String> eventLog = <String>[];
  static const int eventLogLimit = 40;

  /// 记一条带时分秒的播放事件。只写关键节点（起播/断流/换源/重建/放弃），
  /// 不写进度，否则一秒一条把现场挤没了。
  void logEvent(String message) {
    final t = DateTime.now();
    final stamp =
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}:'
        '${t.second.toString().padLeft(2, '0')}';
    eventLog.add('$stamp $message');
    if (eventLog.length > eventLogLimit) {
      eventLog.removeRange(0, eventLog.length - eventLogLimit);
    }
    _eventLogChanges.notifyListeners();
    _persistEventLog();
  }

  Future<void> _eventLogSave = Future<void>.value();
  bool _eventLogDirty = false;
  bool _eventLogDraining = false;

  /// 连续 logEvent 在单条串行写盘循环里合并：首次调用立刻进入 `getInstance()`，
  /// 同帧/同轮次后续事件全部并入下一次最新快照，不引入额外 microtask 滞后。
  void _persistEventLog() {
    _eventLogDirty = true;
    if (!_eventLogDraining) {
      _eventLogSave = _drainEventLog();
    }
  }

  Future<void> _drainEventLog() async {
    _eventLogDraining = true;
    try {
      final p = await SharedPreferences.getInstance();
      while (_eventLogDirty) {
        _eventLogDirty = false;
        final snapshot = List<String>.of(eventLog);
        await p.setStringList(_kEventLog, snapshot);
      }
    } catch (_) {
    } finally {
      _eventLogDraining = false;
    }
  }

  /// 清空现场（用户自己点「清空」时用）。
  Future<void> clearEventLog() async {
    eventLog.clear();
    _eventLogDirty = true;
    _eventLogChanges.notifyListeners();
    if (!_eventLogDraining) {
      _eventLogSave = _drainEventLog();
    }
    await _eventLogSave;
  }

  /// 断点位置（只在启动时用一次：播放器加载完新回目后 seek 到这里）。
  Duration resumePosition = Duration.zero;

  /// 冷启动待续播的三元组（书 / 回 / 秒）。
  ///
  /// 为什么不能直接写进 [bookId]：App 不自带目录，[loadSettings] 跑的时候
  /// 这本书的集表还没取回来（`db` 是空的），直接写会让底部挂一条空标题的
  /// 幽灵播放条，也会让 [setBook] 的 db 校验把后续操作丢掉。
  /// 所以先存这里，等 main 取到集表、真正开书时用 [takePendingResume] 一次性取走。
  String pendingResumeBook = '';
  int pendingResumeEp = 1;
  Duration pendingResumePos = Duration.zero;

  /// 取走这本书的待续播断点（一次性）。书对不上返回 null —— 用户点的是别的书。
  ({int ep, Duration pos})? takePendingResume(String bookId) {
    if (pendingResumeBook.isEmpty || pendingResumeBook != bookId) return null;
    final ep = pendingResumeEp;
    final pos = pendingResumePos;
    pendingResumeBook = '';
    pendingResumeEp = 1;
    pendingResumePos = Duration.zero;
    return (ep: ep, pos: pos);
  }

  Duration _lastSavedPos = Duration.zero;
  Future<void> _playbackSave = Future<void>.value();

  /// 增量写盘：mark* 只把实际改动的键塞进这里；首次写入立刻进入 getInstance()，
  /// 同轮次及在途新增的脏键全部并入串行 drain 循环，既合并写盘又不滞后于后续读盘。
  final Map<String, Object?> _dirtyPrefs = <String, Object?>{};
  Future<void> _prefsWriteChain = Future<void>.value();
  bool _prefsDraining = false;
  /// 每次备份恢复/重载前递增：让仍在途的旧批次立即停写，绝不覆盖刚恢复的磁盘。
  int _prefsEpoch = 0;

  /// 删除键的哨兵值。
  static const Object _kRemovePref = Object();

  /// 把一组键值排进下一次合并写盘（同一轮次的多次调用只写一次）。
  /// EQ 相关的 4 个键总是一起写（savePreferences 原本也是整批写）。
  void _queueEqPrefs() {
    _queueDirtyPrefs(<String, Object?>{
      _kEqPreset: eqPreset,
      _kEqBands: jsonEncode(eqBands),
      _kEqLastPreset: eqLastPreset,
      if (_eqLastCustomBands == null)
        _kEqLastCustomBands: _kRemovePref
      else
        _kEqLastCustomBands: jsonEncode(_eqLastCustomBands!),
    });
  }

  void _queueDirtyPrefs(Map<String, Object?> values) {
    _dirtyPrefs.addAll(values);
    if (!_prefsDraining) {
      _prefsWriteChain = _drainDirtyPrefs();
    }
  }

  void _flushDirtyPrefs() {
    if (_dirtyPrefs.isEmpty) return;
    if (!_prefsDraining) {
      _prefsWriteChain = _drainDirtyPrefs();
    }
  }

  Future<void> _drainDirtyPrefs() async {
    _prefsDraining = true;
    final epoch = _prefsEpoch;
    try {
      final p = await SharedPreferences.getInstance();
      if (epoch != _prefsEpoch) return;
      while (_dirtyPrefs.isNotEmpty) {
        final batch = Map<String, Object?>.of(_dirtyPrefs);
        _dirtyPrefs.clear();
        final remaining = Map<String, Object?>.of(batch);
        try {
          for (final entry in batch.entries) {
            if (epoch != _prefsEpoch) return;
            final value = entry.value;
            if (identical(value, _kRemovePref)) {
              await p.remove(entry.key);
            } else if (value is bool) {
              await p.setBool(entry.key, value);
            } else if (value is int) {
              await p.setInt(entry.key, value);
            } else if (value is double) {
              await p.setDouble(entry.key, value);
            } else if (value is String) {
              await p.setString(entry.key, value);
            } else if (value is List<String>) {
              await p.setStringList(entry.key, value);
            }
            remaining.remove(entry.key);
          }
        } catch (e) {
          debugPrint('设置保存失败: $e');
          // 只把未写成功的键按 putIfAbsent 合回：绝不覆盖写盘期间新来的脏值。
          if (epoch == _prefsEpoch) {
            for (final entry in remaining.entries) {
              _dirtyPrefs.putIfAbsent(entry.key, () => entry.value);
            }
          }
          return;
        }
      }
    } catch (e) {
      debugPrint('设置保存失败: $e');
    } finally {
      _prefsDraining = false;
    }
  }

  /// 等待所有在途的偏好写盘结束（供备份恢复等需要严格排他的场景调用）。
  Future<void> flushPendingPrefs() async {
    _flushDirtyPrefs();
    await _prefsWriteChain;
  }

  Future<void> _saveFlags() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kAutoResume, autoResume);
      await p.setBool(_kCrossFade, crossFade);
      await p.setInt(_kCrossFadeSec, crossFadeSeconds);
      await p.setBool(_kGapless, gaplessPlayback);
      await p.setBool(_kAllowAudioMixing, allowAudioMixing);
      await p.setBool(_kBreath, ambientBreath);
      await p.setBool(_kHiTrans, hiTransGlass);
      await p.setBool(_kMeshStatic, meshStatic);
      await p.setBool(_kLyricTrans, showLyricTranslation);
      await p.setBool(_kLyricRomaji, showLyricRomaji);
      await p.setInt(_kPreloadAhead, preloadAhead);
      await p.setInt(_kCacheBudgetMb, audioCacheBudgetMb);
      await p.setBool(_kWifiOnlyPreload, wifiOnlyPreload);
    } catch (e) {
      debugPrint('设置保存失败: $e');
    }
  }

  Future<void> saveFavs() async {
    try {
      // 老收藏（本版本之前只存了 id）在这里顺手补快照：只要这次会话里那本书
      // 还在库，下一次冷启动就不必再指望首页缓存与历史。
      for (final id in favs) {
        if (favMetas.containsKey(id)) continue;
        final book = db[id];
        if (book != null) favMetas[id] = FavMeta.ofBook(book);
      }
      // 只留当前仍收藏着的快照：取消掉的书不该继续写回盘里。
      favMetas.removeWhere((id, _) => !favs.contains(id));
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_kFavs, favs.toList(growable: false));
      await FavStore.save(favMetas.values);
    } catch (e) {
      debugPrint('收藏保存失败: $e');
    }
  }

  /// 丢掉超过 [historyTtl]（一天）的旧条目；返回是否真的删了东西。
  ///
  /// 冷启动（[loadSettings] 读盘后）和每次记历史（[touchHistory]）都过一遍：
  /// 前者保证「隔天再打开，昨天的记录已经没了」，后者保证 App 一直挂着也不会
  /// 把上周听的歌留在「最近播放」里。只按时间戳判，不碰收藏 / 断点 / 缓存。
  bool pruneHistory() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final before = history.length;
    history.removeWhere((h) => now - h.atMillis >= historyTtl.inMilliseconds);
    return history.length != before;
  }

  /// 记录/更新一条收听历史：置顶、同书去重、最多留 30 条。
  void touchHistory() {
    // 私密听歌：开关打开时不写任何历史（连已存在的也不刷新时间戳）。
    if (pauseListeningHistory) return;
    final b = db[bookId];
    if (b == null) return;
    pruneHistory();
    // 本地 id 带源前缀（e/k/t/q/v/s/w），记下前缀对应的源与源站原始 id —— 冷启动后
    // 库里没有这本书时，历史行才知道该回哪一家重新取集表。'w' 是网易云那批
    // 「一首歌 = 单集专辑」的本地 id（wy:1901371647 → w1901371647）：漏了这一支就会
    // 回落成回声，点历史必然报「源站没有可取的回目」。
    final sourceId = RemoteBook.sourceOfLocalId(bookId) ?? RemoteBook.echo;
    // 单曲的历史要带上播放标识：QQ/酷狗/咪咕的 rid 拼不回来，丢它就变成了
    // 「没有可用音源」。取当前回对应的那一集（单曲就是 episodes.first）。
    final sourcePlatform = MusicPlatform.tryOf(sourceId);
    // RemoteBook 的 sourceId 是 'wy/qq/kg/mg'，MusicPlatform.id 也一致；
    // 老数据里可能落的是显示名 'netease/migu'，两者都认。
    final isMusicSource = sourcePlatform != null ||
        sourceId == RemoteBook.netease ||
        sourceId == RemoteBook.migu;
    final playRid = (b.total == 1 || isMusicSource) && b.episodes.isNotEmpty
        ? b.episodes[(epIndex - 1).clamp(0, b.episodes.length - 1)].rid
        : '';
    final entry = HistoryEntry(
      id: bookId,
      sourceId: sourceId,
      remoteId: bookId.length > 1 ? bookId.substring(1) : bookId,
      title: b.title,
      artist: b.artist,
      cover: b.cover,
      total: b.total,
      ep: epIndex,
      atMillis: DateTime.now().millisecondsSinceEpoch,
      playRid: playRid,
    );
    history.removeWhere((h) => h.id == bookId);
    history.insert(0, entry);
    if (history.length > 30) history.removeRange(30, history.length);
    unawaited(saveHistory());
  }

  /// 清空收听历史：只清列表，不动收藏、断点与缓存。
  Future<void> clearHistory() async {
    if (history.isEmpty) return;
    history.clear();
    await saveHistory();
    notifyListeners();
  }

  Future<void> saveHistory() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        _kHistory,
        jsonEncode(history.map((h) => h.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('历史保存失败: $e');
    }
  }

  /// 全量偏好写盘：把所有偏好键并入脏集合，单次合并写出并等待串行链完成。
  Future<void> savePreferences() async {
    _queueDirtyPrefs(<String, Object?>{
      _kSpeed: speed,
      _kLyricScale: lyricScale,
      _kLyricAlign: lyricAlign.id,
      _kLyricFont: lyricFont.id,
      _kLyricGlowSpeed: lyricGlowSpeed,
      _kLyricOffset: lyricOffsetMs,
      _kLyricOffsetByRid: jsonEncode(_lyricOffsetByRid),
      keyLyricSimplified: _lyricSimplified,
      keyAutoCheckUpdate: _autoCheckUpdate,
      keyIgnoredUpdateTag: _ignoredUpdateTag,
      _kSkipIntro: skipIntro,
      _kSkipOutro: skipOutro,
      _kMoreSort: moreSort,
      _kMoreOrder: moreOrder,
      _kHomeRecEnabled: homeRecEnabledIds,
      _kHomeRecOrder: homeRecOrderIds,
      _kMusicDiscoverCat: musicDiscoverCat,
      _kMusicQuality: musicQualitySpec,
      _kCellularSaver: cellularDataSaver,
      _kCellularQuality: cellularQuality.name,
      _kPauseHistory: pauseListeningHistory,
      _kScriptsFirst: scriptsFirst,
      _kSmartFailover: smartFailover.encode(),
      _kSoundCheck: soundCheck,
      _kEqPreset: eqPreset,
      _kEqBands: jsonEncode(eqBands),
      _kEqLastPreset: eqLastPreset,
      if (_eqLastCustomBands == null)
        _kEqLastCustomBands: _kRemovePref
      else
        _kEqLastCustomBands: jsonEncode(_eqLastCustomBands!),
    });
    _flushDirtyPrefs();
    await _prefsWriteChain;
  }

  void markAutoResume(bool v) {
    autoResume = v;
    _autoResumeModifiedByUser = true;
    if (!v) {
      _lastSavedPos = position;
      _playbackSave = _playbackSave.then((_) async {
        try {
          final p = await SharedPreferences.getInstance();
          await p.setInt(_kPbPos, 0);
        } catch (e) {
          debugPrint('清空断点失败: $e');
        }
      });
    }
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kAutoResume: autoResume});
  }

  void markCrossFade(bool v) {
    crossFade = v;
    _crossFadeModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kCrossFade: v});
  }

  /// 交叉淡化秒数：0 = 关，1–12 秒合法；越界值直接夹住，不吃脏数据。
  void markCrossFadeSeconds(int s) {
    final next = s.clamp(0, 12);
    if (crossFadeSeconds == next) return;
    crossFadeSeconds = next;
    _crossFadeSecondsModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kCrossFadeSec: next});
  }

  void markGaplessPlayback(bool v) {
    if (gaplessPlayback == v) return;
    gaplessPlayback = v;
    _gaplessModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kGapless: v});
  }

  void markAllowAudioMixing(bool v) {
    allowAudioMixing = v;
    _allowAudioMixingModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kAllowAudioMixing: v});
  }

  void markAmbientBreath(bool v) {
    ambientBreath = v;
    _ambientBreathModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kBreath: v});
  }

  void markHiTransGlass(bool v) {
    hiTransGlass = v;
    _hiTransGlassModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kHiTrans: v});
  }

  void markMeshStatic(bool v) {
    meshStatic = v;
    _meshStaticModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kMeshStatic: v});
  }

  /// 歌词译文开关：写盘并通知歌词页立即刷新。
  void markShowLyricTranslation(bool v) {
    if (showLyricTranslation == v) return;
    showLyricTranslation = v;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kLyricTrans: v});
  }

  /// 发音 / 罗马音开关：写盘并通知歌词页立即刷新。
  void markShowLyricRomaji(bool v) {
    if (showLyricRomaji == v) return;
    showLyricRomaji = v;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kLyricRomaji: v});
  }

  /// 拖滑块改预加载档位。越界值直接夹住，不吃脏数据。
  void markPreloadAhead(int ahead) {
    final next = ahead.clamp(0, kMaxPreloadAhead);
    if (next == preloadAhead) return;
    preloadAhead = next;
    _preloadModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kPreloadAhead: next});
  }

  /// 缓存上限（MB）。只接受设置页给出的五档，其余按最近的合法值处理；
  /// `0` = 不限（[AudioCache.trim] 直接返回，永不自动淘汰）。
  ///
  /// 同时写进 [AudioCache.maxBudgetBytes]（字节）并立刻按新预算收一遍：
  /// 用户从 2GB 调到 256MB 时，期望是「现在就把多余的删掉」，而不是等下一轮
  /// 预加载才慢慢腾地方。
  void markAudioCacheBudgetMb(int mb) {
    final next = kCacheBudgetMbChoices.contains(mb) ? mb : 512;
    AudioCache.maxBudgetBytes = next <= 0 ? 0 : (next << 20);
    // 键 set.cacheBudgetMb 由增量 writer 一并写出（原本在 _saveFlags 里）。
    if (next == audioCacheBudgetMb) {
      notifyListeners();
      _queueDirtyPrefs(<String, Object?>{_kCacheBudgetMb: next});
      return;
    }
    audioCacheBudgetMb = next;
    _cacheBudgetModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kCacheBudgetMb: next});
    unawaited(AudioCache.trim());
  }

  /// 缓存上限的合法档位（MB）。0 = 不限。
  static const List<int> kCacheBudgetMbChoices = <int>[256, 512, 1024, 2048, 0];

  /// 只在 Wi-Fi 下预加载。改完下一次预加载就按新规则走（见 `player.dart`
  /// 的 `_schedulePreload`）。
  void markWifiOnlyPreload(bool v) {
    if (wifiOnlyPreload == v) return;
    wifiOnlyPreload = v;
    _wifiOnlyPreloadModifiedByUser = true;
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{_kWifiOnlyPreload: v});
  }

  /// 把所有歌词时间轴校正清零（全局 + 逐曲）。
  ///
  /// 「歌词对不齐」调坏之后很难一首首找回来，所以给一个总复位：全局归零、
  /// 逐曲表整张清掉，盘上那份 JSON 也重写成空表。
  void resetAllLyricOffsets() {
    lyricOffsetMs = 0;
    _lyricOffsetByRid.clear();
    _lyricOffsetModifiedByUser = true;
    _lyricOffsetByRidModified = true;
    _syncActiveLyrics();
    notifyListeners();
    _queueDirtyPrefs(<String, Object?>{
      _kLyricOffset: lyricOffsetMs,
      _kLyricOffsetByRid: jsonEncode(_lyricOffsetByRid),
    });
  }

  /// 把「播放与歌词 / 网络与缓存」两组设置恢复出厂值。
  ///
  /// **只动设置项**：账号、收藏、收听历史、歌单、LX 脚本一律不碰 —— 那是用户
  /// 攒下来的内容，误清一次找不回来（备份里也是分开的两段，见
  /// `core/settings_backup.dart` 的 `keys` / `contentPrefixes`）。
  ///
  /// 复位后立刻写盘，再把用户标记置起来：并发的 `loadSettings()`（例如恢复备份
  /// 之后的异步回填）不能把刚清掉的值又读回来。
  Future<void> resetAppDefaults() async {
    speed = 1.0;
    autoResume = true;
    crossFade = true;
    crossFadeSeconds = 0;
    gaplessPlayback = true;
    allowAudioMixing = false;
    soundCheck = false;
    eqPreset = EqPreset.off.id;
    eqBands = const <double>[0, 0, 0, 0, 0];
    eqLastPreset = EqPreset.bassBoost.id;
    // 那条「关 EQ 前收着的自定义曲线」也要一起清：留着它，用户下次打开 EQ
    // 会突然回到一条已经"恢复默认"过的旧曲线（savePreferences 会把它是空写盘）。
    _eqLastCustomBands = null;
    skipIntro = false;
    skipOutro = false;
    cellularDataSaver = false;
    // 移动网络省流的质量档、各平台音质偏好、脚本优先顺序都是同一组里的设置：
    // 只复位「省流开关」而把封顶档位/脚本顺序留成用户值，等于复位了一半。
    cellularQuality = MusicQuality.k320;
    musicQualitySpec = '';
    scriptsFirst = true;
    smartFailover = SmartFailoverConfig.defaults;
    wifiOnlyPreload = false;
    pauseListeningHistory = false;
    audioCacheBudgetMb = 512;
    AudioCache.maxBudgetBytes = 512 << 20;
    preloadAhead = 2;
    // 玻璃 / 动效三项也是「播放与歌词 / 网络与缓存」之外的界面设置，但设置页
    // 那个「恢复默认设置」按钮承诺的是「恢复到出厂」—— 它们必须一起回去，
    // 否则点完还是一块纯色底栏、静止网格。
    ambientBreath = true;
    hiTransGlass = true;
    meshStatic = false;
    lyricScale = 1.0;
    lyricAlign = LyricAlign.center;
    lyricFont = LyricFont.system;
    lyricGlowSpeed = 1.0;
    lyricOffsetMs = 0;
    _lyricOffsetByRid.clear();
    showLyricTranslation = true;
    showLyricRomaji = false;
    _lyricSimplified = true;
    _autoCheckUpdate = true;
    _ignoredUpdateTag = '';

    _speedModifiedByUser = true;
    _autoResumeModifiedByUser = true;
    _crossFadeModifiedByUser = true;
    _crossFadeSecondsModifiedByUser = true;
    _gaplessModifiedByUser = true;
    _allowAudioMixingModifiedByUser = true;
    _skipIntroModifiedByUser = true;
    _skipOutroModifiedByUser = true;
    _wifiOnlyPreloadModifiedByUser = true;
    _cacheBudgetModifiedByUser = true;
    _preloadModifiedByUser = true;
    _lyricScaleModifiedByUser = true;
    _lyricAlignModifiedByUser = true;
    _lyricFontModifiedByUser = true;
    _lyricGlowSpeedModifiedByUser = true;
    _lyricOffsetModifiedByUser = true;
    _lyricOffsetByRidModified = true;
    _audioFxModifiedByUser = true;
    // 这三项由 `_saveFlags` 写盘，并且 loadSettings 会按「用户改过」跳过回填：
    // 不置标记的话，复位后紧跟着的异步读盘会把旧值又写回内存。
    _ambientBreathModifiedByUser = true;
    _hiTransGlassModifiedByUser = true;
    _meshStaticModifiedByUser = true;
    _lyricSimplifiedModifiedByUser = true;
    _autoCheckUpdateModifiedByUser = true;
    _ignoredUpdateTagModifiedByUser = true;

    _syncActiveLyrics();
    notifyListeners();
    await _saveFlags();
    await savePreferences();
  }

  /// 断点写盘（节流：默认每前进 10 秒写一次；暂停/切集/切书时 force）。
  Future<void> savePlayback({bool force = false}) async {
    // 私密听歌：开关打开时断点一个字节都不落盘（pb.book / pb.ep / pb.pos /
    // pb.bookResume.v1 全部跳过），播放只在内存里继续，真正做到零留痕。
    if (pauseListeningHistory) return;
    // 冷启动还没开书时 bookId 是空的：此时任何一次写盘都会把磁盘上真正的
    // 断点覆盖成「空书 + 0 秒」，下次就再也续不上了。
    if (bookId.isEmpty) return;
    // 失败/未起播时 position 会被清成 0；这不是「听到第 0 秒」，不能拿它
    // 覆盖上一份有效断点。只有真在放（或确实有秒数）才写。
    if (position == Duration.zero && !playing) return;
    if (!force &&
        (position - _lastSavedPos).abs() < const Duration(seconds: 10)) {
      return;
    }
    _lastSavedPos = position;
    // 在第一个 await 前定格整条断点；所有写入按调用顺序执行，旧书不能覆盖新书。
    final snapshot = (
      book: bookId,
      ep: epIndex,
      seconds: position.inSeconds,
      autoResume: autoResume,
      atMillis: DateTime.now().millisecondsSinceEpoch,
    );
    _playbackSave = _playbackSave.then((_) async {
      try {
        final p = await SharedPreferences.getInstance();
        // 全局 pb.* 只服务「最后一次播放」的冷启动续播，关掉 autoResume 就不写；
        // 逐书进度 pb.bookResume 仍要写，否则书库卡片就没有当前进度可看。
        if (snapshot.autoResume) {
          await p.setString(_kPbBook, snapshot.book);
          await p.setInt(_kPbEp, snapshot.ep);
          await p.setInt(_kPbPos, snapshot.seconds);
        }
        _bookResume[snapshot.book] = (
          ep: snapshot.ep,
          seconds: snapshot.seconds,
          atMillis: snapshot.atMillis,
        );
        // 只留最近 300 本，防止常听用户把 prefs 撑大。
        if (_bookResume.length > 300) {
          final oldest = _bookResume.entries.toList()
            ..sort((a, b) => a.value.atMillis.compareTo(b.value.atMillis));
          for (var i = 0; i < _bookResume.length - 300; i++) {
            _bookResume.remove(oldest[i].key);
          }
        }
        await p.setString(
          _kBookResume,
          jsonEncode({
            for (final e in _bookResume.entries)
              e.key: {
                'ep': e.value.ep,
                'pos': e.value.seconds,
                'at': e.value.atMillis,
              },
          }),
        );
      } catch (_) {}
    });
    await _playbackSave;
  }

  /// 从磁盘重读全部设置项（备份恢复之后用）。
  ///
  /// [loadSettings] 会跳过「用户本次已经改过」的键 —— 那是为了防异步回填把刚点
  /// 的开关改回去。恢复备份正好是反过来的场景：这一秒磁盘才是最新的，所以先把
  /// 全部标记清掉再读，否则刚恢复的那几项会被内存里的旧值挡在门外。
  ///
  /// 收藏与收听历史也一并重读：备份从 2026-11 起带了内容数据段（见
  /// [SettingsBackup.contentPrefixes]），不清这两个标记的话，恢复完页面上还是
  /// 旧的那一份。断点不在这里处理 —— 它只影响下一次开书时的续播。
  Future<void> reloadFromPrefs() async {
    // 先挡住新批次，再让在途旧批次立即中止，最后等它彻底退出，
    // 否则备份刚写进磁盘就会被旧 batch 反向覆盖。
    _prefsEpoch++;
    _dirtyPrefs.clear();
    try {
      await _prefsWriteChain;
    } catch (_) {}
    _dirtyPrefs.clear();
    _queueModifiedBeforeLoad = false;
    _favsModifiedByUser = false;
    _meshStaticModifiedByUser = false;
    _lyricOffsetByRidModified = false;
    _speedModifiedByUser = false;
    _lyricScaleModifiedByUser = false;
    _lyricAlignModifiedByUser = false;
    _lyricFontModifiedByUser = false;
    _lyricGlowSpeedModifiedByUser = false;
    _lyricOffsetModifiedByUser = false;
    _moreOrderModifiedByUser = false;
    _skipIntroModifiedByUser = false;
    _skipOutroModifiedByUser = false;
    _autoResumeModifiedByUser = false;
    _crossFadeModifiedByUser = false;
    _crossFadeSecondsModifiedByUser = false;
    _gaplessModifiedByUser = false;
    _allowAudioMixingModifiedByUser = false;
    _ambientBreathModifiedByUser = false;
    _hiTransGlassModifiedByUser = false;
    _preloadModifiedByUser = false;
    _cacheBudgetModifiedByUser = false;
    _wifiOnlyPreloadModifiedByUser = false;
    _audioFxModifiedByUser = false;
    _lyricSimplifiedModifiedByUser = false;
    _disclaimerModifiedByUser = false;
    _autoCheckUpdateModifiedByUser = false;
    _ignoredUpdateTagModifiedByUser = false;
    await loadSettings();
    notifyListeners();
  }

  /// 启动时读回设置项与断点（在 `load()` 之前调用）。
  Future<void> loadSettings() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!_autoResumeModifiedByUser) {
        autoResume = p.getBool(_kAutoResume) ?? true;
      }
      if (!_crossFadeModifiedByUser) {
        crossFade = p.getBool(_kCrossFade) ?? true;
      }
      final savedCrossFadeSec = p.getInt(_kCrossFadeSec);
      if (!_crossFadeSecondsModifiedByUser && savedCrossFadeSec != null) {
        crossFadeSeconds = savedCrossFadeSec.clamp(0, 12);
      }
      final savedGapless = p.getBool(_kGapless);
      if (!_gaplessModifiedByUser && savedGapless != null) {
        gaplessPlayback = savedGapless;
      }
      if (!_allowAudioMixingModifiedByUser) {
        allowAudioMixing = p.getBool(_kAllowAudioMixing) ?? false;
      }
      if (!_ambientBreathModifiedByUser) {
        ambientBreath = p.getBool(_kBreath) ?? true;
      }
      if (!_hiTransGlassModifiedByUser) {
        hiTransGlass = p.getBool(_kHiTrans) ?? true;
      }
      if (!_meshStaticModifiedByUser) {
        meshStatic = p.getBool(_kMeshStatic) ?? false;
      }
      showLyricTranslation = p.getBool(_kLyricTrans) ?? true;
      showLyricRomaji = p.getBool(_kLyricRomaji) ?? false;

      final savedAhead = p.getInt(_kPreloadAhead);
      if (!_preloadModifiedByUser && savedAhead != null) {
        preloadAhead = savedAhead.clamp(0, kMaxPreloadAhead);
      }

      final savedBudget = p.getInt(_kCacheBudgetMb);
      if (!_cacheBudgetModifiedByUser && savedBudget != null) {
        // 盘上可能是别的版本写进来的怪值：只认五档，其余落回 512。
        audioCacheBudgetMb = kCacheBudgetMbChoices.contains(savedBudget)
            ? savedBudget
            : 512;
      }
      // 不论档位来自哪里，材质层的缓存预算都要立刻对齐一次：AudioCache 是
      // 进程级静态量，冷启动时它还是出厂默认的 512MB。
      AudioCache.maxBudgetBytes = audioCacheBudgetMb <= 0
          ? 0
          : (audioCacheBudgetMb << 20);

      final savedWifiOnly = p.getBool(_kWifiOnlyPreload);
      if (!_wifiOnlyPreloadModifiedByUser && savedWifiOnly != null) {
        wifiOnlyPreload = savedWifiOnly;
      }

      final savedSpeed = p.getDouble(_kSpeed);
      if (!_speedModifiedByUser &&
          savedSpeed != null &&
          savedSpeed > 0.1 &&
          savedSpeed <= 4.0) {
        speed = savedSpeed;
      }

      final savedLyric = p.getDouble(_kLyricScale);
      if (!_lyricScaleModifiedByUser &&
          savedLyric != null &&
          savedLyric >= kLyricScaleMin &&
          savedLyric <= kLyricScaleMax) {
        lyricScale = savedLyric;
      }

      if (!_lyricAlignModifiedByUser) {
        lyricAlign = LyricAlign.parse(p.getString(_kLyricAlign));
      }
      if (!_lyricFontModifiedByUser) {
        lyricFont = LyricFont.parse(p.getString(_kLyricFont));
      }

      final savedGlowSpeed = p.getDouble(_kLyricGlowSpeed);
      if (!_lyricGlowSpeedModifiedByUser &&
          savedGlowSpeed != null &&
          savedGlowSpeed >= 0.5 &&
          savedGlowSpeed <= 2.0) {
        lyricGlowSpeed = savedGlowSpeed;
      }

      final savedByRid = p.getString(_kLyricOffsetByRid);
      if (!_lyricOffsetByRidModified && savedByRid != null) {
        try {
          final decoded = jsonDecode(savedByRid);
          if (decoded is Map) {
            _lyricOffsetByRid
              ..clear()
              ..addAll(<String, int>{
                for (final entry in decoded.entries)
                  if (entry.key is String && entry.value is int)
                    entry.key as String: entry.value as int,
              });
          }
        } catch (_) {
          // 盘上坏了就当没调过：按歌的校正丢了不影响播放，别让加载整段失败。
        }
      }
      final savedOffset = p.getInt(_kLyricOffset);
      if (!_lyricOffsetModifiedByUser &&
          savedOffset != null &&
          savedOffset >= kLyricOffsetMin &&
          savedOffset <= kLyricOffsetMax) {
        lyricOffsetMs = savedOffset;
      }

      final savedSimplified = p.getBool(keyLyricSimplified);
      if (!_lyricSimplifiedModifiedByUser && savedSimplified != null) {
        _lyricSimplified = savedSimplified;
      }

      final savedDisclaimer = p.getInt(keyDisclaimerVersion);
      if (!_disclaimerModifiedByUser && savedDisclaimer != null) {
        _disclaimerVersion = savedDisclaimer;
      }

      final savedAutoUpdate = p.getBool(keyAutoCheckUpdate);
      if (!_autoCheckUpdateModifiedByUser && savedAutoUpdate != null) {
        _autoCheckUpdate = savedAutoUpdate;
      }

      final savedIgnoredTag = p.getString(keyIgnoredUpdateTag);
      if (!_ignoredUpdateTagModifiedByUser && savedIgnoredTag != null) {
        _ignoredUpdateTag = savedIgnoredTag;
      }

      if (!_moreOrderModifiedByUser) {
        final savedSort = p.getString(_kMoreSort);
        if (savedSort != null && savedSort.isNotEmpty) moreSort = savedSort;
        final savedOrder = p.getStringList(_kMoreOrder);
        if (savedOrder != null) {
          moreOrder = List<String>.unmodifiable(savedOrder);
        }
      }

      final savedIntro = p.getBool(_kSkipIntro);
      if (!_skipIntroModifiedByUser && savedIntro != null) {
        skipIntro = savedIntro;
      }

      final savedOutro = p.getBool(_kSkipOutro);
      if (!_skipOutroModifiedByUser && savedOutro != null) {
        skipOutro = savedOutro;
      }

      final savedEnabled = p.getStringList(_kHomeRecEnabled);
      if (savedEnabled != null) {
        homeRecEnabledIds = List<String>.unmodifiable(savedEnabled);
      }
      final savedRecOrder = p.getStringList(_kHomeRecOrder);
      if (savedRecOrder != null) {
        homeRecOrderIds = List<String>.unmodifiable(savedRecOrder);
      }
      final savedCat = p.getString(_kMusicDiscoverCat);
      if (savedCat != null && savedCat.isNotEmpty) {
        musicDiscoverCat = savedCat;
      }

      final savedQuality = p.getString(_kMusicQuality);
      if (savedQuality != null) musicQualitySpec = savedQuality;

      final savedCellularSaver = p.getBool(_kCellularSaver);
      if (savedCellularSaver != null) cellularDataSaver = savedCellularSaver;
      final savedCellularQuality = p.getString(_kCellularQuality);
      if (savedCellularQuality != null) {
        cellularQuality =
            MusicQuality.values
                .where((q) => q.name == savedCellularQuality)
                .firstOrNull ??
            MusicQuality.k320;
      }
      final savedPauseHistory = p.getBool(_kPauseHistory);
      if (savedPauseHistory != null) pauseListeningHistory = savedPauseHistory;

      final savedScriptsFirst = p.getBool(_kScriptsFirst);
      if (savedScriptsFirst != null) scriptsFirst = savedScriptsFirst;

      smartFailover = SmartFailoverConfig.decode(
        p.getString(_kSmartFailover),
      );

      if (!_audioFxModifiedByUser) {
        final savedSoundCheck = p.getBool(_kSoundCheck);
        if (savedSoundCheck != null) soundCheck = savedSoundCheck;
        final savedPreset = p.getString(_kEqPreset);
        if (savedPreset != null && EqPreset.isValidId(savedPreset)) {
          eqPreset = savedPreset;
        }
        final savedLast = p.getString(_kEqLastPreset);
        if (savedLast != null && EqPreset.isValidId(savedLast)) {
          eqLastPreset = savedLast;
        }
        final savedBands = _decodeEqBands(p.getString(_kEqBands));
        if (savedBands != null) eqBands = savedBands;
        // 主开关关掉时收进来的那条自定义曲线：重启后要还能「再打开就回来」。
        final lastCustom = _decodeEqBands(p.getString(_kEqLastCustomBands));
        if (lastCustom != null) _eqLastCustomBands = lastCustom;
      }

      final savedScripts = p.getString(kLxScriptsKey);
      if (savedScripts != null) lxScripts = LxScriptStore.decode(savedScripts);

      mfPlugins = MfPluginStore.decodeEntries(p.getString(kMfPluginsKey));

      final savedLog = p.getStringList(_kEventLog);
      if (savedLog != null) {
        eventLog
          ..clear()
          ..addAll(savedLog);
      }

      final savedFavs = p.getStringList(_kFavs);
      if (!_favsModifiedByUser && savedFavs != null) {
        favs
          ..clear()
          ..addAll(savedFavs);
      }
      // 快照**永远**要读盘：`fav.books` 与 `fav.books.meta` 是两份数据，
      // 用户本次只点过一条收藏，不代表盘上那几十条老快照不存在。早先这里跟
      // [savedFavs] 共用同一道 `_favsModifiedByUser` 守卫，于是「本次点过一次
      // ❤️」= 所有老收藏的 favMetas 全部丢失（收藏页只剩刚点的那一条）。
      final savedMetas = await FavStore.load();
      if (!_favsModifiedByUser) {
        favMetas
          ..clear()
          ..addAll(savedMetas);
      } else {
        // 读盘这段 await 期间用户可能已经点过 ❤️：只补缺，绝不覆盖刚写进
        // 内存的那几条，也不把已经不收藏的旧快照塞回来。
        for (final entry in savedMetas.entries) {
          if (!favs.contains(entry.key)) continue;
          final current = favMetas[entry.key];
          if (current != null &&
              current.title.isNotEmpty &&
              current.cover.isNotEmpty) {
            continue;
          }
          favMetas[entry.key] = entry.value;
        }
      }

      final savedHistory = p.getString(_kHistory);
      if (savedHistory != null && savedHistory.isNotEmpty) {
        try {
          final raw = jsonDecode(savedHistory);
          if (raw is List) {
            history
              ..clear()
              ..addAll(
                raw.map(HistoryEntry.fromJson).whereType<HistoryEntry>(),
              );
          }
        } catch (e) {
          debugPrint('历史载入失败: $e');
          // 进事件日志：设置页「复制诊断信息」只拼 eventLog，光打控制台等于
          // 把这条排障线索丢了。logEvent 只追加内存 + 异步落盘，不碰 history。
          logEvent('历史载入失败: $e');
        }
      }

      // 历史只留一天：把超过 24h 的条目清掉并落盘，隔天冷启动就是干净的。
      if (pruneHistory()) {
        unawaited(saveHistory());
      }

      final savedDur = p.getStringList(_kEpDur);
      if (savedDur != null) {
        _epSeconds.clear();
        for (final entry in savedDur) {
          final cut = entry.lastIndexOf(':');
          if (cut <= 0) continue;
          final secs = int.tryParse(entry.substring(cut + 1));
          if (secs != null && secs >= 120) {
            _epSeconds[entry.substring(0, cut)] = secs;
          }
        }
      }

      _loadRidOverrides(p);

      final savedBookResume = p.getString(_kBookResume);
      if (savedBookResume != null && savedBookResume.isNotEmpty) {
        try {
          final raw = jsonDecode(savedBookResume);
          if (raw is Map) {
            _bookResume.clear();
            for (final entry in raw.entries) {
              final id = '${entry.key}';
              final v = entry.value;
              if (id.isEmpty || v is! Map) continue;
              final e = (v['ep'] as num?)?.toInt() ?? 1;
              final sec = (v['pos'] as num?)?.toInt() ?? 0;
              final at = (v['at'] as num?)?.toInt() ?? 0;
              if (e >= 1) {
                _bookResume[id] = (ep: e, seconds: sec, atMillis: at);
              }
            }
          }
        } catch (e) {
          debugPrint('逐书断点载入失败: $e');
        }
      }

      if (!_queueModifiedBeforeLoad) {
        final rawQueue = p.getString(_kPlayQueue);
        if (rawQueue != null && rawQueue.isNotEmpty) {
          try {
            final decoded = jsonDecode(rawQueue);
            if (decoded is Map && decoded['v'] == 1) {
              final books = decoded['books'];
              if (books is Map) {
                for (final entry in books.entries) {
                  final id = entry.key as String? ?? '';
                  final j = entry.value;
                  if (id.isEmpty || j is! Map || db.containsKey(id)) continue;
                  final epData = j['ep'];
                  if (epData is! Map) continue;
                  final total = (j['total'] as num?)?.toInt() ?? 1;
                  if (total != 1) continue;
                  final ep = Episode(
                    index: (epData['i'] as num?)?.toInt() ?? 1,
                    rid: '${epData['r'] ?? ''}',
                    name: '${epData['n'] ?? ''}',
                    duration: (epData['d'] as num?)?.toInt() ?? 0,
                  );
                  db[id] = BookAudio(
                    id: id,
                    albumId: (j['albumId'] as num?)?.toInt() ?? 0,
                    title: '${j['title'] ?? ''}',
                    artist: '${j['artist'] ?? ''}',
                    total: total,
                    cover: '${j['cover'] ?? ''}',
                    palette: null,
                    episodes: [ep],
                  );
                }
              }
              final rawItems = decoded['items'];
              if (rawItems is List) {
                final restored = <QueueItem>[];
                for (final raw in rawItems) {
                  if (raw is! Map) continue;
                  final bookId = raw['b'] as String? ?? '';
                  final epIndex = (raw['e'] as num?)?.toInt() ?? 0;
                  if (bookId.isEmpty || epIndex < 1) continue;
                  restored.add(QueueItem(bookId, epIndex));
                }
                if (restored.isNotEmpty) {
                  var index = (decoded['index'] as num?)?.toInt() ?? 0;
                  if (index < 0) index = 0;
                  if (index >= restored.length) index = restored.length - 1;
                  _restoringQueue = true;
                  try {
                    queue.setList(restored, startAt: index);
                    final trimmed = decoded['trimmed'] as String?;
                    if (trimmed != null && trimmed.isNotEmpty) {
                      queue.restoreTrimmedBookId(trimmed);
                    }
                  } finally {
                    _restoringQueue = false;
                  }
                }
              }
            }
          } catch (e) {
            debugPrint('播放队列载入失败: $e');
          }
        }
      }
      _queueLoadedFromDisk = true;

      final b = p.getString(_kPbBook);
      final ep = p.getInt(_kPbEp) ?? 1;
      final secs = p.getInt(_kPbPos) ?? 0;
      // 断点恢复分两条路 —— 旧版只写了第一条，于是冷启动（db 必然空）永远
      // 恢复不出来，点播放就从第 1 回 0 秒开始，这就是「再次进入不接着上次」。
      if (autoResume && b != null && b.isNotEmpty) {
        final savedPos = Duration(seconds: secs);
        if (db.containsKey(b)) {
          // ① 这本书已在内存库里（热重启）：直接落到运行时，播放器会 seek 过去。
          // 若已经在播放、已有进度、或用户在加载期间切过书/回，不覆盖运行时状态。
          if (!playing &&
              position == Duration.zero &&
              !_playbackModifiedByUser) {
            bookId = b;
            epIndex = ep;
            resumePosition = savedPos;
            _writePosition(resumePosition);
            // 书已在内存库时，断点直接落进运行时，谁也不会再调 setBook ——
            // 队列就停在空表/上一本书的残迹上，待播清单只剩当前这一回。
            // 这里补一次对齐：命中已有列表只挪指针，被折成单条时再兜回整本。
            queue.syncExternal(b, ep);
            _ensureWholeBookQueue(b, ep);
          }
        } else if (!_playbackModifiedByUser) {
          // ② 冷启动：集表要现取，先把书/回/秒寄存在 pending 里，
          // 由 main 的开书链路在集表到手后取走（见 takePendingResume）。
          pendingResumeBook = b;
          pendingResumeEp = ep;
          pendingResumePos = savedPos;
        }
      }
    } catch (e) {
      debugPrint('设置读取失败: $e');
    }
    // 盘上读回来的曲目 / 繁简 / 偏移要先喂给共享歌词控制器，再广播一次 ——
    // 否则冷启动恢复断点后，播放条与播放页的第一句歌词还是按默认值算的。
    _syncActiveLyrics();
    notifyListeners();
  }

  // ── 载入 ──────────────────────────────────────────────────────────────────
  /// 不再读内置目录：`assets/audio_db.json` 已经从包里摘掉，App 不自带任何书。
  /// 库完全由音源驱动 —— 用户点开一本远程书时才进 [db]。
  Future<void> load() async {
    dbReady = db.isNotEmpty;
    notifyListeners();
  }
}

/// 音源清单已迁到 `lib/source.dart`：那里放的是**真正参与调度的链路**
/// （`SourceRouter.specs`，权重 = 实测可用性），以及「尚未接入的平台」
/// （`SourceRouter.probes`，每条附实测失败原因，只做展示）。
/// 旧版本这里是一张 14 条、延迟写死的展示表，点选只改一个没人读的下标。

/// 一条换源记录：哪一回换到了哪个 rid，以及当时对面报的回名与时长。
///
/// 回名/时长要一起存：冷启动重开这本书时远程集表里根本没有这个 rid，
/// 名字和时长只能从本地这一份补回来。
class _RidOverride {
  const _RidOverride({required this.rid, this.title, this.seconds = 0});

  final String rid;
  final String? title;
  final int seconds;
}
