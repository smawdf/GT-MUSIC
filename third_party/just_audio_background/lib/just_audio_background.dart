import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:rxdart/rxdart.dart';
import 'package:synchronized/synchronized.dart';

export 'package:audio_service/audio_service.dart' show MediaItem;

/// 标记「这条 AudioPlayer 是双轨交叉淡化的辅助播放器」的 Zone 键。
const Object _kAuxiliaryPlayerZoneKey = Object();

late SwitchAudioHandler _audioHandler;
late JustAudioPlatform _platform;
bool _testMode = false;

/// Provides the [init] method to initialise just_audio for background playback.
class JustAudioBackground {
  /// Initialise just_audio for background playback. This should be called from
  /// your app's `main` method. e.g.:
  ///
  /// ```dart
  /// Future<void> main() async {
  ///   await JustAudioBackground.init(
  ///     androidNotificationChannelId: 'com.ryanheise.bg_demo.channel.audio',
  ///     androidNotificationChannelName: 'Audio playback',
  ///     androidNotificationOngoing: true,
  ///   );
  ///   runApp(MyApp());
  /// }
  /// ```
  ///
  /// Each parameter controls a behaviour in audio_service. Consult
  /// audio_service's `AudioServiceConfig` API documentation for more
  /// information.
  static Future<void> init({
    bool androidResumeOnClick = true,
    String? androidNotificationChannelId,
    String androidNotificationChannelName = 'Notifications',
    String? androidNotificationChannelDescription,
    Color? notificationColor,
    String androidNotificationIcon = 'mipmap/ic_launcher',
    bool androidShowNotificationBadge = false,
    bool androidNotificationClickStartsActivity = true,
    bool androidNotificationOngoing = false,
    bool androidStopForegroundOnPause = true,
    int? artDownscaleWidth,
    int? artDownscaleHeight,
    Duration fastForwardInterval = const Duration(seconds: 10),
    Duration rewindInterval = const Duration(seconds: 10),
    bool preloadArtwork = false,
    Map<String, dynamic>? androidBrowsableRootExtras,
  }) async {
    WidgetsFlutterBinding.ensureInitialized();
    await _JustAudioBackgroundPlugin.setup(
      androidResumeOnClick: androidResumeOnClick,
      androidNotificationChannelId: androidNotificationChannelId,
      androidNotificationChannelName: androidNotificationChannelName,
      androidNotificationChannelDescription:
          androidNotificationChannelDescription,
      notificationColor: notificationColor,
      androidNotificationIcon: androidNotificationIcon,
      androidShowNotificationBadge: androidShowNotificationBadge,
      androidNotificationClickStartsActivity:
          androidNotificationClickStartsActivity,
      androidNotificationOngoing: androidNotificationOngoing,
      androidStopForegroundOnPause: androidStopForegroundOnPause,
      artDownscaleWidth: artDownscaleWidth,
      artDownscaleHeight: artDownscaleHeight,
      fastForwardInterval: fastForwardInterval,
      rewindInterval: rewindInterval,
      preloadArtwork: preloadArtwork,
      androidBrowsableRootExtras: androidBrowsableRootExtras,
    );
  }

  // ---------------------------------------------------------------------------
  // [GT Listen 本地补丁] 通知卡片按钮的注入点
  //
  // 上游把 controls 写死成 [上一集, 播放/暂停, stop, 下一集]。那个 stop 在
  // Android 13+ 会落到媒体卡片的侧边自定义槽——正好是 QQ 音乐放「喜欢」「循环」
  // 的位置，而 audio_service 自带的 stop 图标是一张全不透明纯白 PNG，卡上就多
  // 出一个没有意义的白方块。上游也没留任何口子：MediaControl 列表是在
  // _broadcastState() 里现拼的，调用方拿不到。
  //
  // 这里只开四个口子，播放 / 队列 / 进度上报全部走原路径：
  //   leadingControls / trailingControls  两侧自定义按钮，每次广播状态时回调
  //   showStopControl                     要不要保留上游那个 stop，默认关掉
  //   onCustomAction                      自定义按钮被点上来的回调
  //   refreshControls()                   宿主催一次刷新（收藏态变了要换图标）
  // ---------------------------------------------------------------------------

  /// 卡片左侧的自定义按钮。每次广播播放状态时回调，返回什么就显示什么。
  static List<MediaControl> Function()? leadingControls;

  /// 卡片右侧的自定义按钮，同上。
  static List<MediaControl> Function()? trailingControls;

  /// 是否保留上游写死的 [MediaControl.stop]。
  ///
  /// 默认关掉：图标是白方块，而通知本身 ongoing、横划也划不掉，留着只是多一个坑。
  static bool showStopControl = false;

  /// 自定义按钮被点击时回调，[name] 来自 [MediaControl.custom] 的 name。
  ///
  /// 返回非 null 视为已处理；返回 null 就交还上游的默认实现。
  static Future<dynamic> Function(String name, Map<String, dynamic>? extras)?
      onCustomAction;

  /// 催一次播放状态广播，用于按钮图标要跟着状态变的场合（如「已收藏」实心化）。
  static void refreshControls() => _playerAudioHandler.refreshControls();

  /// 在辅助 Zone 内执行 [action]。
  ///
  /// 双轨交叉淡化需要第二条 AudioPlayer，但上游 [_JustAudioBackgroundPlugin.init]
  /// 只允许一个主播放器。辅助 Zone 让辅助轨绕过单实例守卫与 MediaSession 接管，
  /// 直接落到 [_platform] 上，不影响通知栏 / 主播放器的播放状态。
  static Future<T> runWithAuxiliaryPlayer<T>(Future<T> Function() action) =>
      runZoned(
        action,
        zoneValues: const <Object, Object>{_kAuxiliaryPlayerZoneKey: true},
      );

