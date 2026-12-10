import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/core/theme_preset.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/playlist_filter_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('setCoverSeeds / kCoverSeedChanges', () {
    setUp(() {
      kCoverSeed.value = null;
      kCoverSeed2.value = null;
    });
    tearDown(() {
      kCoverSeed.value = null;
      kCoverSeed2.value = null;
    });

    test('pair update notifies once and updates both seeds', () {
      // kCoverSeedChanges lazily attaches forwarding listeners on first access.
      final changes = kCoverSeedChanges;
      var hits = 0;
      void count() => hits++;
      changes.addListener(count);
      addTearDown(() => changes.removeListener(count));

      const a = Color(0xFF112233);
      const b = Color(0xFF445566);
      setCoverSeeds(a, secondary: b);
      expect(hits, 1, reason: 'batched pair update must broadcast exactly once');
      expect(kCoverSeed.value, a);
      expect(kCoverSeed2.value, b);
    });

    test('repeating the same pair notifies zero times', () {
      final changes = kCoverSeedChanges;
      var hits = 0;
      void count() => hits++;
      changes.addListener(count);
      addTearDown(() => changes.removeListener(count));

      const a = Color(0xFF112233);
      const b = Color(0xFF445566);
      setCoverSeeds(a, secondary: b);
      hits = 0;
      setCoverSeeds(a, secondary: b);
      expect(hits, 0);
    });

    test('direct write to kCoverSeed still forwards a notification', () {
      final changes = kCoverSeedChanges;
      var hits = 0;
      void count() => hits++;
      changes.addListener(count);
      addTearDown(() => changes.removeListener(count));

      kCoverSeed.value = const Color(0xFFABCDEF);
      expect(hits, 1);
    });
  });

  group('AppState.logEvent isolation and burst persistence', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('logEvent and clearEventLog notify only eventLogChanges', () async {
      final state = AppState();
      addTearDown(state.dispose);
      var structural = 0;
      var log = 0;
      void onStructural() => structural++;
      void onLog() => log++;
      state.structuralChanges.addListener(onStructural);
      state.eventLogChanges.addListener(onLog);
      addTearDown(() {
        state.structuralChanges.removeListener(onStructural);
        state.eventLogChanges.removeListener(onLog);
      });

      state.logEvent('a');
      state.logEvent('b');
      await state.clearEventLog();
      expect(structural, 0);
      expect(log, greaterThanOrEqualTo(3));
    });

    test('back-to-back burst persists both entries', () async {
      final first = AppState();
      addTearDown(first.dispose);
      first.logEvent('burst1');
      first.logEvent('burst2');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await pumpEventQueue();

      final second = AppState();
      addTearDown(second.dispose);
      await second.loadSettings();
      expect(second.eventLog.any((l) => l.endsWith('burst1')), isTrue);
      expect(second.eventLog.any((l) => l.endsWith('burst2')), isTrue);
    });
  });

  group('AppState incremental prefs persistence', () {
    const unrelatedKey = 'unrelated.keepMe';

    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{
      unrelatedKey: 'untouched',
    }));

    test('markSpeed persists only its own key', () async {
      final state = AppState();
      addTearDown(state.dispose);
      state.markSpeed(1.5);
      await pumpEventQueue();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('pref.speed'), 1.5);
      expect(prefs.getString(unrelatedKey), 'untouched');
    });

    test('markGaplessPlayback persists only its own key', () async {
      final state = AppState();
      addTearDown(state.dispose);
      state.markGaplessPlayback(false);
      await pumpEventQueue();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('set.gaplessPlayback'), false);
      expect(prefs.getString(unrelatedKey), 'untouched');
    });

    test('markEqBands persists bands without losing unrelated keys', () async {
      final state = AppState();
      addTearDown(state.dispose);
      const bands = <double>[1, -2, 3, -4, 5];
      state.markEqBands(bands);
      await pumpEventQueue();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('set.eqPreset'), 'custom');
      expect(prefs.getString('set.eqBands'), isNotNull);
      expect(prefs.getString(unrelatedKey), 'untouched');
    });
  });

  group('AudioCache.trim() throttle retention after eviction', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('perf_r2_audio_');
      AudioCache.useDirectory(dir);
    });
    tearDown(() async {
      AudioCache.useDirectory(null);
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('oldest evicted, second trim within throttle skips rescan cleanly', () async {
      final newest = <File>[];
      // Three files × 70 KB (> AudioCache.minBytes=64 KB) = 210 KB;
      // budget 160 KB evicts only the oldest, leaving 140 KB <= budget so the
      // 30s throttle snapshot is retained after drop().
      const fileSize = 70 * 1024;
      for (var i = 0; i < 3; i++) {
        final file = await AudioCache.fileFor('perf_r2', 'rid_$i');
        await file.writeAsBytes(List<int>.filled(fileSize, i + 1));
        await AudioCache.markDone(file);
        await file.setLastModified(
          DateTime.now().subtract(Duration(seconds: 40 - i * 10)),
        );
        newest.add(file);
      }
      const budget = 160 * 1024;

      await AudioCache.trim(budget: budget);
      expect(await newest.first.exists(), isFalse, reason: 'oldest is evicted');
      for (final file in newest.skip(1)) {
        expect(await file.exists(), isTrue);
        expect(await File('${file.path}.done').exists(), isTrue);
      }

      // Write an out-of-band file without invalidating trim cache: if the 30s
      // throttle window survived drop(), immediate trim(budget) skips rescan.
      final extra = await AudioCache.fileFor('perf_r2', 'rid_extra');
      await extra.writeAsBytes(List<int>.filled(fileSize, 9));
      await extra.setLastModified(
        DateTime.now().subtract(const Duration(seconds: 60)),
      );
      await AudioCache.trim(budget: budget);
      expect(
        await extra.exists(),
        isTrue,
        reason: 'throttle window must survive eviction instead of rescanning',
      );
      for (final file in newest.skip(1)) {
        expect(await file.exists(), isTrue);
        expect(await File('${file.path}.done').exists(), isTrue);
      }
    });
  });

  group('visibleSongs sorting and query', () {
    MusicSong song(int id, String name, String artist) => MusicSong(
      id: id,
      name: name,
      artist: artist,
    );

    test('title/artist sort mixed Chinese and ASCII by pinyin, stable on ties',
        () {
      final songs = <MusicSong>[
        song(1, '晴天', '周杰伦'),
        song(2, 'Apple', '阿杜'),
        song(3, '阿尔法', '贝多'),
        song(4, '贝多芬', 'aArtifact'),
        song(5, '晴天', '同曲甲'),
      ];
      // Keys verified against lpinyin: aerfa < apple < beiduofen < qingting
      // (the ASCII names are lowercased). Equal 晴天 keys keep source order.
      final byTitle = visibleSongs(songs, '', PlaylistSortMode.title);
      expect(byTitle.map((s) => s.id), [3, 2, 4, 1, 5]);

      // Artist keys: aartifact < adu < beiduo < tongqujia < zhoujielun.
      final byArtist = visibleSongs(songs, '', PlaylistSortMode.artist);
      expect(byArtist.map((s) => s.id), [4, 2, 3, 5, 1]);
    });

    test('query filters by pinyin and substring', () {
      final songs = <MusicSong>[
        song(1, '晴天', '周杰伦'),
        song(2, '阿尔法', '贝多'),
        song(3, 'Apple', 'aArtifact'),
      ];
      expect(
        visibleSongs(songs, 'qt', PlaylistSortMode.title).map((s) => s.id),
        [1],
      );
      expect(
        visibleSongs(songs, 'qing', PlaylistSortMode.title).map((s) => s.id),
        [1],
      );
      expect(
        visibleSongs(songs, 'app', PlaylistSortMode.title).map((s) => s.id),
        [3],
      );
      expect(
        visibleSongs(songs, '贝多', PlaylistSortMode.artist).map((s) => s.id),
        [2],
      );
    });
  });
}
