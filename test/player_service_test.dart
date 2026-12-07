import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// The platform API is transitive through just_audio and used only by this test.
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/audio_eq.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeJustAudioPlatform fakePlatform;
  late Directory cacheDirectory;
  const audioSessionChannel = MethodChannel('com.ryanheise.audio_session');

  setUp(() async {
    cacheDirectory = await Directory.systemTemp.createTemp(
      'gt-player-service-',
    );
    AudioCache.useDirectory(cacheDirectory);
    SharedPreferences.setMockInitialValues({});
    fakePlatform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = fakePlatform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioSessionChannel, (call) async {
          if (call.method == 'setActive') return true;
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioSessionChannel, null);
    AudioCache.useDirectory(null);
    if (await cacheDirectory.exists()) {
      await cacheDirectory.delete(recursive: true);
    }
  });

  AppState createTestState() {
    final state = AppState();
    state.db['b1'] = const BookAudio(
      id: 'b1',
      title: '白眉大侠',
      artist: '单田芳',
      albumId: 100,
      cover: 'mock_cover.jpg',
      palette: CoverPalette.fallback,
      total: 10,
      episodes: [
        Episode(index: 1, rid: 'rid_1', name: '第1回', duration: 1200),
        Episode(index: 2, rid: 'rid_2', name: '第2回', duration: 1200),
        Episode(index: 3, rid: 'rid_3', name: '第3回', duration: 1200),
      ],
    );
    state.bookId = 'b1';
    state.epIndex = 1;
    state.crossFade = false;
    return state;
  }

  test('load() 成功加载后不会被 play() 的 Future 挂起，可正常返回', () async {
    final state = createTestState();
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_test',
          platform: '测试源',
          name: '主源',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();

    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(service.lastError, isNull);
    expect(service.hasError, isFalse);
    expect(state.playing, isTrue);
    expect(fakePlatform.lastPlayer?.playFuturePending, isTrue);

    await service.pause();
    expect(fakePlatform.lastPlayer?.playFuturePending, isFalse);

    await service.dispose();
  });

  test('音乐模式：队列只剩一首时，「下一首」拿首页那份列表补出目标', () async {
    // 冷启动恢复出来的播放是一条单曲队列（PlayQueue.syncExternal 没命中列表
    // 就退化成一首），「下一首」于是没有目标。首页那份列表才是用户心里的下一首。
    BookAudio single(int i) => BookAudio(
      id: 'wy:$i',
      title: '歌 $i',
      artist: '歌手',
      albumId: i,
      cover: '',
      palette: CoverPalette.fallback,
      total: 1,
      episodes: <Episode>[
        Episode(index: 1, rid: 'wy:$i', name: '歌 $i', duration: 200),
      ],
    );

    final state = AppState();
    final seed = <BookAudio>[single(1), single(2), single(3)];
    state.adoptMany(seed);
    state.setMusicSeed(seed);
    state.bookId = 'wy:1';
    state.epIndex = 1;
    state.crossFade = false;
    state.queue.setSingle('wy:1', 1);

    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_test',
          platform: '测试源',
          name: '主源',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );
    final service = PlayerService(state, sources: router, audioCache: false)
      ..isMusic = () => true;
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(state.bookId, 'wy:1');

    await service.next();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(state.bookId, 'wy:2');

    await service.dispose();
  });

  test('Sound Check 打开后有效音量被归一化，关闭立即恢复用户音量', () async {
    final state = createTestState();
    state.crossFade = false;
    state.volume = 1.0;
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_test',
          platform: '测试源',
          name: '主源',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // 无实测响度 → 按平台系数温和衰减。
    final expectedGain = soundCheckGain(enabled: true, rid: 'rid_1');
    expect(expectedGain, lessThan(1.0));
    expect(state.soundCheck, isFalse);
    expect(service.effectiveVolume, closeTo(1.0, 0.0001));

    state.markSoundCheck(true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(service.effectiveVolume, closeTo(expectedGain, 0.0001));
    expect(fakePlatform.lastPlayer?.volume, closeTo(expectedGain, 0.0001));

    state.markSoundCheck(false);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(service.effectiveVolume, closeTo(1.0, 0.0001));
    expect(fakePlatform.lastPlayer?.volume, closeTo(1.0, 0.0001));

    await service.dispose();
  });

  test('跳片头在起播出声前执行 seek，不会泄露片头', () async {
    final state = createTestState();
    state.skipIntro = true;
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_test',
          platform: '测试源',
          name: '主源',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();

    await service.load(autoplay: true);

    expect(
      fakePlatform.lastPlayer?.seekPosition,
      equals(const Duration(seconds: 15)),
    );
    expect(state.position, equals(const Duration(seconds: 15)));

    await service.dispose();
  });

  test('淡入模式下起播音量从 0 斜坡上升，且 pause 时淡入被取消并恢复正常音量', () async {
    final state = createTestState();
    state.crossFade = true;
    state.volume = 1.0;
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_test',
          platform: '测试源',
          name: '主源',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();

    await service.load(autoplay: true);
    expect(state.playing, isTrue);

    // 暂停会打断淡入并恢复音量
    await service.pause();
    expect(state.playing, isFalse);
    // Sound Check 默认关闭，用户音量 1.0 时有效音量仍为 1.0。
    expect(service.effectiveVolume, equals(1.0));
    expect(service.appliedVolume, equals(1.0));

    await service.dispose();
  });

  test('加载异步过程中手动 pause()，加载完成后不会把状态改回 playing', () async {
    final state = createTestState();
    final completer = Completer<String>();
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_slow',
          platform: '慢速源',
          name: '慢',
          desc: 'desc',
          seed: 100,
          fetch: (rid) => completer.future,
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();

    final loadFuture = service.load(autoplay: true);
    // 用户在解析完成前手动点击暂停
    await service.pause();
    expect(state.playing, isFalse);

    // 此时慢速网络解析完成
    completer.complete('https://mock.cdn/rid_1.mp3');
    await loadFuture;

    // 状态必须保持暂停，绝不能覆写为播放
    expect(state.playing, isFalse);

    await service.dispose();
  });

  test('加载失败时清理 playing/ticker，暴露 lastError，不虚构时长与进度，保护断点', () async {
    final state = createTestState();
    state.resumePosition = const Duration(seconds: 180);

    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_fail',
          platform: '坏源',
          name: '挂掉',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => throw Exception('网络连接超时'),
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();

    await service.load(autoplay: true);

    expect(service.lastError, isNotNull);
    expect(service.hasError, isTrue);
    expect(state.playing, isFalse);
    expect(service.isFallbackTickerActive, isFalse);
    // 不编造 1611 虚假时长
    expect(state.duration, equals(Duration.zero));
    expect(state.position, equals(Duration.zero));
    // 保护持久断点未被擦除
    expect(state.resumePosition, equals(const Duration(seconds: 180)));

    await service.dispose();
  });

  test('源解析返回 URL 但实际音频加载失败时，自动降级尝试下一源，仅成功源记为 ok 并缓存', () async {
    final state = createTestState();
    fakePlatform.failUrls.add('https://mock.cdn/bad_cdn.mp3');

    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_bad_link',
          platform: '源1',
          name: '返回死链',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/bad_cdn.mp3',
        ),
        SourceSpec(
          id: 'src_good_link',
          platform: '源2',
          name: '可播好链',
          desc: 'desc',
          seed: 50,
          fetch: (rid) async => 'https://mock.cdn/good_cdn.mp3',
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();

    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(service.lastError, isNull);
    expect(state.playing, isTrue);

    // 源1 加载失败：fail 计数为 1，且缓存中没有它的死链
    expect(router.stat('src_bad_link').fail, equals(1));
    expect(router.hasCached('rid_1'), isTrue);

    // 源2 成功加载：ok 计数为 1
    expect(router.stat('src_good_link').ok, equals(1));

    await service.dispose();
  });

  test('retry() 与 toggle() 在错误状态下可靠重新触发 load', () async {
    final state = createTestState();
    var failCount = 0;
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_flake',
          platform: '不稳定源',
          name: '重试源',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async {
            if (failCount++ == 0) {
              throw Exception('第一次请求失败');
            }
            return 'https://mock.cdn/retry_ok.mp3';
          },
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();

    // 第一次加载失败
    await service.load(autoplay: true);
    expect(service.hasError, isTrue);
    expect(state.playing, isFalse);

    // 调用 retry 重试当前回目
    await service.retry();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(service.hasError, isFalse);
    expect(service.lastError, isNull);
    expect(state.playing, isTrue);

    await service.dispose();
  });

  test('completed 触发时防重复切集（outro 监听与 completed stream 均触发时只跳一集）', () async {
    final state = createTestState();
    state.skipOutro = true;
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_test',
          platform: '测试源',
          name: '主源',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();
    await service.load(autoplay: true);
    expect(state.epIndex, equals(1));

    // 触发片尾跳过，同时 completed 事件到达
    fakePlatform.lastPlayer?.emitPosition(const Duration(seconds: 1190));
    fakePlatform.lastPlayer?.emitCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 150));

    // 只能切到第 2 回，不得重复跳到第 3 回
    expect(state.epIndex, equals(2));

    await service.dispose();
  });

  test('切书期间旧 positionStream 事件不会把旧音频进度写给新书', () async {
    final state = createTestState();
    state.db['b2'] = const BookAudio(
      id: 'b2',
      title: '乱世枭雄',
      artist: '单田芳',
      albumId: 101,
      cover: 'cover2.jpg',
      palette: CoverPalette.fallback,
      total: 10,
      episodes: [
        Episode(index: 1, rid: 'b2_rid_1', name: '第1回', duration: 1500),
      ],
    );

    final slowCompleter = Completer<String>();
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_test',
          platform: '测试源',
          name: '主源',
          desc: 'desc',
          seed: 100,
          fetch: (rid) {
            if (rid == 'b2_rid_1') {
              return slowCompleter.future;
            }
            return Future.value('https://mock.cdn/$rid.mp3');
          },
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();

    await service.load(autoplay: true);
    fakePlatform.lastPlayer?.emitPosition(const Duration(seconds: 300));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      (state.position - const Duration(seconds: 300)).inMicroseconds.abs(),
      lessThan(5000),
    );

    final switchFuture = service.switchBook('b2', ep: 1);

    // 在切书加载期间，旧音频流发出旧位置事件
    fakePlatform.lastPlayer?.emitPosition(const Duration(seconds: 301));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(state.position, equals(Duration.zero));

    slowCompleter.complete('https://mock.cdn/b2_rid_1.mp3');
    await switchFuture;

    expect(state.bookId, equals('b2'));
    expect(state.epIndex, equals(1));
    expect(state.position, equals(Duration.zero));

    await service.dispose();
  });

  test('失败状态下 seek() 不会虚构进度或写入保存断点', () async {
    final state = createTestState();
    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_fail',
          platform: '坏源',
          name: '挂掉',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => throw Exception('解析失败'),
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();

    await service.load(autoplay: true);
    expect(service.hasError, isTrue);
    expect(state.position, equals(Duration.zero));
    expect(state.duration, equals(Duration.zero));

    // 错误状态下 seek(100s)
    await service.seek(const Duration(seconds: 100));

    expect(state.position, equals(Duration.zero));
    expect(state.duration, equals(Duration.zero));

    await service.dispose();
  });

  test('提示片只有 11 秒时判定为假源，自动换下一条链路且不打扰用户', () async {
    final state = createTestState();
    fakePlatform.urlDurations['https://mock.cdn/frag.mp3'] = const Duration(
      seconds: 11,
    );

    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'frag_src',
          platform: '酷我畅听',
          name: 'anti·mp3',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/frag.mp3',
        ),
        SourceSpec(
          id: 'good_src',
          platform: '回声听书',
          name: '签名口',
          desc: 'desc',
          seed: 90,
          fetch: (rid) async => 'https://mock.cdn/full.mp3',
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // 用户侧完全无感：没有报错，播的是正常时长的那条链。
    expect(service.lastError, isNull);
    expect(state.playing, isTrue);
    expect(state.duration, equals(const Duration(seconds: 1200)));

    // 假源被记账，真源被记账，供后续排序使用。
    expect(router.stat('frag_src').fail, equals(1));
    expect(router.stat('good_src').ok, equals(1));

    await service.dispose();
  });

  test('提示片播完才暴露时不跳下一回，自动换源并回到原进度', () async {
    final state = createTestState();
    state.resumePosition = const Duration(seconds: 300);
    fakePlatform.completedAs['https://mock.cdn/frag.mp3'] = const Duration(
      seconds: 11,
    );

    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'frag_src',
          platform: '酷我畅听',
          name: 'anti·mp3',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/frag.mp3',
        ),
        SourceSpec(
          id: 'good_src',
          platform: '回声听书',
          name: '签名口',
          desc: 'desc',
          seed: 90,
          fetch: (rid) async => 'https://mock.cdn/full.mp3',
        ),
      ],
    );

    // audioCache 关掉：假平台按直链 URL 模拟失败与时长，缓存层会把地址换成
    // 本机代理，那些 URL 断言就失去意义了。缓存路径另有专项测试。
    final service = PlayerService(state, sources: router, audioCache: false);
    await service.init();
    await service.load(autoplay: true);

    // 监听器在 11 秒后收到「播放完成」——真实场景里这就是提示音放完了。
    fakePlatform.lastPlayer!.emitCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // 关键：没有跳到下一回，仍在同一回，并从原进度重来。
    expect(state.epIndex, equals(1));
    expect(service.lastError, isNull);
    expect(state.duration, equals(const Duration(seconds: 1200)));
    expect(
      fakePlatform.lastPlayer!.seekPosition,
      equals(const Duration(seconds: 300)),
    );
    expect(router.stat('frag_src').fail, equals(1));

    await service.dispose();
  });

  test('已缓存的一集直接播本地文件，不再回源', () async {
    final state = createTestState();
    final cached = await AudioCache.fileFor(state.bookId, 'rid_1');
    await cached.writeAsBytes(List<int>.filled(AudioCache.minBytes + 1, 0));
    await AudioCache.markDone(cached);
    addTearDown(() => AudioCache.drop(cached));

    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_cache_hit',
          platform: '测试源',
          name: '网络口',
          desc: 'desc',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );

    final service = PlayerService(state, sources: router);
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // 播放器拿到的是本地缓存文件，而不是回源地址。
    final loaded = fakePlatform.lastPlayer!.loadedUri;
    expect(loaded, startsWith('file://'));
    expect(loaded, contains(AudioCache.fileNameFor(state.bookId, 'rid_1')));
    expect(state.playing, isTrue);
    expect(service.lastError, isNull);

    await service.dispose();
  });

  test('原平台的链路全挂了，会跨到别的平台拿同一首', () async {
    // 顺序是用户 2026-11-01 定的：先换平台，平台都不行才降档。这一条只验
    // 「跨得过去」——档位与预算的规则在 test/cross_source_test.dart 里。
    const book = BookAudio(
      id: 'wy:186016',
      title: '七里香',
      artist: '周杰伦',
      albumId: 186016,
      cover: '',
      palette: CoverPalette.fallback,
      total: 1,
      episodes: <Episode>[
        Episode(index: 1, rid: 'wy:186016', name: '七里香', duration: 299),
      ],
    );
    final state = AppState();
    state.adoptMany(const <BookAudio>[book]);
    state.setMusicSeed(const <BookAudio>[book]);
    state.bookId = 'wy:186016';
    state.epIndex = 1;
    state.crossFade = false;
    state.queue.setSingle('wy:186016', 1);

    final router = SourceRouter(
      customSpecs: [
        SourceSpec(
          id: 'src_wy_dead',
          platform: '网易云',
          name: '原平台',
          desc: 'desc',
          seed: 100,
          accepts: (rid) => rid.startsWith('wy:'),
          fetch: (rid) async => throw const SourceException('网易云没有这首'),
        ),
        SourceSpec(
          id: 'src_qq_alive',
          platform: 'QQ音乐',
          name: '别平台',
          desc: 'desc',
          seed: 60,
          accepts: (rid) => rid.startsWith('qq:'),
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
          fetchExact: (rid, q) async =>
              SourceLink('https://mock.cdn/$rid/${q.id}.mp3', quality: q),
        ),
      ],
    );

    final service = PlayerService(state, sources: router, audioCache: false)
      ..isMusic = () => true;
    service.crossSource.search = (platform, keyword) async =>
        platform == MusicPlatform.qq
        ? <MusicSong>[
            const MusicSong(
              id: 186016,
              name: '七里香',
              artist: '周杰伦',
              seconds: 299,
              source: MusicPlatform.qq,
              rid: 'qq:186016',
            ),
          ]
        : const <MusicSong>[];
    await service.init();
    await service.load(autoplay: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(service.lastError, isNull);
    expect(fakePlatform.lastPlayer?.loadedUri, contains('qq:186016'));
    expect(state.playing, isTrue);

    await service.dispose();
  });
}