  /// 同步辅助 Zone：供 [AudioPlayer] 构造函数在辅助 Zone 内创建内部流订阅。
  static T runWithAuxiliaryPlayerSync<T>(T Function() action) =>
      runZoned(
        action,
        zoneValues: const <Object, Object>{_kAuxiliaryPlayerZoneKey: true},
      );

  /// 主播放器 `dispose()` 超时僵死或后台重建时安全清理插件主槽位。
  ///
  /// [keepServiceAlive] 为 true 时不会发出 `ProcessingState.idle`（从而不触发
  /// `AudioService.stop()` 关闭前台服务），直接按旧 playerId 异步释放底层实例，
  /// 避免后台重建后在 Android 12+ 撞上 `ForegroundServiceStartNotAllowedException`，
  /// 也避免旧 `release()` 与新 `_initPlayer()` 竞态误杀新播放器。
  static Future<void> resetPrimaryPlayerForRebuild({
    bool keepServiceAlive = false,
  }) async {
    final instance = JustAudioPlatform.instance;
    if (instance is! _JustAudioBackgroundPlugin) return;
    instance.resetPrimarySlot(keepServiceAlive: keepServiceAlive);
  }

  /// 仅测试用：安装一个 [_JustAudioBackgroundPlugin]，底层委托给 [delegate]，
  /// 不启动 AudioService / MediaSession。
  static void installPluginForTest(JustAudioPlatform delegate) {
    _platform = delegate;
    _testMode = true;
    JustAudioPlatform.instance = _JustAudioBackgroundPlugin();
  }

  /// [GT Listen 本地补丁] 收到一条「暂停」命令，早于平台层真正停下。
  ///
  /// 通知卡片 / 线控 / 蓝牙键 / 车机按暂停，走的就是 [_PlayerAudioHandler.pause]；
  /// 宿主自己的 `AudioPlayer.pause()` 也是同一条路（`_JustAudioPlayer.pause` →
  /// `_audioHandler.pause`）。所以这不是「外部」专用回调 —— 调用方必须自己滤掉
  /// 自家那一次，否则会被自己触发的暂停绕回去。
  static void Function()? onPauseCommand;

  /// [GT Listen 本地补丁] 收到一条「播放」命令，早于平台层真正起播。
  ///
  /// 与 [onPauseCommand] 正好对称，但用途不同：暂停这条是「通知上按了就认账」，
  /// 播放这条是**授权书** —— 宿主用它给「接下来那一次平台起播」盖章。
  /// 没有这枚章的起播一律按外来处理（微信语音结束后被系统拉起来的、车机/ROM
  /// 自己发的、焦点回来时冒出的一次 play），宿主会当场按回去。
  ///
  /// 和暂停一样，调用方要自己滤掉自家那一次（宿主主动 play 也可能穿过这里）。
  /// 返回 false 时直接拒绝起播，避免已经出声后再靠状态监听暂停。
  /// 可异步等待宿主按当前设置申请音频焦点。
  static FutureOr<bool> Function()? onPlayCommand;

  /// [GT Listen 本地补丁] 收到一条「下一首」命令（通知卡片 / 锁屏 / 蓝牙耳机）。
  ///
  /// 上游只在一次 `ConcatenatingAudioSource` 里装载多首时 `hasNext` 才为真；
  /// 宿主每次只播单首，于是 [skipToNext] 恒为空转、按钮也不出现。挂上这个
  /// 钩子后由宿主自己决定「下一首是谁」，与队列是否装载进 just_audio 无关。
  static Future<void> Function()? onSkipToNext;

  /// [GT Listen 本地补丁] 与 [onSkipToNext] 对称的「上一首」。
  static Future<void> Function()? onSkipToPrevious;

  /// [GT Listen 本地补丁] 当前是否该显示「下一首」按钮（缺省按显示处理）。
  static bool Function()? canSkipToNext;

  /// [GT Listen 本地补丁] 当前是否该显示「上一首」按钮（缺省按显示处理）。
  static bool Function()? canSkipToPrevious;

  /// [GT Listen 本地补丁] 多任务卡片被划掉（`AudioService.onTaskRemoved`）时
  /// 通知宿主抢存播放断点与聆听统计。
  static Future<void> Function()? onTaskRemoved;
}

class _JustAudioBackgroundPlugin extends JustAudioPlatform {
  static Future<void> setup({
    bool androidResumeOnClick = true,
    String? androidNotificationChannelId,
    String androidNotificationChannelName = 'Notifications',
    String? androidNotificationChannelDescription,
    Color? notificationColor,
    String androidNotificationIcon = 'mipmap/ic_launcher',
    bool androidShowNotificationBadge = false,
    bool androidNotificationClickStartsActivity = true,
    bool androidNotificationOngoing = false,
    bool androidStopForegroundOnPause = true,
    int? artDownscaleWidth,
    int? artDownscaleHeight,
    Duration fastForwardInterval = const Duration(seconds: 10),
    Duration rewindInterval = const Duration(seconds: 10),
    bool preloadArtwork = false,
    Map<String, dynamic>? androidBrowsableRootExtras,
  }) async {
    _platform = JustAudioPlatform.instance;
    JustAudioPlatform.instance = _JustAudioBackgroundPlugin();
    _audioHandler = await AudioService.init(
      builder: () => SwitchAudioHandler(BaseAudioHandler()),
      config: AudioServiceConfig(
        androidResumeOnClick: androidResumeOnClick,
        androidNotificationChannelId: androidNotificationChannelId,
        androidNotificationChannelName: androidNotificationChannelName,
        androidNotificationChannelDescription:
            androidNotificationChannelDescription,
        notificationColor: notificationColor,
        androidNotificationIcon: androidNotificationIcon,
        androidShowNotificationBadge: androidShowNotificationBadge,
        androidNotificationClickStartsActivity:
            androidNotificationClickStartsActivity,
        androidNotificationOngoing: androidNotificationOngoing,
        androidStopForegroundOnPause: androidStopForegroundOnPause,
        artDownscaleWidth: artDownscaleWidth,
        artDownscaleHeight: artDownscaleHeight,
        fastForwardInterval: fastForwardInterval,
        rewindInterval: rewindInterval,
        preloadArtwork: preloadArtwork,
        androidBrowsableRootExtras: androidBrowsableRootExtras,
      ),
    );
  }

