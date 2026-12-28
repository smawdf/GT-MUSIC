import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random, max;

import 'package:flutter/foundation.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_cache.dart';
import 'audio_crossfade.dart';
import 'core/anim_scope.dart';
import 'audio_eq.dart';
import 'cover_cache.dart';
import 'cross_source.dart';
import 'listening_stats.dart';
import 'local_music.dart';
import 'lx_sandbox.dart';
import 'lx_source.dart';
import 'models.dart';
import 'music_book.dart';
import 'network_type.dart';
import 'music_feed.dart';
import 'music_platform.dart';
import 'music_quality.dart';
import 'notif_controls.dart';
import 'preload.dart';
import 'queue.dart';
import 'smart_failover.dart';
import 'source.dart';
import 'state.dart';

/// 事务式切档的结果。失败/取消时原播放原缓存一律不动。
enum QualitySwitchStatus { switched, keptPrevious, cancelled, failed }

final class QualitySwitchResult {
  const QualitySwitchResult({
    required this.status,
    required this.wanted,
    this.actual,
    this.previous,
    this.error,
  });

  final QualitySwitchStatus status;
  final MusicQuality wanted;
  final MusicQuality? actual;
  final MusicQuality? previous;
  final String? error;
}

/// 感知音量曲线：淡入用二次 ease-in（在极低音量停留更久，声音从静默中自然浮现），
/// 淡出用二次衰减（近似恒定 dB/s 地压到静默，末端不会出现「断崖」）。
/// 纯函数，便于单独测试。
double perceptualFadeVolume(double from, double target, double progress) {
  final t = progress.clamp(0.0, 1.0);
  if ((target - from).abs() < 1e-9 || t >= 1.0) return target;
  if (t <= 0.0) return from;
  if (target > from) {
    return from + (target - from) * (t * t);
  }
  return target + (from - target) * ((1.0 - t) * (1.0 - t));
}

/// 播放引擎。把「rid → 直链 → 播放」串起来，并把进度回写 [AppState]。
///
/// 直链是易腐的（签名 20 分钟），所以每次换集都重新 resolve；
/// resolve 失败时给出可读文案，UI 层负责提示与重试。
class PlayerService {
  PlayerService(
    this.state, {
    SourceRouter? sources,
    AudioPlayer? player,
    this.audioCache = true,
    Random? shuffleRandom,
    CrossfadeDeck Function()? crossfadeDeckFactory,
    AudioEqBridge? eqBridge,
    NetworkTypeBackend? networkBackend,
    this.lxHub,
    this.onToast,
  }) : sources = sources ?? SourceRouter(),
       networkBackend = networkBackend ?? const PlatformNetworkTypeBackend(),
       eqBridge = eqBridge ?? AudioEqBridge(),
       _shuffleRandom = shuffleRandom ?? Random(),
       // 系统音频焦点不再交给 just_audio 自动处理（它会在中断结束后自动 resume，
       // 用户明明按过暂停也会被它续播）。焦点策略在 [_attachInterruptions] 里自己接管。
       // 起播也由 [_preparePlayback] 申请焦点，混播时不抢停其他应用。
       _player =
           player ??
           AudioPlayer(
             handleInterruptions: false,
             handleAudioSessionActivation: false,
           ) {
    _modeRepeat = state.queue.repeat;
    _modeShuffle = state.queue.shuffle;
    _modeAutoPlay = state.queue.autoPlay;
    crossfade = CrossfadeController(
      deckFactory: crossfadeDeckFactory ?? (() => JustAudioCrossfadeDeck()),
    );
    state.queue.addListener(_onQueueModeChanged);
    state.structuralChanges.addListener(_onAudioFxStateChanged);
    state.structuralChanges.addListener(_onNetworkPolicyChanged);
    _installNotifControls();
    active = this;
  }

  String _lastEqPreset = '';
  String _lastEqBandsKey = '';
  bool _lastSoundCheck = false;
  bool _audioFxSyncedOnce = false;

  /// 通知卡片爱心上一次广播出去的「曲目 + 收藏态」，见 [_onNotifFavChanged]。
  String _lastNotifFavKey = '';

  bool _lastCellularSaver = false;
  bool _lastWifiOnlyPreload = false;

  /// 省流开关 / 「只在 Wi-Fi 下预加载」刚打开（或其中一项变了）时补一次网络
  /// 探测；两者都关着就不探（Wi-Fi 是默认值，没必要去碰平台通道）。
  void _onNetworkPolicyChanged() {
    if (_disposed) return;
    final changed =
        _lastCellularSaver != state.cellularDataSaver ||
        _lastWifiOnlyPreload != state.wifiOnlyPreload;
    _lastCellularSaver = state.cellularDataSaver;
    _lastWifiOnlyPreload = state.wifiOnlyPreload;
    if (changed && (state.cellularDataSaver || state.wifiOnlyPreload)) {
      unawaited(refreshNetworkTransport());
    }
    // 「只在 Wi-Fi 下预加载」开着却已经在蜂窝上：立刻掐掉在飞的那一轮预加载，
    // 否则开关打开之前排进去的下载会继续把用户流量吃光。
    if (state.wifiOnlyPreload && _lastTransport == NetworkTransport.cellular) {
      _preloader.stop();
    }
  }

  /// 用户在 EQ 页 / 设置页改了音效状态：只在 EQ 或 Sound Check 真正变化时下发，
  /// 避免播放进度/日志等其它 AppState 通知把 setVolume 卷进递归循环。
  void _onAudioFxStateChanged() {
    if (_disposed) return;
    // 只有真正 init() 过的播放器才接管音效/音量。测试里只把 PlayerService 当
    // 设置页的依赖注入、从不 init() 时，不能对没有通道的 just_audio 发调用。
    if (_audioSessionIdSub == null) return;
    final bandsKey = state.eqBands.join(',');
    final eqChanged =
        !_audioFxSyncedOnce ||
        _lastEqPreset != state.eqPreset ||
        _lastEqBandsKey != bandsKey;
    final scChanged =
        !_audioFxSyncedOnce || _lastSoundCheck != state.soundCheck;
    if (!eqChanged && !scChanged) return;
    _audioFxSyncedOnce = true;
    _lastEqPreset = state.eqPreset;
    _lastEqBandsKey = bandsKey;
    _lastSoundCheck = state.soundCheck;
    if (eqChanged) {
      unawaited(
        eqBridge.applyEq(
          preset: EqPreset.fromId(state.eqPreset),
          customBandsDb: state.eqBands,
        ),
      );
    }
    if (scChanged) {
      unawaited(eqBridge.applySoundCheck(enabled: state.soundCheck));
      // Sound Check 开关立刻改变目标音量：这里补一次应用，不必等下一次切集。
      unawaited(_applyEffectiveVolume());
    }
  }

  /// 收到 just_audio 的 Android audio session id 后，桥会把当前 EQ / Sound Check
  /// 参数重新下发；无效 id（null / <= 0）静默忽略。
  void _attachAudioFx() {
    _audioSessionIdSub ??= _player.androidAudioSessionIdStream.listen((id) {
      if (!_disposed) unawaited(eqBridge.updateSessionId(id));
    });
    final current = _player.androidAudioSessionId;
    if (current != null) unawaited(eqBridge.updateSessionId(current));
    // 会话通道一就绪就把「已持久化的 EQ / Sound Check」下发一次：
    // 之前要等用户进设置页动一下开关才生效，重启后音效悄悄丢了。
    // _onAudioFxStateChanged 内部用 _audioFxSyncedOnce 保证首次必发。
    _audioFxSyncedOnce = false;
    _onAudioFxStateChanged();
  }

  /// 双轨交叉淡化 / Gapless 引擎。测试可注入 [CrossfadeDeck] 工厂，
  /// 避免 `flutter_tester` 里创建第二条真实 AudioPlayer 而挂死。
  late final CrossfadeController crossfade;

  /// 随机播放用的随机源。可注入以便测试固定序列（见 nextShuffleIndex）。
  final Random _shuffleRandom;

  final AppState state;

  /// 不是 final：后台被系统回收过之后，旧实例的 platform channel 会失效 ——
  /// 调用不抛错、也不出声，进度条钉在原地。那种状态只能整个换掉，见 [_recoverStall]。
  AudioPlayer _player;

  /// 音源调度器：权重 = 可用性，按权重依次降级（见 source.dart）。
  final SourceRouter sources;

  /// LX 脚本容器。智能换源逐点调用 [LxSourceHub.askScript]；null = 没接脚本
  /// （绝大多数单测都不注入它，走的还是原来的链路调度路径）。
  final LxSourceHub? lxHub;

  /// 顶部轻提示回调（音质降级 / 换源 / 自动下一首）。null = 静默。
  final void Function(String message)? onToast;

  /// 智能换源编排器。依赖注入让它完全可测：真正的网络/脚本只在 [_askSmart]。
  late final SmartMusicResolver smartResolver = SmartMusicResolver(
    attempt: _askSmart,
    findCandidates: _findSmartCandidates,
    canServe: (id, platform, tier) =>
        lxHub?.canScriptServe(id, platform, tier) ?? true,
    enableResultCache: true,
  );

  /// 回前台自愈：后台装载失败时若用户本来就想放，记一笔；用户自己按暂停 / 主动
  /// 重试 / 重新起播时立刻清掉，保证只有「故障打断」才会自动续播。
  bool _failedWhileIntendingPlay = false;

  /// 后台解析保活锁的状态：
  /// - `_activeResolveOps` 记录所有在途解析操作（含前台发起，因为用户可能点完歌立刻息屏）；
  /// - `_resolveLockHeld` 表示当前原生 WakeLock/WifiLock 是否处于持有态。
  /// 两项都在 `await` 之前同步更新，避免并发进入或 `dispose()` 时计数竞态与漏释放。
  int _activeResolveOps = 0;
  bool _resolveLockHeld = false;

  void _onForegroundChangedForLock() {
    if (_disposed) return;
    if (!appInForeground.value && _activeResolveOps > 0 && !_resolveLockHeld) {
      _resolveLockHeld = true;
      unawaited(
        acquireBackgroundResolveLock().then((_) {
          if ((_disposed || _activeResolveOps <= 0) && _resolveLockHeld) {
            _resolveLockHeld = false;
            unawaited(releaseBackgroundResolveLock());
          }
        }),
      );
    }
  }

  /// 进入解析窗口：同步登记引用；若当前已在后台则立即申请保活锁，
  /// 若在前台发起后中途退后台，则由 [_onForegroundChangedForLock] 自动补锁。
  Future<bool> _enterResolveLock() async {
    if (_disposed) return false;
    _activeResolveOps++;
    if (!appInForeground.value && !_resolveLockHeld) {
      _resolveLockHeld = true;
      await acquireBackgroundResolveLock();
      if ((_disposed || _activeResolveOps <= 0) && _resolveLockHeld) {
        _resolveLockHeld = false;
        await releaseBackgroundResolveLock();
      }
    }
    return true;
  }

  /// 离开解析窗口（必须与 [_enterResolveLock] 的 true 配对，放 try/finally）。
  Future<void> _leaveResolveLock() async {
    if (_activeResolveOps > 0) _activeResolveOps--;
    if (_activeResolveOps <= 0 && _resolveLockHeld) {
      _resolveLockHeld = false;
      await releaseBackgroundResolveLock();
    }
  }

  /// 本轮远程直连成功后挂起的旁路缓存任务，等起播后由 [_schedulePreload] 落盘。
  ({String bookId, Episode ep, Resolved resolved})? _pendingSidecar;

  /// 当前这首远程直链的装载时刻。Kuwo/QQ/Netease 给的签名 URL 只有约
  /// 18–20 分钟寿命；长时间暂停/后台再点播放时，旧 URL 已经失效，必须重新
  /// resolve，而不能原样塞回 ExoPlayer 然后报「没有可用的音源」。
  DateTime? _loadedRemoteAt;

  /// 远程直链的可复用时长。刻意留在各家签名 TTL 之下，留出网络抖动余量。
  @visibleForTesting
  Duration remoteUrlReuseTtl = const Duration(minutes: 14);

  /// 当前远程直链是否已经老到「大概率过期」。本地/缓存曲目永远不算。
  bool get _remoteUrlLikelyExpired =>
      _playingCachedFile == null &&
      _loadedRemoteAt != null &&
      !LocalTrack.isLocalRid(_currentRid) &&
      DateTime.now().difference(_loadedRemoteAt!) >= remoteUrlReuseTtl;

  /// 冷启动/状态恢复时 state 里已经有脚本，但 hub 还空着（或还没同步到当前
  /// 那条脚本）会直接导致智能换源查不到脚本、误报「没有可用的音源」。补一次
  /// 幂等同步；已经一致时 [LxSourceHub.setScripts] 不会重建沙箱。
  void _syncLxHubIfNeeded() {
    final hub = lxHub;
    if (hub == null || state.lxScripts.isEmpty) return;
    if (hub.scripts.isEmpty) {
      hub.setScripts(state.lxScripts);
    }
  }

  /// 当前这首走不走智能换源：得真有已启用的 LX 脚本才算。
  ///
  /// 没有脚本时（测试 / 老设备）保持原来的 [SourceRouter] 调度不变，
  /// 既有播放行为零变化。
  bool smartEligible(String rid) {
    _syncLxHubIfNeeded();
    final hub = lxHub;
    if (hub == null) return false;
    final platform = MusicPlatform.fromRid(rid);
    if (platform == null) return false;
    final enabled = state.lxScripts.where((s) => s.enabled).toList();
    if (enabled.isEmpty) return false;

    // 平台感知：lxHub 已经知道所有启用脚本的能力表时，若没有一条声明支持
    // 这个平台，就别让智能换源劫持它 —— 直接走内置音源，免得白跑一轮必然
    // 失败的脚本（还可能把 built-in 的 fallback 挡在门外）。
    final known = hub.known;
    if (known.isNotEmpty && enabled.every((s) => known.containsKey(s.id))) {
      final code = LxSourceHub.lxCodeOf(platform);
      if (code != null &&
          enabled.every((s) {
            final cap = known[s.id]?[code];
            return cap == null || !cap.canMusicUrl;
          })) {
        return false;
      }
    }
    return true;
  }

  /// 把一次「平台 + 脚本 + 档位」的解析接到 LX 容器上。
  Future<SmartLinkOutcome> _askSmart({
    required MusicPlatform platform,
    required String rid,
    required MusicQuality tier,
    required String scriptId,
    required String scriptName,
  }) async {
    _syncLxHubIfNeeded();
    final hub = lxHub;
    if (hub == null) {
      return const SmartLinkOutcome.failed('没有可用的脚本容器');
    }
    var script = hub.scriptById(scriptId);
    if (script == null && state.lxScripts.any((s) => s.id == scriptId)) {
      // hub 已经装了别的脚本、但这轮候选用的那条还没同步进来；补一次再找。
      hub.setScripts(state.lxScripts);
      script = hub.scriptById(scriptId);
    }
    if (script == null || !script.enabled) {
      return SmartLinkOutcome.failed('音源《$scriptName》已停用');
    }
    final book = state.book(state.bookId);
    final ep = state.episode(state.bookId, state.epIndex);
    final ask = await hub.askScript(
      script: script,
      platform: platform,
      rid: rid,
      tier: tier,
      name: book?.title,
      singer: book?.artist,
      seconds: ep?.duration,
      // 后台给单条脚本更长的探测窗口：冷网络 + Doze 下 6s 很容易误判，
      // 前台仍用 attemptTimeout 保持换源响应。
      timeout: appInForeground.value ? null : hub.backgroundAttemptTimeout,
      isCancelled: () => !_isCurrentLoad(_smartGen ?? _gen),
    );
    if (ask.cancelled) return const SmartLinkOutcome.cancelled();
    if (!ask.playable) {
      return SmartLinkOutcome.failed(ask.error ?? '没有拿到直链');
    }
    return SmartLinkOutcome(
      url: ask.url,
      actual: ask.measured ?? tier,
      error: ask.mismatch,
      bytes: ask.bytes,
      format: ask.format,
    );
  }

  /// 跨平台候选：复用 [CrossSourceResolver.findCandidates]（并发 + 单平台超时
  /// + 两轮匹配），映射成智能换源的中立模型。
  Future<List<SmartCandidate>> _findSmartCandidates({
    required String title,
    required String artist,
    required String homeRid,
    required int seconds,
    required List<MusicPlatform> platforms,
    required bool Function() isCancelled,
  }) async {
    final found = await crossSource.findCandidates(
      CrossSourceRequest(
        title: title,
        artist: artist,
        homeRid: homeRid,
        wanted: qualityOf(homeRid) ?? MusicQuality.flac,
        seconds: seconds,
      ),
      platforms: platforms,
      isCancelled: isCancelled,
    );
    return <SmartCandidate>[
      for (final c in found)
        SmartCandidate(
          platform: c.platform,
          rid: c.rid,
          title: c.title,
          artist: c.artist,
          seconds: c.seconds,
          sameArtist: c.sameArtist,
        ),
    ];
  }

  /// 把当前曲目包成一次智能换源请求；不是音乐 / 没有脚本时返回 null。
  SmartFailoverRequest? smartRequestFor(
    BookAudio? book,
    Episode ep, {
    bool Function()? isCancelled,
  }) {
    if (book == null) return null;
    if (MusicPlatform.fromRid(ep.rid) == null) return null;
    if (!smartEligible(ep.rid)) return null;
    final wanted = qualityOf(ep.rid);
    if (wanted == null) return null;
    return SmartFailoverRequest(
      title: book.title,
      artist: book.artist,
      rid: ep.rid,
      wanted: wanted,
      seconds: ep.duration,
      config: state.smartFailover,
      scripts: <LxScriptRef>[
        for (final s in state.lxScripts)
          LxScriptRef(id: s.id, name: s.name, enabled: s.enabled),
      ],
      isCancelled: isCancelled ?? (() => !_isCurrentLoad(_smartGen ?? _gen)),
    );
  }

  /// 非播放链路（预加载 / 交叉淡化预热）解析下一首：有 LX 脚本时走独立克隆的
  /// 智能换源，避免与正在播放的 [smartResolver] 互相清空 _attempts/_tried/_cache。
  /// 非音乐 / 无脚本时回落老链路。
  Future<Resolved> _resolveForBackground(
    String bookId,
    Episode ep, {
    required bool Function() isCancelled,
  }) async {
    final heldLock = await _enterResolveLock();
    try {
      final req = smartRequestFor(
        state.book(bookId),
        ep,
        isCancelled: isCancelled,
      );
      if (req != null) {
        final hit = await smartResolver
            .fork(
              maxAttempts: 12,
              budget: appInForeground.value
                  ? const Duration(seconds: 25)
                  : const Duration(seconds: 35),
            )
            .resolve(req);
        // 主装载路径在 :2399-2405 也用了同一口径；这里多一层兜底，sources 为空
        // （测试 / 未装配）时不至于 RangeError。Resolved.source 只用于日志展示。
        final spec = lxHub?.specForPlatform(hit.platform) ??
            (sources.specs.isNotEmpty ? sources.specs.first : null);
        final fallbackSpec = SourceSpec(
          id: 'lx-${hit.script.id}',
          platform: hit.platform.id,
          name: hit.script.name,
          desc: 'LX 脚本',
          seed: 0,
          fetch: (_) async => hit.url,
        );
        return Resolved(
          hit.url,
          spec ?? fallbackSpec,
          0,
          headers: spec?.headers ?? const <String, String>{},
          quality: hit.actualTier,
        );
      }
      return await sources.resolveForCache(ep.rid, quality: qualityOf(ep.rid));
    } finally {
      if (heldLock) await _leaveResolveLock();
    }
  }

  /// 原生 EQ / Sound Check 桥。注入假桥即可在无 Android 通道的测试里断言下发。
  final AudioEqBridge eqBridge;

  /// 网络类型后端。测试可注入假后端，避免依赖 Android 通道。
  final NetworkTypeBackend networkBackend;

  /// 最近一次探测到的网络类型。默认 Wi-Fi —— 同步的 [qualityOf] 不能等异步
  /// 探测结果，所以先按最宽松的档走，探测回来后再刷新缓存。
  NetworkTransport _lastTransport = NetworkTransport.wifi;

  /// 上一次网络探测的时刻。省流开着时在 _loadInternal 前节流刷新，
  /// 避免每次切歌都跑一次平台通道，也不让缓存档位永远停在旧值。
  DateTime? _lastNetworkRefreshAt;
  static const _networkRefreshThrottle = Duration(seconds: 5);

  /// 异步刷新网络类型；不阻塞任何同步取链。失败时后端自己回退 Wi-Fi。
  Future<void> refreshNetworkTransport() async {
    _lastTransport = await networkBackend.current();
    _lastNetworkRefreshAt = DateTime.now();
    // Wi-Fi/5G 切换或后台唤醒后，LX 脚本共享 HTTP 池里的旧 socket 可能已经
    // 被链路层悄悄断掉；立刻清掉，下一次取链直接建新连接。
    resetLxSharedHttpClient();
  }

  /// 预加载：把当前回之后的几回提前下成完整缓存（见 preload.dart）。
  late final Preloader _preloader = Preloader(
    resolve: (rid) => sources.resolveForCache(rid, quality: qualityOf(rid)),
    resolveTarget: (bookId, ep, isCancelled) =>
        _resolveForBackground(bookId, ep, isCancelled: isCancelled),
  );

  /// 这条 rid 该用什么音质档：只有音乐（wy:/qq:）有档位，评书恒为 null。
  ///
  /// 每次现读 state 而不再缓存一份：设置页改完立刻生效，下一次 resolve 就跟上。
  /// 移动网络省流开着时按 [_lastTransport] 把档位封顶在 state.cellularQuality。
  MusicQuality? qualityOf(String rid) {
    final preferred = MusicQualityPrefs.decode(state.musicQualitySpec)
        .forRid(rid);
    if (preferred == null) return null;
    return resolveQualityForNetwork(
      preferred: preferred,
      cellularSaver: state.cellularDataSaver,
      cellularLimit: state.cellularQuality,
      transport: _lastTransport,
    );
  }

  /// 跨平台换源：原平台的所有链路都失败之后，去别的平台找同一首。
  ///
  /// 顺序是「档位外层、平台内层」——用户点名要的就是这个：先换平台，全都
  /// 拿不到才降一档，重走全平台（见 cross_source.dart）。
  late final CrossSourceResolver crossSource = CrossSourceResolver(
    router: sources,
    hedgeDelay: const Duration(milliseconds: 600),
  );

  /// 关掉就退回纯单平台行为（排障与测试用）。
  bool crossSourceEnabled = true;

  /// 跨平台兜底要的「这是哪首歌」。null = 它不是音乐，不换。
  ///
  /// 只认三个音乐前缀（wy: / qq: / kg:）：评书的酷我 rid 是纯数字、回声是
  /// bookId:movieId，拿它们的书名去音乐平台搜，搜到的是同名相声或短视频配乐，
  /// 那是比播放失败更糟的结果。
  CrossSourceRequest? crossRequestFor(BookAudio? book, Episode ep) {
    if (book == null) return null;
    if (MusicPlatform.fromRid(ep.rid) == null) return null;
    final wanted = qualityOf(ep.rid);
    if (wanted == null) return null;
    return CrossSourceRequest(
      title: book.title,
      artist: book.artist,
      homeRid: ep.rid,
      wanted: wanted,
      seconds: ep.duration,
    );
  }

  /// 无限播放（AutoPlay）: 可注入的相似曲目获取器。
  ///
  /// 单测注入一个纯函数即可覆盖「自动续播」全链路，不必联网。默认实现见
  /// [_defaultAutoPlayFetcher]：优先从 [AppState.musicSeed] 与本地库挑，
  /// 不够再异步试一次推荐流（4 秒超时、断网静默回空表）。
  Future<List<MusicSong>> Function(BookAudio current)? autoPlayFetcher;

  /// 防止连续触发自动续播时重复拉取。每次 [_fillAutoPlay] 只放一个在飞。
  bool _autoPlayLoading = false;

  /// 无限播放单次补货数量（5–8 首）。
  static const int autoPlayBatchSize = 6;

  /// 用户开着的平台。设置里那两个 id 列表说的就是「我要哪些平台」，换源
  /// 不该把用户关掉的平台又拉起来干活。
  List<MusicPlatform> musicPlatforms() => MusicSources.resolve(
    enabledIds: state.homeRecEnabledIds,
    orderIds: state.homeRecOrderIds,
  ).enabled;

  /// 当前是不是「听音乐」模式（由 Shell 注入，见 lib/app_mode.dart）。
  ///
  /// 引擎只在这一处需要知道模式：队列里没有下一首时，音乐模式要拿首页那份
  /// 列表顶一次、再不行就原地重播；听书模式照旧停在边界（评书顺序重要）。
  bool Function()? isMusic;

  /// 是否启用边听边缓存（[AudioCache]）。
  ///
  /// 关掉时完全退回裸 [AudioSource.uri]。两个用途：一是单元测试里假平台只
  /// 认直链 URL，缓存层会把地址换成本机代理，URL 断言就失去意义；二是真机
  /// 上遇到不支持 Range 的源，这层可以整体关掉排查，不必改代码。
  final bool audioCache;

  StreamSubscription<Duration>? _posSub;

  // ── 真实听歌时长（音乐回忆）──────────────────────────────────────────────
  // 只用正向的小增量累计，拖动 seek / 换集的大跳变直接丢掉，播放链路不因写盘失败
  // 受任何影响。累计够 [ListeningStatsStore.minRecordSeconds] 就立刻落一条：
  // 阈值与数据层共用同一个常量（早先这里是写死的 15 秒，比数据层的 10 秒严，
  // 于是「听了 12 秒就切歌」在回忆页永远不出现）。
  Duration _listenedMs = Duration.zero;
  Duration? _lastListenedPos;
  String _listenedBookId = '';
  String _listenedTitle = '';
  String _listenedArtist = '';
  String _listenedCover = '';
  DateTime? _listenedAt;

