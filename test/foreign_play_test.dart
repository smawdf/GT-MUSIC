import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_background/just_audio_background.dart';
// 平台接口是 just_audio 的传递依赖，只有测试直接引用它。
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';

import 'player_service_test.dart' show FakeJustAudioPlatform;

/// 「没人叫过的起播」要有闸。
///
/// 报障现场（YG 2026-11-23）：先暂停歌曲，再在微信里放一条语音，语音播完歌声
/// 自己响起来。Android 不给「这条播放命令是谁发的」，所以引擎自己立规矩：
/// **平台的每一次起播都得有主人** —— 我们自己的 `play()`、装载自动起播、
/// 或者通知卡片/耳机键（handler 里的 `onPlayCommand` 盖章）。三样都没有就是
/// 外来的，当场按回去；中断刚结束时冒出来的那一条更是系统自动恢复，连章都不盖。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeJustAudioPlatform fakePlatform;
  const audioSessionChannel = MethodChannel('com.ryanheise.audio_session');

  setUp(() {
    PlayerService.handleSystemInterruptions = false;
    SharedPreferences.setMockInitialValues({});
    fakePlatform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = fakePlatform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          audioSessionChannel,
          (call) async => call.method == 'setActive' ? true : null,
        );
  });

  tearDown(() {
    PlayerService.handleSystemInterruptions = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioSessionChannel, null);
  });

  AppState createState() {
    final state = AppState();
    state.db['b1'] = const BookAudio(
      id: 'b1',
      title: '白眉大侠',
      artist: '单田芳',
      albumId: 100,
      cover: '',
      palette: CoverPalette.fallback,
      total: 3,
      episodes: [
        Episode(index: 1, rid: 'rid_1', name: '第1回', duration: 1200),
        Episode(index: 2, rid: 'rid_2', name: '第2回', duration: 1200),
        Episode(index: 3, rid: 'rid_3', name: '第3回', duration: 1200),
      ],
    );
    state.bookId = 'b1';
    state.epIndex = 1;
    state.crossFade = false;
    state.preloadAhead = 0;
    return state;
  }

  PlayerService createService(AppState state) {
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_test',
          platform: '测试源',
          name: '主源',
          desc: '',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );
    final service = PlayerService(state, sources: router, audioCache: false);
    service.crossSourceEnabled = false;
    // 看门狗窗口拉长：这一组只验「起播这道闸」，不掺僵死自愈。
    service.stallWindow = const Duration(seconds: 30);
    addTearDown(service.dispose);
    return service;
  }

  Future<PlayerService> playing({bool allowAudioMixing = false}) async {
    final state = createState();
    state.allowAudioMixing = allowAudioMixing;
    final service = createService(state);
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    return service;
  }

  test('平台自己起播（没人叫过）不算数：按回去，界面还是暂停', () async {
    final service = await playing();
    final state = service.state;
    final player = fakePlatform.lastPlayer!;
    await service.pause();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(state.playing, isFalse);

    // 系统在平台层把播放拉起来 —— 没有任何一条用户命令。
    unawaited(player.play(PlayRequest()));
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(state.playing, isFalse, reason: '用户按过的暂停不能被平台起播顶掉');
    expect(player.playing, isFalse, reason: '要当场按回去');
    expect(service.foreignPlayCount, 1);
  });

  test('暂停 → 语音这种中断 → 中断刚结束时的播放命令不认', () async {
    final service = await playing();
    final state = service.state;
    final player = fakePlatform.lastPlayer!;
    await service.pause();
    await Future<void>.delayed(const Duration(milliseconds: 120));

    service.debugInterruption(began: true); // 微信语音开始（我们本来就没在放）
    service.debugInterruption(began: false); // 语音结束

    // 系统「替」用户按了播放：handler 盖章这一步会把它拒掉。
    JustAudioBackground.onPlayCommand!.call();
    unawaited(player.play(PlayRequest()));
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(state.playing, isFalse);
    expect(player.playing, isFalse);
    expect(service.foreignPlayCount, 1);
    // 账上要说明白是哪种：自动恢复，不是外来。
    expect(state.eventLog.any((l) => l.contains('系统自动恢复')), isTrue);
  });

  test('中断结束过了窗口，用户真按播放照常起播', () async {
    final service = await playing();
    final state = service.state;
    final player = fakePlatform.lastPlayer!;
    await service.pause();
    await Future<void>.delayed(const Duration(milliseconds: 120));

    service.debugInterruption(began: true);
    service.debugInterruption(began: false);
    // 窗口压没：等价于「语音结束很久之后，用户点了播放」。
    service.autoResumeGuard = Duration.zero;

    JustAudioBackground.onPlayCommand!.call();
    unawaited(player.play(PlayRequest()));
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(state.playing, isTrue);
    expect(service.foreignPlayCount, 0);
  });

  test('在放的时候被打断：中断结束照常续播（这道闸不能误伤它）', () async {
    final service = await playing();
    final state = service.state;
    expect(state.playing, isTrue);

    service.debugInterruption(began: true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(state.playing, isFalse, reason: '被别的 App 打断要停');

    service.debugInterruption(began: false);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(state.playing, isTrue, reason: '本来在放、被中断的，结束后该续');
    expect(service.foreignPlayCount, 0, reason: '这是续播，不是外来起播');
  });

  test('手动暂停尚未返回时收到中断，也不能把暂停误认成待续播', () async {
    final service = await playing();
    final player = fakePlatform.lastPlayer!;

    final pausing = service.pause();
    service.debugInterruption(began: true);
    await pausing;
    await Future<void>.delayed(const Duration(milliseconds: 120));

    service.debugInterruption(began: false);
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(service.state.playing, isFalse);
    expect(player.playing, isFalse);
  });

  test('被语音打断后从通知暂停，中断结束不再续播', () async {
    final service = await playing();
    final player = fakePlatform.lastPlayer!;
    service.debugInterruption(began: true);
    await Future<void>.delayed(const Duration(milliseconds: 120));

    JustAudioBackground.onPauseCommand!.call();
    await player.pause(PauseRequest());
    await Future<void>.delayed(const Duration(milliseconds: 120));
    service.debugInterruption(began: false);
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(service.state.playing, isFalse);
    expect(player.playing, isFalse);
  });

  test('中断期间手动暂停，结束后的系统播放命令仍应拒绝', () async {
    final service = await playing();
    final player = fakePlatform.lastPlayer!;
    service.debugInterruption(began: true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await service.pause();
    service.debugInterruption(began: false);

    JustAudioBackground.onPlayCommand!.call();
    unawaited(player.play(PlayRequest()));
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(service.state.playing, isFalse);
    expect(player.playing, isFalse);
  });

  test('已暂停时，中断结束事件之前到达的系统播放命令也不能续播', () async {
    final service = await playing();
    final player = fakePlatform.lastPlayer!;
    await service.pause();
    service.debugInterruption(began: true);

    JustAudioBackground.onPlayCommand!.call();
    unawaited(player.play(PlayRequest()));
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(service.state.playing, isFalse);
    expect(player.playing, isFalse);
    service.debugInterruption(began: false);
  });

  for (final type in [
    AudioInterruptionType.duck,
    AudioInterruptionType.unknown,
  ]) {
    for (final ended in [false, true]) {
      test('已暂停时 $type 中断${ended ? '刚结束' : '仍在进行'}，后台入口拒绝播放', () async {
        final service = await playing();
        final player = fakePlatform.lastPlayer!;
        await service.pause();
        service.debugInterruption(began: true, type: type);
        if (ended) service.debugInterruption(began: false, type: type);

        expect(JustAudioBackground.onPlayCommand!.call(), isFalse);
        expect(service.state.playing, isFalse);
        expect(player.playing, isFalse);
        if (!ended) service.debugInterruption(began: false, type: type);
      });
    }
  }

  test('播放中收到 duck 后从通知暂停，中断结束也不能触发续播', () async {
    final service = await playing();
    final player = fakePlatform.lastPlayer!;
    service.debugInterruption(began: true, type: AudioInterruptionType.duck);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(player.playing, isFalse);
    expect(player.volume, service.state.volume);

    JustAudioBackground.onPauseCommand!.call();
    await player.pause(PauseRequest());
    service.debugInterruption(began: false, type: AudioInterruptionType.duck);
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(JustAudioBackground.onPlayCommand!.call(), isFalse);
    expect(service.state.playing, isFalse);
    expect(player.playing, isFalse);
    expect(player.volume, closeTo(service.state.volume, 0.001));
  });

  test('永久焦点丢失(AudioInterruptionType.unknown)过了防自动恢复窗口后，通知栏点击播放照常起播', () async {
    final service = await playing();
    final player = fakePlatform.lastPlayer!;
    await service.pause();
    // 收到永久失去焦点（例如别的应用播放视频）
    service.debugInterruption(began: true, type: AudioInterruptionType.unknown);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // 刚收到中断时，后台入口拒绝自动恢复
    expect(JustAudioBackground.onPlayCommand!.call(), isFalse);

    // 过了防自动恢复窗口，用户手动在通知栏按播放，应当放行起播
    service.autoResumeGuard = Duration.zero;
    expect(JustAudioBackground.onPlayCommand!.call(), isTrue);
    unawaited(player.play(PlayRequest()));
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(service.state.playing, isTrue);
    expect(player.playing, isTrue);
    expect(service.foreignPlayCount, 0);
  });

  test('语音刚结束，用户在 App 里点播放仍立即生效', () async {
    final service = await playing();
    final player = fakePlatform.lastPlayer!;
    await service.pause();
    service.debugInterruption(began: true);
    service.debugInterruption(began: false);

    await service.play();
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(service.state.playing, isTrue);
    expect(player.playing, isTrue);
    expect(service.foreignPlayCount, 0);
  });

  test('重复的中断开始事件不丢失正常播放的续播意图', () async {
    final service = await playing();
    service.debugInterruption(began: true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    service.debugInterruption(began: true);
    service.debugInterruption(began: false);
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(service.state.playing, isTrue);
    expect(fakePlatform.lastPlayer!.playing, isTrue);
  });

  test('默认不允许同时播放，其他音频请求 duck 时也要暂停', () async {
    final service = await playing();
    final player = fakePlatform.lastPlayer!;

    service.debugInterruption(began: true, type: AudioInterruptionType.duck);
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(service.state.playing, isFalse);
    expect(player.playing, isFalse);
    expect(player.volume, service.state.volume);

    service.debugInterruption(began: false, type: AudioInterruptionType.duck);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(service.state.playing, isTrue);
    expect(player.playing, isTrue);
  });

  for (final type in AudioInterruptionType.values) {
    test('允许同时播放时，$type 中断不暂停也不降低音量', () async {
      final service = await playing(allowAudioMixing: true);
      final player = fakePlatform.lastPlayer!;

      service.debugInterruption(began: true, type: type);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(service.state.playing, isTrue);
      expect(player.playing, isTrue);
      expect(player.volume, service.state.volume);

      service.debugInterruption(began: false, type: type);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(service.state.playing, isTrue);
      expect(player.playing, isTrue);
    });

    test('允许同时播放时手动暂停，$type 结束也不能误续播', () async {
      final service = await playing(allowAudioMixing: true);
      final player = fakePlatform.lastPlayer!;
      service.debugInterruption(began: true, type: type);
      await service.pause();
      service.debugInterruption(began: false, type: type);

      expect(await JustAudioBackground.onPlayCommand!.call(), isFalse);
      expect(service.state.playing, isFalse);
      expect(player.playing, isFalse);
    });
  }

  test('运行中切换同时播放立即更新音频配置和中断策略', () async {
    PlayerService.handleSystemInterruptions = true;
    final service = await playing();
    final session = await AudioSession.instance;
    expect(session.configuration!.androidWillPauseWhenDucked, isTrue);
    expect(
      session.configuration!.avAudioSessionCategoryOptions,
      AVAudioSessionCategoryOptions.none,
    );

    service.state.markAllowAudioMixing(true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(
      session.configuration!.avAudioSessionCategoryOptions,
      AVAudioSessionCategoryOptions.mixWithOthers,
    );
    service.debugInterruption(began: true);
    expect(service.state.playing, isTrue);
    service.debugInterruption(began: false);

    service.state.markAllowAudioMixing(false);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(
      session.configuration!.avAudioSessionCategoryOptions,
      AVAudioSessionCategoryOptions.none,
    );
    service.debugInterruption(began: true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(service.state.playing, isFalse);
    expect(fakePlatform.lastPlayer!.playing, isFalse);
  });

  test('接管音频焦点时，通知起播等待准备且不能覆盖随后到达的暂停', () async {
    PlayerService.handleSystemInterruptions = true;
    final service = await playing();
    final player = fakePlatform.lastPlayer!;
    await service.pause();
    expect(await JustAudioBackground.onPlayCommand!.call(), isTrue);
    unawaited(player.play(PlayRequest()));
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(player.playing, isTrue);

    await service.pause();
    final accepted = JustAudioBackground.onPlayCommand!.call();
    await service.pause();
    expect(await accepted, isFalse);
    expect(service.state.playing, isFalse);
    expect(player.playing, isFalse);
  });

  test('被其他音频打断后开启同时播放，不会自行恢复已经暂停的播放', () async {
    PlayerService.handleSystemInterruptions = true;
    final service = await playing();
    service.debugInterruption(began: true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(service.state.playing, isFalse);

    service.state.markAllowAudioMixing(true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    service.debugInterruption(began: false);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(service.state.playing, isFalse);
    expect(fakePlatform.lastPlayer!.playing, isFalse);

    await service.play();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(fakePlatform.lastPlayer!.playing, isTrue);
  });

  test('同时播放也保留耳机拔出暂停，输入设备断开不会误停', () async {
    final service = await playing(allowAudioMixing: true);
    AudioDevice device({required bool output}) => AudioDevice(
      id: output ? 'headphones' : 'microphone',
      name: '耳机',
      isInput: !output,
      isOutput: output,
      // ignore: experimental_member_use
      type: AudioDeviceType.wiredHeadset,
    );

    service.debugAudioDevicesChanged(
      AudioDevicesChangedEvent(devicesRemoved: {device(output: false)}),
    );
    expect(service.state.playing, isTrue);

    service.debugAudioDevicesChanged(
      AudioDevicesChangedEvent(devicesRemoved: {device(output: true)}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 120));
    service.debugInterruption(began: false);
    expect(service.state.playing, isFalse);
    expect(fakePlatform.lastPlayer!.playing, isFalse);
  });
}