  _JustAudioPlayer? _player;
  String? _playerId;
  final Set<String> _auxiliaryPlayerIds = <String>{};

  _JustAudioBackgroundPlugin();

  /// 供重建自愈与测试使用：同步摘掉旧主槽位，按旧 id 异步释放底层实例，
  /// 绝不调用 `_audioHandler.stop()`，避免竞态误杀新建播放器或关闭前台服务。
  void resetPrimarySlot({bool keepServiceAlive = false}) {
    final staleId = _playerId;
    _playerId = null;
    final player = _player;
    _player = null;
    if (player != null) {
      player.detach();
      _playerAudioHandler.forceResetForRebuild(
        keepServiceAlive: keepServiceAlive,
        stalePlayerId: staleId,
      );
    }
  }

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    if (Zone.current[_kAuxiliaryPlayerZoneKey] == true) {
      _auxiliaryPlayerIds.add(request.id);
      try {
        return await _platform.init(request);
      } catch (_) {
        _auxiliaryPlayerIds.remove(request.id);
        rethrow;
      }
    }
    if (_playerId != null) {
      throw PlatformException(
        code: "error",
        message: "just_audio_background supports only a single player instance",
      );
    }
    _playerId = request.id;
    if (_testMode) return _platform.init(request);
    _player ??= _JustAudioPlayer(initRequest: request);
    return _player!;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(
      DisposePlayerRequest request) async {
    if (_auxiliaryPlayerIds.remove(request.id)) {
      return _platform.disposePlayer(request);
    }
    if (request.id == _playerId) {
      _playerId = null;
      final player = _player;
      _player = null;
      await player?.release();
    }
    return DisposePlayerResponse();
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
      DisposeAllPlayersRequest request) async {
    _auxiliaryPlayerIds.clear();
    _playerId = null;
    final player = _player;
    _player = null;
    try {
      await player?.release();
    } finally {
      await _platform.disposeAllPlayers(request);
    }
    return DisposeAllPlayersResponse();
  }
}

final _PlayerAudioHandler _playerAudioHandler = _PlayerAudioHandler();

class _JustAudioPlayer extends AudioPlayerPlatform {
  final InitRequest initRequest;
  final eventController =
      StreamController<PlaybackEventMessage>.broadcast(sync: true);
  final playerDataController =
      StreamController<PlayerDataMessage>.broadcast(sync: true);
  late final StreamSubscription<PlaybackEventMessage> _eventSub;
  late final StreamSubscription<bool> _playingSub;

  _JustAudioPlayer({required this.initRequest}) : super(initRequest.id) {
    eventController.onCancel = _playerAudioHandler.cancelStreamSubscriptions;
    _playerAudioHandler._initPlayer(initRequest);
    _audioHandler.inner = _playerAudioHandler;
    _eventSub = _audioHandler.customEvent
        .whereType<PlaybackEventMessage>()
        .listen((event) {
      if (!eventController.isClosed) eventController.add(event);
    });
    _playingSub = _audioHandler.customEvent
        .whereType<_PlayingEvent>()
        .map((event) => event.playing)
        .distinct()
        .listen((playing) {
      if (!playerDataController.isClosed) {
        playerDataController.add(PlayerDataMessage(playing: playing));
      }
    });
  }

  PlaybackState get playbackState => _audioHandler.playbackState.nvalue!;

  void detach() {
    unawaited(_eventSub.cancel());
    unawaited(_playingSub.cancel());
    if (!eventController.isClosed) unawaited(eventController.close());
    if (!playerDataController.isClosed) unawaited(playerDataController.close());
  }

  Future<void> release() async {
    detach();
    await _audioHandler.stop();
  }

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      eventController.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream =>
      playerDataController.stream;