  /// 当前这一首是否已经「达标落过账」。
  ///
  /// 有了它，一次连续播放最多落两条：达标那一刻一条（听 10 秒就够，用户马上
  /// 进回忆页也能看到），暂停/切歌时把剩下的时长再补一条（总时长因此仍然
  /// 准确）。没有它，累计每满 10 秒就写一条，一首 3 分钟的歌会被记成 18 次
  /// 播放 —— 「播放次数」直接失真。
  bool _listenFlushed = false;

  /// 当前活着的播放器实例。App 只有一个，但「音乐回忆」页拿不到 Shell 手里的
  /// 那份引用（它由 MusicLibraryPage 直接构造），靠这条静态引用兜住：
  /// 进页面时先把这一首还没落盘的时长写进账本，否则刚听完点进去还是旧数字。
  static PlayerService? active;

  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<PlayerState>? _stSub;
  StreamSubscription<PlayerException>? _errSub;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _becomingNoisySub;
  StreamSubscription<AudioDevicesChangedEvent>? _devicesChangedSub;
  StreamSubscription<int?>? _audioSessionIdSub;
  AudioSession? _audioSession;
  bool? _configuredAudioMixing;
  Future<void> _audioPolicyUpdate = Future<void>.value();

  /// 是否由 App 自己接管系统音频焦点中断。真机在 main 里打开；单元测试默认关，
  /// 免得去碰 audio_session 的平台通道。
  static bool handleSystemInterruptions = false;

  /// 这次中断是「我们本来在放、被别的 App/来电打断」→ 中断结束后可以续播；
  /// 用户自己按过暂停就一直是 false，别的 App 结束后绝不自动续播。
  bool _resumeAfterInterruption = false;

  /// 中断前或中断期间用户已经暂停：拒绝系统在语音结束时发来的自动播放命令。
  bool _pausedBeforeInterruption = false;
  bool _interruptionActive = false;

  /// 上一次音频中断结束的时刻；null = 本轮还没发生过中断。
  DateTime? _interruptionEndedAt;

  /// 拦下过几次「没人叫过」的平台起播（微信语音播完之后被系统拉起来的那一类）。
  /// 只用于日志与测试观察，不参与判断。
  int foreignPlayCount = 0;

  /// 中断结束后多久之内的播放命令算「系统自动恢复」。测试里可压成 0。
  @visibleForTesting
  Duration autoResumeGuard = kAutoResumeGuard;

  /// 递增代号：换集时旧的 resolve/load 结果必须被丢弃，否则会串集。
  int _gen = 0;
  int get generation => _gen;
  int? _autoNextEp;

  /// 正在跑智能换源的那一轮代号。逐点解析用它判断「这一轮是不是已经被切歌顶替」。
  int? _smartGen;

  /// 对外暴露的稳定错误信息；UI 层可监听或消费它做展示。
  String? lastError;
  bool get hasError => lastError != null;
  bool isLoading = false;
  bool _disposed = false;
  Duration _resumeAfterFailure = Duration.zero;

  /// 起播看门狗。后台放久了，底层通道会出现「不报错也不出声」的僵死：play()
  /// 照常返回、state 一直是 playing，位置却一秒不动。错误流兜不住这种，只能
  /// 自己掐表盯着 —— 见 [_armStallWatch]。
  Timer? _stallTimer;
  Duration _stallAnchor = Duration.zero;

  /// 缓冲/加载态下位置纹丝不动的连续看门狗窗口数。慢网缓冲宽容一个窗口，
  /// 连续两个窗口（默认 ~18s）都不动就换源/重建，绝不无限续杯。
  int _bufferingStallTicks = 0;

  /// ready 态下位置停滞的连续看门狗窗口数（后台专用，避免 Doze 抖动误判）。
  int _readyStallTicks = 0;

  /// 当前真正装载在 [_player] 底层里的曲目身份（`$bookId:${ep.rid}`）。
  /// just_audio 的 `stop()` 不会清空 `audioSource`，切歌失败时底层仍留着上一首；
  /// 任何沿用旧通道起播/重播的入口必须核对这一项，绝不能在 B 的封面下把 A 播出来。
  String? _loadedTrackKey;

  String? get _currentTrackKey {
    final bookId = state.bookId;
    final ep = state.episode(bookId, state.epIndex);
    if (bookId.isEmpty || ep == null || ep.rid.isEmpty) return null;
    return '$bookId:${ep.rid}';
  }

  bool get _hasLoadedCurrentTrack =>
      _player.audioSource != null &&
      _loadedTrackKey != null &&
      _loadedTrackKey == _currentTrackKey;

  /// 同一次故障里允许重试/重建的次数上限，防止在死链路上打转。
  int _glitchRetries = 0;

  /// 连续装载失败次数。成功一次归零；到 [maxFailStreak] 就停手（见
  /// [_advanceOnce]）。注意它和 [_glitchRetries] 不是一回事：那个管「同一次
  /// 故障里重试几次」，这个管「跨多少首都没成功」。
  int _failStreak = 0;
  static const int maxFailStreak = 3;
  int get consecutiveFailures => _failStreak;
  bool get failCapReached => _failStreak >= maxFailStreak;
  int _rebuilds = 0;
  static const _stallWindow = Duration(seconds: 9);

  /// 用户刚按下播放时的窗口。他就在屏幕前等着，等 9 秒才判死太久；
  /// 正常播放 2.5 秒必然走出 800ms，缓冲会被 buffering 守卫挡回去。
  static const _quickStallWindow = Duration(milliseconds: 2500);

  /// 装载期间收到的故障请求先攒着 —— [_reloadAfterGlitch] 在 isLoading
  /// 时直接重来会自己打断自己，只能等这一轮装载收尾再补刀。
  String? _pendingGlitch;
  static const _maxGlitchRetries = 3;
  static const _maxRebuilds = 2;

  /// Legacy threshold for detecting the short placeholder returned by some
  /// audiobook sources. A known short track is valid when close to its length.
  static const minEpisodeDuration = Duration(seconds: 120);

  static bool _isPreview(Episode episode, Duration actual) {
    if (actual <= Duration.zero || actual >= minEpisodeDuration) return false;
    if (episode.duration <= 0) {
      return MusicPlatform.fromRid(episode.rid) == null;
    }
    final expected = Duration(seconds: episode.duration);
    return expected - actual > const Duration(seconds: 3) &&
        actual.inMilliseconds * 4 < expected.inMilliseconds * 3;
  }

  /// 提示片在播放中途才暴露时，用它把「该从哪儿续听」与「哪条链路已出局」
  /// 带给下一次装载。
  String? _failoverFrom;
  Duration _failoverResume = Duration.zero;

  /// 本轮最终采纳的链路 id，以及用户在这一回应处的位置（中途换源要用）。
  String? _currentSourceId;
  File? _playingCachedFile;

  /// 当前这条直链实际是哪一档（平台可能给不出请求档，退到低档）。
  ///
  /// 播放页那枚音质胶囊读它：显示「在放什么」，而不是「你填了什么」。
  /// 每次重新解析都先清空，免得上一首的无损挂在这一首头上。
  MusicQuality? currentQuality;

  /// [currentQuality] 是给哪条 rid 解析出来的。
  ///
  /// 换源（网易云 → QQ）时 rid 先变、重解析稍后才回来；这段时间里
  /// [currentQuality] 还是上一家的档位。若只看 currentQuality，胶囊会把
  /// 「上一家的无损」安到这一家的新歌头上（用户反馈的「外面没改过来」）。
  /// 所以读它前必须核对 rid 一致。
  String? currentQualityRid;

  /// 只有 [rid] 就是当前解析对象时才交出它的实测档位；否则 null（让调用方
  /// 退回设置里的偏好值）。
  MusicQuality? qualityFor(String rid) =>
      rid.isNotEmpty && currentQualityRid == rid ? currentQuality : null;

  // ── 播放日志里的「人话」取值 ─────────────────────────────────────────────
  //
  // 日志是给用户看的（设置页「播放日志」整段复制给开发者之前，他自己先要
  // 看得懂）。早先这里直接印内部 id：`起播 mekui.signed · 第5回`、
  // `双轨交叉淡化 6s → b1` —— 用户既不知道 `mekui.signed` 是什么，也不知道
  // `b1` 是哪本书。三个小函数只负责把内部坐标翻成平台名与曲名，不碰任何
  // 播放逻辑。

  /// 本轮采纳的链路名（`网易云·社区脚本` / `回声听书·签名口`）。
  ///
  /// 本地文件与已缓存的文件没有在线链路（此时 [_currentSourceId] 为 null），
  /// 直接标明「本地 / 缓存」—— 用户看到这两个词就知道这次没走网络。
  String _sourceLogLabel(Episode episode) {
    final id = _currentSourceId;
    if (id != null && id.isNotEmpty) {
      for (final spec in sources.specs) {
        if (spec.id == id) return spec.label;
      }
      return id;
    }
    if (LocalTrack.isLocalRid(episode.rid)) return '本地';
    if (_playingCachedFile != null) return '缓存';
    return '在线音源';
  }

  /// 日志里的曲目：音乐写「歌名 (档位)」，有声书写「第N回 回目名」。
  ///
  /// 例：`晴天 (无损)` / `第5回 大帅府岳飞献艺`。音乐书的书名装的就是歌名
  /// （见 music_feed.dart 的 `toRemote`），所以取书名不会把歌手当成曲名。
  String _startLogTitle(BookAudio? book, Episode episode) {
    final music =
        MusicPlatform.fromRid(episode.rid) != null ||
        (isMusic?.call() ?? false);
    final bookTitle = book?.title ?? '';
    if (music) {
      final title = bookTitle.isNotEmpty ? bookTitle : episode.notifyTitle;
      final quality = currentQualityRid == episode.rid ? currentQuality : null;
      return quality == null ? title : '$title (${quality.label})';
    }
    final head = '第${episode.shownIndex}回';
    final title = episode.cleanTitle(bookTitle);
    return title.isEmpty ? head : '$head $title';
  }

  /// 队列条目的人话名字（交叉淡化的目标曲目）。
  ///
  /// 有声书带上书名：只写「第2回」时，用户看不出淡入的是哪一本。
  String _queueItemLogTitle(QueueItem item) {
    final book = state.book(item.bookId);
    final episode = state.episode(item.bookId, item.epIndex);
    final bookTitle = book?.title ?? '';
    if (episode == null) {
      return bookTitle.isNotEmpty ? bookTitle : '未知曲目';
    }
    final music =
        MusicPlatform.fromRid(episode.rid) != null ||
        (isMusic?.call() ?? false);
    if (music) {
      return bookTitle.isNotEmpty ? bookTitle : episode.notifyTitle;
    }
    final head = '第${episode.shownIndex}回';
    final title = episode.cleanTitle(bookTitle);
    final track = title.isEmpty ? head : '$head $title';
    return bookTitle.isEmpty ? track : '$bookTitle · $track';
  }

  Duration _loadResumeHint = Duration.zero;

  /// 记录异步加载过程中的播放意图；若在加载期间被用户手动暂停，加载完成后不得强制起播。
  ///
  /// 它同时是「引擎认为此刻应该在放」的闩：起播置真，[pause] / 出错 / 外部暂停置假。
  /// [_stSub] 靠它分辨「我们自己停了」与「别人把平台层按停了」。
  bool _shouldPlayAfterLoad = false;

  /// 起播后 600ms 的兜底定时器（见 [_loadInternal]）。
  ///
  /// 它有两个职责：第一次 play() 在某些机型上会落空，到点补一枪；同时它也是
  /// 「起播那一帧的 playing=false 到底是不是真暂停」的判决点。
  Timer? _startFallback;

  /// 起播窗口里收到过「平台层停了」的信号。[_startFallback] 到点时凭它决定：
  /// 认成外部暂停，还是当成 play() 落空再补一次。
  bool _pausePending = false;

  /// 起播窗口里是否真的见过 `playing=true`。只有见过之后再掉到 false 才算
  /// 外部暂停；`_playPlayer()` 还在 await 音频焦点时冒出的那一帧 playing=false
  /// 只是噪声，绝不能把它当成用户在通知栏按了暂停。
  bool _sawPlayingSinceStart = false;

  /// 用户在通知卡片 / 线控上按过暂停，而**某一轮**装载还没结算：值是那一轮的 `_gen`。
  ///
  /// [_stSub] 在 `isLoading` 期间整体跳过（换集瞬间会来一串假状态），装载那
  /// 1–3 秒里按的暂停只能靠 handler 那条命令先记账，再由 [_loadInternal] 的
  /// 起播闸门消费。记的是代号不是布尔：用户装载途中又点了别的回目，旧账不能
  /// 跟到新一轮上，否则他那一下「下一集」会莫名其妙不出声。
  int? _externalPauseGen;

  /// 正在走 [pause] 自己的平台层调用：那条路也会穿过同一个 handler，
  /// 别把它当成「用户在通知上按的暂停」（见 [_onPauseCommand]）。
  bool _selfPausing = false;

  /// 兼容旧测试的 getter（已彻底移除假位置跑表，仅使用 just_audio 真实流）。
  bool get isFallbackTickerActive => false;

  bool _isCurrentLoad(int generation) => !_disposed && generation == _gen;

  /// 静音并暂停旧轨：只用 pause() 而不是 stop() —— just_audio 的 stop() 会把
  /// 状态打成 idle，导致 Android AudioService 退出前台服务并释放 WakeLock/WifiLock。
  Future<void> _pauseStaleTrack() async {
    if (_disposed || !_player.playing) return;
    _selfPausing = true;
    try {
      await _player.pause().timeout(const Duration(milliseconds: 300));
    } catch (_) {
    } finally {
      _selfPausing = false;
    }
  }

  /// 智能解析失败时异步抓一次网络/后台状态日志；任何异常都吞掉。
  /// 用 timeout 兜底，避免诊断通道卡住拖慢失败流程。
  void _logBackgroundDiagIfNeeded() {
    unawaited(() async {
      try {
        final diag = await readBackgroundNetworkDiag()
            .timeout(const Duration(milliseconds: 500));
        if (diag != null) {
          state.logEvent('网络/后台状态：${diag.toShortLog()}');
        }
      } catch (_) {
        // 诊断日志永远不该影响播放失败处理。
      }
    }());
  }

  void _setError(String message) {
    _loadedRemoteAt = null;
    _stallTimer?.cancel();
    _startFallback?.cancel();
    _pausePending = false;
    _sawPlayingSinceStart = false;
    _bufferingStallTicks = 0;
    _readyStallTicks = 0;
    // 当前曲目没真正装进底层：把残留的旧轨按停，绝不让下面的封面 B 播旧 A。
    if (!_hasLoadedCurrentTrack) {
      _loadedTrackKey = null;
      unawaited(_pauseStaleTrack());
    }
    state.logEvent('放弃：$message');
    lastError = message;
    isLoading = false;
    _cancelFade();
    _shouldPlayAfterLoad = false;
    // 装载失败也要解冻歌词时钟：此前 _loadInternal 乐观地 markBuffering(true)，
    // 不在这里复位的话 LyricsView 会永远停在「缓冲中」不动。
    state.markBuffering(false);
    state.markPlaying(false);
    state.notifyStateChanged();
  }

  void _advanceOnce() {
    if (_disposed || _autoNextEp == state.epIndex) return;
    // 连续装载失败到上限就不再自动往下跳：死链路上无限 skip 只会让界面
    // 疯狂闪，用户还以为播放器坏了。这条口径抄的是 AppRhyme 的
    // allowFailedTimes = 3。
    if (failCapReached) {
      lastError ??= '连续 $maxFailStreak 次取不到音频，已暂停';
      state.markPlaying(false);
      unawaited(pause(fadeOut: false));
      return;
    }
    _autoNextEp = state.epIndex;
    unawaited(next(auto: true));
  }

  /// 片尾跳过的一次性闸门（换集时在 load() 里复位）。
  bool _outroFired = false;

  /// 当前实际施加在播放器上的音量（淡入淡出斜坡用）。
  double _appliedVolume = 1.0;
  double get appliedVolume => _appliedVolume;

  /// 正在为「用户按暂停」淡出：play/外部 play 要据此决定从当前音量续入。
  bool _fadingOutToPause = false;

  static const int _pauseFadeOutMs = 220;
  static const int _resumeFadeInMs = 280;
  static const int _switchFadeOutMs = 200;
  static const int _trackFadeInMs = 420;

  /// 最近一次 [_rampVolume] 写入的目标值（已经是最终音量，含 Sound Check）。
  /// 测试据此断言「增益只乘一次」。
  final List<double> debugRampTargets = <double>[];

  /// 当前曲目 rid：Sound Check 无实测响度时按音源平台给温和系数。
  String get _currentRid =>
      state.episode(state.bookId, state.epIndex)?.rid ?? '';

  /// 目标音量 = 用户音量 × Sound Check 系数。
  /// soundCheck == false 时系数恒为 1.0，既有音量语义完全不变。
  double get effectiveVolume =>
      state.volume *
      soundCheckGain(enabled: state.soundCheck, rid: _currentRid);

  int _fadeGen = 0;

  void _cancelFade() {
    _fadeGen++;
  }

  /// 播放模式：all → one → shuffle（与 web 版 cycleMode 同序）。
  String get mode => state.queue.legacyMode;
  String get modeLabel {
    final repeat = state.queue.repeat;
    final label = repeat == RepeatMode.one
        ? '单回循环'
        : repeat == RepeatMode.off
        ? '播完即停'
        : '顺序连播全集';
    if (!state.queue.shuffle) return label;
    return repeat == RepeatMode.all ? '随机播放' : '随机播放 · $label';
  }

  late RepeatMode _modeRepeat;
  late bool _modeShuffle;
  late bool _modeAutoPlay;
  int _modeRevision = 0;
  Future<void> _modeSave = Future<void>.value();

  Timer? _sleepTimer;
  DateTime? _sleepDeadline;

  /// 下一回直链的后台预取闸门（起播后第一个真实进度事件触发，不靠固定 Timer）。
  Timer? _prefetchTimer;

  /// 这一轮加载还要不要预取下一条。起播后第一次进度回调消费掉它。
  bool _prefetchPending = false;

  /// 双轨副轨预准备闸门：距离曲尾进入窗口后只异步预解析一次，
  /// 避免每个 position 事件都去打网络。
  bool _crossfadePrepPending = false;
  String? _crossfadePrepKey;
  int _crossfadePrepGen = 0;

  /// 副轨真正装载的 URL / headers。不能拿 ep.rid 当 URL：`wy:123` 之类不是 URI。
  CrossfadeSource? _preparedCrossfadeSource;

  /// 正在等待的交接 future：crossfade.cancel()（pause / seek / 新 load）会
  /// 立刻 complete(false)，绝不把 UI 钉死在 isLoading == true。
  Completer<bool>? _handoffCompleter;

  /// 取消正在等待的交接（pause / seek / 新 load / dispose / 外部暂停共用）。
  ///
  /// **唯一**允许 complete 这个 completer 的地方：raw 的
  /// `_handoffCompleter?.complete(false)` 会在 `onComplete` 之后二次 complete，
  /// 直接抛 `StateError: Future already completed`，而且异常穿出去之后
  /// `isLoading` 永远停在 true（播放页转圈到重启 App）。这里先摘下引用，
  /// 只看本地快照的 `isCompleted`，天然幂等。
  void _cancelHandoff({
    bool clearLoading = false,
    bool cancelCrossfade = true,
    bool userCancel = false,
  }) {
    final c = _handoffCompleter;
    _handoffCompleter = null;
    if (c != null && !c.isCompleted) c.complete(false);
    // 新建交接时副轨已经备好、马上要混音：那一处绝不能顺手 cancel 掉副轨。
    if (cancelCrossfade) crossfade.cancel();
    if (clearLoading) {
      isLoading = false;
      _autoNextEp = null;
    }
    // 用户亲手取消（暂停 / 拖动 / 外部暂停）：记一笔，让还在 await 的
    // [_playQueueItem] 知道「这一轮换歌作废」，不要紧接着又装下一首。
    if (userCancel) _handoffCancelEpoch++;
  }

  /// 用户取消交接的次数。[_playQueueItem] 用它判断「交接是失败还是被取消」。
  int _handoffCancelEpoch = 0;

  /// 本轮要预加载的「当前书 / 当前回」。真正下载推迟到起播后（见 [_runPrefetch]）：
  /// 一装载完就抢带宽会跟当前这一首的初缓冲打架。
  BookAudio? _preloadBook;
  Episode? _preloadEp;

  /// 播放模式的落盘键。备份白名单（`SettingsBackup.keys`）里也有同一个名字。
  static const String _kMode = 'set.playMode';
  static const String _kQueueMode = 'set.queueMode';

  void cycleMode() =>
      setMode(mode == 'all' ? 'one' : (mode == 'one' ? 'shuffle' : 'all'));

  /// 直接设定播放模式（'all' 顺序连播 / 'one' 单回循环 / 'shuffle' 随机）。
  void setMode(String m) {
    if (m != 'all' && m != 'one' && m != 'shuffle' && m != 'off') return;
    // 队列是模式的唯一来源，监听器负责通知界面和按顺序落盘。
    state.queue.applyLegacyMode(m);
  }

  void _onQueueModeChanged() {
    final q = state.queue;
    if (_modeRepeat == q.repeat &&
        _modeShuffle == q.shuffle &&
        _modeAutoPlay == q.autoPlay) {
      return;
    }
    _modeRepeat = q.repeat;
    _modeShuffle = q.shuffle;
    _modeAutoPlay = q.autoPlay;
    _modeRevision++;
    final legacy = mode;
    // 老测试/老备份断言 JSON 恰好只有 repeat+shuffle 两键：默认关闭的
    // autoPlay 就不写进去，既兼容旧断言也兼容老版本读取。
    final encoded = jsonEncode({
      'repeat': q.repeat.name,
      'shuffle': q.shuffle,
      if (q.autoPlay) 'autoPlay': true,
    });
    _modeSave = _modeSave.then((_) => _saveMode(legacy, encoded));
    state.notifyListeners();
    JustAudioBackground.refreshControls();
  }