class FakeJustAudioPlatform extends JustAudioPlatform {
  FakeJustAudioPlatform() : super();

  FakeAudioPlayerPlatform? lastPlayer;
  final Set<String> failUrls = {};

  /// url → 这条直链实际解码出来的时长（用来模拟「只有 11 秒的提示片」）。
  final Map<String, Duration> urlDurations = {};

  /// url → 只有「播完」那一刻才报出的时长（模拟没有时长元数据的假流）。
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
  ) async {
    return DisposePlayerResponse();
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async {
    return DisposeAllPlayersResponse();
  }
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

  /// 当前这条直链解码出来的时长（emitCompleted 用它，模拟残片播完）。
  Duration loadedDuration = const Duration(seconds: 1200);

  /// 当前直链，以及「只有播完才报出真实时长」的场景覆盖。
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

  /// 模拟卡在 buffering/loading 且位置不动（TCP 僵死，不吐 error）。
  void emitBuffering(Duration position) {
    _eventController.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.buffering,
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

  /// 只改平台层的 playing 标记，不碰播放位置。
  ///
  /// 两种真实场景都靠它复现：just_audio 起播那一刻会先报一帧 playing=false，
  /// 以及通知卡片 / 线控把播放器按停（那条链路不经过 PlayerService.pause）。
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
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    return SetLoopModeResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async {
    return SetShuffleModeResponse();
  }

  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async {
    return SetShuffleOrderResponse();
  }

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async {
    return SetPitchResponse();
  }

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async {
    return SetSkipSilenceResponse();
  }

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
  setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async {
    return SetAutomaticallyWaitsToMinimizeStallingResponse();
  }

  @override
  Future<SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse>
  setCanUseNetworkResourcesForLiveStreamingWhilePaused(
    SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest request,
  ) async {
    return SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse();
  }

  @override
  Future<SetPreferredPeakBitRateResponse> setPreferredPeakBitRate(
    SetPreferredPeakBitRateRequest request,
  ) async {
    return SetPreferredPeakBitRateResponse();
  }

  @override
  Future<SetAllowsExternalPlaybackResponse> setAllowsExternalPlayback(
    SetAllowsExternalPlaybackRequest request,
  ) async {
    return SetAllowsExternalPlaybackResponse();
  }

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async {
    return SetAndroidAudioAttributesResponse();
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
