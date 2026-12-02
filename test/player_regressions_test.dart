import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';

import 'player_service_test.dart' show FakeJustAudioPlatform;

BookAudio track(int id, {int seconds = 240}) => BookAudio(
  id: 'wy:$id',
  title: 'Track $id',
  artist: 'Fixture artist',
  albumId: id,
  cover: '',
  palette: CoverPalette.fallback,
  total: 1,
  episodes: [
    Episode(index: 1, rid: 'wy:$id', name: 'Track $id', duration: seconds),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.ryanheise.audio_session');
  late FakeJustAudioPlatform platform;
  late Directory cacheRoot;
  late List<String> resolutions;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    platform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    resolutions = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'setActive' ? true : null,
        );
    cacheRoot = await Directory.systemTemp.createTemp('gt-player-regression-');
    AudioCache.useDirectory(cacheRoot);
  });

  tearDown(() async {
    AudioCache.useDirectory(null);
    if (await cacheRoot.exists()) await cacheRoot.delete(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  AppState stateWith(List<BookAudio> tracks, {int at = 0}) {
    final state = AppState();
    state.adoptMany(tracks);
    state.bookId = tracks[at].id;
    state.epIndex = 1;
    state.crossFade = false;
    state.preloadAhead = 0;
    return state;
  }

  PlayerService serviceFor(
    AppState state, {
    bool offline = false,
    bool cache = false,
    int bytes = 10 << 20,
  }) {
    final router = SourceRouter(
      byteProbe: (_) async => bytes,
      customSpecs: [
        SourceSpec(
          id: 'fixture',
          platform: 'fixture',
          name: 'fixture',
          desc: '',
          seed: 100,
          fetch: (rid) async {
            resolutions.add(rid);
            if (offline) throw const SocketException('offline fixture');
            return 'https://mock.cdn/$rid.mp3';
          },
        ),
      ],
    );
    final service = PlayerService(state, sources: router, audioCache: cache);
    service.isMusic = () => true;
    service.crossSourceEnabled = false;
    addTearDown(service.dispose);
    return service;
  }

  Future<void> completeTrack() async {
    platform.lastPlayer!.emitCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }

  test('completed local cache plays with every resolver offline', () async {
    final state = stateWith([track(1)]);
    final cached = await AudioCache.fileFor('wy:1', 'wy:1');
    await cached.writeAsBytes(Uint8List(AudioCache.minBytes + 1));
    await AudioCache.markDone(cached);
    final service = serviceFor(state, offline: true, cache: true);
    await service.init();
    await service.load(autoplay: false);
    expect(service.lastError, isNull);
    expect(platform.lastPlayer!.loadedUri, Uri.file(cached.path).toString());
    expect(resolutions, isEmpty);
  });

  test('90 second 128k music passes the resolver and player checks', () async {
    final state = stateWith([track(1, seconds: 90)]);
    platform.urlDurations['https://mock.cdn/wy:1.mp3'] = const Duration(
      seconds: 90,
    );
    final service = serviceFor(state, bytes: 1440000);
    await service.init();
    await service.load(autoplay: false);
    expect(service.lastError, isNull);
    expect(state.duration, const Duration(seconds: 90));
    expect(service.sources.stat('fixture').fail, 0);
  });

  test(
    'a full short song completes without being retried as a placeholder',
    () async {
      final state = stateWith([track(1, seconds: 90)]);
      state.queue.setList(const [QueueItem('wy:1', 1)], repeat: RepeatMode.off);
      platform.urlDurations['https://mock.cdn/wy:1.mp3'] = const Duration(
        seconds: 90,
      );
      final service = serviceFor(state, bytes: 1440000);
      await service.init();
      await service.load();
      await completeTrack();
      expect(service.lastError, isNull);
      expect(service.sources.stat('fixture').fail, 0);
      expect(resolutions, ['wy:1']);
      expect(state.playing, isFalse);
    },
  );

  test('known long song still rejects an 11 second placeholder', () async {
    final state = stateWith([track(1)]);
    platform.urlDurations['https://mock.cdn/wy:1.mp3'] = const Duration(
      seconds: 11,
    );
    final service = serviceFor(state, bytes: 181521);
    await service.init();
    await service.load(autoplay: false);
    expect(service.hasError, isTrue);
    expect(service.sources.stat('fixture').fail, 1);
  });

  for (final offline in [false, true]) {
    test(
      'cached late placeholder retries current song (offline=$offline)',
      () async {
        final state = stateWith([track(1), track(2)]);
        state.queue.setList(const [QueueItem('wy:1', 1), QueueItem('wy:2', 1)]);
        final cached = await AudioCache.fileFor('wy:1', 'wy:1');
        await cached.writeAsBytes(List<int>.filled(AudioCache.minBytes + 1, 0));
        await AudioCache.markDone(cached);
        platform.completedAs[Uri.file(cached.path).toString()] = const Duration(
          seconds: 11,
        );
        final service = serviceFor(state, cache: true, offline: offline);
        await service.init();
        await service.load();
        expect(resolutions, isEmpty);
        await completeTrack();
        expect(state.bookId, 'wy:1');
        expect(state.queue.index, 0);
        expect(await AudioCache.ready('wy:1', 'wy:1'), isNull);
        // Background prefetch may resolve wy:2, but only wy:1 is reloaded.
        expect(resolutions.where((rid) => rid == 'wy:1'), ['wy:1']);
        expect(service.hasError, offline);
        if (!offline) expect(service.sources.stat('fixture').fail, 0);
      },
    );
  }

  for (final repeat in [RepeatMode.off, RepeatMode.one, RepeatMode.all]) {
    test(
      'singleton chapter queue respects ${repeat.name} without syncing player mode',
      () async {
        final state = stateWith([
          BookAudio(
            id: 'wy:1',
            albumId: 1,
            title: 'Two chapters',
            artist: '',
            total: 2,
            cover: '',
            palette: CoverPalette.fallback,
            episodes: const [
              Episode(index: 1, rid: 'wy:1', name: 'One', duration: 240),
              Episode(index: 2, rid: 'wy:2', name: 'Two', duration: 240),
            ],
          ),
        ]);
        state.queue.setList(const [QueueItem('wy:1', 1)], repeat: repeat);
        final service = serviceFor(state);
        await service.init();
        await service.load();
        await completeTrack();
        expect(state.epIndex, repeat == RepeatMode.all ? 2 : 1);
        expect(state.playing, repeat != RepeatMode.off);
        if (repeat == RepeatMode.one) {
          expect(platform.lastPlayer!.seekPosition, Duration.zero);
        }
      },
    );
  }

  test('singleton repeat one restarts on every completion', () async {
    final state = stateWith([track(1)]);
    state.queue.setSingle('wy:1', 1);
    state.queue.setRepeat(RepeatMode.one);
    final service = serviceFor(state);
    service.setMode('one');
    await service.init();
    await service.load();
    await completeTrack();
    expect(platform.lastPlayer!.seekPosition, Duration.zero);
    expect(state.playing, isTrue);
    await completeTrack();
    expect(state.playing, isTrue);
    expect(state.queue.index, 0);
  });

  for (final singleton in [false, true]) {
    test(
      'repeat off preserves ${singleton ? 'singleton' : 'explicit'} queue at completion',
      () async {
        final tracks = [track(1), track(2), track(3)];
        final state = stateWith(tracks, at: 1);
        state.setMusicSeed(tracks);
        state.queue.setList(
          [
            if (!singleton) const QueueItem('wy:1', 1),
            const QueueItem('wy:2', 1),
          ],
          startAt: singleton ? 0 : 1,
          repeat: RepeatMode.off,
        );
        final service = serviceFor(state);
        await service.init();
        await service.load();
        await completeTrack();
        expect(state.queue.length, singleton ? 1 : 2);
        expect(state.bookId, 'wy:2');
        expect(state.playing, isFalse);
        await service.next();
        expect(state.bookId, 'wy:2');
        expect(state.queue.length, singleton ? 1 : 2);
      },
    );
  }

  test(
    'adjacent duplicate occurrences advance individually then reach next song',
    () async {
      final state = stateWith([track(1), track(2)]);
      state.queue.setList(const [
        QueueItem('wy:1', 1),
        QueueItem('wy:1', 1),
        QueueItem('wy:2', 1),
      ]);
      final service = serviceFor(state);
      await service.init();
      await service.load();
      await service.next();
      expect(state.queue.index, 1);
      expect(state.bookId, 'wy:1');
      await service.next();
      expect(state.queue.index, 2);
      expect(state.bookId, 'wy:2');
    },
  );

  test(
    'clicking a later duplicate commits that exact queue occurrence',
    () async {
      final state = stateWith([track(1), track(2)]);
      state.queue.setList(const [
        QueueItem('wy:1', 1),
        QueueItem('wy:2', 1),
        QueueItem('wy:1', 1),
      ]);
      final service = serviceFor(state);
      await service.init();
      await service.load();
      await service.playQueueItem(state.queue.items[2]);
      expect(state.queue.index, 2);
      expect(state.bookId, 'wy:1');
    },
  );
}