  @override
  Future<LoadResponse> load(LoadRequest request) =>
      _playerAudioHandler.customLoad(request);

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    await _audioHandler.play();
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    await _audioHandler.pause();
    return PauseResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) =>
      _playerAudioHandler.customSetVolume(request);

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async {
    await _playerAudioHandler.setSpeed(request.speed);
    return SetSpeedResponse();
  }

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async {
    await _playerAudioHandler.customSetPitch(request);
    return SetPitchResponse();
  }

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
      SetSkipSilenceRequest request) async {
    await _playerAudioHandler.customSetSkipSilence(request);
    return SetSkipSilenceResponse();
  }

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    await _audioHandler
        .setRepeatMode(AudioServiceRepeatMode.values[request.loopMode.index]);
    return SetLoopModeResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
      SetShuffleModeRequest request) async {
    await _audioHandler.setShuffleMode(
        AudioServiceShuffleMode.values[request.shuffleMode.index]);
    return SetShuffleModeResponse();
  }

  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
          SetShuffleOrderRequest request) =>
      _playerAudioHandler.customSetShuffleOrder(request);

  @override
  Future<SetWebCrossOriginResponse> setWebCrossOrigin(
      SetWebCrossOriginRequest request) async {
    _playerAudioHandler.customSetWebCrossOrigin(request);
    return SetWebCrossOriginResponse();
  }

  @override
  Future<SetWebSinkIdResponse> setWebSinkId(SetWebSinkIdRequest request) {
    _playerAudioHandler.customSetWebSinkId(request);
    throw SetWebSinkIdResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) =>
      _playerAudioHandler.customPlayerSeek(request);

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
          ConcatenatingInsertAllRequest request) =>
      _playerAudioHandler.customConcatenatingInsertAll(request);

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
          ConcatenatingRemoveRangeRequest request) =>
      _playerAudioHandler.customConcatenatingRemoveRange(request);

  @override
  Future<ConcatenatingMoveResponse> concatenatingMove(
          ConcatenatingMoveRequest request) =>
      _playerAudioHandler.customConcatenatingMove(request);

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
          SetAndroidAudioAttributesRequest request) =>
      _playerAudioHandler.customSetAndroidAudioAttributes(request);

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
      setAutomaticallyWaitsToMinimizeStalling(
              SetAutomaticallyWaitsToMinimizeStallingRequest request) =>
          _playerAudioHandler
              .customSetAutomaticallyWaitsToMinimizeStalling(request);

  @override
  Future<AndroidEqualizerBandSetGainResponse> androidEqualizerBandSetGain(
          AndroidEqualizerBandSetGainRequest request) =>
      _playerAudioHandler.customAndroidEqualizerBandSetGain(request);

  @override
  Future<AndroidEqualizerGetParametersResponse> androidEqualizerGetParameters(
          AndroidEqualizerGetParametersRequest request) =>
      _playerAudioHandler.customAndroidEqualizerGetParameters(request);

  @override
  Future<AndroidLoudnessEnhancerSetTargetGainResponse>
      androidLoudnessEnhancerSetTargetGain(
              AndroidLoudnessEnhancerSetTargetGainRequest request) =>
          _playerAudioHandler
              .customAndroidLoudnessEnhancerSetTargetGain(request);

  @override
  Future<AudioEffectSetEnabledResponse> audioEffectSetEnabled(
          AudioEffectSetEnabledRequest request) =>
      _playerAudioHandler.customAudioEffectSetEnabled(request);

  @override
  Future<SetAllowsExternalPlaybackResponse> setAllowsExternalPlayback(
          SetAllowsExternalPlaybackRequest request) =>
      _playerAudioHandler.customSetAllowsExternalPlayback(request);

  @override
  Future<SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse>
      setCanUseNetworkResourcesForLiveStreamingWhilePaused(
              SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest
                  request) =>
          _playerAudioHandler
              .customSetCanUseNetworkResourcesForLiveStreamingWhilePaused(
                  request);

  @override
  Future<SetPreferredPeakBitRateResponse> setPreferredPeakBitRate(
          SetPreferredPeakBitRateRequest request) =>
      _playerAudioHandler.customSetPreferredPeakBitRate(request);
}

