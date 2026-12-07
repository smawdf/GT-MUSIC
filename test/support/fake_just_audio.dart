/// 播放器测试用的 just_audio 假平台。
///
/// 与 `test/player_service_test.dart` 末尾那份保持同一套语义：`failUrls` 里的
/// 直链在 load 时抛 404，`urlDurations` / `completedAs` 用来模拟提示片。
/// 单独放一份是为了让「智能换源 / 自动下一首」的测试不必 import 另一个测试
/// 文件（那会把它的 main 也带进来）。
library;

import 'dart:async';

import 'package:flutter/services.dart';
// transitive through just_audio; tests only.
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

class FakeJustAudioPlatform extends JustAudioPlatform {
  FakeJustAudioPlatform() : super();

  FakeAudioPlayerPlatform? lastPlayer;
  final Set<String> failUrls = {};
  final Map<String, Duration> urlDurations = {};
  final Map<String, Duration> completedAs = {};

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final player = FakeAudioPlayerPlatform(
      request.id,
      failUrls,
      urlDurations,
      completedAs,
    );
    lastPlayer = player;
    return player;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async => DisposePlayerResponse();

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async => DisposeAllPlayersResponse();
}

class FakeAudioPlayerPlatform extends AudioPlayerPlatform {
  final Set<String> failUrls;
  final Map<String, Duration> urlDurations;
  final _eventController = StreamController<PlaybackEventMessage>.broadcast();
  final _dataController = StreamController<PlayerDataMessage>.broadcast();

  bool playing = false;
  Completer<PlayResponse>? _playCompleter;
  bool get playFuturePending =>
      _playCompleter != null && !_playCompleter!.isCompleted;
  Duration? seekPosition;
  double volume = 1.0;
  double speed = 1.0;
  Duration loadedDuration = const Duration(seconds: 1200);
  String? loadedUri;
  final Map<String, Duration> completedAs;

  FakeAudioPlayerPlatform(
    super.id,
    this.failUrls,
    this.urlDurations,
    this.completedAs,
  );

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      _eventController.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream =>
      _dataController.stream;

  void emitPosition(Duration position) {
    _eventController.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.ready,
        updatePosition: position,
        updateTime: DateTime.now(),
        bufferedPosition: position,
        duration: const Duration(seconds: 1200),
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
  }

  void emitPlaying(bool value) {
    playing = value;
    _dataController.add(
      PlayerDataMessage(playing: value, volume: volume, speed: speed),
    );
  }

  /// 模拟一次播放事件里带错误码的失败（just_audio 的 errorStream 就是从
  /// playbackEventStream 里抽出 errorCode/errorMessage 投递的）。
  void emitError(int code, String message) {
    _eventController.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.ready,
        updatePosition: Duration.zero,
        updateTime: DateTime.now(),
        bufferedPosition: Duration.zero,
        duration: const Duration(seconds: 1200),
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
        errorCode: code,
        errorMessage: message,
      ),
    );
  }

  /// 当前这条音源是不是本地 HTTP 代理（LockCachingAudioSource 的特征）。
  bool get isProxied => loadedUri?.contains('127.0.0.1') == true;

  void emitCompleted() {
    final reported = completedAs[loadedUri] ?? loadedDuration;
    _eventController.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.completed,
        updatePosition: reported,
        updateTime: DateTime.now(),
        bufferedPosition: reported,
        duration: reported,
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
    if (playFuturePending) _playCompleter!.complete(PlayResponse());
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final playlist =
        request.audioSourceMessage as ConcatenatingAudioSourceMessage;
    if (playlist.children.isEmpty) return LoadResponse(duration: null);
    final audioSource = playlist.children.first;
    if (audioSource is UriAudioSourceMessage) {
      if (failUrls.contains(audioSource.uri)) {
        throw PlatformException(code: '404', message: 'Failed to load URL');
      }
    }
    final duration = audioSource is UriAudioSourceMessage
        ? (urlDurations[audioSource.uri] ?? const Duration(seconds: 1200))
        : const Duration(seconds: 1200);
    loadedDuration = duration;
    loadedUri = audioSource is UriAudioSourceMessage ? audioSource.uri : null;
    _eventController.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.ready,
        updatePosition: Duration.zero,
        updateTime: DateTime.now(),
        bufferedPosition: Duration.zero,
        duration: duration,
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
    return LoadResponse(duration: duration);
  }

  @override
  Future<PlayResponse> play(PlayRequest request) {
    if (playFuturePending) return _playCompleter!.future;
    playing = true;
    _dataController.add(
      PlayerDataMessage(playing: true, volume: volume, speed: speed),
    );
    _playCompleter = Completer<PlayResponse>();
    return _playCompleter!.future;
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    playing = false;
    if (playFuturePending) _playCompleter!.complete(PlayResponse());
    _dataController.add(
      PlayerDataMessage(playing: false, volume: volume, speed: speed),
    );
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    seekPosition = request.position;
    _eventController.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.ready,
        updatePosition: request.position ?? Duration.zero,
        updateTime: DateTime.now(),
        bufferedPosition: request.position ?? Duration.zero,
        duration: const Duration(seconds: 1200),
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
    return SeekResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async {
    volume = request.volume;
    return SetVolumeResponse();
  }

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async {
    speed = request.speed;
    return SetSpeedResponse();
  }

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    if (playFuturePending) _playCompleter!.complete(PlayResponse());
    await _eventController.close();
    await _dataController.close();
    return DisposeResponse();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
