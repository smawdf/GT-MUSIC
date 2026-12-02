import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/lyric_style.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一键对齐（打点）：把「此刻听到的那一句」对到「点击那一刻」。
///
/// 钉三件事：(1) 纯函数的算法规矩（点晚了往后推、点早了往前拉、夹 ±3s）；
/// (2) `AppState` 只动本曲那一份、全局不被动，而且二次对齐幂等；
/// (3) 歌词页真的会上报当前句的显示时间（没唱到第一句时报 null）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('alignLyricOffsetMs', () {
    test('点击晚于这一句的显示时间：歌词要往后推', () {
      expect(
        alignLyricOffsetMs(
          tappedAt: const Duration(milliseconds: 12400),
          lineAt: const Duration(seconds: 10),
          current: 200,
        ),
        2600,
      );
    });

    test('点击早于显示时间：歌词要往前拉', () {
      expect(
        alignLyricOffsetMs(
          tappedAt: const Duration(milliseconds: 9600),
          lineAt: const Duration(seconds: 10),
          current: 0,
        ),
        -400,
      );
    });

    test('夹在 ±3s：超出这个量级说明拿错了整首，别硬凑', () {
      expect(
        alignLyricOffsetMs(
          tappedAt: const Duration(seconds: 20),
          lineAt: const Duration(seconds: 1),
          current: 0,
        ),
        kLyricOffsetMax,
      );
      expect(
        alignLyricOffsetMs(
          tappedAt: Duration.zero,
          lineAt: const Duration(seconds: 20),
          current: -2800,
        ),
        kLyricOffsetMin,
      );
    });
  });

  group('AppState.alignLyricToCursor', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('没有锚点就不动（还没唱到第一句）', () async {
      final s = AppState();
      await s.loadSettings();
      expect(s.alignLyricToCursor('wy:1', const Duration(seconds: 30)), isNull);
      expect(s.lyricOffsetForRid('wy:1'), 0);
    });

    test('只动本曲：全局那份管的是整批歌', () async {
      final s = AppState();
      await s.loadSettings();
      s.markLyricOffset(500);
      s.markLyricCursor(const Duration(seconds: 10));

      final next = s.alignLyricToCursor(
        'wy:1',
        const Duration(milliseconds: 12400),
      );
      expect(next, 2400, reason: '合计 2.9s 减掉全局 0.5s');
      expect(s.lyricOffsetMs, 500, reason: '全局不动');
      expect(s.effectiveLyricOffsetMs('wy:1'), 2900);
      expect(s.effectiveLyricOffsetMs('wy:2'), 500, reason: '别的歌不受影响');
    });

    test('二次对齐幂等：歌词页报的已经是校正后的时间', () async {
      final s = AppState();
      await s.loadSettings();
      s.markLyricCursor(const Duration(seconds: 10));
      s.alignLyricToCursor('wy:1', const Duration(milliseconds: 12400));

      // 对齐之后这一句的显示时间已经变成 12.4s：再点一次不该越推越远。
      s.markLyricCursor(const Duration(milliseconds: 12400));
      final again = s.alignLyricToCursor(
        'wy:1',
        const Duration(milliseconds: 12400),
      );
      expect(again, 2400);
      expect(s.effectiveLyricOffsetMs('wy:1'), 2400);
    });

    test('rid 空着就不写', () async {
      final s = AppState();
      await s.loadSettings();
      s.markLyricCursor(const Duration(seconds: 10));
      expect(s.alignLyricToCursor('   ', const Duration(seconds: 12)), isNull);
    });
  });

  group('歌词页把当前句报上来', () {
    setUp(clearLyricFallbackCache);

    final lrc = LyricParser.parse('[00:01.00]第一句\n[00:10.00]第二句');

    Widget host(
      Duration position,
      ValueChanged<Duration?> onLine, {
      int lyricOffsetMs = 0,
    }) => MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: SizedBox(
            width: 308,
            height: 308,
            child: LyricsPane(
              rid: 'wy:1',
              position: position,
              tracking: 0.7,
              onTap: () {},
              onLine: onLine,
              lyricOffsetMs: lyricOffsetMs,
              loader: (id) async => lrc,
              controlsTop: 200,
            ),
          ),
        ),
      ),
    );

    testWidgets('唱到第二句就报第二句的显示时间', (tester) async {
      Duration? seen;
      await tester.pumpWidget(
        host(const Duration(seconds: 11), (at) => seen = at),
      );
      await tester.pumpAndSettle();
      expect(seen, const Duration(seconds: 10));
    });

    testWidgets('还没到第一句（前奏）报 null：没有可对齐的锚点', (tester) async {
      Duration? seen = const Duration(seconds: 99);
      await tester.pumpWidget(host(Duration.zero, (at) => seen = at));
      await tester.pumpAndSettle();
      expect(seen, isNull);
    });

    testWidgets('从上一句推进到下一句也会报：不是只有首次装载才报', (tester) async {
      Duration? seen;
      await tester.pumpWidget(host(Duration.zero, (at) => seen = at));
      await tester.pumpAndSettle();
      expect(seen, isNull);

      await tester.pumpWidget(
        host(const Duration(seconds: 11), (at) => seen = at),
      );
      await tester.pumpAndSettle();
      expect(
        seen,
        const Duration(seconds: 10),
        reason: '换行时锚点要跟着换，否则一键对齐会对着上一句',
      );
    });

    testWidgets('校正量一变就重报：行首时间跟着平移', (tester) async {      Duration? seen;
      await tester.pumpWidget(
        host(const Duration(seconds: 11), (at) => seen = at),
      );
      await tester.pumpAndSettle();
      expect(seen, const Duration(seconds: 10));

      await tester.pumpWidget(
        host(const Duration(seconds: 11), (at) => seen = at, lyricOffsetMs: 500),
      );
      await tester.pumpAndSettle();
      expect(
        seen,
        const Duration(milliseconds: 10500),
        reason: '整条时间轴平移后，这一句的显示时间也要跟着报新的',
      );
    });
  });
}