class _PlayerAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  final _lock = Lock();
  var _playerCompleter = _ValueCompleter<AudioPlayerPlatform>();
  PlaybackEventMessage _justAudioEvent = PlaybackEventMessage(
    processingState: ProcessingStateMessage.idle,
    updateTime: DateTime.now(),
    updatePosition: Duration.zero,
    bufferedPosition: Duration.zero,
    duration: null,
    icyMetadata: null,
    currentIndex: null,
    androidAudioSessionId: null,
  );
  AudioSourceMessage? _source;
  bool _playing = false;
  int _playPauseEpoch = 0;
  double _speed = 1.0;
  _Seeker? _seeker;
  AudioServiceRepeatMode _repeatMode = AudioServiceRepeatMode.none;
  AudioServiceShuffleMode _shuffleMode = AudioServiceShuffleMode.none;
  List<int> _shuffleIndices = [];
  List<int> _shuffleIndicesInv = [];
  List<int> _effectiveIndices = [];
  List<int> _effectiveIndicesInv = [];

  Future<AudioPlayerPlatform> get _player => _playerCompleter.future;
  int? index;
  MediaItem? get currentMediaItem =>
      index != null && index! >= 0 && index! < currentQueue.length
          ? currentQueue[index!]
          : null;

  List<MediaItem> get currentQueue => queue.value;
  StreamSubscription<TrackInfo>? _trackInfoSubscription;

  Future<void> _initPlayer(InitRequest initRequest) =>
      _lock.synchronized(() async {
        final player = await _platform.init(initRequest);
        if (_playerCompleter.value != null) {
          _playerCompleter = _ValueCompleter<AudioPlayerPlatform>();
        }
        _playerCompleter.complete(player);
        final playbackEventMessageStream = player.playbackEventMessageStream;
        _trackInfoSubscription = playbackEventMessageStream
            .map((event) {
              index = event.currentIndex ?? _justAudioEvent.currentIndex;
              _justAudioEvent = event;
              customEvent.add(event);
              _broadcastState();
              return event;
            })
            .map((event) => TrackInfo(event.currentIndex, event.duration))
            .distinct()
            .debounceTime(const Duration(milliseconds: 100))
            .map((track) {
              // Platform may send us a null duration on dispose, which we should
              // ignore.
              final currentMediaItem = this.currentMediaItem;
              if (currentMediaItem != null) {
                if (track.duration == null &&
                    currentMediaItem.duration != null) {
                  return TrackInfo(track.index, currentMediaItem.duration);
                }
              }
              return track;
            })
            .distinct()
            .listen((track) {
              if (currentMediaItem != null && index != null) {
                if (track.duration != currentMediaItem!.duration &&
                    (index! < queue.nvalue!.length && track.duration != null)) {
                  currentQueue[index!] =
                      currentQueue[index!].copyWith(duration: track.duration);
                  queue.add(currentQueue);
                }
                mediaItem.add(currentMediaItem!);
              }
            }, onError: (Object e, [StackTrace? st]) {});
      });

  Future<void> cancelStreamSubscriptions() async {
    final trackInfoSubscription = _trackInfoSubscription;
    if (trackInfoSubscription != null) {
      _trackInfoSubscription = null;
      await trackInfoSubscription.cancel();
    }
  }

  @override
  Future<void> updateQueue(List<MediaItem> queue) async {
    this.queue.add(queue);
    if (mediaItem.nvalue == null &&
        index != null &&
        index! >= 0 &&
        index! < queue.length) {
      mediaItem.add(queue[index!]);
    }
  }

  Future<LoadResponse> customLoad(LoadRequest request) async {
    _source = request.audioSourceMessage;
    _updateShuffleIndices();
    _updateQueue();
    final response = await (await _player).load(LoadRequest(
      audioSourceMessage: _source!,
      initialPosition: request.initialPosition,
      initialIndex: request.initialIndex,
    ));
    return LoadResponse(duration: response.duration);
  }

  Future<SetVolumeResponse> customSetVolume(SetVolumeRequest request) async =>
      await (await _player).setVolume(request);

  Future<SetSpeedResponse> customSetSpeed(SetSpeedRequest request) async =>
      await (await _player).setSpeed(request);

  Future<SetPitchResponse> customSetPitch(SetPitchRequest request) async =>
      await (await _player).setPitch(request);

  Future<SetSkipSilenceResponse> customSetSkipSilence(
          SetSkipSilenceRequest request) async =>
      await (await _player).setSkipSilence(request);

  Future<SeekResponse> customPlayerSeek(SeekRequest request) async =>
      await (await _player).seek(request);

  Future<SetShuffleOrderResponse> customSetShuffleOrder(
      SetShuffleOrderRequest request) async {
    _source = request.audioSourceMessage;
    _updateShuffleIndices();
    _broadcastStateIfActive();
    return await (await _player).setShuffleOrder(SetShuffleOrderRequest(
      audioSourceMessage: _source!,
    ));
  }

  Future<SetWebCrossOriginResponse> customSetWebCrossOrigin(
      SetWebCrossOriginRequest request) async {
    return await (await _player).setWebCrossOrigin(request);
  }

  Future<SetWebSinkIdResponse> customSetWebSinkId(
      SetWebSinkIdRequest request) async {
    return await (await _player).setWebSinkId(request);
  }

  Future<ConcatenatingInsertAllResponse> customConcatenatingInsertAll(
      ConcatenatingInsertAllRequest request) async {
    final cat = _source!.findCat(request.id)!;
    cat.children.insertAll(request.index, request.children);
    cat.shuffleOrder
        .replaceRange(0, cat.shuffleOrder.length, request.shuffleOrder);
    _updateShuffleIndices();
    _broadcastStateIfActive();
    _updateQueue();
    return await (await _player).concatenatingInsertAll(request);
  }

  Future<ConcatenatingRemoveRangeResponse> customConcatenatingRemoveRange(
      ConcatenatingRemoveRangeRequest request) async {
    final cat = _source!.findCat(request.id)!;
    cat.children.removeRange(request.startIndex, request.endIndex);
    cat.shuffleOrder
        .replaceRange(0, cat.shuffleOrder.length, request.shuffleOrder);
    _updateShuffleIndices();
    _broadcastStateIfActive();
    _updateQueue();
    return await (await _player).concatenatingRemoveRange(request);
  }

  Future<ConcatenatingMoveResponse> customConcatenatingMove(
      ConcatenatingMoveRequest request) async {
    final cat = _source!.findCat(request.id)!;
    cat.children
        .insert(request.newIndex, cat.children.removeAt(request.currentIndex));
    cat.shuffleOrder
        .replaceRange(0, cat.shuffleOrder.length, request.shuffleOrder);
    _updateShuffleIndices();
    _broadcastStateIfActive();
    _updateQueue();
    return await (await _player).concatenatingMove(request);
  }

  Future<SetAndroidAudioAttributesResponse> customSetAndroidAudioAttributes(
          SetAndroidAudioAttributesRequest request) async =>
      await (await _player).setAndroidAudioAttributes(request);

  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
      customSetAutomaticallyWaitsToMinimizeStalling(
              SetAutomaticallyWaitsToMinimizeStallingRequest request) async =>
          await (await _player)
              .setAutomaticallyWaitsToMinimizeStalling(request);

  Future<AndroidEqualizerBandSetGainResponse> customAndroidEqualizerBandSetGain(
          AndroidEqualizerBandSetGainRequest request) async =>
      await (await _player).androidEqualizerBandSetGain(request);

  Future<AndroidEqualizerGetParametersResponse>
      customAndroidEqualizerGetParameters(
              AndroidEqualizerGetParametersRequest request) async =>
          await (await _player).androidEqualizerGetParameters(request);

  Future<AndroidLoudnessEnhancerSetTargetGainResponse>
      customAndroidLoudnessEnhancerSetTargetGain(
              AndroidLoudnessEnhancerSetTargetGainRequest request) async =>
          await (await _player).androidLoudnessEnhancerSetTargetGain(request);

  Future<AudioEffectSetEnabledResponse> customAudioEffectSetEnabled(
          AudioEffectSetEnabledRequest request) async =>
      await (await _player).audioEffectSetEnabled(request);

  Future<SetAllowsExternalPlaybackResponse> customSetAllowsExternalPlayback(
          SetAllowsExternalPlaybackRequest request) async =>
      await (await _player).setAllowsExternalPlayback(request);

  Future<SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse>
      customSetCanUseNetworkResourcesForLiveStreamingWhilePaused(
              SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest
                  request) async =>
          await (await _player)
              .setCanUseNetworkResourcesForLiveStreamingWhilePaused(request);

  Future<SetPreferredPeakBitRateResponse> customSetPreferredPeakBitRate(
          SetPreferredPeakBitRateRequest request) async =>
      await (await _player).setPreferredPeakBitRate(request);

  void _updateQueue() {
    assert(sequence.every((source) => source.tag is MediaItem),
        'Error : When using just_audio_background, you should always set a MediaItem tag on every AudioSource. See AudioSource.uri documentation for more information.');
    queue.add(sequence.map((source) => source.tag as MediaItem).toList());
  }

  void _updateShuffleIndices() {
    _shuffleIndices = _source?.shuffleIndices ?? [];
    _effectiveIndices = _shuffleMode != AudioServiceShuffleMode.none
        ? _shuffleIndices
        : List.generate(sequence.length, (i) => i);
    _shuffleIndicesInv = List.filled(_effectiveIndices.length, 0);
    for (var i = 0; i < _effectiveIndices.length; i++) {
      _shuffleIndicesInv[_effectiveIndices[i]] = i;
    }
    _effectiveIndicesInv = _shuffleMode != AudioServiceShuffleMode.none
        ? _shuffleIndicesInv
        : List.generate(sequence.length, (i) => i);
  }

  List<IndexedAudioSourceMessage> get sequence => _source?.sequence ?? [];
  List<int> get shuffleIndices => _shuffleIndices;
  List<int> get effectiveIndices => _effectiveIndices;
  List<int> get shuffleIndicesInv => _shuffleIndicesInv;
  List<int> get effectiveIndicesInv => _effectiveIndicesInv;
  int? get nextIndex => getRelativeIndex(1);
  int? get previousIndex => getRelativeIndex(-1);
  bool get hasNext => nextIndex != null;
  bool get hasPrevious => previousIndex != null;

  int? getRelativeIndex(int offset) {
    if (currentQueue.isEmpty || index == null) return null;
    if (_repeatMode == AudioServiceRepeatMode.one) return index;
    if (effectiveIndices.isEmpty) return null;
    if (index! >= effectiveIndicesInv.length) return null;
    final invPos = effectiveIndicesInv[index!];
    var newInvPos = invPos + offset;
    if (newInvPos >= effectiveIndices.length || newInvPos < 0) {
      if (_repeatMode == AudioServiceRepeatMode.all) {
        newInvPos %= effectiveIndices.length;
      } else {
        return null;
      }
    }
    final result = effectiveIndices[newInvPos];
    return result;
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    (await _player).seek(SeekRequest(position: Duration.zero, index: index));
  }

  @override
  Future<void> skipToNext() async {
    // [GT Listen 本地补丁] 宿主只向 just_audio 装载单首，hasNext 恒为 false；
    // 有钩子就整条交给宿主，否则保留上游的队列内跳转。
    final hostSkip = JustAudioBackground.onSkipToNext;
    if (hostSkip != null) {
      await hostSkip();
      return;
    }
    if (hasNext) {
      await skipToQueueItem(nextIndex!);
    }
  }

  @override
  Future<void> skipToPrevious() async {
    // [GT Listen 本地补丁] 同上，见 [JustAudioBackground.onSkipToPrevious]。
    final hostSkip = JustAudioBackground.onSkipToPrevious;
    if (hostSkip != null) {
      await hostSkip();
      return;
    }
    if (hasPrevious) {
      await skipToQueueItem(previousIndex!);
    }
  }

  @override
  Future<void> play() async {
    final epoch = ++_playPauseEpoch;
    if (await JustAudioBackground.onPlayCommand?.call() == false) return;
    // 等待焦点/授权期间如果已收到 pause/stop/重建，丢弃过期的 play 命令，
    // 避免「按暂停后又被晚到的授权拉起续播」。
    if (epoch != _playPauseEpoch) return;
    if (_justAudioEvent.processingState == ProcessingStateMessage.completed) {
      await skipToQueueItem(0);
      if (epoch != _playPauseEpoch) return;
    }
    if (!_playing) {
      _updatePosition();
      customEvent.add(_PlayingEvent(_playing = true));
      _broadcastState();
      await (await _player).play(PlayRequest());
    }
  }

  @override
  Future<void> pause() async {
    _playPauseEpoch++;
    JustAudioBackground.onPauseCommand?.call();
    _updatePosition();
    customEvent.add(_PlayingEvent(_playing = false));
    _broadcastState();
    await (await _player).pause(PauseRequest());
  }

  @override
  Future<void> onTaskRemoved() async {
    try {
      await JustAudioBackground.onTaskRemoved?.call();
    } catch (_) {}
  }

  void _updatePosition() {
    _justAudioEvent = _justAudioEvent.copyWith(
      updatePosition: currentPosition,
      updateTime: DateTime.now(),
    );
  }

  @override
  Future<void> seek(Duration position) async =>
      await (await _player).seek(SeekRequest(position: position));

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed;
    await (await _player).setSpeed(SetSpeedRequest(speed: speed));
  }

  @override
  Future<void> fastForward() =>
      _seekRelative(AudioService.config.fastForwardInterval);

  @override
  Future<void> rewind() => _seekRelative(-AudioService.config.rewindInterval);

  @override
  Future<void> seekForward(bool begin) async => _seekContinuously(begin, 1);

  @override
  Future<void> seekBackward(bool begin) async => _seekContinuously(begin, -1);

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _repeatMode = repeatMode;
    _broadcastStateIfActive();
    (await _player).setLoopMode(SetLoopModeRequest(
        loopMode: LoopModeMessage
            .values[min(LoopModeMessage.values.length - 1, repeatMode.index)]));
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    _shuffleMode = shuffleMode;
    _updateShuffleIndices();
    _broadcastStateIfActive();
    (await _player).setShuffleMode(SetShuffleModeRequest(
        shuffleMode: ShuffleModeMessage.values[
            min(ShuffleModeMessage.values.length - 1, shuffleMode.index)]));
  }

  /// 僵死/后台重建时同步清掉旧订阅、复位播停状态与 completer，并仅按旧 playerId
  /// 释放底层实例，避免竞态误杀新播放器或触发 `AudioService.stop()` 丢前台服务。
  void forceResetForRebuild({
    bool keepServiceAlive = false,
    String? stalePlayerId,
  }) {
    _playPauseEpoch++;
    unawaited(cancelStreamSubscriptions().catchError((Object _) {}));
    final stale = _playerCompleter.value;
    if (stale != null) {
      _playerCompleter = _ValueCompleter<AudioPlayerPlatform>();
    }
    _playing = false;
    _justAudioEvent = _justAudioEvent.copyWith(
      processingState: keepServiceAlive
          ? ProcessingStateMessage.buffering
          : ProcessingStateMessage.idle,
      updatePosition: Duration.zero,
      updateTime: DateTime.now(),
    );
    customEvent.add(_PlayingEvent(false));
    if (keepServiceAlive) {
      _broadcastState();
    }
    final disposeId = stale?.id ?? stalePlayerId;
    if (disposeId != null) {
      unawaited(
        _platform
            .disposePlayer(DisposePlayerRequest(id: disposeId))
            .timeout(const Duration(seconds: 3))
            .catchError((Object _) => DisposePlayerResponse()),
      );
    }
  }

  @override
  Future<void> stop() async {
    _playPauseEpoch++;
    final AudioPlayerPlatform? player = await _lock.synchronized(() async {
      final current = _playerCompleter.value;
      if (current == null) return null;
      await cancelStreamSubscriptions();
      _updatePosition();
      customEvent.add(_PlayingEvent(_playing = false));
      _justAudioEvent = _justAudioEvent.copyWith(
        processingState: ProcessingStateMessage.idle,
      );
      _broadcastState();
      _playerCompleter = _ValueCompleter<AudioPlayerPlatform>();
      return current;
    });
    if (player == null) return;
    // 在 _lock 之外释放底层平台实例并设超时：僵死通道绝不永久锁死后续 _initPlayer。
    try {
      await _platform
          .disposePlayer(DisposePlayerRequest(id: player.id))
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  Duration get currentPosition {
    if (_playing &&
        _justAudioEvent.processingState == ProcessingStateMessage.ready) {
      return Duration(
          milliseconds: (_justAudioEvent.updatePosition.inMilliseconds +
                  ((DateTime.now().millisecondsSinceEpoch -
                          _justAudioEvent.updateTime.millisecondsSinceEpoch) *
                      _speed))
              .toInt());
    } else {
      return _justAudioEvent.updatePosition;
    }
  }

  /// Jumps away from the current position by [offset].
  Future<void> _seekRelative(Duration offset) async {
    var newPosition = currentPosition + offset;
    // Make sure we don't jump out of bounds.
    if (newPosition < Duration.zero) newPosition = Duration.zero;
    final maxDuration = currentMediaItem?.duration;
    if (maxDuration != null && newPosition > maxDuration) {
      newPosition = maxDuration;
    }
    // Perform the jump via a seek.
    await (await _player).seek(SeekRequest(position: newPosition));
  }

  /// Begins or stops a continuous seek in [direction]. After it begins it will
  /// continue seeking forward or backward by 10 seconds within the audio, at
  /// intervals of 1 second in app time.
  void _seekContinuously(bool begin, int direction) {
    _seeker?.stop();
    if (begin) {
      final maxDuration = currentMediaItem?.duration;
      if (maxDuration == null) return;
      _seeker = _Seeker(this, Duration(seconds: 10 * direction),
          const Duration(seconds: 1), maxDuration)
        ..start();
    }
  }

  void _broadcastStateIfActive() {
    if (_justAudioEvent.processingState != ProcessingStateMessage.idle) {
      _broadcastState();
    }
  }

  /// Broadcasts the current state to all clients.
  void _broadcastState() {
    // [GT Listen 本地补丁] 两侧按钮由宿主注入，stop 默认不再出现。
    // 上下曲也先问宿主：单首装载时 hasNext/hasPrevious 恒为 false，照老逻辑
    // 通知与锁屏上根本没有这两颗键（Android 13 以下连按钮都不输出）。
    final showPrev = JustAudioBackground.onSkipToPrevious != null
        ? (JustAudioBackground.canSkipToPrevious?.call() ?? true)
        : hasPrevious;
    final showNext = JustAudioBackground.onSkipToNext != null
        ? (JustAudioBackground.canSkipToNext?.call() ?? true)
        : hasNext;
    final controls = [
      ...?JustAudioBackground.leadingControls?.call(),
      if (showPrev) MediaControl.skipToPrevious,
      if (_playing) MediaControl.pause else MediaControl.play,
      if (JustAudioBackground.showStopControl) MediaControl.stop,
      if (showNext) MediaControl.skipToNext,
      ...?JustAudioBackground.trailingControls?.call(),
    ];
    playbackState.add(playbackState.nvalue!.copyWith(
      controls: controls,
      systemActions: {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      // [GT Listen 本地补丁] 折叠态只取传输键。上游把「除 stop 之外的全放进去」，
      // 加了侧边按钮就会超过 3 个，紧凑视图会被挤乱。
      androidCompactActionIndices: _compactIndices(controls),
      processingState: _justAudioEvent.errorCode != null
          ? AudioProcessingState.error
          : const {
                ProcessingStateMessage.idle: AudioProcessingState.idle,
                ProcessingStateMessage.loading: AudioProcessingState.loading,
                ProcessingStateMessage.buffering:
                    AudioProcessingState.buffering,
                ProcessingStateMessage.ready: AudioProcessingState.ready,
                ProcessingStateMessage.completed:
                    AudioProcessingState.completed,
              }[_justAudioEvent.processingState] ??
              AudioProcessingState.idle,
      playing: _playing &&
          !{ProcessingStateMessage.idle, ProcessingStateMessage.completed}
              .contains(_justAudioEvent.processingState),
      updatePosition: currentPosition,
      bufferedPosition: _justAudioEvent.bufferedPosition,
      speed: _speed,
      queueIndex: _justAudioEvent.currentIndex,
      errorCode: _justAudioEvent.errorCode,
      errorMessage: _justAudioEvent.errorMessage,
    ));
  }

  /// [GT Listen 本地补丁] 折叠态里要显示的按钮下标：只认传输键，最多 3 个。
  static List<int> _compactIndices(List<MediaControl> controls) {
    const transport = {
      MediaAction.skipToPrevious,
      MediaAction.play,
      MediaAction.pause,
      MediaAction.skipToNext,
    };
    final indices = [
      for (var i = 0; i < controls.length; i++)
        if (transport.contains(controls[i].action)) i,
    ];
    return indices.length > 3 ? indices.sublist(0, 3) : indices;
  }

  /// [GT Listen 本地补丁] 宿主催刷新，见 [JustAudioBackground.refreshControls]。
  void refreshControls() => _broadcastStateIfActive();

  /// [GT Listen 本地补丁] 侧边自定义按钮的点击都从这里上来。
  @override
  Future<dynamic> customAction(String name,
      [Map<String, dynamic>? extras]) async {
    final hook = JustAudioBackground.onCustomAction;
    if (hook != null) {
      final result = await hook(name, extras);
      if (result != null) return result;
    }
    return super.customAction(name, extras);
  }
}

class _Seeker {
  final _PlayerAudioHandler handler;
  final Duration positionInterval;
  final Duration stepInterval;
  final Duration duration;
  bool _running = false;

  _Seeker(
    this.handler,
    this.positionInterval,
    this.stepInterval,
    this.duration,
  );

  Future<void> start() async {
    _running = true;
    while (_running) {
      Duration newPosition = handler.currentPosition + positionInterval;
      if (newPosition < Duration.zero) newPosition = Duration.zero;
      if (newPosition > duration) newPosition = duration;
      handler.seek(newPosition);
      await Future<dynamic>.delayed(stepInterval);
    }
  }

  void stop() {
    _running = false;
  }
}

extension _PlaybackEventMessageExtension on PlaybackEventMessage {
  PlaybackEventMessage copyWith({
    ProcessingStateMessage? processingState,
    DateTime? updateTime,
    Duration? updatePosition,
    Duration? bufferedPosition,
    Duration? duration,
    IcyMetadataMessage? icyMetadata,
    int? currentIndex,
    int? androidAudioSessionId,
  }) =>
      PlaybackEventMessage(
        processingState: processingState ?? this.processingState,
        updateTime: updateTime ?? this.updateTime,
        updatePosition: updatePosition ?? this.updatePosition,
        bufferedPosition: bufferedPosition ?? this.bufferedPosition,
        duration: duration ?? this.duration,
        icyMetadata: icyMetadata ?? this.icyMetadata,
        currentIndex: currentIndex ?? this.currentIndex,
        androidAudioSessionId:
            androidAudioSessionId ?? this.androidAudioSessionId,
      );
}

extension AudioSourceExtension on AudioSourceMessage {
  ConcatenatingAudioSourceMessage? findCat(String id) {
    final self = this;
    if (self is ConcatenatingAudioSourceMessage) {
      if (self.id == id) return self;
      return self.children
          .map((child) => child.findCat(id))
          .firstWhere((cat) => cat != null, orElse: () => null);
    } else if (self is LoopingAudioSourceMessage) {
      return self.child.findCat(id);
    } else {
      return null;
    }
  }

  List<IndexedAudioSourceMessage> get sequence {
    final self = this;
    if (self is ConcatenatingAudioSourceMessage) {
      return self.children.expand((child) => child.sequence).toList();
    } else if (self is LoopingAudioSourceMessage) {
      return List.generate(self.count, (i) => self.child.sequence)
          .expand((sequence) => sequence)
          .toList();
    } else {
      return [self as IndexedAudioSourceMessage];
    }
  }

  List<int> get shuffleIndices {
    final self = this;
    if (self is ConcatenatingAudioSourceMessage) {
      var offset = 0;
      final childIndicesList = <List<int>>[];
      for (final child in self.children) {
        final childIndices =
            child.shuffleIndices.map((i) => i + offset).toList();
        childIndicesList.add(childIndices);
        offset += childIndices.length;
      }
      final indices = <int>[];
      for (final index in self.shuffleOrder) {
        indices.addAll(childIndicesList[index]);
      }
      return indices;
    } else if (self is LoopingAudioSourceMessage) {
      // TODO: This should combine indices of the children, like ConcatenatingAudioSource.
      // Also should be fixed in the plugin frontend.
      return List.generate(self.count, (i) => i);
    } else {
      return [0];
    }
  }
}

@immutable
class TrackInfo {
  final int? index;
  final Duration? duration;

  const TrackInfo(this.index, this.duration);

  @override
  bool operator ==(Object other) =>
      other is TrackInfo && index == other.index && duration == other.duration;

  @override
  int get hashCode => Object.hash(index, duration);

  @override
  String toString() => '($index, $duration)';
}

/// Backwards compatible extensions on rxdart's ValueStream
extension _ValueStreamExtension<T> on ValueStream<T> {
  /// Backwards compatible version of valueOrNull.
  T? get nvalue => hasValue ? value : null;
}

class _PlayingEvent {
  final bool playing;

  const _PlayingEvent(this.playing);
}

class _ValueCompleter<T> {
  final _completer = Completer<T>();
  T? value;

  void complete(T value) {
    this.value = value;
    _completer.complete(value);
  }

  Future<T> get future => _completer.future;
}