  /// 冷启动读回上次的模式。
  ///
  /// 之前它只活在内存里：重启就回到「顺序连播」，用户以为单回循环失效了。
  /// 设置页那一行、播放页图标、通知卡片都读同一个字段，所以只在这里恢复一次。
  Future<void> restoreMode() async {
    final revision = _modeRevision;
    try {
      await _modeSave;
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || revision != _modeRevision) return;
      final encoded = prefs.getString(_kQueueMode);
      if (encoded != null) {
        try {
          final raw = jsonDecode(encoded);
          if (raw is Map && raw['shuffle'] is bool) {
            final repeat = RepeatMode.values.where(
              (m) => m.name == raw['repeat'],
            );
            if (repeat.isNotEmpty) {
              state.queue.setPlaybackMode(
                repeat: repeat.first,
                shuffle: raw['shuffle'] as bool,
              );
              // 老 JSON 没有 autoPlay 字段：保持默认 false（向后兼容）。
              state.queue.setAutoPlay(raw['autoPlay'] == true);
              return;
            }
          }
        } catch (_) {
          // 损坏的新格式仍可回退到旧版播放模式。
        }
      }
      final saved = prefs.getString(_kMode);
      if (saved != null &&
          const ['all', 'one', 'shuffle', 'off'].contains(saved)) {
        setMode(saved);
        state.queue.setAutoPlay(false);
      }
    } catch (_) {
      // 读不到就保持默认顺序连播，不值得拦住启动。
    }
  }

  Future<void> _saveMode(String m, String encoded) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kMode, m);
      await prefs.setString(_kQueueMode, encoded);
    } catch (_) {}
  }

  /// 把通知卡片两侧的按钮接到 App 状态上。
  ///
  /// 上游 just_audio_background 把按钮清单写死成「上一集 / 播放暂停 / stop /
  /// 下一集」，stop 在卡片侧边槽里就是一块白方块，还挤掉了本该放「收藏」
  /// 「循环」的位置 —— 补丁版开了三个口子，这里挂上（见
  /// third_party/just_audio_background 与 lib/notif_controls.dart）。
  ///
  /// 回调是闭包，每次广播状态现算：收藏态、模式档位改了立刻反映到图标上。
  void _installNotifControls() {
    JustAudioBackground.leadingControls = () => notifLeadingControls(
      hasBook: state.bookId.isNotEmpty,
      faved: state.isFaved(state.bookId),
      // 音乐 / B 站走「收藏」，听书保持「加入书架」。
      isMusic:
          MusicPlatform.fromRid(_currentRid) != null ||
          _currentRid.startsWith('bili:'),
    );
    JustAudioBackground.trailingControls = () =>
        notifTrailingControls(mode: mode, label: modeLabel);
    JustAudioBackground.onCustomAction = _onNotifAction;
    // 通知卡片 / 线控 / 蓝牙键的暂停会穿过 just_audio_background 的 handler，
    // 这条命令是唯一一个「按下去就知道」的时刻 —— 不等平台状态回放。
    JustAudioBackground.onPauseCommand = _onPauseCommand;
    // 播放这条是**授权书**：只有经过它的起播才被 [_stSub] 认账。没有它的
    // 平台起播一律按外来处理（见 [_refuseForeignPlay]）。
    JustAudioBackground.onPlayCommand = _onPlayCommand;
    // 上一首 / 下一首：我们每次只向 just_audio 装载单首，handler 的
    // hasNext/hasPrevious 恒为 false，通知栏、锁屏与蓝牙耳机的切歌键会静默
    // 空转（而且 Android 13 以下连按钮都不出现）。把这两条命令直接接到宿主
    // 的队列上，并让按钮显隐由宿主说了算。
    JustAudioBackground.onSkipToNext = _onSkipToNextCommand;
    JustAudioBackground.onSkipToPrevious = _onSkipToPreviousCommand;
    JustAudioBackground.canSkipToNext = _canSkip;
    JustAudioBackground.canSkipToPrevious = _canSkip;
    // 多任务卡片被划掉前强制抢存断点与聆听统计。
    JustAudioBackground.onTaskRemoved = _onTaskRemoved;
    appInForeground.addListener(_onForegroundChangedForLock);
    // 收藏态可能在 App 内任意位置被改（播放页、收藏页、长按菜单），通知卡片
    // 上的爱心得跟着变，否则要等下一次播放状态广播才同步。
    _lastNotifFavKey = _notifFavKey();
    state.structuralChanges.addListener(_onNotifFavChanged);
  }

  Future<void> _onTaskRemoved() async {
    if (_disposed) return;
    await _flushListeningStats();
    if (state.bookId.isNotEmpty) {
      await state.savePlayback(force: true);
    }
  }

  /// 通知卡片爱心的「当前曲目 + 收藏态」指纹。
  String _notifFavKey() => '${state.bookId}:${state.isFaved(state.bookId)}';

  /// App 内收藏/取消收藏（或切歌后收藏态不同）→ 立刻刷新通知按钮。
  ///
  /// 只比一个字符串，AppState 的其它通知（进度、播放态）不会引起额外广播。
  void _onNotifFavChanged() {
    if (_disposed) return;
    final key = _notifFavKey();
    if (key == _lastNotifFavKey) return;
    _lastNotifFavKey = key;
    JustAudioBackground.refreshControls();
  }

  /// 有书/有歌在放时上下曲按钮才有意义。
  bool _canSkip() => !_disposed && state.bookId.isNotEmpty;

  /// 通知卡片 / 锁屏 / 蓝牙耳机的「下一首」。
  Future<void> _onSkipToNextCommand() async {
    if (_disposed) return;
    await next();
  }

  /// 通知卡片 / 锁屏 / 蓝牙耳机的「上一首」。
  Future<void> _onSkipToPreviousCommand() async {
    if (_disposed) return;
    await prev();
  }

  /// 卡片自定义按钮的点击。返回 null 表示放行给上游默认实现。
  Future<bool?> _onNotifAction(
    String name,
    Map<String, dynamic>? extras,
  ) async {
    switch (name) {
      case kNotifActionLike:
        if (state.bookId.isEmpty) return null;
        state.toggleFavOf(state.bookId);
        JustAudioBackground.refreshControls();
        return true;
      case kNotifActionMode:
        cycleMode();
        JustAudioBackground.refreshControls();
        return true;
    }
    return null;
  }

  /// 通知卡片 / 线控 / 蓝牙键按了暂停。
  ///
  /// 这条链路只按停平台层，不经过 [pause]：播放中按要当场认账（否则看门狗会
  /// 把它判成僵死再续播）；装载中按则先记一笔账 —— 那 1–3 秒里 [_stSub] 收不
  /// 到可用状态，等 [_loadInternal] 的起播闸门来消费，装载完绝不把暂停顶回去。
  void _onPauseCommand() {
    if (_disposed || _selfPausing) return;
    _failedWhileIntendingPlay = false;
    _cancelInterruptionResume();
    if (isLoading) {
      // 记在这一次装载的代号上：只对那一轮有效（见 [_externalPauseGen]）。
      _externalPauseGen = _gen;
      _shouldPlayAfterLoad = false;
      state.markPlaying(false);
      return;
    }
    _externalPauseGen = null;
    unawaited(_adoptExternalPause());
  }

  /// 通知卡片 / 线控 / 蓝牙键按了播放。
  ///
  /// 和 [_onPauseCommand] 对称，但它是**授权**：[_stSub] 把「平台自己在放、
  /// 却没人叫过」判成外来起播（微信语音播完被系统拉起来、车机/ROM 自己发一次
  /// play、焦点回来时冒出的一次起播），靠的就是这里盖的 [_shouldPlayAfterLoad]。
  /// 卡片按的、耳机键按的都会先进这里，所以它们照常起播；没盖章的会被按回去
  /// （[`_refuseForeignPlay`]）。
  ///
  /// 自家 [play] 也会穿过这条回调（just_audio 的 `play()` 走同一个 handler），
  /// 那时 [_shouldPlayAfterLoad] 已经是 true，这里只是重复写一次，无副作用。
  FutureOr<bool> _onPlayCommand() {
    if (_disposed) return false;
    // 装载中绝不放行通知栏/线控的 play：此时底层可能还是上一首 A，
    // 放行会让 just_audio_background 直接 play() 旧轨，形成「封面 B 出声 A」。
    if (isLoading) {
      if (_externalPauseGen == _gen) {
        _externalPauseGen = null;
        _shouldPlayAfterLoad = true;
      }
      return false;
    }
    if (!_hasLoadedCurrentTrack ||
        lastError != null ||
        _remoteUrlLikelyExpired) {
      if (state.resumePosition == Duration.zero &&
          state.position > Duration.zero) {
        state.resumePosition = state.position;
      }
      if (_remoteUrlLikelyExpired) {
        final staleRid = _currentRid;
        smartResolver.invalidateHit(staleRid);
        sources.invalidate(staleRid);
      }
      lastError = null;
      _shouldPlayAfterLoad = true;
      unawaited(load(autoplay: true));
      return false;
    }
    // 自家 [play] / 装载自动起播已经盖过章：这条只是它的回声，不必再判。
    if (_shouldPlayAfterLoad) {
      _externalPauseGen = null;
      state.markPlaying(true);
      if (_stallTimer?.isActive != true) _armStallWatch();
      return handleSystemInterruptions ? _preparePlayback() : true;
    }
    final ended = _interruptionEndedAt;
    final since = _interruptionActive
        ? Duration.zero
        : (ended == null
              ? const Duration(days: 1)
              : DateTime.now().difference(ended));
    if (!shouldAcceptPlayCommand(
      pausedBeforeInterruption: _pausedBeforeInterruption,
      sinceInterruptionEnd: since,
      window: autoResumeGuard,
    )) {
      // 后台 handler 在起播前就拒绝，避免先响一声再被状态监听按停。
      debugPrint('[播放] 中断期间或刚结束的自动恢复命令，不认');
      state.logEvent('系统自动恢复的播放命令（不认）');
      return false;
    }
    _pausedBeforeInterruption = false;
    _shouldPlayAfterLoad = true;
    _externalPauseGen = null;
    if (state.crossFade) {
      _cancelFade();
      if (_fadingOutToPause) {
        // 暂停淡出还没走完就收到 play：从当前音量平滑续入，不要跳回满音量。
        final target = effectiveVolume;
        final remaining = target > 0.001
            ? (1.0 - (_appliedVolume / target).clamp(0.0, 1.0))
            : 1.0;
        final fadeMs =
            (_resumeFadeInMs * remaining).round().clamp(80, _resumeFadeInMs);
        unawaited(_rampVolume(target, ms: fadeMs, expectedGen: _gen));
      } else {
        unawaited(_fadeInExternalPlay(_gen));
      }
    }
    _armStartFallback();
    if (!isLoading) {
      state.logEvent('通知/线控播放');
      state.markPlaying(true);
      if (_stallTimer?.isActive != true) _armStallWatch();
    }
    return handleSystemInterruptions ? _preparePlayback() : true;
  }

  /// 外部（通知栏 / 蓝牙键）起播时从静默平滑淡入，避免音量硬切。
  Future<void> _fadeInExternalPlay(int gen) async {
    _cancelFade();
    _appliedVolume = 0.0;
    try {
      await _setVolumeSafe(0.0);
    } catch (_) {}
    if (_disposed || !_shouldPlayAfterLoad || _gen != gen) return;
    await _rampVolume(effectiveVolume, ms: _resumeFadeInMs, expectedGen: gen);
  }

  bool _refusingForeignPlay = false;

  /// 拦下一次「没人叫过」的平台起播：按回去，并把账记在日志里。
  ///
  /// 为什么不走 [pause]：用户的意图本来就还是「暂停」，再走一遍 [pause] 只会
  /// 往日志里多写一条「点暂停」。这里直接按平台层，再用 [_adoptExternalPause]
  /// 把状态、断点、看门狗收干净 —— 那条路径正是「外部暂停」的既有收尾。
  Future<void> _refuseForeignPlay() async {
    if (_disposed || _refusingForeignPlay) return;
    _refusingForeignPlay = true;
    _selfPausing = true;
    try {
      await _player.pause();
    } catch (_) {
      // 平台层已经不在了：照样把状态收尾，别让界面亮着播放键。
    } finally {
      _selfPausing = false;
      _refusingForeignPlay = false;
    }
    if (!_disposed && !_shouldPlayAfterLoad) await _adoptExternalPause();
  }

  /// 睡眠定时；minutes = 0 取消。
  /// 同时记录墙钟截止时刻 [_sleepDeadline]，在进度回调与回前台时对表，
  /// 防止 Android Doze 下 Dart Timer 严重漂移导致不按时暂停。
  void setSleep(int minutes) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    state.markSleep(minutes);
    if (minutes <= 0) {
      _sleepDeadline = null;
      return;
    }
    _sleepDeadline = DateTime.now().add(Duration(minutes: minutes));
    _sleepTimer = Timer(Duration(minutes: minutes), _fireSleepTimer);
  }

  void _fireSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepDeadline = null;
    if (_disposed) return;
    unawaited(pause());
    state.markSleep(0);
  }

  void _checkSleepDeadline() {
    final deadline = _sleepDeadline;
    if (deadline == null || _disposed) return;
    if (!DateTime.now().isBefore(deadline)) {
      _fireSleepTimer();
    }
  }

  /// 累计当前曲目的真实聆听时长。
  ///
  /// 只接受 0 < delta <= 5s 的正向增量：切歌、拖动进度、seek 回退都会产生大
  /// 跳变，全部丢掉。第一次进度作为锚点，本身不算听歌时长。
  void _accumulateListening(Duration position) {
    if (state.pauseListeningHistory) return;
    if (!_player.playing || !state.playing) return;
    final book = state.book(state.bookId);
    final bookId = state.bookId;
    final title = book?.title ?? '';
    final artist = book?.artist ?? '';
    final cover = book?.cover ?? '';
    if (_listenedBookId != bookId ||
        _listenedTitle != title ||
        _listenedArtist != artist ||
        _listenedCover != cover) {
      // 元数据变了说明已经切歌；上一首的账在 _loadInternal 开始时就 flush 了。
      _listenedMs = Duration.zero;
      _lastListenedPos = position;
      _listenedAt = DateTime.now();
      _listenFlushed = false;
    } else {
      final previous = _lastListenedPos;
      if (previous == null) {
        _lastListenedPos = position;
      } else {
        final delta = position - previous;
        if (delta > Duration.zero && delta <= const Duration(seconds: 5)) {
          _listenedMs += delta;
        }
        _lastListenedPos = position;
      }
    }
    _listenedBookId = bookId;
    _listenedTitle = title;
    _listenedArtist = artist;
    _listenedCover = cover;
    _listenedAt ??= DateTime.now();
    // 播放达标（累计超过最小时长）就立刻落一条：用户常常是「听一首就切走」，
    // 只靠暂停/切歌那一刻 flush 的话，进程被系统杀掉这一首就白听了。
    // 一次会话只在这里落一次，剩下的时长留给暂停/切歌时那条（见 [_listenFlushed]）。
    if (!_listenFlushed &&
        _listenedMs.inSeconds >= ListeningStatsStore.minRecordSeconds) {
      _listenFlushed = true;
      unawaited(_flushListeningStats());
    }
  }

  /// 当前曲目「已经听过、但还没落盘」的实时事件。
  ///
  /// 音乐回忆页拿它把**正在听的这一首**算进战报：累计时长已经超过记录阈值，
  /// 只是还没等到暂停/切歌那一刻 —— 没有这条，刚听完就点进回忆页看到的是旧账。
  ListeningEvent? get activeListeningEvent {
    if (state.pauseListeningHistory) return null;
    if (_listenedMs.inSeconds < ListeningStatsStore.minRecordSeconds) {
      return null;
    }
    if (_listenedBookId.isEmpty || _listenedTitle.isEmpty) return null;
    final bookId = _listenedBookId;
    final rid = state.episode(bookId, state.epIndex)?.rid ?? '';
    // 与落盘那条同一条口径：只有音乐单曲才进回忆。
    if (!isReplayMusicItem(
      bookId: bookId,
      rid: rid,
      totalEpisodes: state.totalOf(bookId),
    )) {
      return null;
    }
    return ListeningEvent(
      bookId: bookId,
      title: _listenedTitle,
      artist: _listenedArtist,
      cover: _listenedCover,
      seconds: _listenedMs.inSeconds,
      atMs: (_listenedAt ?? DateTime.now()).millisecondsSinceEpoch,
    );
  }

  /// 把当前累计时长立刻写进账本，返回的 future 在写盘完成后结束。
  ///
  /// 对外公开是为了「进音乐回忆页先刷一次」这条路：那个页面构造时拿不到
  /// 播放器以外的任何入口，只能靠它把这一首还没落盘的时长补上。
  Future<void> flushListeningStats() => _flushListeningStats();

  /// 把累计时长异步落账。所有异常都吞掉，绝不影响播放链路与既有单测。
  Future<void> _flushListeningStats() async {
    // 私密听歌：开关打开时直接清掉待写数据，不落任何统计。
    if (state.pauseListeningHistory) {
      _listenedMs = Duration.zero;
      _lastListenedPos = null;
      _listenedAt = null;
      return;
    }
    if (_listenedMs.inSeconds < ListeningStatsStore.minRecordSeconds ||
        _listenedBookId.isEmpty ||
        _listenedTitle.isEmpty) {
      _listenedMs = Duration.zero;
      _lastListenedPos = null;
      return;
    }
    final bookId = _listenedBookId;
    final title = _listenedTitle;
    final artist = _listenedArtist;
    final cover = _listenedCover;
    final seconds = _listenedMs.inSeconds;
    final atMs = (_listenedAt ?? DateTime.now()).millisecondsSinceEpoch;
    final rid = state.episode(bookId, state.epIndex)?.rid ?? '';
    _listenedMs = Duration.zero;
    _lastListenedPos = null;
    _listenedAt = null;
    // 音乐回忆只收音乐单曲：多回目听书 / 多 P B 站 / 蜻蜓 / 酷我听书 / 回声
    // 直接丢弃，不污染总时长、最常听歌曲与最常听艺人。
    if (!isReplayMusicItem(
      bookId: bookId,
      rid: rid,
      totalEpisodes: state.totalOf(bookId),
    )) {
      return;
    }
    try {
      await ListeningStatsStore.shared
          .recordPlay(
            bookId: bookId,
            title: title,
            artist: artist,
            cover: cover,
            seconds: seconds,
            atMs: atMs,
          )
          .catchError((Object _) {});
    } catch (_) {}
  }

  Future<void> init() async {
    // 网络类型异步探测，不阻塞首帧播放（默认按 Wi-Fi 走）。
    unawaited(refreshNetworkTransport());
    // 权重（可用性）从上次运行接着算；没读完也不阻塞播放。
    unawaited(sources.init());
    _attachStreams();
    _attachAudioFx();
    if (handleSystemInterruptions) await _attachInterruptions();
  }

  /// 四个播放器流 → [AppState] 的接线。
  ///
  /// 单独成方法是因为 [_recoverStall] 会把 [_player] 整个换掉：新实例的
  /// 进度、状态、错误流都是新的，不重新接一次就没人听了。
  void _attachStreams() {
    _posSub = _player.positionStream.listen((p) {
      if (_disposed ||
          isLoading ||
          lastError != null ||
          _player.audioSource == null) {
        _lastListenedPos = null;
        return;
      }
      final processing = _player.processingState;
      if (processing == ProcessingState.buffering ||
          processing == ProcessingState.loading) {
        state.markBuffering(true);
        return; // 缓冲中不走秒并冻住歌词时钟，避免假快进
      }
      if (state.buffering) state.markBuffering(false);
      _accumulateListening(p);
      // 进度在走 = 音频确实在放。若界面状态还停在「暂停」，这里以 just_audio
      // 的 playing 为准纠一次 —— 否则一条早先入队的 playing=false 事件会把
      // 状态钉死成暂停，用户看到「明明在放，播放页却显示▶」。
      // 仅在意图为播放且未处于暂停淡出/自停中时才纠偏，否则暂停后会与
      // pause() / _refuseForeignPlay() 对打，导致播放/暂停图标持续闪烁。
      if (_shouldPlayAfterLoad &&
          !_fadingOutToPause &&
          !_selfPausing &&
          _player.playing &&
          !state.playing) {
        state.markPlaying(true);
      }
      _checkSleepDeadline();
      final d = _player.duration ?? state.duration;
      state.markProgress(p, d);
      final crossfadeWindow = state.crossFadeSeconds > 0
          ? Duration(seconds: state.crossFadeSeconds)
          : (state.gaplessPlayback ? const Duration(milliseconds: 350) : null);
      if (crossfadeWindow != null) {
        final next = _crossfadeNextItem();
        final minDur = state.crossFadeSeconds > 0
            ? Duration(seconds: state.crossFadeSeconds + 2)
            : const Duration(seconds: 3);
        if (next != null &&
            d > minDur &&
            d - p <= crossfadeWindow &&
            _autoNextEp != state.epIndex &&
            !isLoading &&
            state.playing &&
            crossfade.isPreparedFor('${next.bookId}:${next.epIndex}')) {
          final handoffEpoch = _handoffCancelEpoch;
          final atTail = d - p <= crossfadeWindow;
          unawaited(_handoffToPreparedDeck(next).then((ok) {
            // 交接返回 false（例如 gapless promote 失败 / 中途取消）时，不能留
            // 孤儿副轨继续响，也不能把 isLoading 卡住。
            if (!ok &&
                !_disposed &&
                _handoffCancelEpoch == handoffEpoch &&
                !isLoading &&
                _shouldPlayAfterLoad &&
                atTail) {
              crossfade.cancel();
              _preparedCrossfadeSource = null;
              _autoNextEp = null;
              state.notifyStateChanged();
            }
          }));
        }
      }
      _maybePrepareCrossfade(p, d);
      // 起播后第一个真实进度事件：初缓冲已够，正好预取下一条（后台也照样到）。
      if (_prefetchPending) _runPrefetch();
      // 片尾跳过：临近结尾 20 秒直接续下一回（每回只触发一次）。
      if (state.skipOutro &&
          !_outroFired &&
          shouldApplyIntroOutroSkip(
            rid: _currentRid,
            totalEpisodes: state.totalOf(state.bookId),
          ) &&
          d > const Duration(seconds: 60) &&
          p >= d - const Duration(seconds: 20)) {
        _outroFired = true;
        _advanceOnce();
      }
    });
    _durSub = _player.durationStream.listen((d) {
      if (_disposed ||
          isLoading ||
          lastError != null ||
          _player.audioSource == null) {
        return;
      }
      if (d != null && d > Duration.zero) {
        state.markProgress(_player.position, d);
        // 曲目表本身不带单集时长，实测到真值就回写；回目表与总时长从此用真值。
        if (d >= minEpisodeDuration) {
          final ep = state.episode(state.bookId, state.epIndex);
          if (ep != null) state.recordEpisodeDuration(ep.rid, d.inSeconds);
        }
      }
    });
    _stSub = _player.playerStateStream.listen((s) {
      if (!_disposed && !isLoading && lastError == null) {
        state.markBuffering(
          s.processingState == ProcessingState.buffering ||
              s.processingState == ProcessingState.loading,
        );
        // 刚起播那一小段 just_audio 会先吐一个 playing=false（play() 还没生效），
        // 无条件跟随会把它闪成「暂停」，用户以为要点播放。只有真正「不想放」
        // （用户按了暂停 / 播放结束）时才把 UI 打成暂停。
        if (s.playing) {
          // 没人叫过的起播：平台的每一次 play 都该有主人 —— 我们的 [play]、
          // 装载的自动起播、或者通知卡片/耳机键（[_onPlayCommand] 盖章）。
          // 三样都没有就是外来的：微信语音播完被系统拉起来的、ROM/车机自己
          // 发的 play、焦点回来时冒出的一次起播。认下它 = 用户按过的暂停
          // 白按了（YG 2026-11-23 实测：暂停 → 微信语音 → 语音结束自己唱起来）。
          if (!_shouldPlayAfterLoad) {
            // 自家暂停淡出或正在执行 _player.pause() 期间，底层还没停属正常过渡，
            // 不能当成外来起播并发重入。
            if (_fadingOutToPause || _selfPausing) return;
            foreignPlayCount++;
            debugPrint('[播放] 拦下一次外来起播（第 $foreignPlayCount 次）');
            state.logEvent('外来起播已拦（第 $foreignPlayCount 次）');
            unawaited(_refuseForeignPlay());
            return;
          }
          state.markPlaying(true);
          _pausePending = false;
          _sawPlayingSinceStart = true;
          if (_prefetchPending) _runPrefetch();
          // 通知卡片 / 耳机键也能把暂停按回去：那条链路不经过 [play]，
          // 看门狗要在这里补挂，否则「在放但通道僵死」又没人管了。
          if (_stallTimer?.isActive != true) _armStallWatch();
        } else if (s.processingState == ProcessingState.completed) {
          state.markPlaying(false);
        } else if (!_shouldPlayAfterLoad) {
          // 我们自己按的暂停：状态早已钉成 false，这里只是兜底。
          state.markPlaying(false);
        } else if (_startFallback?.isActive == true) {
          // 起播那一小段 just_audio 会先吐一帧 playing=false（play() 还没落到
          // 平台层），此刻按暂停处理会把界面闪一下。挂起来，交给起播兜底那枚
          // 定时器在 600ms/2500ms 后判：平台还在放就当噪声丢掉，真停了就认账。
          // 只有先见过 playing=true 才算「真停」；起播前那一帧 playing=false
          // （_playPlayer 还在 await AudioSession.setActive(true)）必须放过。
          if (_sawPlayingSinceStart) _pausePending = true;
        } else if (state.playing) {
          // 通知卡片 / 线控 / 蓝牙键的暂停只停在平台层，不经过 [pause]：
          // 这里必须按「用户暂停」收尾，否则界面还亮着播放键，起播看门狗
          // 随后会把「停在原地」判成通道僵死，重建播放器再自动续播。
          unawaited(_adoptExternalPause());
        }
      }
      if (s.processingState == ProcessingState.completed &&
          !isLoading &&
          lastError == null) {
        unawaited(_flushListeningStats());
        // 提示片若在加载时拿不到时长、播放中才暴露，这里兜住：不跳下一回，
        // 换一条链路从用户原本的位置重来 —— 全程不需要用户动手。
        final played = _player.duration;
        final badSource = _currentSourceId;
        final cached = _playingCachedFile;
        final ep = state.episode(state.bookId, state.epIndex);
        if (!isLoading &&
            lastError == null &&
            (badSource != null || cached != null) &&
            ep != null &&
            played != null &&
            _isPreview(ep, played)) {
          _currentSourceId = null;
          _failoverFrom = badSource;
          // 提示音链路的缓存 URL 已证伪：失效掉，换源重载必须新鲜解析。
          smartResolver.invalidateHit(ep.rid);
          if (badSource != null) {
            sources.markAudioFailed(
              badSource,
              ep.rid,
              '播完 ${played.inSeconds}s 提示音',
            );
          }
          debugPrint('[音源] $badSource 实际只放了 ${played.inSeconds}s，自动换源重载');
          if (cached != null) {
            _playingCachedFile = null;
            AudioCache.protectFile(null);
            unawaited(_reloadCachedPreview(cached));
          } else {
            _failoverResume = _loadResumeHint;
            unawaited(load(autoplay: true));
          }
          return;
        }
        _advanceOnce();
      }
    });
    _errSub = _player.errorStream.listen(_onPlayerError);
  }

  /// 外部暂停（通知卡片 / 线控 / 蓝牙键）落地。
  ///
  /// 那条链路走 just_audio_background 自己的 handler，只把平台层按停，
  /// **不会**经过 [pause]：于是 [_shouldPlayAfterLoad] 和 `state.playing`
  /// 都留在「在放」，起播看门狗随后把「停在原地」判成通道僵死 —— 重建播放器、
  /// 从原位置自动续播。用户从通知暂停，几秒后声音自己回来了，就是这么来的。
  ///
  /// 这里补齐 [pause] 的收尾，只是不再调一次 `_player.pause()`（平台层已经停了）。
  Future<void> _adoptExternalPause() async {
    if (_disposed) return;
    _cancelInterruptionResume();
    _shouldPlayAfterLoad = false;
    state.markPlaying(false);
    _pausePending = false;
    _sawPlayingSinceStart = false;
    _externalPauseGen = null;
    _startFallback?.cancel();
    _stallTimer?.cancel();
    _readyStallTicks = 0;
    // 交接中途被外部暂停：complete(false) 之外一定要把 isLoading 拉回来，
    // 否则播放页永远转圈。
    _cancelHandoff(
      clearLoading: _handoffCompleter != null,
      userCancel: true,
    );
    _failedWhileIntendingPlay = false;
    _preparedCrossfadeSource = null;
    _crossfadePrepPending = false;
    _crossfadePrepGen++;
    _cancelFade();
    _appliedVolume = effectiveVolume;
    try {
      // 淡出/淡入斜坡可能停在 0：不拉回来，下次「继续播放」就是一片静音。
      await _applyEffectiveVolume();
    } catch (_) {}
    state.logEvent('外部暂停（通知/线控）');
    unawaited(_flushListeningStats());
    if (!isLoading && lastError == null) {
      await state.savePlayback(force: true);
    }
  }

  Future<void> _reloadCachedPreview(File cached) async {
    final gen = ++_gen;
    isLoading = true;
    final resume = _loadResumeHint;
    await AudioCache.drop(cached);
    if (!_isCurrentLoad(gen)) return;
    _failoverResume = resume;
    await _loadInternal(gen, autoplay: _shouldPlayAfterLoad);
  }

  /// 自己接管 Android 音频焦点中断。
  ///
  /// 只回答一个问题：**别的 App 抢走焦点、再还回来时，要不要续播**。
  /// 规则：只有「我们本来在放、被中断打断」才续；用户自己按过暂停的一律不续
  /// （[pause] 会把 [_resumeAfterInterruption] 清掉）。just_audio 默认那套在用户
  /// 已暂停时也可能把播放拉起来 —— 那正是「别的音频 App 退出后 GT 自动续播」的
  /// 来源，所以在构造 AudioPlayer 时关掉了它的 handleInterruptions，改由这里统一
  /// 处理（连同拔耳机 becomingNoisy）。
  Future<void> _attachInterruptions() async {
    try {
      final session = await AudioSession.instance;
      if (_disposed) return;
      _audioSession = session;
      _interruptionSub = session.interruptionEventStream.listen(
        _handleInterruption,
      );
      _becomingNoisySub = session.becomingNoisyEventStream.listen((_) {
        if (_disposed) return;
        // 拔耳机不受同时播放开关影响，也不能在焦点回来后续播。
        unawaited(pause(fadeOut: false));
      });
      // Android 的 noisy 广播随音频焦点注册；混播不持有焦点，改由设备移除补齐。
      _devicesChangedSub = session.devicesChangedEventStream.listen(
        _handleAudioDevicesChanged,
      );
      state.structuralChanges.addListener(_onAudioPolicyChanged);
      _onAudioPolicyChanged();
      await _audioPolicyUpdate;
    } catch (e) {
      debugPrint('音频焦点接管失败: $e');
    }
  }

  void _onAudioPolicyChanged() {
    if (_disposed || _configuredAudioMixing == state.allowAudioMixing) return;
    _configuredAudioMixing = state.allowAudioMixing;
    _resumeAfterInterruption = false;
    if (_interruptionActive) {
      _interruptionActive = false;
      _interruptionEndedAt = DateTime.now();
    }
    _audioPolicyUpdate = _audioPolicyUpdate
        .then((_) => _applyAudioPolicy())
        .catchError((Object e) {
          state.logEvent('音频设置应用失败: $e');
          debugPrint('音频设置应用失败: $e');
        });
  }

  Future<void> _applyAudioPolicy() async {
    final session = _audioSession;
    if (_disposed || session == null) return;
    // Android 混播不申请焦点；切换前释放旧申请，才能让新配置生效。
    if (Platform.isAndroid) await session.setActive(false);
    if (_disposed) return;
    await session.configure(
      const AudioSessionConfiguration.music().copyWith(
        avAudioSessionCategoryOptions: state.allowAudioMixing
            ? AVAudioSessionCategoryOptions.mixWithOthers
            : AVAudioSessionCategoryOptions.none,
        androidWillPauseWhenDucked: true,
      ),
    );
    if (_disposed || !_shouldPlayAfterLoad) return;
    if (!Platform.isAndroid || !state.allowAudioMixing) {
      final gen = _gen;
      if (!await session.setActive(true) && _isCurrentLoad(gen)) {
        await pause();
      }
    }
  }

  /// App 起播和通知起播共用：先按设置取得焦点，再允许真正出声。
  Future<bool> _preparePlayback() async {
    final gen = _gen;
    try {
      if (handleSystemInterruptions) {
        await _audioPolicyUpdate;
        if (!_isCurrentLoad(gen) || !_shouldPlayAfterLoad) return false;
        final session = _audioSession ?? await AudioSession.instance;
        if (!Platform.isAndroid || !state.allowAudioMixing) {
          if (!await session.setActive(true)) {
            if (_isCurrentLoad(gen)) await pause();
            return false;
          }
        }
      }
      return _isCurrentLoad(gen) && _shouldPlayAfterLoad;
    } catch (e) {
      if (_isCurrentLoad(gen)) _setError('无法启用音频: $e');
      return false;
    }
  }

  Future<void> _playPlayer() async {
    if (await _preparePlayback()) await _player.play();
  }

  void _handleAudioDevicesChanged(AudioDevicesChangedEvent event) {
    if (_disposed || !state.allowAudioMixing) return;
    if (event.devicesRemoved.any((device) => device.isOutput)) {
      unawaited(pause(fadeOut: false));
    }
  }

  @visibleForTesting
  void debugAudioDevicesChanged(AudioDevicesChangedEvent event) =>
      _handleAudioDevicesChanged(event);

  void _handleInterruption(AudioInterruptionEvent event) {
    if (_disposed) return;
    if (event.begin) {
      if (!_interruptionActive) {
        _pausedBeforeInterruption = !_shouldPlayAfterLoad;
        _resumeAfterInterruption = false;
      }
      if (event.type == AudioInterruptionType.unknown) {
        // 永久丢失焦点（如用户在其他 App 播放视频/音乐）：
        // Android 系统不会发送 began: false 事件。
        // 将结束时间定为当前时间，以便在防自动恢复窗口（3秒）后允许用户从通知栏手动起播。
        _interruptionActive = false;
        _interruptionEndedAt = DateTime.now();
      } else {
        _interruptionActive = true;
        _interruptionEndedAt = null;
      }
      if (!state.allowAudioMixing) _beginPauseInterruption();
      if (event.type == AudioInterruptionType.unknown) {
        _resumeAfterInterruption = false;
      }
    } else {
      // duck 也要记结束时刻：微信等短音频不一定申请暂停型焦点。
      _interruptionActive = false;
      _interruptionEndedAt = DateTime.now();
      if (!state.allowAudioMixing) _endPauseInterruption();
    }
  }

  void _cancelInterruptionResume() {
    _resumeAfterInterruption = false;
    _pausedBeforeInterruption = true;
  }

  /// 暂停型中断开始：重复的中断事件保留原有续播意图。
  void _beginPauseInterruption() {
    if (_shouldPlayAfterLoad) {
      // 我们在放、被别的 App / 来电打断：记下「结束后可以续」。
      _resumeAfterInterruption = true;
      unawaited(pause(userInitiated: false));
    }
  }

  /// 暂停型中断结束：只恢复尚未被用户取消的播放。
  void _endPauseInterruption() {
    final resume = _resumeAfterInterruption;
    _resumeAfterInterruption = false;
    if (resume && !_disposed && lastError == null && !state.playing) {
      unawaited(play());
    }
  }

  /// 测试口：与系统焦点事件共用入口，覆盖暂停、duck 与未知类型。
  @visibleForTesting
  void debugInterruption({
    required bool began,
    AudioInterruptionType type = AudioInterruptionType.pause,
  }) {
    _handleInterruption(AudioInterruptionEvent(began, type));
  }

  /// 断流后的换源重载：把刚断的那条链路本轮排掉，从当前这一秒重来。
  Future<void> _reloadAfterGlitch(String reason) async {
    if (_disposed) return;
    if (isLoading) {
      // 装载中出错：这一轮还没收尾，重来只会自己打断自己。挂起来，
      // 等 [_loadInternal] 的 finally 补这一刀 —— 直接 return 的话，
      // 错误就消失在空气里，用户只看见进度条停住、点什么都没反应。
      _pendingGlitch = reason;
      return;
    }
    _glitchRetries++;
    final keep = _player.position > Duration.zero
        ? _player.position
        : (state.position > Duration.zero ? state.position : _loadResumeHint);
    _failoverFrom = _currentSourceId;
    _failoverResume = keep;
    _currentSourceId = null;
    isLoading = true;
    state.notifyStateChanged();
    // 重载绝不能复用刚才卡死/报错的那条 12 分钟智能缓存或 18 分钟路由直链缓存。
    final staleRid = currentQualityRid;
    if (staleRid != null && staleRid.isNotEmpty) {
      smartResolver.invalidateHit(staleRid);
      sources.invalidate(staleRid);
    }
    final epRid = state.episode(state.bookId, state.epIndex)?.rid;
    if (epRid != null && epRid.isNotEmpty && epRid != staleRid) {
      smartResolver.invalidateHit(epRid);
      sources.invalidate(epRid);
    }
    debugPrint('[自愈] $reason → 换源重载，续听 $keep');
    state.logEvent('换源重载（第 $_glitchRetries 次）$reason');
    await load(autoplay: true);
  }

  /// 看门狗判定窗口。默认 [_stallWindow]；测试里压到百毫秒级，
  /// 免得每条用例真等 9 秒才知道「有没有被续播」。
  @visibleForTesting
  Duration stallWindow = _stallWindow;

  /// 起播看门狗：[stallWindow] 之后位置还在原地，就认定这一层通道僵死了。
  /// 只要还在走就再排一次，不打扰正常播放。
  void _armStallWatch({Duration? window}) {
    _stallTimer?.cancel();
    if (_disposed) return;
    _stallAnchor = _player.position;
    _stallTimer = Timer(window ?? stallWindow, () {
      if (_disposed || !state.playing || isLoading || lastError != null) return;
      // 平台层根本没在放（用户从通知按了暂停）：位置不走是当然的，不是僵死。
      // 这是 [_adoptExternalPause] 之外的第二道闸 —— 通知暂停一旦漏到这里，
      // 看门狗会重建播放器并从原位置续播，用户按的那一下暂停就白按了。
      if (!_player.playing) return;
      // 慢网缓冲会造成同样的「位置不动」，那不是僵死 —— 但 TCP 僵死也会
      // 永远停在 buffering 不吐 error。宽容一个窗口，连续两窗口纹丝不动就自愈。
      if (_player.processingState == ProcessingState.buffering ||
          _player.processingState == ProcessingState.loading) {
        final moved = _player.position - _stallAnchor;
        if (moved > const Duration(milliseconds: 800)) {
          _bufferingStallTicks = 0;
          _armStallWatch();
          return;
        }
        _bufferingStallTicks++;
        // 前台维持原来的 2 窗口（现有前台测试行为不变）；后台多容忍一个
        // 窗口，避免 Doze/慢网把还在慢慢挪动的链路误杀。
        final maxBufferingTicks = appInForeground.value ? 2 : 3;
        if (_bufferingStallTicks < maxBufferingTicks) {
          _armStallWatch();
          return;
        }
        _bufferingStallTicks = 0;
        if (_glitchRetries < _maxGlitchRetries) {
          unawaited(_reloadAfterGlitch('缓冲卡顿超时'));
          return;
        }
        unawaited(_recoverStall());
        return;
      }
      _bufferingStallTicks = 0;
      final moved = _player.position - _stallAnchor;
      if (moved > const Duration(milliseconds: 800)) {
        _readyStallTicks = 0;
        _armStallWatch();
        return;
      }
      if (!appInForeground.value) {
        // ready 态下后台偶发一帧停滞是 Doze 抖动，先放过一次。
        _readyStallTicks++;
        if (_readyStallTicks < 2) {
          _armStallWatch();
          return;
        }
        _readyStallTicks = 0;
        // 后台优先换源重载：它保留 AudioPlayer 实例，不会像 _recoverStall
        // 那样 dispose() 把 AudioService 前台服务一起干掉（锁也跟着释放）。
        if (_glitchRetries < _maxGlitchRetries) {
          unawaited(_reloadAfterGlitch('后台播放停滞'));
          return;
        }
      }
      unawaited(_recoverStall());
    });
  }

  /// 僵死自愈：重建 [AudioPlayer] 再从原位置装载。
  ///
  /// 后台被系统回收过之后，旧实例的 platform channel 已经不在了 —— 它不会
  /// 抛异常，只是所有调用都石沉大海。这种状态下换多少条音源都没用，必须换
  /// 实例。重建次数封顶，两次都不行就老实报错。
  Future<void> _recoverStall() async {
    if (_disposed) return;
    _stallTimer?.cancel();
    if (_rebuilds >= _maxRebuilds) {
      _setError('播放器无响应（已重建 $_rebuilds 次）');
      return;
    }
    _rebuilds++;
    final keep = _player.position > Duration.zero
        ? _player.position
        : (state.position > Duration.zero ? state.position : _loadResumeHint);
    debugPrint('[自愈] 播放通道僵死，重建播放器（第 $_rebuilds 次），续听 $keep');
    state.logEvent('僵死重建（第 $_rebuilds 次）续听 ${keep.inSeconds}s');
    final gen = ++_gen;
    isLoading = true;
    lastError = null;
    state.notifyStateChanged();
    await _rebuildPlayer();
    if (!_isCurrentLoad(gen)) return;
    state.resumePosition = keep;
    _resumeAfterFailure = keep;
    state.position = Duration.zero;
    await _loadInternal(gen, autoplay: true);
  }

  Future<void> _rebuildPlayer() async {
    // 僵死实例的 cancel/dispose 可能永远不返回（platform channel 已不在，
    // 调用石沉大海），所以每一步都给时限：清理卡住也要往前走，
    // 否则自愈会死在「拆旧实例」这一步，永远到不了重建。
    const limit = Duration(seconds: 3);
    for (final sub in <StreamSubscription<Object?>?>[
      _posSub,
      _durSub,
      _stSub,
      _errSub,
    ]) {
      if (sub == null) continue;
      try {
        await sub.cancel().timeout(limit);
      } catch (_) {
        // 僵死实例的取消不返回 = platform channel 真没了，这条很关键。
        state.logEvent('重建：取消订阅超时');
      }
    }
    _posSub = null;
    _durSub = null;
    _stSub = null;
    _errSub = null;
    _loadedTrackKey = null;
    _loadedRemoteAt = null;
    if (!appInForeground.value) {
      // 后台重建绝不直接走 _player.dispose()：它会发出 ProcessingState.idle →
      // AudioService.stop() 关掉前台服务，Android 12+ 后台无法重新 startForegroundService。
      // 改由插件按旧 playerId 异步释放并保持前台服务存活。
      try {
        await JustAudioBackground.resetPrimaryPlayerForRebuild(
          keepServiceAlive: true,
        ).timeout(const Duration(seconds: 1), onTimeout: () {});
      } catch (_) {}
    } else {
      try {
        await _player.dispose().timeout(limit);
      } catch (_) {
        state.logEvent('重建：释放旧实例超时');
        // 僵死实例没走完 platform dispose，插件里的主槽位还被占着；
        // 不清掉的话下面新建的 AudioPlayer 会撞上单实例错误。
        try {
          await JustAudioBackground.resetPrimaryPlayerForRebuild().timeout(
            const Duration(seconds: 1),
            onTimeout: () {},
          );
        } catch (_) {}
      }
    }
    _player = AudioPlayer(
      handleInterruptions: false,
      handleAudioSessionActivation: false,
    );
    _attachStreams();
    await _audioSessionIdSub?.cancel();
    _audioSessionIdSub = null;
    _attachAudioFx();
  }

  bool _lxWarmUpStarted = false;

  /// 首次播放时把启用脚本的 QuickJS 沙箱预热好，故障切换时不会再付冷启时间。
  /// 单飞：失败也只尝试一次，后续脚本导入可按显式重试再唤醒。
  void _warmUpLxSandboxesOnce() {
    if (_lxWarmUpStarted || lxHub == null) return;
    // 冷启动时 state/script hub 的装配顺序不保证：脚本还没同步进来就预热只会
    // 白跑一次，之后再也不会重试。此时不要落下 _lxWarmUpStarted，等下一轮 load。
    if (lxHub!.scripts.isEmpty) return;
    _lxWarmUpStarted = true;
    unawaited(lxHub!.warmUpEnabled());
  }

  /// 载入当前 [AppState.epIndex] 并（可选）自动播放。
  Future<void> load({bool autoplay = true}) async {
    _warmUpLxSandboxesOnce();
    _failedWhileIntendingPlay = false;
    final gen = ++_gen;
    await _loadInternal(gen, autoplay: autoplay);
  }

  /// 起播 2 秒后悄悄把下一回的直链换好。
  ///
  /// 冷解析实测 1.2–2.9s（老版本每次切集都要付这笔钱）；提前换好之后切集
  /// 就是缓存命中 0ms。延迟 2 秒是为了不跟当前这集的缓冲抢带宽。
  void _schedulePrefetch() {
    _prefetchTimer?.cancel();
    _prefetchPending = true;
    // **不用固定 Timer 当主触发**：App 进后台 / Doze 之后 Dart 的 Timer 会飘
    // （docs/lx-music-survey.md 也记过这条），2 秒的定时器可能拖到十几秒，
    // 后台换歌就仍在冷解析。主路径改成「起播后第一次真实进度回调」——
    // 那是播放器自己发的事件，退到后台照样到。这里只留一个兜底定时器。
    _prefetchTimer = Timer(const Duration(seconds: 20), () {
      if (_disposed || !_prefetchPending) return;
      _runPrefetch();
    });
  }

  /// 真正执行预取：按当前模式挑「下一条」（音乐看队列，听书看下一回）。
  void _runPrefetch() {
    if (!_prefetchPending) return;
    _prefetchPending = false;
    _prefetchTimer?.cancel();
    if (_disposed) return;
    // 起播之后才预下载后面几首/几回：此刻初缓冲已够，不跟当前这首抢带宽。
    _schedulePreload(_preloadBook, _preloadEp);
    // 音乐模式：下一首是「待播清单」里的下一项，不是这本书的下一回
    // （每首歌自成一本、只有 1 回）。
    if ((isMusic?.call() ?? false) && state.queue.hasMultiple) {
      _prefetchQueueItem(state.queue.peekNext(auto: false));
      return;
    }
    final next = state.episode(state.bookId, state.epIndex + 1);
    if (next != null) {
      sources.prefetch(next.rid, quality: qualityOf(next.rid));
    }
    // 再往前一条也备着：连点两下「下一首」时第二下照样零等待。
    final after = state.episode(state.bookId, state.epIndex + 2);
    if (after != null) {
      sources.prefetch(after.rid, quality: qualityOf(after.rid));
    }
  }

  /// 当前曲目自然播完时的队列下一项（没有下一项 / 单曲循环 / 顺序播完即停返回 null）。
  ///
  /// 绝不在这里调用 `_promoteMusicSeed()` 改写队列：预准备只是只读窥探，用户
  /// 清空待播或设为「播完停止（RepeatMode.off）」时不得暗中把推荐列表灌回队列。
  QueueItem? _crossfadeNextItem() {
    final q = state.queue;
    if (q.repeat == RepeatMode.one) return null;
    if (!q.hasMultiple) return null;
    return q.peekNext(auto: true);
  }

  /// 距离曲尾进入预准备窗口时，把下一首预装载到副轨。
  ///
  /// 只对音乐单曲生效（有长回目的评书走原来的 skipOutro 路径）。
  /// 窗口 = max(crossFadeSeconds + 5, 8) 秒；解析直链优先命中本地缓存，
  /// 失败或用户中途 cancel 都静默 —— 预准备只是省时间，不承担播放成败。
  void _maybePrepareCrossfade(Duration position, Duration duration) {
    if (_disposed || isLoading || lastError != null) return;
    if (!_player.playing || !state.playing) return;
    final music = isMusic?.call() ?? false;
    if (!music || !_isMusicSingle(state.queue.current)) return;
    if (state.crossFadeSeconds < 1 && !state.gaplessPlayback) return;
    if (duration <= Duration.zero) return;
    final window = Duration(seconds: max(state.crossFadeSeconds + 5, 8));
    if (duration - position > window) return;

    final next = _crossfadeNextItem();
    if (next == null) return;
    final ep = state.episode(next.bookId, next.epIndex);
    if (ep == null || ep.rid.isEmpty) return;
    final key = '${next.bookId}:${next.epIndex}';
    if (_crossfadePrepKey == key && crossfade.isPreparedFor(key)) return;
    if (_crossfadePrepPending) return;

    final gen = ++_crossfadePrepGen;
    // 关键：预热的加载代号在入口快照，不能跟另一个自增的 _crossfadePrepGen
    // 比较；更不能跟「用户是否已切歌」无关的预热代号绑在一起。
    final loadGen = _gen;
    _crossfadePrepPending = true;
    _crossfadePrepKey = key;
    final rid = ep.rid;
    unawaited(() async {
      String url;
      Map<String, String> headers = const <String, String>{};
      try {
        // 下一首是本地文件：直接从注册表取路径，不碰 resolveForCache。
        if (LocalTrack.isLocalRid(rid)) {
          final localUri = LocalMusicStore.uriForRid(rid);
          if (localUri == null || localUri.isEmpty) {
            _crossfadePrepPending = false;
            return;
          }
          url =
              localUri.startsWith('content://') ||
                  localUri.startsWith('file://')
              ? localUri
              : Uri.file(localUri).toString();
        } else {
          bool cancelled() =>
              _disposed || gen != _crossfadePrepGen || loadGen != _gen;
          if (audioCache) {
            final cached = await AudioCache.ready(next.bookId, rid);
            if (cached != null) {
              url = Uri.file(cached).toString();
            } else {
              // 有 LX 脚本时走独立 fork 的智能换源，不踩正在播放那颗解析器。
              final resolved = await _resolveForBackground(
                next.bookId,
                ep,
                isCancelled: cancelled,
              );
              url = resolved.url;
              headers = resolved.headers;
            }
          } else {
            final resolved = await _resolveForBackground(
              next.bookId,
              ep,
              isCancelled: cancelled,
            );
            url = resolved.url;
            headers = resolved.headers;
          }
        }
      } catch (_) {
        if (gen == _crossfadePrepGen) _crossfadePrepPending = false;
        return;
      }
      if (_disposed ||
          gen != _crossfadePrepGen ||
          loadGen != _gen ||
          _crossfadeNextItem() != next) {
        if (gen == _crossfadePrepGen) _crossfadePrepPending = false;
        return;
      }
      final source = CrossfadeSource(url, headers: headers);
      _preparedCrossfadeSource = source;
      try {
        await crossfade.prepareNext(key, source);
      } finally {
        if (gen == _crossfadePrepGen) _crossfadePrepPending = false;
      }
    }());
  }

  /// 预取「队列下一项」的直链与封面：直链省掉换歌时的冷解析，封面省掉通知
  /// 大图那 3s 的下载（见 [_loadInternal] 里的 artFuture）。
  void _prefetchQueueItem(QueueItem? item) {
    if (item == null) return;
    final ep = state.episode(item.bookId, item.epIndex);
    // 有 LX 脚本时智能换源 / Preloader 会负责这条 rid：不再让 SourceRouter
    // 重复打一遍沙箱。
    if (ep != null &&
        smartRequestFor(state.book(item.bookId), ep) == null) {
      sources.prefetch(ep.rid, quality: qualityOf(ep.rid));
    }
    final cover = state.book(item.bookId)?.cover ?? '';
    if (cover.isNotEmpty) unawaited(CoverCache.pathFor(cover));
  }

  /// 排一轮预加载：当前回之后的 [AppState.preloadAhead] 集。
  ///
  /// 换集时旧轮次会被 [Preloader.stop] 作废（`_gen` 递增）—— 新集的「后面几回」
  /// 和旧集的不是同一批，接着下就是白费流量。
  void _schedulePreload(BookAudio? book, Episode? ep) {
    final ahead = state.preloadAhead;
    final cellular = _lastTransport == NetworkTransport.cellular;
    // 未来 N 首预加载严格服从用户的「仅 Wi-Fi 预加载」开关；
    // 当前曲旁路缓存因会发第二条 HTTP 拉流，在蜂窝下恒定跳过，绝不耗双倍流量。
    final allowUpcoming = ahead > 0 && (!state.wifiOnlyPreload || !cellular);

    // 1) 先收集未来 ahead 首：音乐跨本取，评书取同一本的后续回目。
    //    注意 runTargets 每次都会 ++_gen 作废旧轮，所以 next 与 sidecar 必须
    //    合成一条队列一次提交，不能 run() + runTargets() 并发调用。
    final targets = <PreloadTarget>[];
    if (allowUpcoming) {
      if ((isMusic?.call() ?? false) && state.queue.hasMultiple) {
        final order = state.queue.playOrder;
        final cur = state.queue.current;
        final at = cur == null
            ? -1
            : order.indexWhere((item) => identical(item, cur));
        if (at >= 0) {
          // 列表循环时末尾也要预载：从下一首开始绕回首曲，跳过当前 at，
          // 至多取 order.length - 1 首，绝不把当前曲重复塞进预载队列。
          final loop = state.queue.repeat == RepeatMode.all;
          for (var n = 1;
              n < order.length && targets.length < ahead;
              n++) {
            final idx = at + n;
            if (idx >= order.length && !loop) break;
            final item = order[loop ? idx % order.length : idx];
            final itemEp = state.episode(item.bookId, item.epIndex);
            if (itemEp != null) targets.add(PreloadTarget(item.bookId, itemEp));
          }
        }
      } else if (book != null && ep != null) {
        final pos = book.episodes.indexWhere((e) => e.rid == ep.rid);
        if (pos >= 0) {
          final end = (pos + ahead).clamp(pos, book.episodes.length - 1);
          for (var i = pos + 1; i <= end; i++) {
            targets.add(PreloadTarget(book.id, book.episodes[i]));
          }
        }
      }
    }

    // 2) 当前远程曲目的旁路缓存追加在队尾：先下完下一首保证后台无缝切歌，
    //    再落盘当前首用于重播命中。已有 Resolved 直接复用，不再重复解析。
    final sidecar = _pendingSidecar;
    if (audioCache && !cellular && sidecar != null) {
      targets.add(
        PreloadTarget(
          sidecar.bookId,
          sidecar.ep,
          resolved: sidecar.resolved,
        ),
      );
    }
    _pendingSidecar = null;

    if (targets.isEmpty) return;
    // runTargets 串行执行且自带 trim()：下一首在前、当前首旁路缓存追加在后。
    unawaited(_preloader.runTargets(targets));
  }

  /// just_audio 在装载被新操作取代时抛出的中断信号（等价于
  /// `PlayerInterruptedException`，Android 侧 ERROR_ABORT = 10000000）。
  bool _isAbortError(PlayerException e) =>
      e.code == 10000000 ||
      (e.message ?? '').toLowerCase() == 'connection aborted';

  /// 仅供测试：把一帧播放器错误喂进真实 [_errSub] 的同一个回调。
  @visibleForTesting
  void debugEmitPlayerError(PlayerException e) => _onPlayerError(e);

  void _onPlayerError(PlayerException e) {
    if (_disposed) return;
    // just_audio 换源/取消装载时会抛 code=10000000 或 "Connection aborted"，
    // 那是操作被中断的信号，不是真实网络故障。认下来直接丢掉，否则会把正常
    // 切源误记成断流、错杀链路，还会把 _shouldPlayAfterLoad 清掉导致不起播。
    if (_isAbortError(e)) return;
    // 装载中的 errorStream 一律交给 _loadInternal 自己的 try/catch：它会做
    // 缓存回退裸流、下一候选重试，全失败才 _setError。这里若抢先 _setError，
    // 会把 isLoading 和 _shouldPlayAfterLoad 踩成 false，回退成功也不再起播。
    if (isLoading) return;
    final msg = e.message ?? '播放失败（code ${e.code}）';
    debugPrint('播放错误: $msg');
    state.logEvent('断流 $msg');
    // 播放器报错（常见是直链 404/403）：立刻把这条直链从缓存里删掉，
    // 让下面的换源重载重新解析，而不是把同一份死地址再喂回去。
    final badRid =
        currentQualityRid ?? state.episode(state.bookId, state.epIndex)?.rid;
    // 中途断流说明这条直链（可能是 12 分钟节流缓存命中）已经失效，
    // 立刻把智能解析缓存打掉，后面的换源重载才会真正重新解析。
    if (badRid != null && badRid.isNotEmpty) {
      smartResolver.invalidateHit(badRid);
    }
    final epRid = state.episode(state.bookId, state.epIndex)?.rid;
    if (epRid != null && epRid.isNotEmpty && epRid != badRid) {
      smartResolver.invalidateHit(epRid);
    }
    final badSource = _currentSourceId;
    if (badRid != null && badSource != null) {
      sources.markAudioFailed(badSource, badRid, msg);
    }
    // 后台放着放着断流是最常见的故障。这时把界面钉死在错误态，用户回到
    // 前台只看见一条「重试」，点播放也像没反应 —— 直接换一条链路从原位置
    // 续上，他根本不用知道刚才掉过。
    final intended = _shouldPlayAfterLoad;
    if (!isLoading && _glitchRetries < _maxGlitchRetries) {
      unawaited(_reloadAfterGlitch(msg));
      return;
    }
    _setError(msg);
    if (intended && !appInForeground.value) _failedWhileIntendingPlay = true;
  }

  Future<Duration?> _setRemoteSource({
    required Resolved resolved,
    required String bookId,
    required Episode episode,
    required MediaItem tag,
    required int gen,
  }) async {
    // B 站音轨按申请身份绑定：换 UA/丢 Referer 就是 403。
    final headers = resolved.headers.isEmpty ? null : resolved.headers;
    final uri = Uri.parse(resolved.url);
    if (!_isCurrentLoad(gen)) return null;
    // 裸流直连：落盘交给 Preloader 旁路异步做，播放链路绝不叠第二个 sink。
    return _applyAudioSource(
      AudioSource.uri(uri, headers: headers, tag: tag),
    );
  }

  /// 兜底：起播 600ms 后若底层还没真的在放，补一次 play()。有些机型
  /// play() 与 setAudioSource 的时序会让第一次调用落空（界面停在暂停）。
  ///
  /// 这枚定时器同时是「起播那一帧的 playing=false 到底算不算暂停」的判决点：
  /// 窗口里收到停信号只记 [_pausePending]，到点还在停，就是通知 / 线控真的
  /// 按了暂停 —— 认下来，绝不补 play()，否则用户按的暂停 600ms 后自己会响。
  /// 装载音频源的统一入口：**任何一条路径都可能卡住**，所以一律加超时。
  ///
  /// 真机上遇到过源站握手不回包：`setAudioSource` 的 Future 永不完成，播放器
  /// 就一直停在 isLoading，切歌按钮按下去也没人处理 —— 表现就是「卡死在这首」。
  /// 12 秒是「一条直链从握手到解出时长」的宽松上限，超时当作加载失败往下走。
  Future<Duration?> _applyAudioSource(
    AudioSource source, {
    Duration? initialPosition,
    Duration? timeout,
  }) async {
    // 后台冷网络下握手慢得多；前台保持原来的 12s，不让切歌变钝。
    final effectiveTimeout = timeout ??
        (appInForeground.value
            ? const Duration(seconds: 12)
            : const Duration(seconds: 28));
    // 远程在线直链的签名会过期，本地/缓存文件不算。用 URI scheme 判断而不是
    // 调用点传参，覆盖智能换源 / router / 预取等所有远程入口。
    final uri = switch (source) {
      UriAudioSource() => source.uri,
      _ => null,
    };
    final scheme = uri?.scheme.toLowerCase();
    _loadedRemoteAt =
        scheme == 'http' || scheme == 'https' ? DateTime.now() : null;
    final task = initialPosition == null
        ? _player.setAudioSource(source)
        : _player.setAudioSource(source, initialPosition: initialPosition);
    try {
      return await task.timeout(effectiveTimeout);
    } on TimeoutException {
      throw SourceException(
        '音频加载超时（${effectiveTimeout.inSeconds}s）',
        kind: SourceErrorKind.network,
      );
    }
  }

  /// 正在等待的「写音量超时」定时器。用可取消的 Timer 而不是 `Future.timeout`：
  /// 后者即使写入早已完成，也要等定时器到期才释放，单测里就是一条悬空的
  /// 500ms FakeTimer（`timersPending` 失败）。这里写完立刻 cancel，dispose
  /// 时再兜底全清，保证零残留。
  final Set<Timer> _volumeTimers = <Timer>{};

  /// 写音量加 500ms 上限：平台通道在半死状态下同样会挂住，不能让切歌等它。
  ///
  /// 还没装载音源时（`audioSource == null`，例如没有原生通道的 widget 测试）
  /// 底层 `setVolume` 可能永远不回包：这时**不挂定时器**，写完就撒手。没有声音
  /// 需要保护，也没必要为它留一条到期才释放的 Timer。
  Future<void> _setVolumeSafe(double volume) async {
    if (_player.audioSource == null) {
      unawaited(
        _player.setVolume(volume).catchError((Object _) {
          // 通道不存在 / 半死：音量写不进去不该阻断切歌。
        }),
      );
      return;
    }
    final gate = Completer<void>();
    final timer = Timer(const Duration(milliseconds: 500), () {
      // 到点仍未回包：当作写成功，直接放行（真机上总比卡死好）。
      if (!gate.isCompleted) gate.complete();
    });
    _volumeTimers.add(timer);
    try {
      unawaited(
        _player.setVolume(volume).then(
          (_) {
            if (!gate.isCompleted) gate.complete();
          },
          onError: (Object e, StackTrace s) {
            if (!gate.isCompleted) gate.completeError(e, s);
          },
        ),
      );
      await gate.future;
    } catch (_) {
      // 音量写不进去不该阻断切歌；下一次装载会重新对齐。
    } finally {
      timer.cancel();
      _volumeTimers.remove(timer);
    }
  }

  /// 当前是否该**跳过**淡出：加载中 / 出错 / 没在播时，用户要的是立刻切歌，
  /// 而不是再等 160ms 的淡出（那正是「失败态点下一首像卡住」的观感来源）。
  bool get _shouldSkipFade =>
      isLoading ||
      lastError != null ||
      !state.playing ||
      _player.processingState == ProcessingState.completed;

  /// 失败出口的统一收尾：按配置决定要不要自动切下一首。
  ///
  /// 必须**在 [_setError] 之前**调用（那里会把 `_shouldPlayAfterLoad` 清掉）。
  /// [autoplay] 与 `_shouldPlayAfterLoad` 同时为真，才说明这一轮原本是要放的。
  bool _shouldAutoNext({required bool autoplay}) {
    final cfg = state.smartFailover;
    if (!cfg.enabled || !cfg.autoNextOnError) return false;
    if (!autoplay || !_shouldPlayAfterLoad) return false;
    // 已经排了一轮自动切歌：别叠加第二条定时器。
    if (_autoNextScheduled) return false;
    // _failStreak 已经加过了：到上限就不再盲跳，否则坏队列会无限闪。
    if (failCapReached) return false;
    // 单曲队列 / 已是最后一回：没有「另一首」，绝不原地重试同一首坏歌。
    return _hasAnotherTrack();
  }

  bool _hasAnotherTrack() {
    final q = state.queue;
    final current = q.current;
    final next = q.peekNext(auto: false);
    if (next != null &&
        (current == null ||
            next.bookId != current.bookId ||
            next.epIndex != current.epIndex)) {
      return true;
    }
    if (state.bookId.isEmpty) return false;
    return state.epIndex < state.totalOf(state.bookId);
  }

  /// 极短延时后再切：给界面一帧时间从「加载中」回到失败态，也避开 _loadInternal
  /// 自己的收尾；切之前必须重新核对代号，用户中途点了别处就作废。
  void _scheduleAutoNext(int gen) {
    if (state.smartFailover.notifyAutoNext) {
      onToast?.call('播放失败，已自动切换下一首');
    }
    _autoNextScheduled = true;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 350), () {
        _autoNextScheduled = false;
        if (!_isCurrentLoad(gen) || _disposed) return;
        unawaited(next(auto: true));
      }),
    );
  }

  bool _autoNextScheduled = false;

  /// 失败态下手动切歌：立刻换目标，绝不 `_restartCurrent()` 重试同一首坏歌。
  Future<bool> _advanceAfterError({required bool forward}) async {
    if (lastError == null || _disposed) return false;
    final q = state.queue;
    final target = forward ? q.peekNext(auto: false) : q.peekPrev();
    final isOther =
        target != null &&
        !(target.bookId == state.bookId && target.epIndex == state.epIndex);
    if (isOther) {
      await _playQueueItem(target, allowHandoff: false);
      return true;
    }
    if (forward) {
      // 队列没目标时先拿首页列表补一次（音乐模式），仍没有就推进本书下一回。
      if (_promoteMusicSeed()) {
        final promoted = q.peekNext(auto: false);
        if (promoted != null &&
            !(promoted.bookId == state.bookId &&
                promoted.epIndex == state.epIndex)) {
          await _playQueueItem(promoted, allowHandoff: false);
          return true;
        }
      }
      final total = state.totalOf(state.bookId);
      if (total > 1 && state.epIndex < total) {
        await jumpTo(state.epIndex + 1);
        return true;
      }
      return false;
    }
    if (state.epIndex > 1) {
      await jumpTo(state.epIndex - 1);
      return true;
    }
    return false;
  }

  void _armStartFallback({int? gen}) {
    final g = gen ?? _gen;
    _startFallback?.cancel();
    _pausePending = false;
    _sawPlayingSinceStart = false;
    // 前台 600ms 不变；后台音频焦点 / IPC 慢，给 2500ms 再判决。
    final fallbackDelay = appInForeground.value
        ? const Duration(milliseconds: 600)
        : const Duration(milliseconds: 2500);
    _startFallback = Timer(fallbackDelay, () {
      if (!_isCurrentLoad(g) ||
          !_shouldPlayAfterLoad ||
          isLoading ||
          lastError != null ||
          !_hasLoadedCurrentTrack ||
          _player.playing) {
        _pausePending = false;
        return;
      }
      if (_pausePending) {
        unawaited(_adoptExternalPause());
        return;
      }
      unawaited(
        _playPlayer().catchError((e) {
          if (_isCurrentLoad(g)) _reloadAfterGlitch('播放失败: $e');
        }),
      );
    });
  }

  Future<void> _loadInternal(int gen, {bool autoplay = true}) async {
    _syncLxHubIfNeeded();
    unawaited(_flushListeningStats());
    // 移动网络省流：切歌前按节流窗口重探一次网络类型，确保 qualityOf 用的是
    // 当前链路；超时绝不阻塞装载。同步 qualityOf 语义完全不变。
    if (_lastNetworkRefreshAt == null ||
        DateTime.now().difference(_lastNetworkRefreshAt!) >
            _networkRefreshThrottle) {
      try {
        await refreshNetworkTransport().timeout(
          const Duration(milliseconds: 800),
        );
      } catch (_) {}
    }
    // 这段 await 之后可能已经被 dispose / 新一轮装载顶掉：再往下就会把
    // isLoading 置成 true 却没人负责复位。
    if (!_isCurrentLoad(gen)) return;
    final bookId = state.bookId;
    final ep = state.episode(bookId, state.epIndex);
    if (ep == null) {
      _setError('该回目不在音源库中');
      return;
    }
    // 切到不同曲目：底层还留着上一首的 audioSource，立即按停防止解析失败后
    // 旧歌继续漏音；用 pause() 而非 stop()，保住 AudioService 前台服务与 WakeLock/WifiLock。
    final targetKey = '$bookId:${ep.rid}';
    if (_loadedTrackKey != targetKey) {
      _loadedTrackKey = null;
      if (_player.audioSource != null) {
        await _pauseStaleTrack();
        if (!_isCurrentLoad(gen)) return;
      }
    }
    _bufferingStallTicks = 0;
    _readyStallTicks = 0;
    lastError = null;
    isLoading = true;
    // 新一轮装载：起播窗口从头计，上一轮遗留的 playing=false 帧不账算进来。
    _sawPlayingSinceStart = false;
    // 起播前冻住歌词时钟：autoplay 会乐观地把 state.playing 点亮好让播放按钮
    // 立刻响应，但 lyrics 必须等真实音频就绪才走。_effectivePlaying =
    // _playing && !_buffering，这里先钉 buffering，等真正起播 / 暂停 / 出错再复位。
    state.markBuffering(true);
    _outroFired = false;
    _preloader.stop();
    // 新一轮装载：上一条的预取作废，等这一条起播后重新排。
    _prefetchPending = false;
    _prefetchTimer?.cancel();
    _preloadBook = null;
    _preloadEp = null;
    _autoNextEp = null;
    _currentSourceId = null;
    _playingCachedFile = null;
    // 直链年龄从新一轮装载开始算；真正装进远程音源时再盖时间戳。
    _loadedRemoteAt = null;
    AudioCache.protectFile(null);
    currentQuality = null;
    currentQualityRid = null;
    // 新一轮装载：把上一条挂起的交接收干净（complete 由 [_cancelHandoff] 保证
    // 只发生一次），本轮自己的 isLoading 保持 true，等真正装好再落下。
    _cancelHandoff();
    _pendingSidecar = null;
    _preparedCrossfadeSource = null;
    _crossfadePrepPending = false;
    _crossfadePrepGen++;
    _cancelFade();
    _shouldPlayAfterLoad = autoplay;

    // 后台解析窗口：从这儿到 setAudioSource 完成都持有 CPU/Wi-Fi 保活锁，
    // finally 里必定释放（成功、失败、取消、superseded 全覆盖）。
    final heldLock = await _enterResolveLock();
    try {
    // 乐观立即反馈：切集或点击立即激活播放 UI 状态（但在真实加载成功前不跑表）
    if (autoplay) {
      state.markPlaying(true);
    }

    final savedResume = _failoverResume > Duration.zero
        ? _failoverResume
        : (state.resumePosition > Duration.zero
              ? state.resumePosition
              : (_resumeAfterFailure > Duration.zero
                    ? _resumeAfterFailure
                    : state.position));
    _loadResumeHint = savedResume;
    // 被踢掉的链路本轮不再试；两个一次性字段用完即清。
    //
    // 但 `includeMusicBuiltin: false` 时，一首歌可能只有 `lx-*` 这一条链路。
    // 此时把 _failoverFrom 也加进排除集，sources.resolve 会直接抛
    // 「没有可用的音源」；留它一条活路，靠 forceRefresh 拿一份新鲜直链。
    final from = _failoverFrom;
    final hasOtherSource = from != null &&
        sources.specs.any(
          (s) => s.id != from && (s.accepts?.call(ep.rid) ?? true),
        );
    final triedSourceIds = <String>{
      if (from != null && hasOtherSource) from,
    };
    _failoverFrom = null;
    _failoverResume = Duration.zero;
    final notifyBook = state.book(bookId);
    final cover = notifyBook?.cover ?? '';
    // 通知三行的取值规则在 [notifyLineOf]：音乐写歌手、有声书写书名。
    // 这里只搬，不再各自判断 —— 音乐书的「书名」字段装的就是歌名，直接拿它
    // 当第二行会把歌名印两遍。
    final line = notifyLineOf(
      rid: ep.rid,
      episodeTitle: ep.notifyTitle,
      bookTitle: notifyBook?.title ?? '',
      bookArtist: notifyBook?.artist ?? '',
    );
    MediaItem mediaItem(Uri? artUri) => MediaItem(
      id: '$bookId:${ep.rid}',
      title: line.title,
      artist: line.subtitle,
      album: line.album,
      artUri: artUri,
    );

    var loaded = false;
    Duration? loadedDuration;
    Object? lastLoadError;

    /// 本轮真正用于直连的远程直链；旁路缓存复用它，绝不重复解析一次。
    Resolved? activeResolved;

    // 本地曲目：rid 以 local: 开头时，URI 已经在 LocalMusicStore 的静态注册表
    // 里（content:// 或本机路径）。绝不走在线解析与边听边缓存。
    if (LocalTrack.isLocalRid(ep.rid)) {
      final uri = LocalMusicStore.uriForRid(ep.rid);
      if (uri == null || uri.isEmpty) {
        _setError('本地音频文件不存在');
        return;
      }
      try {
        final source = uri.startsWith('content://') || uri.startsWith('file://')
            ? AudioSource.uri(Uri.parse(uri), tag: mediaItem(null))
            : AudioSource.file(uri, tag: mediaItem(null));
        loadedDuration = await _applyAudioSource(source);
        if (!_isCurrentLoad(gen)) return;
        loaded = true;
      } catch (e) {
        if (!_isCurrentLoad(gen)) return;
        lastLoadError = e;
      }
    }

    // Resolve Internet URLs only after trying the completed local file.
    if (!loaded && audioCache) {
      String? cached;
      try {
        cached = await AudioCache.ready(bookId, ep.rid);
      } on FileSystemException {
        // Storage unavailable: fall back to streaming.
      }
      if (!_isCurrentLoad(gen)) return;
      if (cached != null) {
        try {
          final artPath = await CoverCache.cachedPathFor(cover);
          if (!_isCurrentLoad(gen)) return;
          // 缓存未命中时不能直接把锁屏/通知封面留空：在线封面 URL 原样
          // 交给 MediaItem，平台端还能自己取一次网络图。
          final artUri = artPath != null && artPath.isNotEmpty
              ? Uri.file(artPath)
              : (cover.startsWith('http') ? Uri.tryParse(cover) : null);
          loadedDuration = await _applyAudioSource(
            AudioSource.file(cached, tag: mediaItem(artUri)),
          );
          if (!_isCurrentLoad(gen)) return;
          final duration = loadedDuration;
          loaded = duration == null || !_isPreview(ep, duration);
          if (loaded) {
            _playingCachedFile = File(cached);
            AudioCache.protectFile(_playingCachedFile);
          }
        } catch (_) {
          if (!_isCurrentLoad(gen)) return;
        }
        if (!loaded) await AudioCache.drop(File(cached));
      }
    }
    if (!_isCurrentLoad(gen)) return;

    // Resolve and cache the notification artwork concurrently on the online path.
    final artFuture = !loaded && cover.isNotEmpty
        ? CoverCache.pathFor(cover)
        : Future<String?>.value(null);
    final candidateCount = sources.specs.length;
    if (loaded) {
      final duration = loadedDuration;
      if (duration != null &&
          duration > Duration.zero &&
          !_isPreview(ep, duration)) {
        state.duration = duration;
      }
    }
    final smartRequest = !loaded ? smartRequestFor(notifyBook, ep) : null;
    final crossRequest = !loaded && smartRequest == null && crossSourceEnabled
        ? crossRequestFor(notifyBook, ep)
        : null;

    // ── 智能换源（有 LX 脚本时的唯一在线解析路径）────────────────────────
    //
    // 逐 (平台, 脚本, 档位) 独立解析 + 探测：母带档位不符只跳过这一个点，
    // 同平台的其他脚本与 320K/128K 完全不受影响。全程带 isCancelled：用户
    // 一切歌，旧解析立刻放弃，不霸占 QuickJS、也不回写旧结果。
    var smartTried = false;
    if (!loaded && smartRequest != null) {
      smartTried = true;
      _smartGen = gen;
      // 后台冷网络的瞬时抖动不该让唯一可用脚本冷却 2 分钟；但只要还有一条
      // 可用脚本就别冤枉已经冷却的坏脚本，仅在「全军覆没」时放行一次重试。
      if (!appInForeground.value) {
        final platform = smartRequest.platform;
        final lxSource =
            platform == null ? null : LxSourceHub.lxCodeOf(platform);
        if (lxSource != null) lxHub?.ensureAnyAvailable(lxSource);
      }
      try {
        // 后台给智能换源 65s 总预算（前台维持 28s），配合更长的单脚本超时。
        final SmartMusicResolver resolver = appInForeground.value
            ? smartResolver
            : smartResolver.fork(budget: const Duration(seconds: 65));
        SmartHit hit = await resolver.resolve(smartRequest);
        if (!_isCurrentLoad(gen)) return;
        state.logEvent(
          '智能换源：${hit.platform.label}/${hit.script.name} '
          '${hit.actualTier.label}',
        );
        for (final msg in hit.notifications(state.smartFailover)) {
          onToast?.call(msg);
        }
        final artPath = await artFuture;
        if (!_isCurrentLoad(gen)) return;
        final artUri = artPath != null
            ? Uri.file(artPath)
            : (cover.isEmpty ? null : Uri.tryParse(cover));

        // 坏缓存 / 预览直链不能只靠内置兜底：立刻失效这一 rid，命中缓存时
        // 再新鲜解析一次，尽量在同一次装载里救回来。
        Future<Duration?> setSource(SmartHit candidate) async {
          final spec = lxHub?.specForPlatform(candidate.platform);
          if (spec == null && sources.specs.isEmpty) return null;
          final resolved = Resolved(
            candidate.url,
            spec ?? sources.specs.first,
            0,
            headers: spec?.headers ?? const <String, String>{},
            quality: candidate.actualTier,
          );
          final duration = await _setRemoteSource(
            resolved: resolved,
            bookId: bookId,
            episode: ep,
            tag: mediaItem(artUri),
            gen: gen,
          );
          if (!_isCurrentLoad(gen)) return duration;
          activeResolved = resolved;
          return duration;
        }

        bool isBad(SmartHit candidate, Duration? duration) =>
            duration == null || _isPreview(ep, duration);
        try {
          loadedDuration = await setSource(hit);
        } on Object {
          if (!_isCurrentLoad(gen)) return;
          smartResolver.invalidateHit(ep.rid);
          // 复用缓存的 URL 403/404/超时：不重试一次新鲜解析就永远拿不到
          // 可用直链 —— 旧代码直接跳到外层 catch，缓存还留着死地址。
          if (!hit.reusedCache) rethrow;
          final fresh = await resolver.resolve(smartRequest);
          if (!_isCurrentLoad(gen)) return;
          hit = fresh;
          try {
            loadedDuration = await setSource(fresh);
          } on Object {
            smartResolver.invalidateHit(ep.rid);
            rethrow;
          }
        }
        if (!_isCurrentLoad(gen)) return;
        if (isBad(hit, loadedDuration)) {
          final reused = hit.reusedCache;
          smartResolver.invalidateHit(ep.rid);
          if (reused) {
            final fresh = await resolver.resolve(smartRequest);
            if (!_isCurrentLoad(gen)) return;
            hit = fresh;
            loadedDuration = await setSource(fresh);
            if (!_isCurrentLoad(gen)) return;
            if (isBad(fresh, loadedDuration)) {
              smartResolver.invalidateHit(ep.rid);
            }
          }
        }
        if (loadedDuration != null && _isPreview(ep, loadedDuration)) {
          lastLoadError = SourceException(
            '${hit.script.name} 只返回 ${loadedDuration.inSeconds}s 提示音',
          );
        } else {
          final spec = lxHub?.specForPlatform(hit.platform);
          if (spec != null) {
            sources.markAudioLoaded(
              spec.id,
              hit.url,
              ep.rid,
              0,
              wanted: qualityOf(ep.rid),
              actual: hit.actualTier,
            );
          }
          _currentSourceId = spec?.id;
          currentQuality = hit.actualTier;
          currentQualityRid = ep.rid;
          // 跨平台换源命中时把实际播放平台的 rid 同步给歌词控制器，走实际平台官方词。
          state.markActivePlaybackRid(hit.switchedPlatform ? hit.rid : '');
          lastLoadError = null;
          loaded = true;
          debugPrint('[智能换源] $hit');
        }
      } on SmartFailoverCancelled {
        return;
      } on Object catch (e) {
        if (!_isCurrentLoad(gen)) return;
        lastLoadError = e;
        // 失败打点：500ms 内拿不到诊断就彻底沉默。非 Android / 单测里
        // readBackgroundNetworkDiag 返回 null，不会写日志也不会抛异常。
        _logBackgroundDiagIfNeeded();
      }
    }

    // 智能换源失败后并非绝路：只要还有未被尝试的内置音源接受该 rid，就降级
    // 走一轮内置链路。LX 脚本这一轮已经跑过，绝不再重复执行。
    Object? smartError;
    final hasBuiltInFallback = smartTried &&
        sources.specs.any(
          (s) =>
              !s.id.startsWith(kLxSpecPrefix) &&
              !triedSourceIds.contains(s.id) &&
              (s.accepts?.call(ep.rid) ?? true),
        );
    if (!loaded && (!smartTried || hasBuiltInFallback)) {
      if (smartTried && hasBuiltInFallback) {
        smartError = lastLoadError;
        // 凡是这一轮试过的 lx- 脚本链路全部排除，避免第二次执行。
        triedSourceIds.addAll(
          sources.specs
              .where((s) => s.id.startsWith(kLxSpecPrefix))
              .map((s) => s.id),
        );
      }
      for (var attempt = 0; !loaded && attempt <= candidateCount; attempt++) {
        if (!_isCurrentLoad(gen)) return;

        final Resolved resolved;
        String? crossHitRid;
        if (attempt == candidateCount) {
          if (crossRequest == null) break;
          try {
            final hit = await crossSource.resolve(
              crossRequest,
              platforms: musicPlatforms(),
              isCancelled: () => !_isCurrentLoad(gen),
            );
            if (!_isCurrentLoad(gen)) return;
            resolved = hit.resolved;
            crossHitRid = hit.rid;
            debugPrint(
              '[换源] 跨到 ${hit.platform.label} rid=${hit.rid} '
              '请求 ${hit.tier.label} 实得 ${hit.resolved.quality?.label ?? '未知'}',
            );
            state.logEvent('跨平台换源：${hit.platform.label} ${hit.tier.label}');
          } catch (e) {
            if (!_isCurrentLoad(gen)) return;
            lastLoadError = e;
            break;
          }
        } else {
          try {
            resolved = await sources.resolve(
              ep.rid,
              excludedSourceIds: triedSourceIds,
              forceRefresh: triedSourceIds.isNotEmpty,
              quality: qualityOf(ep.rid),
              isCancelled: () => !_isCurrentLoad(gen),
            );
          } catch (e) {
            if (!_isCurrentLoad(gen)) return;
            lastLoadError = e;
            // 原平台没链路了：别直接放弃，下一轮换成跨平台兜底。
            if (crossRequest == null) break;
            attempt = candidateCount - 1;
            continue;
          }
        }

        if (!_isCurrentLoad(gen)) return;
        final source = resolved.source;
        triedSourceIds.add(source.id);

        try {
          final artPath = await artFuture;
          if (!_isCurrentLoad(gen)) return;
          final artUri = artPath != null
              ? Uri.file(artPath)
              : (cover.isEmpty ? null : Uri.tryParse(cover));
          loadedDuration = await _setRemoteSource(
            resolved: resolved,
            bookId: bookId,
            episode: ep,
            tag: mediaItem(artUri),
            gen: gen,
          );
          if (!_isCurrentLoad(gen)) return;
          activeResolved = resolved;

          // A decodable file can still be a truncated preview.
          if (loadedDuration != null && _isPreview(ep, loadedDuration)) {
            lastLoadError = SourceException(
              '${source.label} 只返回 ${loadedDuration.inSeconds}s 提示音',
            );
            sources.markAudioFailed(
              source.id,
              ep.rid,
              '提示音 ${loadedDuration.inSeconds}s',
            );
            debugPrint(
              '[音源] ${source.label} 只有 ${loadedDuration.inSeconds}s，'
              '判定为提示片，继续降级',
            );
            continue;
          }

          // 音频真正成功加载！记录实测成功并缓存有效直链
          sources.markAudioLoaded(
            source.id,
            resolved.url,
            ep.rid,
            resolved.ms,
            wanted: qualityOf(ep.rid),
            actual: resolved.quality,
          );
          _currentSourceId = source.id;
          currentQuality = resolved.quality;
          currentQualityRid = ep.rid;
          state.markActivePlaybackRid(crossHitRid ?? '');
          lastLoadError = null;
          loaded = true;
          debugPrint(
            '[音源] ${resolved.source.label} ${resolved.ms}ms rid=${ep.rid}',
          );
          break;
        } catch (e) {
          if (!_isCurrentLoad(gen)) return;
          lastLoadError = e;
          // 标记失败并让该 rid 的缓存失效，继续尝试下一条链路
          sources.markAudioFailed(source.id, ep.rid, '$e');
        }
      }
    }

    if (!_isCurrentLoad(gen)) return;
    // 内置兜底也失败时别把智能换源的真实失败原因冲掉（它通常信息量更大）。
    // 命中成功时 loaded 已为 true，lastLoadError 早已被清成 null，这里不干预。
    if (!loaded && smartError != null) lastLoadError = smartError;

    // 所有成功装载路径（本地 / 缓存 / 智能换源 / 直连）在此汇合：现在底层
    // 才是真正装上了当前曲目，才允许沿用这条通道起播。
    if (loaded) _loadedTrackKey = targetKey;

    if (!loaded) {
      _failStreak += 1;
      // _setError 会清播放意图，先快照：只有「本来就想放 + 在后台」才记自愈。
      final intended = autoplay && _shouldPlayAfterLoad;
      // 自动下一首的判据必须在 _setError 之前取：那里会把播放意图清掉。
      final autoNext = _shouldAutoNext(autoplay: autoplay);
      // 失败断点在内存单独保留，避免把无声的假进度写入持久化。
      _resumeAfterFailure = savedResume > Duration.zero
          ? savedResume
          : (state.position > Duration.zero ? state.position : Duration.zero);
      state.resumePosition = _resumeAfterFailure;
      state.position = Duration.zero;
      state.duration = Duration.zero;
      _setError(
        lastLoadError is SourceException
            ? lastLoadError.message
            : '音频加载失败: $lastLoadError',
      );
      if (intended && !appInForeground.value) _failedWhileIntendingPlay = true;
      if (autoNext) _scheduleAutoNext(gen);
      return;
    }

    lastError = null;
    _failedWhileIntendingPlay = false;
    // 只有远程直连成功的这一轮才挂旁路缓存本地文件 / 缓存命中 / 本地曲目不重复落盘。
    final sidecarResolved = activeResolved;
    if (audioCache && sidecarResolved != null && _playingCachedFile == null) {
      _pendingSidecar = (
        bookId: bookId,
        ep: ep,
        resolved: sidecarResolved,
      );
    }
    _schedulePrefetch();
    // 记下本轮要预加载的对象，等起播后由 [_runPrefetch] 真正开下。
    _preloadBook = notifyBook;
    _preloadEp = ep;

    try {
      await _player.setSpeed(state.speed);
      if (!_isCurrentLoad(gen)) return;

      final totalDuration =
          loadedDuration ??
          _player.duration ??
          (ep.duration > 0 ? Duration(seconds: ep.duration) : Duration.zero);

      // 计算起始播放位置：优先断点续听，其次跳过片头
      Duration startPos = Duration.zero;
      if (savedResume > Duration.zero) {
        state.resumePosition = Duration.zero;
        _resumeAfterFailure = Duration.zero;
        if (totalDuration == Duration.zero ||
            savedResume < totalDuration - const Duration(seconds: 3)) {
          startPos = savedResume;
        }
      } else if (state.skipIntro &&
          shouldApplyIntroOutroSkip(
            rid: ep.rid,
            totalEpisodes: state.totalOf(bookId),
          )) {
        if (totalDuration == Duration.zero ||
            totalDuration > const Duration(seconds: 60)) {
          startPos = const Duration(seconds: 15);
        }
      }

      // 跳片头或断点 seek 必须在起播与出声前完成，绝不在开播后泄露片头杂音
      if (startPos > Duration.zero) {
        await _player.seek(startPos);
        if (!_isCurrentLoad(gen)) return;
        state.position = startPos;
        state.duration = totalDuration;
        state.notifyStateChanged();
      } else if (totalDuration > Duration.zero) {
        state.position = Duration.zero;
        state.duration = totalDuration;
        state.notifyStateChanged();
      }

      if (!_isCurrentLoad(gen)) return;

      // 准备音量：淡入模式先静音
      if (state.crossFade) {
        _appliedVolume = 0.0;
        await _setVolumeSafe(0.0);
      } else {
        _appliedVolume = effectiveVolume;
        await _applyEffectiveVolume();
      }

      if (!_isCurrentLoad(gen)) return;

      // 装载期间用户从通知 / 线控按过暂停：这一轮绝不能把暂停顶回去。
      // 只认自己那一轮的代号 —— 用户中途又点了别的回目，旧账不跟到新一轮上。
      if (_externalPauseGen == gen) {
        _externalPauseGen = null;
        _shouldPlayAfterLoad = false;
        state.logEvent('装载中被外部暂停，本回停在暂停态');
      }

      // 关键：以 _shouldPlayAfterLoad 为准，不检查 state.playing
      if (!_shouldPlayAfterLoad) {
        _cancelFade();
        _appliedVolume = effectiveVolume;
        try {
          await _applyEffectiveVolume();
        } catch (_) {}
        // 停在暂停态：没有音频要起播，立刻解冻歌词时钟。
        state.markBuffering(false);
        state.markPlaying(false);
        isLoading = false;
        return;
      }

      // 先把 isLoading 落下，再调 _playPlayer()：底层可能在 play() 里同步
      // 吐出 playing=true / ready（FakeAudioPlayer 就是），那几帧必须让 _stSub
      // 收得到，才能把_buffering 复位、歌词时钟正常起跑。若等 _playPlayer()
      // 之后再落 isLoading，那些帧被「装载中」守卫丢掉，buffering 会卡住。
      isLoading = false;
      // 启动播放（关键：不 await play()，否则在 just_audio 中会一直阻塞至暂停或播完！）
      unawaited(
        _playPlayer().catchError((e) {
          if (_isCurrentLoad(gen)) _setError('播放失败: $e');
        }),
      );

      // 若底层在 _playPlayer() 里已同步进入 ready 且 playing，则 _stSub 已经把
      // buffering 复位；否则保持 buffering=true，等真实的 playerStateStream /
      // positionStream 到达后再解冻（见 _stSub / _posSub）。
      if (_player.playing &&
          _player.processingState == ProcessingState.ready &&
          state.buffering) {
        state.markBuffering(false);
      }
      state.markPlaying(true);
      state.logEvent(
        '起播 ${_sourceLogLabel(ep)} · ${_startLogTitle(notifyBook, ep)}',
      );
      _armStartFallback(gen: gen);
      // 装载成功＝这一轮故障告一段落，重试额度还回去。
      _glitchRetries = 0;
      _rebuilds = 0;
      _pendingGlitch = null;
      _failStreak = 0;
      _armStallWatch();

      if (state.crossFade) {
        unawaited(
          _rampVolume(effectiveVolume, ms: _trackFadeInMs, expectedGen: gen),
        );
      }
    } catch (e) {
      if (!_isCurrentLoad(gen)) return;
      _failStreak += 1;
      // _setError 之前取意图（它随后会把 _shouldPlayAfterLoad 清掉）。
      final intended = autoplay && _shouldPlayAfterLoad;
      final autoNext = _shouldAutoNext(autoplay: autoplay);
      _resumeAfterFailure = savedResume > Duration.zero
          ? savedResume
          : state.position;
      state.resumePosition = _resumeAfterFailure;
      state.position = Duration.zero;
      state.duration = Duration.zero;
      _setError('音频准备失败: $e');
      if (intended && !appInForeground.value) _failedWhileIntendingPlay = true;
      if (autoNext) _scheduleAutoNext(gen);
    } finally {
      _drainPendingGlitch(gen);
    }
    } finally {
      // 与上面的 _enterResolveLock 配对：任何提前 return / 异常都会走到这里。
      if (heldLock) await _leaveResolveLock();
    }
  }

  /// 装载期间攒下的故障请求在这里补刀。
  void _drainPendingGlitch(int gen) {
    final pending = _pendingGlitch;
    if (pending == null || !_isCurrentLoad(gen)) return;
    _pendingGlitch = null;
    unawaited(_reloadAfterGlitch(pending));
  }

  /// 音量斜坡（切集淡入淡出）。[target] 是**最终写入播放器的音量**，
  /// Sound Check 由调用方在 [effectiveVolume] 里乘过一次，这里绝不重复乘。
  /// 关掉开关时直接跳到目标音量。
  Future<bool> _rampVolume(
    double target, {
    int ms = 480,
    int? expectedGen,
  }) async {
    final fadeGen = ++_fadeGen;
    // 测试不变量：只记录非零目标（Sound Check 增益只乘一次）。
    if (target > 0) debugRampTargets.add(target);
    if (!state.crossFade || ms <= 0) {
      if (target > 0) {
        try {
          await _applyEffectiveVolume();
        } catch (_) {
          return false;
        }
      }
      return true;
    }
    final steps = (ms / 16).round().clamp(6, 30);
    final from = _appliedVolume;
    if ((target - from).abs() < 1e-6) {
      _appliedVolume = target;
      try {
        await _setVolumeSafe(target);
      } catch (_) {
        return false;
      }
      return true;
    }
    final stepDuration = Duration(milliseconds: (ms / steps).round().clamp(1, ms));
    final sw = Stopwatch()..start();
    for (var i = 1; i <= steps; i++) {
      if (_disposed ||
          fadeGen != _fadeGen ||
          (expectedGen != null && expectedGen != _gen)) {
        return false;
      }
      final elapsedT = sw.elapsedMilliseconds / ms;
      final t = (i / steps > elapsedT ? i / steps : elapsedT).clamp(0.0, 1.0);
      final v = perceptualFadeVolume(from, target, t);
      _appliedVolume = v;
      try {
        await _setVolumeSafe(v);
      } catch (_) {
        return false;
      }
      if (t >= 1.0 || i == steps) {
        break;
      }
      await Future<void>.delayed(stepDuration);
      if (_disposed ||
          fadeGen != _fadeGen ||
          (expectedGen != null && expectedGen != _gen)) {
        return false;
      }
    }
    if (!_disposed &&
        fadeGen == _fadeGen &&
        (expectedGen == null || expectedGen == _gen)) {
      _appliedVolume = target;
      return true;
    }
    return false;
  }

  /// 换回目前的淡出（把音量在 200ms 内压到 0，避免硬切）。
  ///
  /// 整段加 800ms 上限：底层音量通道半死时淡出会永远等下去，切歌就卡在
  /// 「旧歌还在响、新歌不来」的那一帧。
  Future<void> _fadeOut(int gen) async {
    if (!state.crossFade || _appliedVolume <= 0.001) return;
    try {
      await _rampVolume(
        0.0,
        ms: _switchFadeOutMs,
        expectedGen: gen,
      ).timeout(const Duration(milliseconds: 800));
    } catch (_) {
      // 超时 / 通道异常：直接进入装载，声音由接下来的 setAudioSource 接管。
    }
  }

  Future<void> play() async {
    state.cancelPendingPlay();
    _failedWhileIntendingPlay = false;
    _bufferingStallTicks = 0;
    _readyStallTicks = 0;
    final resumingMidFadeOut = _fadingOutToPause && _player.playing;
    final loadGen = _gen;
    crossfade.cancel();
    _preparedCrossfadeSource = null;
    _crossfadePrepPending = false;
    _crossfadePrepGen++;
    // 用户主动点播放 = 新一轮「播完继续自动进下一首」：清掉上一次因为撞到
    // 队列边界而设下的闸门，否则重播这一首播完就再也不自动切下一首了。
    _autoNextEp = null;
    // 用户自己按了播放：装载期间记下的那次外部暂停到此作废，别在起播闸门上
    // 又把这一次播放吞掉。
    _externalPauseGen = null;
    _pausedBeforeInterruption = false;
    _resumeAfterInterruption = false;
    if (!_hasLoadedCurrentTrack ||
        lastError != null ||
        _remoteUrlLikelyExpired) {
      state.logEvent('点播放（重新装载）');
      if (state.resumePosition == Duration.zero &&
          state.position > Duration.zero) {
        state.resumePosition = state.position;
      }
      if (_remoteUrlLikelyExpired) {
        final staleRid = _currentRid;
        smartResolver.invalidateHit(staleRid);
        sources.invalidate(staleRid);
      }
      await load(autoplay: true);
      return;
    }
    lastError = null;
    _shouldPlayAfterLoad = true;
    // 从暂停态续播但底层还在 loading/buffering：歌词时钟先冻住，
    // 等真实 ready 帧到了再走（_stSub / _posSub 会复位）。
    if (_player.processingState == ProcessingState.loading ||
        _player.processingState == ProcessingState.buffering) {
      state.markBuffering(true);
    }
    state.markPlaying(true);
    state.logEvent('点播放（沿用现有通道）');
    if (state.crossFade) {
      _cancelFade();
      if (resumingMidFadeOut) {
        // 从暂停淡出的中途被拉回来：保住当前音量，按剩余比例续入。
        final target = effectiveVolume;
        final remaining = target > 0.001
            ? (1.0 - (_appliedVolume / target).clamp(0.0, 1.0))
            : 1.0;
        final fadeMs =
            (_resumeFadeInMs * remaining).round().clamp(80, _resumeFadeInMs);
        unawaited(_rampVolume(target, ms: fadeMs, expectedGen: loadGen));
      } else {
        _appliedVolume = 0.0;
        try {
          await _setVolumeSafe(0.0);
        } catch (_) {}
        // 归零音量期间用户可能已暂停或切歌，别再把新的一轮拉起播放。
        if (_disposed || !_shouldPlayAfterLoad || _gen != loadGen) return;
      }
    }
    try {
      _armStartFallback();
      unawaited(
        _playPlayer().catchError((e) {
          // 这里只管「用户按了播放却没响」。门槛放宽到只看 _disposed：
          // 之前还要求 _shouldPlayAfterLoad 与 state.playing 同时为真，
          // 而那两位在出错路径里会被提前改掉，结果是吞掉错误、界面纹丝不动。
          if (!_disposed) _reloadAfterGlitch('播放失败: $e');
        }),
      );
      // 用户就在屏幕前，2.5 秒不动就重判一次，别让他干等 9 秒。
      _armStallWatch(window: _quickStallWindow);
      if (state.crossFade) {
        if (!resumingMidFadeOut) {
          unawaited(
            _rampVolume(effectiveVolume,
                ms: _resumeFadeInMs, expectedGen: loadGen),
          );
        }
      }
    } catch (e) {
      // 同步抛错（例如实例已被释放）走同一条自愈路径，别只把句子挂到界面上。
      if (!_disposed) _reloadAfterGlitch('播放失败: $e');
    }
  }

  Future<void> pause({
    bool userInitiated = true,
    bool fadeOut = true,
  }) async {
    if (userInitiated) state.cancelPendingPlay();
    // 用户重复点暂停：第一次的平滑淡出正在进行，直接返回，不能在 else 分支
    // 把音量猛地拉回 effectiveVolume；但系统中断/耳机拔出必须打断淡出立即暂停。
    if (_fadingOutToPause && userInitiated && fadeOut) return;
    _failedWhileIntendingPlay = false;
    unawaited(_flushListeningStats());
    final wasHandoff = _handoffCompleter != null;
    final shouldFadeOut = userInitiated &&
        fadeOut &&
        state.crossFade &&
        !wasHandoff &&
        !_shouldSkipFade &&
        _hasLoadedCurrentTrack &&
        _appliedVolume > 0.001;
    final loadGen = _gen;
    // 交叉淡化交接途中按暂停：safe complete + 把 isLoading 复位，绝不能卡住。
    _cancelHandoff(
      clearLoading: wasHandoff,
      userCancel: true,
    );
    _preparedCrossfadeSource = null;
    _crossfadePrepPending = false;
    _crossfadePrepGen++;
    state.logEvent('点暂停');
    // 用户亲自按的暂停 = 明确不想放：把「中断结束是否续播」也一并取消。
    // 系统中断触发的 pause(userInitiated: false) 不清它，留给中断结束后续播。
    if (userInitiated) _cancelInterruptionResume();
    _shouldPlayAfterLoad = false;
    // 用户按暂停：歌词时钟必须解冻（否则缓冲态残留会让歌词一直停着）。
    state.markBuffering(false);
    state.markPlaying(false);
    _externalPauseGen = null;
    _bufferingStallTicks = 0;
    _readyStallTicks = 0;
    _startFallback?.cancel();
    _pausePending = false;
    _sawPlayingSinceStart = false;
    _stallTimer?.cancel();
    if (shouldFadeOut) {
      final effective = effectiveVolume;
      final ratio = effective > 0.001
          ? (_appliedVolume / effective).clamp(0.25, 1.0)
          : 1.0;
      final fadeMs =
          (_pauseFadeOutMs * ratio).round().clamp(60, _pauseFadeOutMs);
      _fadingOutToPause = true;
      try {
        await _rampVolume(
          0.0,
          ms: fadeMs,
          expectedGen: loadGen,
        ).timeout(
          const Duration(milliseconds: 800),
          onTimeout: () => true,
        );
      } catch (_) {
        // 音量通道异常：按下面的守卫继续完成暂停。
      } finally {
        _fadingOutToPause = false;
      }
      // 淡出期间用户又按了播放 / 切了歌：绝不能把新的一轮按停。
      if (_disposed || _shouldPlayAfterLoad || _gen != loadGen) return;
      if (!isLoading && lastError == null) {
        await state.savePlayback(force: true);
      }
      if (_disposed || _shouldPlayAfterLoad || _gen != loadGen) return;
      _selfPausing = true;
      try {
        await _player.pause();
      } catch (e) {
        debugPrint('pause error: $e');
      } finally {
        _selfPausing = false;
      }
      // 暂停完成后把音量还原，避免外部/非淡入续播时一直静音。
      if (!_disposed && !_shouldPlayAfterLoad && _gen == loadGen) {
        try {
          _appliedVolume = effectiveVolume;
          await _applyEffectiveVolume();
        } catch (_) {}
        state.markPlaying(false);
      }
    } else {
      _cancelFade();
      _appliedVolume = effectiveVolume;
      try {
        await _applyEffectiveVolume();
      } catch (_) {}
      // 与淡出分支一致：音量通道 await 期间用户可能又点了播放 / 切歌。
      if (_disposed || _shouldPlayAfterLoad || _gen != loadGen) return;
      if (!isLoading && lastError == null) {
        await state.savePlayback(force: true);
      }
      if (_disposed || _shouldPlayAfterLoad || _gen != loadGen) return;
      _selfPausing = true;
      try {
        await _player.pause();
      } catch (e) {
        debugPrint('pause error: $e');
      } finally {
        _selfPausing = false;
      }
      if (!_shouldPlayAfterLoad && _gen == loadGen) {
        state.markPlaying(false);
      }
    }
  }

  Future<void> toggle() async {
    if (state.playing) {
      await pause();
    } else {
      if (lastError != null || _player.audioSource == null) {
        await load(autoplay: true);
      } else {
        await play();
      }
    }
  }

  /// 重试当前回目（清理错误、重新走音源调度与加载）。
  Future<void> retry() {
    _failedWhileIntendingPlay = false;
    // 手动重试必须绕过上一轮留下的冷却和死缓存。
    sources.clearCooldowns();
    lxHub?.resetCooldowns();
    final rid = _currentRid;
    if (rid.isNotEmpty) {
      smartResolver.invalidateHit(rid);
      sources.invalidate(rid);
    }
    return _reloadCurrent(autoplay: true, reason: '点重试');
  }

  /// 回前台时补一次自愈：刷新网络状态并清理可能半开的共享连接池、核对睡眠定时、
  /// 并在「后台装载失败 + 用户本来就想放 + 现在没有主动暂停」时自动续播。
  Future<void> onAppResumed() async {
    _checkSleepDeadline();
    // 回前台立刻重探网络类型并重置共享连接池，避免后台发生 Wi-Fi↔蜂窝切换后
    // 首次自愈撞上半开 socket 或沿用陈旧网络策略。
    try {
      await refreshNetworkTransport();
    } catch (_) {}
    Preloader.resetHttpClient();
    CoverCache.resetHttpClient();
    // 回前台先解冻被失败冷却的脚本/链路，让自愈能立刻重试；只清冷却时间窗，
    // 已学到的权重和延迟统计保留，调度排序不会因此失忆。
    lxHub?.resetCooldowns();
    sources.clearCooldowns();
    if (_disposed ||
        isLoading ||
        !_failedWhileIntendingPlay ||
        lastError == null ||
        state.playing) {
      return;
    }
    _failedWhileIntendingPlay = false;
    _failStreak = 0;
    _glitchRetries = 0;
    state.logEvent('回前台自动续播');
    await load(autoplay: true);
  }

  /// 音质档改过之后，把当前这首按新档重换一次。
  ///
  /// 先 [SourceRouter.invalidate] 再去解析：缓存里的直链是**按请求档**存的，
  /// 作废之前 resolve 会命中旧档那条，界面写着「已切到 128k」而耳朵听到的
  /// 还是无损 —— 这种「设置了却没生效」比不做更糟。
  ///
  /// 原来暂停着就不趁这次自动播：换档是设置动作，不是播放动作。
  Future<void> reloadForQuality(String rid) async {
    if (rid.isEmpty) return;
    // 先停掉这一集的旁路下载并撤销挂起的落盘任务：否则旧档的 writer 会把
    // .part 重新 rename 成正式 .audio，刚删掉的旧档缓存又被写回来。
    _preloader.stop();
    _pendingSidecar = null;
    sources.invalidate(rid);
    // 边听边缓存是按 rid 存的、不看档位：不先丢掉这份，新档永远被旧档的本地
    // 文件顶掉 —— 用户会以为「切了没反应」，比不做更糟。
    // forcePart: true 连正在写的 .part 一起删，彻底清掉旧档残留。
    if (audioCache) {
      await AudioCache.dropEpisode(state.bookId, rid, forcePart: true);
    }
    await _reloadCurrent(autoplay: state.playing, reason: '切音质');
  }

  /// 事务式切档：先静默解析新档直链，装载成功才丢旧缓存并续播；失败自动回滚。
  ///
  /// 设置页仍走 [reloadForQuality]（允许降级出声）；这里给播放页用——正在出声时
  /// 绝不先删缓存/清播放，宁可保持原档也不断歌。
  Future<QualitySwitchResult> switchQuality(
    String rid,
    MusicQuality target,
  ) async {
    if (_disposed || rid.isEmpty) {
      return QualitySwitchResult(
        status: QualitySwitchStatus.cancelled,
        wanted: target,
      );
    }
    final snapBookId = state.bookId;
    final snapEpIndex = state.epIndex;
    final ep = state.episode(snapBookId, snapEpIndex);
    if (ep == null || ep.rid != rid) {
      return QualitySwitchResult(
        status: QualitySwitchStatus.cancelled,
        wanted: target,
      );
    }
    final previousQuality = currentQualityRid == rid ? currentQuality : null;
    final hasLivePlayback =
        _hasLoadedCurrentTrack && lastError == null && !isLoading;

    // 没在出声（报错/未装载）：没有原音质可保，走老链路允许降级出声。
    // 由调用方在 switched 时提交偏好，这里先把 target 显式塞进解析用的 spec，
    // 保证 reloadForQuality 的 qualityOf(rid) 读到的就是目标档。
    if (!hasLivePlayback) {
      final savedSpec = state.musicQualitySpec;
      final fromRid = MusicQualityPrefs.decode(savedSpec).forRid(rid);
      if (fromRid != target) {
        state.musicQualitySpec = MusicQualityPrefs.decode(savedSpec)
            .withQuality(MusicPlatform.fromRid(rid) ?? MusicPlatform.netease, target)
            .encode();
      }
      await reloadForQuality(rid);
      if (lastError != null) state.musicQualitySpec = savedSpec;
      return QualitySwitchResult(
        status: lastError != null
            ? QualitySwitchStatus.failed
            : QualitySwitchStatus.switched,
        wanted: target,
        actual: currentQualityRid == rid ? currentQuality : null,
        previous: previousQuality,
        error: lastError,
      );
    }

    final startGen = _gen;
    bool isCancelled() =>
        _disposed ||
        _gen != startGen ||
        state.bookId != snapBookId ||
        state.epIndex != snapEpIndex ||
        state.episode(state.bookId, state.epIndex)?.rid != rid;

    // ── 第 1 步：后台静默解析，不碰 _player、不删缓存 ────────────────────
    late final Resolved resolved;
    late final MusicQuality actualTier;
    String? newPlaybackRid;
    SourceSpec? spec;
    try {
      final smartReq = smartRequestFor(
        state.book(snapBookId),
        ep,
        isCancelled: isCancelled,
      );
      if (smartReq != null) {
        // 严格档：跨脚本/跨平台都允许，但禁止擅自退成更低的有损档。
        final strictReq = SmartFailoverRequest(
          title: smartReq.title,
          artist: smartReq.artist,
          rid: smartReq.rid,
          wanted: target,
          seconds: smartReq.seconds,
          config: smartReq.config.copyWith(
            qualityMode: QualityFallbackMode.off,
          ),
          scripts: smartReq.scripts,
          isCancelled: smartReq.isCancelled,
        );
        final hit = await smartResolver
            .fork(maxAttempts: 12, budget: const Duration(seconds: 15))
            .resolve(strictReq);
        if (isCancelled()) {
          return QualitySwitchResult(
            status: QualitySwitchStatus.cancelled,
            wanted: target,
          );
        }
        spec = lxHub?.specForPlatform(hit.platform);
        resolved = Resolved(
          hit.url,
          spec ??
              (sources.specs.isNotEmpty
                  ? sources.specs.first
                  : SourceSpec(
                      id: 'smart_${hit.platform.id}',
                      platform: hit.platform.label,
                      name: hit.script.name,
                      desc: '',
                      seed: 0,
                      fetch: (_) async => hit.url,
                    )),
          0,
          headers: spec?.headers ?? const <String, String>{},
          quality: hit.actualTier,
        );
        actualTier = hit.actualTier;
        if (hit.switchedPlatform) newPlaybackRid = hit.rid;
      } else {
        resolved = await sources.resolve(
          rid,
          forceRefresh: true,
          quality: target,
          isCancelled: isCancelled,
        );
        actualTier = resolved.quality ?? target;
      }
    } on SmartFailoverCancelled catch (_) {
      return QualitySwitchResult(
        status: QualitySwitchStatus.cancelled,
        wanted: target,
      );
    } on Object catch (e) {
      if (isCancelled()) {
        return QualitySwitchResult(
          status: QualitySwitchStatus.cancelled,
          wanted: target,
        );
      }
      // 解析失败：歌声不断、缓存不删、lastError 保持 null。
      return QualitySwitchResult(
        status: QualitySwitchStatus.keptPrevious,
        wanted: target,
        actual: previousQuality,
        previous: previousQuality,
        error: e is SourceException ? e.message : '$e',
      );
    }
    if (isCancelled()) {
      return QualitySwitchResult(
        status: QualitySwitchStatus.cancelled,
        wanted: target,
      );
    }

    // ── 第 2 步：实得档与在播档相同且高于目标（源站 stubborn 给高档）────
    if (previousQuality != null &&
        actualTier == previousQuality &&
        actualTier.rank > target.rank) {
      return QualitySwitchResult(
        status: QualitySwitchStatus.switched,
        wanted: target,
        actual: actualTier,
        previous: previousQuality,
      );
    }

    // ── 第 3 步：无缝换新源，失败恢复旧源 ────────────────────────────────
    final resumePos = _player.position > Duration.zero
        ? _player.position
        : state.position;
    final wasPlaying = state.playing;
    final prevSource = _player.audioSource;
    final prevSourceId = _currentSourceId;
    final prevQuality = currentQuality;
    final prevQualityRid = currentQualityRid;
    final prevCachedFile = _playingCachedFile;
    final gen = ++_gen;
    isLoading = true;
    _preloader.stop();
    _pendingSidecar = null;
    _shouldPlayAfterLoad = wasPlaying;
    final artPath = await CoverCache.cachedPathFor(
      state.book(snapBookId)?.cover ?? '',
    );
    final artUri = artPath != null && artPath.isNotEmpty
        ? Uri.file(artPath)
        : null;
    final tag = MediaItem(
      id: '$snapBookId:${ep.rid}',
      title: ep.notifyTitle,
      artist: state.book(snapBookId)?.artist ?? '',
      album: state.book(snapBookId)?.title ?? '',
      artUri: artUri,
    );
    try {
      await _setRemoteSource(
        resolved: resolved,
        bookId: snapBookId,
        episode: ep,
        tag: tag,
        gen: gen,
      );
      if (!_isCurrentLoad(gen)) {
        return QualitySwitchResult(
          status: QualitySwitchStatus.cancelled,
          wanted: target,
        );
      }
      // 新源已在播：此刻才删旧档缓存。
      // 提交目标档到 state，让旁路缓存 / prefetch 用新档解析，避免旧档回流。
      final platform = MusicPlatform.fromRid(rid);
      if (platform != null &&
          MusicQualityPrefs.decode(state.musicQualitySpec).forRid(rid) != target) {
        state.markMusicQuality(
          MusicQualityPrefs.decode(state.musicQualitySpec)
              .withQuality(platform, target)
              .encode(),
        );
      }
      AudioCache.protectFile(null);
      if (audioCache) {
        await AudioCache.dropEpisode(snapBookId, rid, forcePart: true);
      }
      sources.markAudioLoaded(
        spec?.id ?? resolved.source.id,
        resolved.url,
        rid,
        resolved.ms,
        wanted: target,
        actual: actualTier,
      );
      _currentSourceId = spec?.id ?? resolved.source.id;
      currentQuality = actualTier;
      currentQualityRid = rid;
      // 新源已真正装进底层：登记曲目身份，之后的通知栏 play 才可放行。
      _loadedTrackKey = '$snapBookId:$rid';
      _playingCachedFile = null;
      state.markActivePlaybackRid(newPlaybackRid ?? '');
      await _player.setSpeed(state.speed);
      await _applyEffectiveVolume();
      if (resumePos > Duration.zero) await _player.seek(resumePos);
      if (wasPlaying) unawaited(_playPlayer());
      if (audioCache) {
        _pendingSidecar = (
          bookId: snapBookId,
          ep: ep,
          resolved: resolved,
        );
      }
      _schedulePrefetch();
      isLoading = false;
      state.markPlaying(wasPlaying);
      state.logEvent('切音质：${actualTier.label}');
      return QualitySwitchResult(
        status: QualitySwitchStatus.switched,
        wanted: target,
        actual: actualTier,
        previous: previousQuality,
      );
    } on Object catch (e) {
      if (!_isCurrentLoad(gen)) {
        return QualitySwitchResult(
          status: QualitySwitchStatus.cancelled,
          wanted: target,
        );
      }
      try {
        if (prevSource != null) {
          await _applyAudioSource(prevSource, initialPosition: resumePos);
        }
        _currentSourceId = prevSourceId;
        currentQuality = prevQuality;
        currentQualityRid = prevQualityRid;
        _playingCachedFile = prevCachedFile;
        AudioCache.protectFile(prevCachedFile);
        lastError = null;
        isLoading = false;
        state.markPlaying(wasPlaying);
        if (wasPlaying) unawaited(_playPlayer());
        return QualitySwitchResult(
          status: QualitySwitchStatus.keptPrevious,
          wanted: target,
          actual: prevQuality,
          previous: previousQuality,
          error: e is SourceException ? e.message : '$e',
        );
      } on Object catch (restoreError) {
        _setError('切音质失败且无法恢复：$restoreError');
        return QualitySwitchResult(
          status: QualitySwitchStatus.failed,
          wanted: target,
          previous: previousQuality,
          error: '$restoreError',
        );
      }
    }
  }

  /// 重走一遍「清理错误 → 重新调度 → 加载」。
  ///
  /// 额度归还是重试的语义（[retry]）；换档同样要还，否则用户刚按完重试又
  /// 撞上限，那一按看起来就像没起作用。
  Future<void> _reloadCurrent({
    required bool autoplay,
    required String reason,
  }) async {
    state.logEvent(reason);
    lastError = null;
    _glitchRetries = 0;
    _rebuilds = 0;
    _pendingGlitch = null;
    isLoading = true;
    _shouldPlayAfterLoad = autoplay;
    state.markPlaying(autoplay);
    state.notifyStateChanged();
    await load(autoplay: autoplay);
  }

  Future<void> seek(Duration d) async {
    if (_disposed || lastError != null || _player.audioSource == null) return;
    if (isLoading) {
      // 装载中只记断点，绝不对旧轨 seek / 写新曲目的进度账。
      state.resumePosition = d;
      // 停在队列边界之后再往回拖：清掉一次性闸门，播完才会继续自动进下一首。
      _autoNextEp = null;
      _cancelHandoff(
        clearLoading: _handoffCompleter != null,
        userCancel: true,
      );
      return;
    }
    _autoNextEp = null;
    _cancelHandoff(
      clearLoading: _handoffCompleter != null,
      userCancel: true,
    );
    _preparedCrossfadeSource = null;
    _crossfadePrepPending = false;
    _crossfadePrepGen++;
    _cancelFade();
    _appliedVolume = effectiveVolume;
    try {
      await _applyEffectiveVolume();
    } catch (_) {}
    try {
      await _player.seek(d);
      final dur = _player.duration ?? state.duration;
      if (dur > Duration.zero) {
        state.markProgress(d, dur);
      }
    } catch (e) {
      debugPrint('seek error: $e');
    }
  }

  Future<void> shift(Duration delta) async {
    if (lastError != null || _player.audioSource == null) return;
    final target = _player.position + delta;
    final d = _player.duration ?? state.duration;
    var t = target;
    if (t < Duration.zero) t = Duration.zero;
    if (d > Duration.zero && t > d) t = d;
    await seek(t);
  }

  Future<void> setSpeed(double v) async {
    state.markSpeed(v);
    await _player.setSpeed(v);
  }

  /// 把 [AppState.speed] 立刻写回已装载的底层播放器。
  ///
  /// 恢复默认设置 / 导入备份会在 [AppState.reloadFromPrefs] 里直接改写 speed，
  /// 不会走 [setSpeed]；下次 load 才会同步，用户这段时间听到的仍是旧倍速。
  /// 这里只碰倍速：没有已装载音源就不唤醒平台通道，也不 play / seek / 恢复暂停。
  Future<bool> syncSpeedToLoadedPlayer() async {
    final speed = state.speed;
    if (_disposed || !speed.isFinite || speed <= 0) return false;
    if (!_hasLoadedCurrentTrack) return true;
    try {
      await _player.setSpeed(speed);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 音量 0..1（播放页底部滑杆 / Apple Music 的音量槽位）。
  Future<void> setVolume(double v) async {
    _cancelFade();
    state.markVolume(v);
    await _applyEffectiveVolume();
  }

  /// 把「用户音量 × Sound Check」应用到播放器。
  /// 开关状态变化时 state 会 notify，这里作为统一入口被调用。
  Future<void> _applyEffectiveVolume() async {
    if (_disposed) return;
    final target = effectiveVolume;
    _appliedVolume = target;
    try {
      await _setVolumeSafe(target);
    } catch (_) {}
  }

  // ── 无限播放（AutoPlay）────────────────────────────────────────────────
  /// 当前曲目是不是「音乐单曲」（每首歌自成一本、只有一回）。
  ///
  /// 多回目听书（一本 N 回）不参与无限播放 —— 那些回目有天然顺序，
  /// 「推荐相似曲目」对它们没有意义。
  bool _isMusicSingle(QueueItem? item) {
    if (item == null) return false;
    if (MusicPlatform.fromRid(
          state.episode(item.bookId, item.epIndex)?.rid ?? '',
        ) ==
        null) {
      return false;
    }
    return state.totalOf(item.bookId) <= 1;
  }

  /// 默认相似曲目获取器：从 musicSeed 与本地库挑同类/同歌手/近期曲目，
  /// 不足时再试一次推荐流（超时 4 秒、异常静默），按 rid / bookId 去重，补 5–8 首。
  Future<List<MusicSong>> _defaultAutoPlayFetcher(BookAudio current) async {
    final seen = <String>{current.id};
    final existingRids = <String>{
      if (current.episodes.isNotEmpty) current.episodes.first.rid,
    };
    final out = <MusicSong>[];

    void consider(BookAudio b) {
      if (b.id.isEmpty || !seen.add(b.id)) return;
      final rid = b.episodes.isEmpty ? '' : b.episodes.first.rid;
      // 二次过滤：musicSeed 混入的有声书 / B 站 / 本地曲目一律不进 AutoPlay，
      // 绝不把单 P 视频伪装成 MusicPlatform.netease 推荐出去。
      if (b.total > 1 || rid.isEmpty || MusicPlatform.fromRid(rid) == null) {
        seen.remove(b.id);
        return;
      }
      if (!existingRids.add(rid)) {
        seen.remove(b.id);
        return;
      }
      out.add(
        MusicSong(
          id: b.albumId,
          name: b.title,
          artist: b.artist,
          cover: b.cover,
          seconds: b.episodes.isEmpty ? 0 : b.episodes.first.duration,
          source: MusicPlatform.fromRid(rid) ?? MusicPlatform.netease,
          rid: rid,
        ),
      );
    }

    // 1) 同歌手优先，其次最近推荐（musicSeed 保序）。
    final artist = current.artist.trim().toLowerCase();
    for (final b in state.musicSeed) {
      if (artist.isNotEmpty && b.artist.trim().toLowerCase() == artist) {
        consider(b);
      }
    }
    for (final b in state.musicSeed) {
      if (out.length >= autoPlayBatchSize) break;
      consider(b);
    }
    // 2) 本地库里已有的音乐单曲兜底。
    if (out.length < autoPlayBatchSize) {
      for (final b in state.db.values) {
        if (out.length >= autoPlayBatchSize) break;
        if (state.totalOf(b.id) > 1) continue;
        if (b.episodes.isEmpty ||
            MusicPlatform.fromRid(b.episodes.first.rid) == null) {
          continue;
        }
        consider(b);
      }
    }
    // 3) 推荐流兜底：断网/超时静默回空表，绝不打断播放。
    if (out.length < autoPlayBatchSize) {
      try {
        final feed = await MusicFeed.load().timeout(const Duration(seconds: 4));
        for (final s in [...feed.news, ..._songsFromSections(feed)]) {
          if (out.length >= autoPlayBatchSize) break;
          if (s.id == current.albumId) continue;
          final key = s.rid.isNotEmpty ? s.rid : '${s.source.id}:${s.id}';
          if (!existingRids.add(key)) continue;
          if (seen.add('music:${s.id}')) out.add(s);
        }
      } catch (_) {
        // 断网或接口异常：已经挑到的照常续播，不够就这次不补。
      }
    }
    return out.take(autoPlayBatchSize).toList(growable: false);
  }

  /// 从首页推荐流各 section 里摊平曲目（QQ 的「猜你想听」等）。
  List<MusicSong> _songsFromSections(MusicFeed feed) {
    final out = <MusicSong>[];
    for (final section in feed.sections) {
      out.addAll(section.songs);
    }
    return out;
  }

  /// 异步补货：取相似曲目 → 入库 → 追加到队列尾部 → 无缝切到第一首新歌。
  ///
  /// [_autoPlayLoading] 是重入闸门：连点「下一首」、播放完成回调撞在一起时
  /// 只允许一个在飞，避免同一批歌被追加多次。
  Future<void> _fillAutoPlay() async {
    if (_disposed || _autoPlayLoading) return;
    final q = state.queue;
    if (!q.autoPlay || q.repeat == RepeatMode.one) return;
    final currentItem = q.current;
    if (!_isMusicSingle(currentItem)) return;
    final currentBook = state.book(state.bookId);
    if (currentBook == null) return;

    final gen = _gen;
    final expectedBook = state.bookId;
    // 允许被动停止（手动/来源暂停）时补货入队，但绝不自动起播：
    // 慢 fetch 期间用户暂停了新的曲目，补完货不能把播放状态顶回去。
    final expectedPlay = _shouldPlayAfterLoad;
    _autoPlayLoading = true;
    try {
      final fetcher = autoPlayFetcher ?? _defaultAutoPlayFetcher;
      final songs = await fetcher(currentBook);
      if (_disposed ||
          gen != _gen ||
          state.bookId != expectedBook ||
          songs.isEmpty ||
          !q.autoPlay) {
        return;
      }
      final books = songs.map(musicBook).toList(growable: false);
      final already = q.items.map((i) => i.bookId).toSet();
      final fresh = <BookAudio>[];
      final items = <QueueItem>[];
      for (final b in books) {
        if (!already.add(b.id)) continue;
        fresh.add(b);
        items.add(QueueItem(b.id, 1));
      }
      if (items.isEmpty) return;
      state.adoptMany(fresh);
      q.appendItems(items);
      if (expectedPlay && _shouldPlayAfterLoad) {
        await _playQueueItem(items.first);
      }
    } catch (_) {
      // 兜底获取失败绝不能崩页：保持当前曲目继续播放。
    } finally {
      _autoPlayLoading = false;
    }
  }

  // ── 队列（音乐模式）────────────────────────────────────────────────────
  /// 队列是否接管了这一轮的「下一首」。返回 true = 已经处理完（或判定无事可做）。
  ///
  /// 多项队列、手动清空的队列或 off/one 接管；初始单项 all 仍可推进章节。
  Future<bool> _followQueue({
    required bool auto,
    bool allowHandoff = false,
  }) async {
    final q = state.queue;
    final current = q.current;
    final singleTrackQueue =
        current != null &&
        current.bookId == state.bookId &&
        current.epIndex == state.epIndex;
    final handlesSingle =
        singleTrackQueue &&
        (q.trimmedBookId == current.bookId ||
            q.repeat == RepeatMode.off ||
            (auto && q.repeat == RepeatMode.one));
    if (!q.hasMultiple && !handlesSingle) return false;

    var target = q.peekNext(auto: auto);
    while (target != null &&
        state.episode(target.bookId, target.epIndex) == null) {
      final at = q.items.indexWhere((entry) => identical(entry, target));
      if (at < 0) break;
      q.removeAt(at);
      target = q.peekNext(auto: auto);
    }
    if (target == null) {
      // 失败态手动「下一首」不能静默吞掉：返回 false 让 next() 外层继续走
      // _promoteMusicSeed() 补歌 / 本书下一回，避免「按了没反应」。
      if (!auto && lastError != null) return false;
      // 无限播放：队列已到末尾且没有下一首，异步补货并无缝切到第一首新歌。
      // 只对「音乐单曲」生效，多回目听书不走这条路。
      if (q.autoPlay &&
          auto &&
          q.repeat != RepeatMode.one &&
          _isMusicSingle(current)) {
        await _fillAutoPlay();
        return true;
      }
      // End of an explicit queue is a decision, not a request for recommendations.
      if (auto) await pause(userInitiated: false);
    } else if (state.episode(target.bookId, target.epIndex) != null) {
      await _playQueueItem(target, allowHandoff: auto && allowHandoff);
    }
    return true;
  }

  /// 把音乐首页那份列表灌成待播队列，指针落在当前这首（不在列表里就落第一首）。
  ///
  /// 只在「队列没有下一首」时调用。冷启动恢复出来的播放是一条单曲队列，
  /// 首页却已经拉到几十首 —— 那份列表比队列更接近用户心里的「下一首」。
  /// 返回是否真的补出了多首（补不出就不必再走一次 [_followQueue]）。
  bool _promoteMusicSeed() {
    // 已有明确多曲队列（艺术家 / 歌单 / 专辑等）或用户手动把队列删空到只剩当前这首时，
    // 绝不能在队尾或解析失败切歌时把整份队列偷换成首页推荐列表；musicSeed 只用于兜底
    // 冷启动恢复出的单曲状态。
    if (state.queue.hasMultiple) return false;
    if (state.queue.trimmedBookId == state.bookId) return false;
    // 消费 musicSeed 时再过滤一次：只有音乐单曲（超链接 rid 能反查到音乐平台、
    // 且只有一回）才能进待播队列，有声书 / 多 P B 站绝不从这里被劫持播放。
    final seed = state.musicSeed
        .where((b) {
          if (b.total > 1) return false;
          final rid = b.episodes.isEmpty ? '' : b.episodes.first.rid;
          return rid.isNotEmpty && MusicPlatform.fromRid(rid) != null;
        })
        .toList(growable: false);
    if (seed.length < 2) return false;
    state.adoptMany(seed);
    var at = seed.indexWhere((b) => b.id == state.bookId);
    if (at < 0) at = 0;
    state.queue.setList(<QueueItem>[
      for (final b in seed) QueueItem(b.id, 1),
    ], startAt: at);
    return state.queue.hasMultiple;
  }

  Future<bool> _followQueuePrev({bool allowHandoff = false}) async {
    final q = state.queue;
    final current = q.current;
    if (!q.hasMultiple &&
        current != null &&
        current.bookId == state.bookId &&
        current.epIndex == state.epIndex &&
        q.trimmedBookId == state.bookId) {
      if (lastError == null &&
          _hasLoadedCurrentTrack &&
          q.shouldRestartOnPrev(state.position)) {
        await _restartCurrent();
      }
      // 清空待播后只保留当前章节，上一首也不能跳回已删除的章节。
      return true;
    }
    if (!q.hasMultiple) return false;
    // 播过 3 秒再按「上一首」是重播当前这首 —— 这是单曲（音乐）的肌肉记忆。
    // 听书/多回合集不行：用户按「上一首」就是要回上一回，重播当前回看起来
    // 就是没反应。这里按「这本书是不是只有一回」判断，不能看 isMusic ——
    // AppMode 已收口成 music，听书时它同样是 true。
    final singleTrack = state.totalOf(state.bookId) <= 1;
    if (singleTrack &&
        lastError == null &&
        _hasLoadedCurrentTrack &&
        q.shouldRestartOnPrev(state.position)) {
      await _restartCurrent();
      return true;
    }
    final target = q.peekPrev();
    if (target == null) return true;
    // prev() 是手动操作：即使副轨已备好也不该等数秒的交叉淡化。
    await _playQueueItem(target, allowHandoff: false);
    return true;
  }

  /// 从当前这首的开头重来（不动音源、不重新解析直链）。重复点击/自然播完
  /// 撞上单曲循环都走这里，所以顺手把一次性闸门清干净。
  Future<void> _restartCurrent({bool fadeOut = true}) async {
    _autoNextEp = null;
    _outroFired = false;
    if (!_hasLoadedCurrentTrack || lastError != null) {
      // 底层装的不是当前曲目（解析失败的 B）时绝不对旧轨 seek + play。
      state.position = Duration.zero;
      state.resumePosition = Duration.zero;
      await load(autoplay: true);
      return;
    }
    if (fadeOut &&
        state.crossFade &&
        !_shouldSkipFade &&
        _appliedVolume > 0.001) {
      final gen = _gen;
      await _fadeOut(gen);
      if (_disposed || _gen != gen) return;
    }
    try {
      await _player.seek(Duration.zero);
    } catch (_) {}
    state.position = Duration.zero;
    await play();
  }

  /// 按队列切到 [item]。与 [jumpTo] 的差别：那一条只认同一本书里的回号，
  /// 这一条允许跨书（音乐的每首歌都是自己的 bookId）。
  /// 公开入口：待播清单那一行被点中时切过去。
  ///
  /// 私有实现里有「跨书先存断点」「同一首就重头播」这些判断，界面不该复制一遍
  /// —— 队列面板只负责说「用户点了哪个」。
  Future<void> playQueueItem(QueueItem t) =>
      _playQueueItem(t, allowHandoff: false);

  /// 副轨已经为目标曲目备好时，借它完成重叠混音 / 无缝衔接。
  /// 返回 true 表示队列指针与状态已切到 [t]，调用方不必再走单轨装载。
  Future<bool> _handoffToPreparedDeck(QueueItem t) async {
    if (!(isMusic?.call() ?? false) || !_isMusicSingle(t)) return false;
    final key = '${t.bookId}:${t.epIndex}';
    if (!crossfade.isPreparedFor(key)) return false;

    final seconds = state.crossFadeSeconds;
    final gapless = seconds == 0 && state.gaplessPlayback;
    if (seconds < 1 && !gapless) return false;

    // 必须在改动 state 之前校验并完成 gapless promote，避免 promoteGapless
    // 返回 false 时界面已经切到下一首、音频却停在旧歌。
    if (gapless) {
      if (!crossfade.promoteGapless(targetVolume: effectiveVolume)) {
        crossfade.cancel();
        _preparedCrossfadeSource = null;
        return false;
      }
    }

    final cancelEpoch = _handoffCancelEpoch;
    final gen = ++_gen;
    isLoading = true;
    _crossfadePrepPending = false;
    // 上一条挂起的交接先收干净；副轨已经备好，这里绝不能 cancel 掉它。
    _cancelHandoff(cancelCrossfade: false);
    final handoff = Completer<bool>();
    _handoffCompleter = handoff;
    unawaited(state.savePlayback(force: true));
    state.resumePosition = Duration.zero;
    _resumeAfterFailure = Duration.zero;
    state.position = Duration.zero;
    state.applyQueueItem(t);
    _appliedVolume = effectiveVolume;
    unawaited(_applyEffectiveVolume());

    void abort() {
      if (identical(_handoffCompleter, handoff)) _handoffCompleter = null;
      // 已经有人收尾（onComplete / [_cancelHandoff]）：isLoading 归他们管，
      // 这里再去复位就会把紧接着启动的新一轮装载标成「已加载完」。
      if (handoff.isCompleted) return;
      handoff.complete(false);
      isLoading = false;
      _autoNextEp = null;
      crossfade.cancel();
      _preparedCrossfadeSource = null;
    }

    if (gapless) {
      await _finishCrossfadeHandoff(gen, t, cancelEpoch);
      if (identical(_handoffCompleter, handoff)) _handoffCompleter = null;
      return true;
    }

    crossfade.startCrossfade(
      targetVolume: effectiveVolume,
      duration: Duration(seconds: seconds),
      onOutgoingVolume: (v) {
        _appliedVolume = v;
        unawaited(_setVolumeSafe(v));
      },
      onComplete: () {
        // 先摘引用再 complete：之后 pause / seek / _finishCrossfadeHandoff 对
        // 这个 completer 做任何清理都不会再碰第二次 complete。
        if (identical(_handoffCompleter, handoff)) _handoffCompleter = null;
        if (!handoff.isCompleted) handoff.complete(true);
      },
      onCancel: abort,
    );
    // 日志里写目标曲名 / 书名，而不是内部 bookId：`→ b1` 对用户毫无意义。
    state.logEvent(
      '双轨交叉淡化 ${seconds}s → ${_queueItemLogTitle(t)}',
    );
    // 在真正的交接收尾之前就把引用摘掉：[_finishCrossfadeHandoff] 失败回落
    // [_loadInternal] 时会再走一次清理，绝不能让同一个 completer 被 complete 两次。
    final handedOff = await handoff.future;
    if (identical(_handoffCompleter, handoff)) _handoffCompleter = null;
    if (!handedOff || !_isCurrentLoad(gen)) return false;
    await _finishCrossfadeHandoff(gen, t, cancelEpoch);
    return true;
  }

  /// 混音收尾：停掉已经淡到 0 的主轨，把 [AudioPlayer] 的轨道换成新曲目。
  ///
  /// 副轨此时已在播新曲目；主轨换源期间不计 progress，不回头覆盖状态。
  @visibleForTesting
  Future<void> rampVolumeForTest(double target, {int ms = 80}) =>
      _rampVolume(target, ms: ms);

  @visibleForTesting
  Future<bool> handoffToPreparedDeckForTest(QueueItem t) =>
      _handoffToPreparedDeck(t);

  Future<void> _finishCrossfadeHandoff(
    int gen,
    QueueItem t, [
    int? cancelEpoch,
  ]) async {
    final epoch = cancelEpoch ?? _handoffCancelEpoch;
    bool checkAbort() {
      // 已被新一轮 load 接管或已释放：绝不碰新一轮的 isLoading / crossfade。
      if (!_isCurrentLoad(gen)) return true;
      if (_handoffCancelEpoch != epoch || !_shouldPlayAfterLoad) {
        crossfade.cancel();
        _preparedCrossfadeSource = null;
        isLoading = false;
        _autoNextEp = null;
        state.notifyStateChanged();
        return true;
      }
      return false;
    }

    // 用户此刻已暂停/取消，绝不强行起播或回落自动播放。
    if (checkAbort()) return;
    final ep = state.episode(t.bookId, t.epIndex);
    final book = state.book(t.bookId);
    final source = _preparedCrossfadeSource;
    MediaItem? mediaItem;
    if (ep != null) {
      final cover = book?.cover ?? '';
      final artPath = cover.isEmpty
          ? null
          : await CoverCache.cachedPathFor(cover)
                .catchError((Object _) => null);
      if (checkAbort()) return;
      final line = notifyLineOf(
        rid: ep.rid,
        episodeTitle: ep.notifyTitle,
        bookTitle: book?.title ?? '',
        bookArtist: book?.artist ?? '',
      );
      final artUri = artPath == null || artPath.isEmpty
          ? Uri.tryParse(cover)
          : Uri.file(artPath);
      mediaItem = MediaItem(
        id: '${t.bookId}:${ep.rid}',
        title: line.title,
        artist: line.subtitle,
        album: line.album,
        duration: ep.duration > 0 ? Duration(seconds: ep.duration) : null,
        artUri: artUri,
      );
    }
    // 用 pause() 而非 stop()：stop() 会把状态打成 ProcessingState.idle，
    // AudioService 见 idle 就 stopSelf() 关掉前台服务并释放 WakeLock/WifiLock，
    // 后台交叉淡入淡出交接收尾时声音会随之整个死掉。副轨由 crossfade.cancel()
    // 负责停止，deck.stopCount >= 1 的测试断言不受影响。
    try {
      await _pauseStaleTrack();
    } catch (_) {}
    if (checkAbort()) return;
    // 进度必须在 await CoverCache / 暂停旧轨之后、cancel() 之前现取，
    // 否则副轨在这段时间又走了几秒，交接后会听到「跳回去重播」。
    final handoffPosition = crossfade.preparedDeckPosition;
    // 注意：不在此处强写 _shouldPlayAfterLoad = true —— 进入交接时用户必须
    // 仍在播放，否则交接途中按暂停会在这里被「诈尸」续播。
    // 主控马上要换成新曲目：旧的「从哪条链路来的 / 什么档位 / 哪个缓存文件」
    // 全部作废，否则设置页会显示上一首的音质档，缓存 trim 也还护着旧文件。
    _currentSourceId = null;
    currentQuality = null;
    currentQualityRid = null;
    _playingCachedFile = null;
    AudioCache.protectFile(null);
    var handoffFailed = false;
    Duration? loadedDuration;
    if (mediaItem != null && source != null) {
      try {
        // 两条轨要播的是同一个 URL；交接后主控重新由 _player 接管，
        // positionStream / 暂停 / seek / 通知栏才不会停在副轨上。
        loadedDuration = await _applyAudioSource(
          AudioSource.uri(
            Uri.parse(source.url),
            headers: source.headers,
            tag: mediaItem,
          ),
          initialPosition: handoffPosition,
        );
        // 预准备优先命中 AudioCache：这份文件正在播，必须登记保护，
        // 否则 trim() 可能在播放中把它删掉（放着放着突然没声）。
        if (ep != null) {
          final probe = Uri.tryParse(source.url);
          if (probe != null && probe.scheme == 'file') {
            try {
              final targetPath = probe.toFilePath();
              final tempFile = await AudioCache.fileFor(t.bookId, ep.rid);
              final offlineFile = await AudioCache.offlineFileFor(
                t.bookId,
                ep.rid,
              );
              if (tempFile.path == targetPath) {
                _playingCachedFile = tempFile;
                AudioCache.protectFile(tempFile);
              } else if (offlineFile.path == targetPath) {
                _playingCachedFile = offlineFile;
                AudioCache.protectFile(offlineFile);
              }
            } catch (_) {}
          }
          if (checkAbort()) return;
        }
      } catch (_) {
        handoffFailed = true;
      }
    } else {
      handoffFailed = true;
    }
    if (checkAbort()) return;
    // _applyAudioSource 在后台弱网下可能耗时数秒，期间副轨持续往前播放；
    // 停副轨前重新校准到副轨实时进度，避免主轨从旧 handoffPosition 倒带重播。
    var finalPosition = handoffPosition;
    if (!handoffFailed) {
      final livePosition = crossfade.preparedDeckPosition;
      if (livePosition > handoffPosition) {
        finalPosition = livePosition;
        if (livePosition - handoffPosition >=
            const Duration(milliseconds: 250)) {
          try {
            await _player.seek(livePosition).timeout(const Duration(seconds: 2));
          } catch (_) {}
        }
      }
    }
    if (checkAbort()) return;
    // 副轨使命完成：先停掉，避免两套播放器同时发声。
    crossfade.cancel();
    _preparedCrossfadeSource = null;
    if (handoffFailed) {
      // 主控没接上：副轨已停，必须回落到单轨装载，绝不能让 isLoading 卡住。
      _loadedTrackKey = null;
      isLoading = false;
      _autoNextEp = null;
      if (!checkAbort()) await _loadInternal(gen, autoplay: true);
      return;
    }
    // 主轨已真正换装成功：现在才允许沿用这条通道起播。
    if (ep != null) _loadedTrackKey = '${t.bookId}:${ep.rid}';
    // 预加载对象必须在 [_schedulePrefetch] 之前写好：预取由起播后的第一个
    // 进度回调触发，读到的是那一刻的 _preloadBook / _preloadEp。
    _preloadBook = state.book(t.bookId);
    _preloadEp = ep;
    _schedulePrefetch();
    unawaited(_flushListeningStats());
    try {
      await _setVolumeSafe(effectiveVolume);
    } catch (_) {}
    if (checkAbort()) return;
    // 焦点先申请、再出声：并发地 unawaited 申请会让第一声抢在焦点之前，
    // 别的 App 正在播时就会出现「两边同时响」。
    final focusReady = await _preparePlayback();
    if (checkAbort()) return;
    if (focusReady) {
      // 关键：just_audio 的 play() 会一直阻塞到暂停/播完，绝不能 await。
      unawaited(_player.play().catchError((Object _) {}));
    }
    isLoading = false;
    _autoNextEp = null;
    // 实测时长优先：ep.duration == 0 的曲目（音乐/直播源）拿它才不会退化到 0，
    // 否则进度条、交叉淡化窗口、断点续听全部失效。
    final measured = loadedDuration;
    state.duration = measured != null && measured > Duration.zero
        ? measured
        : (ep == null ? Duration.zero : Duration(seconds: ep.duration));
    state.position = finalPosition;
    state.markPlaying(focusReady);
    _appliedVolume = effectiveVolume;
    if (focusReady) _armStallWatch();
    state.notifyStateChanged();
  }

  Future<void> _playQueueItem(QueueItem t, {bool allowHandoff = false}) async {
    if (_disposed) return;
    final same = t.bookId == state.bookId && t.epIndex == state.epIndex;
    // 只有自然播完的自动过渡才借副轨做无缝衔接；用户手动 Next/Prev/点歌
    // 必须立刻响应，不能等几秒的交叉淡化。
    if (allowHandoff && !same) {
      final epoch = _handoffCancelEpoch;
      if (await _handoffToPreparedDeck(t)) return;
      // 交接被用户亲手取消（暂停 / 拖动进度 / 外部暂停）：这一轮换歌到此为止。
      // 继续往下走会给一个刚按了暂停的用户重新装下一首，转圈又亮起来。
      if (_disposed || _handoffCancelEpoch != epoch) return;
    }
    crossfade.cancel();
    _preparedCrossfadeSource = null;
    _crossfadePrepPending = false;
    _crossfadePrepGen++;
    if (same) {
      // Repeating a track is also how adjacent occurrences sound, but only the
      // same occurrence leaves the queue cursor in place.
      state.queue.commitTo(t);
      await _restartCurrent();
      return;
    }
    // The ongoing queue already prefetches upcoming links. When caching is on,
    // an explicit skip should also give the local file first chance to load.
    final targetEp = state.episode(t.bookId, t.epIndex);
    if (targetEp != null && !audioCache) {
      sources.prefetch(targetEp.rid, quality: qualityOf(targetEp.rid));
    }
    // 加载中 / 出错 / 没在播时不做淡出：用户要的是立刻切过去。尤其失败态下
    // 那 160ms 的淡出 + setVolume 往返，看起来就是「点了下一首没反应」。
    final skipFade = _shouldSkipFade;
    final gen = ++_gen;
    isLoading = true;
    // 上一条挂起的交接（若有）在这里收尾；本轮的 isLoading 继续由装载流程负责。
    _cancelHandoff();
    _cancelFade();
    // 先把旧书/旧回的真实进度落盘，再清 position；顺序反了会把上一首写成 0 秒。
    await state.savePlayback(force: true);
    if (!_isCurrentLoad(gen)) return;
    state.resumePosition = Duration.zero;
    _resumeAfterFailure = Duration.zero;
    state.position = Duration.zero;
    if (!skipFade) await _fadeOut(gen);
    if (!_isCurrentLoad(gen)) return;
    state.applyQueueItem(t);
    await _loadInternal(gen, autoplay: true);
  }

  /// 上/下一回。到边界时停在原地（不循环，评书顺序重要）。
  ///
  /// 队列有货时（音乐模式）由队列说了算，见 [_followQueue]；队列长度 ≤ 1 时
  /// 走的还是下面这条「这本书的下一回」老路径。
  Future<void> next({bool auto = false}) async {
    // 失败态下「下一首」必须真的换歌：先按队列 / 首页列表 / 本书回目推进，
    // 绝不落到下面的 _restartCurrent() 去重试同一首坏歌（那就是「卡死」的观感）。
    if (await _advanceAfterError(forward: true)) return;
    // 队列跟随路径内部会在交接失败后自行 cancel；这里提前 cancel 会把
    // _handoffToPreparedDeck 刚命中的副轨清掉，gapless/crossfade 永远断链。
    if (await _followQueue(auto: auto, allowHandoff: true)) return;
    final skipFade = _shouldSkipFade;
    crossfade.cancel();
    _preparedCrossfadeSource = null;
    _crossfadePrepPending = false;
    _crossfadePrepGen++;
    // total 提前算：音乐模式要靠它区分「一首歌（一本书、1 回）」和「B 站合集
    // （一本书、多回）」。后者必须继续走下面「这本书的下一回」，否则在 B 站
    // 听合集时按下一首会被当成单曲队列处理 —— 要么原地重播、要么跳回首页的
    // 推荐列表，用户看到的就是「B 站切换不了」。
    // A single track can exist even before an explicit queue is established.
    if (auto && state.queue.repeat == RepeatMode.one) {
      await _restartCurrent(fadeOut: false);
      return;
    }
    final total = state.totalOf(state.bookId);
    // 只有当前曲目本身是音乐单曲才允许从 musicSeed 补货。单 P B 站视频虽然
    // total == 1、AppMode 也可能是 music，但 rid 不是音乐平台前缀，播完只能
    // 原地重播/停止，绝不能被劫持去播随机音乐。
    final currentRid = state.episode(state.bookId, state.epIndex)?.rid ?? '';
    final isMusicSingle =
        (isMusic?.call() ?? false) &&
        total <= 1 &&
        MusicPlatform.fromRid(currentRid) != null;
    if (isMusicSingle) {
      // 队列里没有下一首：冷启动恢复出来的播放是单曲队列（syncExternal 只补
      // 一条），或者队列已经跑到尾。先用首页那份列表顶一次，仍无目标就在原地
      // 重播 —— 用户按下这颗键必须看见反应（2026-10-29 反馈「下一首怎么是灰的」）。
      if (_promoteMusicSeed() &&
          await _followQueue(auto: auto, allowHandoff: true)) {
        return;
      }
      // 无限播放：连首页兜底列表也顶不出下一首时，异步补相似曲目。
      if (auto &&
          state.queue.autoPlay &&
          state.queue.repeat != RepeatMode.one &&
          _isMusicSingle(state.queue.current)) {
        await _fillAutoPlay();
        return;
      }
      if (!auto) await _restartCurrent();
      return;
    }
    if (total <= 0) return;
    // 随机播放：挑一个不同的回目。
    if (state.queue.shuffle) {
      if (total > 1) {
        final n = nextShuffleIndex(state.epIndex, total, _shuffleRandom);
        final gen = ++_gen;
        _cancelFade();
        await state.savePlayback(force: true);
        if (!_isCurrentLoad(gen)) return;
        state.resumePosition = Duration.zero;
        _resumeAfterFailure = Duration.zero;
        state.position = Duration.zero;
        if (!skipFade) await _fadeOut(gen);
        if (!_isCurrentLoad(gen)) return;
        state.setEpisode(n);
        await _loadInternal(gen, autoplay: true);
      }
      return;
    }
    if (state.epIndex >= total) {
      if (auto) {
        _autoNextEp = state.epIndex;
        await pause(fadeOut: false);
        state.markPlaying(false);
      }
      return;
    }
    final gen = ++_gen;
    isLoading = true;
    _cancelFade();
    // 先存旧回进度再清零；失败/解析卡住时也要靠它保留上次有效断点。
    await state.savePlayback(force: true);
    if (!_isCurrentLoad(gen)) return;
    state.resumePosition = Duration.zero;
    _resumeAfterFailure = Duration.zero;
    state.position = Duration.zero;
    if (!skipFade) await _fadeOut(gen);
    if (!_isCurrentLoad(gen)) return;
    state.setEpisode(state.epIndex + 1);
    await _loadInternal(gen, autoplay: true);
  }

  Future<void> prev() async {
    // 失败态下先真的往上一首切；只有确实没有别的曲目时才走下面的重播逻辑。
    if (await _advanceAfterError(forward: false)) return;
    if (await _followQueuePrev(allowHandoff: true)) return;
    final skipFade = _shouldSkipFade;
    // 队列没能接管这一次（冷启动恢复出来的单条队列没被 trimmed、或队列里只有
    // 当前这一首）时，「上一首」不能什么都不做：音乐里播过 3 秒按上一首是重播
    // 当前这首 —— 所有人都这么用。单曲（一首歌 / 单 P）同理。听书多回目仍按
    // 老规矩停在原地，绝不拿重播冒充「回上一回」。
    if (state.bookId.isNotEmpty && (isMusic?.call() ?? false)) {
      final q = state.queue;
      if (state.totalOf(state.bookId) <= 1 ||
          (!q.hasMultiple && q.shouldRestartOnPrev(state.position))) {
        await _restartCurrent();
        return;
      }
    }
    crossfade.cancel();
    _preparedCrossfadeSource = null;
    _crossfadePrepPending = false;
    _crossfadePrepGen++;
    if (state.epIndex <= 1) return;
    final gen = ++_gen;
    isLoading = true;
    _cancelFade();
    await state.savePlayback(force: true);
    if (!_isCurrentLoad(gen)) return;
    state.resumePosition = Duration.zero;
    _resumeAfterFailure = Duration.zero;
    state.position = Duration.zero;
    if (!skipFade) await _fadeOut(gen);
    if (!_isCurrentLoad(gen)) return;
    state.setEpisode(state.epIndex - 1);
    await _loadInternal(gen, autoplay: true);
  }

  Future<void> jumpTo(int index) async {
    final skipFade = _shouldSkipFade;
    crossfade.cancel();
    _preparedCrossfadeSource = null;
    _crossfadePrepPending = false;
    _crossfadePrepGen++;
    final gen = ++_gen;
    isLoading = true;
    _cancelFade();
    await state.savePlayback(force: true);
    if (!_isCurrentLoad(gen)) return;
    state.resumePosition = Duration.zero;
    _resumeAfterFailure = Duration.zero;
    state.position = Duration.zero;
    if (!skipFade) await _fadeOut(gen);
    if (!_isCurrentLoad(gen)) return;
    state.setEpisode(index);
    await _loadInternal(gen, autoplay: true);
  }

  /// [startAt] 只在冷启动续播时给：那是磁盘断点的秒数，集表刚取回来、
  /// 还没进过播放器。其余入口（用户主动点书）不传，一律从头播。
  Future<void> switchBook(
    String bookId, {
    int ep = 1,
    Duration? startAt,
    bool autoplay = true,
  }) async {
    final skipFade = _shouldSkipFade;
    crossfade.cancel();
    _preparedCrossfadeSource = null;
    _crossfadePrepPending = false;
    _crossfadePrepGen++;
    final gen = ++_gen;
    await state.savePlayback(force: true);
    if (!_isCurrentLoad(gen)) return;
    isLoading = true;
    _cancelFade();
    state.resumePosition = startAt ?? Duration.zero;
    _resumeAfterFailure = Duration.zero;
    state.position = Duration.zero;
    if (!skipFade) await _fadeOut(gen);
    if (!_isCurrentLoad(gen)) return;
    state.setBook(bookId, ep: ep);
    await _loadInternal(gen, autoplay: autoplay);
  }

  Future<void> dispose() async {
    unawaited(_flushListeningStats());
    _disposed = true;
    appInForeground.removeListener(_onForegroundChangedForLock);
    _activeResolveOps = 0;
    if (_resolveLockHeld) {
      _resolveLockHeld = false;
      await releaseBackgroundResolveLock();
    }
    if (identical(active, this)) active = null;
    state.queue.removeListener(_onQueueModeChanged);
    state.structuralChanges.removeListener(_onAudioFxStateChanged);
    state.structuralChanges.removeListener(_onNetworkPolicyChanged);
    state.structuralChanges.removeListener(_onNotifFavChanged);
    state.structuralChanges.removeListener(_onAudioPolicyChanged);
    _gen++;
    _preloader.stop();
    crossSource.dispose();
    _cancelFade();
    _cancelHandoff(clearLoading: true, userCancel: true);
    _playingCachedFile = null;
    _loadedTrackKey = null;
    AudioCache.protectFile(null);
    unawaited(crossfade.dispose());
    _prefetchTimer?.cancel();
    _sleepTimer?.cancel();
    _sleepDeadline = null;
    _stallTimer?.cancel();
    _startFallback?.cancel();
    // 还在飞的音量写超时定时器：留着就会在 dispose 后的测试里残留 FakeTimer。
    for (final t in _volumeTimers) {
      t.cancel();
    }
    _volumeTimers.clear();
    _lastListenedPos = null;
    _pausePending = false;
    crossfade.cancel();
    // 静态回调引用了本实例（闭包捕获 this）：不清会在单测连续建 service 时
    // 留下悬空引用，下一实例的卡片按钮还能打到已 dispose 的旧 service。
    JustAudioBackground.leadingControls = null;
    JustAudioBackground.trailingControls = null;
    JustAudioBackground.onCustomAction = null;
    JustAudioBackground.onPauseCommand = null;
    JustAudioBackground.onPlayCommand = null;
    JustAudioBackground.onSkipToNext = null;
    JustAudioBackground.onSkipToPrevious = null;
    JustAudioBackground.canSkipToNext = null;
    JustAudioBackground.canSkipToPrevious = null;
    JustAudioBackground.onTaskRemoved = null;
    await _posSub?.cancel();
    await _durSub?.cancel();
    await _stSub?.cancel();
    await _errSub?.cancel();
    await _audioSessionIdSub?.cancel();
    await _interruptionSub?.cancel();
    await _becomingNoisySub?.cancel();
    await _devicesChangedSub?.cancel();
    sources.dispose();
    await _modeSave;
    await _player.dispose();
    // 收尾再钉一次：dispose 期间可能还有一次在飞的 handoff 收尾把 isLoading
    // 抬起来（已 dispose 的实例不该再对外显示「正在加载」）。
    isLoading = false;
    state.markBuffering(false);
  }
}

/// 随机播放挑下一回的纯函数：1-based 回目下标（`episode()` 的 at() 就是 1 起）。
///
/// 挑一个与 [current] 不同的值；[total] ≥ 2 时一定能挑到别的回目。
/// 抽出来是为了可测：旧实现用 `DateTime.now().microsecondsSinceEpoch % total`，
/// 既不可复现，也没法在测试里覆盖随机分支。
int nextShuffleIndex(int current, int total, Random random) {
  if (total <= 1) return current;
  // 在 1..total 里排除 current：先取 [1, total-1] 的偏移，再跨过 current。
  // 一次 nextInt 就能定位，不用循环重摇（注入固定随机源时也不会死循环）。
  final k = 1 + random.nextInt(total - 1);
  return k >= current ? k + 1 : k;
}
