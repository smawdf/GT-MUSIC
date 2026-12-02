import 'dart:async';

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

/// 通知卡片 / 线控 / 蓝牙键按暂停，走的是 just_audio_background 自己的处理链：
/// 它只把平台层按停，**不经过** [PlayerService.pause]。
///
/// 这一组用例钉住引擎必须自己认出这种「外部暂停」：界面转暂停、进度与断点留着，
/// 以及最要命的那条 —— 起播看门狗不许把「停在原地」判成通道僵死、重建播放器
/// 再从原位置续播。报障口径：开着定时关闭，从通知按暂停，几秒后声音自己回来了。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeJustAudioPlatform fakePlatform;
  const audioSessionChannel = MethodChannel('com.ryanheise.audio_session');

  setUp(() {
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

  PlayerService createService(
    AppState state, {
    Future<String> Function(String rid)? fetch,
  }) {
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_test',
          platform: '测试源',
          name: '主源',
          desc: '',
          seed: 100,
          fetch: fetch ?? (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );
    // audioCache 关掉：假平台按直链 URL 报时长，缓存层会把地址换成本机代理。
    final service = PlayerService(state, sources: router, audioCache: false);
    service.crossSourceEnabled = false;
    addTearDown(service.dispose);
    return service;
  }

  test('通知暂停：界面转暂停，看门狗不会把「停在原地」判成僵死再自动续播', () async {
    final state = createState();
    final service = createService(state);
    // 报障现场就是这个组合：先开定时关闭，再从通知按暂停。
    service.setSleep(30);
    // 真机上要等 9 秒才判死；这里把窗口压到毫秒级，用例才跑得完。
    service.stallWindow = const Duration(milliseconds: 300);
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(state.playing, isTrue);

    final player = fakePlatform.lastPlayer!;
    player.emitPosition(const Duration(seconds: 30));
    await Future<void>.delayed(const Duration(milliseconds: 60));

    // 通知卡片那颗暂停键：直接按停平台层，绕开 PlayerService.pause()。
    await player.pause(PauseRequest());
    // 等过「起播假暂停」窗口，再给看门狗留两轮的时间。
    await Future<void>.delayed(const Duration(milliseconds: 1500));

    expect(state.playing, isFalse);
    expect(player.playing, isFalse);
    // 播放器实例没换 = 没有被 _recoverStall 拆掉重建、也就没有自动续播。
    expect(fakePlatform.lastPlayer, same(player));
    expect(state.position.inSeconds, 30);
    expect(state.sleepMinutes, 30);
    expect(service.lastError, isNull);

    service.setSleep(0);
  });

  test('通知里再按播放：引擎跟着转成在放，进度继续回写', () async {
    final state = createState();
    final service = createService(state);
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final player = fakePlatform.lastPlayer!;
    player.emitPosition(const Duration(seconds: 12));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await player.pause(PauseRequest());
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(state.playing, isFalse);

    // 通知卡片的播放键：同样只落到平台层，不经过 PlayerService.play()。
    // 真机上 handler 会先回调 onPlayCommand（盖章）再让平台起播，这里照这个顺序。
    JustAudioBackground.onPlayCommand!.call();
    unawaited(player.play(PlayRequest()));
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(state.playing, isTrue);

    player.emitPosition(const Duration(seconds: 40));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(state.position.inSeconds, 40);
  });

  test('起播窗口之后的暂停立即认账，不必等看门狗判死再救回来', () async {
    final state = createState();
    final service = createService(state);
    // 这条用例只验「外部暂停认不认」，把看门狗窗口拉到用例时长之外。
    service.stallWindow = const Duration(seconds: 30);
    await service.init();
    await service.load(autoplay: true);
    // 等过起播那 600ms 的兜底窗口，再按通知暂停。
    await Future<void>.delayed(const Duration(milliseconds: 800));

    final player = fakePlatform.lastPlayer!;
    player.emitPosition(const Duration(seconds: 30));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    // 真实顺序：handler 先收到暂停命令，再把平台层按停。
    JustAudioBackground.onPauseCommand!.call();
    await player.pause(PauseRequest());
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(state.playing, isFalse);
    expect(state.position.inSeconds, 30);

    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(state.playing, isFalse);
    expect(fakePlatform.lastPlayer, same(player));
  });

  test('装载中从通知按暂停：装载完成也不许自己起播', () async {
    final state = createState();
    final gate = Completer<String>();
    final service = createService(state, fetch: (_) => gate.future);
    await service.init();
    // 解析卡住 = 真机冷解析那 1–3 秒。
    final loading = service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(service.isLoading, isTrue);
    expect(state.playing, isTrue); // 起播前先乐观置真

    JustAudioBackground.onPauseCommand!.call();
    gate.complete('https://mock.cdn/rid_1.mp3');
    await loading;
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(state.playing, isFalse);
    expect(fakePlatform.lastPlayer!.playing, isFalse);
    expect(service.lastError, isNull);
  });

  test('装载中那次暂停只吃一轮：接着按下一集照常起播', () async {
    final state = createState();
    final gate = Completer<String>();
    final service = createService(state, fetch: (_) => gate.future);
    await service.init();
    final loading = service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    JustAudioBackground.onPauseCommand!.call();
    gate.complete('https://mock.cdn/rid_1.mp3');
    await loading;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(state.playing, isFalse);

    // 用户按「下一集」：这一轮没有新的暂停命令，必须正常起播。
    await service.jumpTo(2);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(state.epIndex, 2);
    expect(state.playing, isTrue);
  });

  test('装载中按过暂停后又点了别的回目：新的一轮照常起播（旧账不跟车）', () async {
    final state = createState();
    final gate = Completer<String>();
    final service = createService(state, fetch: (_) => gate.future);
    await service.init();
    final loading = service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    JustAudioBackground.onPauseCommand!.call();
    // 用户改主意：第一轮解析还卡着，直接点第 2 回。
    final jumping = service.jumpTo(2);
    gate.complete('https://mock.cdn/rid_1.mp3');
    await loading;
    await jumping;
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(state.epIndex, 2);
    expect(state.playing, isTrue);
  });

  test('起播那一帧的 playing=false 只当噪声，不许把界面闪成暂停', () async {
    final state = createState();
    final service = createService(state);
    await service.init();
    await service.load(autoplay: true);

    final player = fakePlatform.lastPlayer!;
    final seen = <bool>[];
    state.addListener(() => seen.add(state.playing));

    // just_audio 起播时先吐一帧 playing=false（play() 还没落到平台层）。
    player.emitPlaying(false);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    player.emitPlaying(true);
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(seen.contains(false), isFalse);
    expect(state.playing, isTrue);
  });

  test('通知暂停后在通知点击播放：起播初期吐出的 playing=false 不会导致误暂停', () async {
    final state = createState();
    final service = createService(state);
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final player = fakePlatform.lastPlayer!;
    player.emitPosition(const Duration(seconds: 12));
    await Future<void>.delayed(const Duration(milliseconds: 60));

    // 通知栏点击暂停
    JustAudioBackground.onPauseCommand!.call();
    await player.pause(PauseRequest());
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(state.playing, isFalse);

    // 通知栏点击播放
    final allowed = await JustAudioBackground.onPlayCommand!.call();
    expect(allowed, isTrue);

    // 平台层开始起播：ExoPlayer 在 play() 响应前先吐一帧播放事件（更新位置/缓冲）
    player.emitPosition(const Duration(seconds: 12));
    player.emitPlaying(false);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    player.emitPlaying(true);
    unawaited(player.play(PlayRequest()));
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(state.playing, isTrue);
    expect(player.playing, isTrue);
    expect(service.foreignPlayCount, 0);
  });

  test('音源未加载或出错时从通知栏点击播放：自动重新装载并起播', () async {
    final state = createState();
    final service = createService(state);
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    // 模拟之前发生错误导致通道需要重载
    service.lastError = '模拟断流';

    final allowed = await JustAudioBackground.onPlayCommand!.call();
    // 重新装载中返回 false 阻止平台空源 play，但触发内部重新装载
    expect(allowed, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(state.playing, isTrue);
    expect(service.lastError, isNull);
  });
}
