import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/lyric_style.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/lyrics_view.dart';

/// 点歌词跳转：点非当前行 → 跳那一行的行首；点当前行 → 只收起/展开控件。
void main() {
  setUp(clearLyricFallbackCache);

  final lrc = LyricParser.parse('[00:01.00]第一句\n[00:10.00]第二句\n[00:20.00]第三句');

  Widget host({
    required List<Duration> seeks,
    required List<void> taps,
    Duration position = const Duration(seconds: 11),
    bool seekable = true,
  }) {
    return MaterialApp(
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
              onTap: () => taps.add(null),
              onSeek: seekable ? seeks.add : null,
              loader: (_) async => lrc,
              lyricScale: 1.0,
              lyricAlign: LyricAlign.center,
              lyricFont: LyricFont.system,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('点前面的行跳回它的行首，不触发收起', (tester) async {
    final seeks = <Duration>[];
    final taps = <void>[];
    await tester.pumpWidget(host(seeks: seeks, taps: taps));
    await tester.pumpAndSettle();

    await tester.tap(find.text('第一句'));
    await tester.pump();

    expect(seeks, <Duration>[const Duration(seconds: 1)]);
    expect(taps, isEmpty);
  });

  testWidgets('点后面的行往后跳，行首时间就是目标', (tester) async {
    final seeks = <Duration>[];
    final taps = <void>[];
    await tester.pumpWidget(host(seeks: seeks, taps: taps));
    await tester.pumpAndSettle();

    await tester.tap(find.text('第三句'));
    await tester.pump();

    expect(seeks, <Duration>[const Duration(seconds: 20)]);
    expect(taps, isEmpty);
  });

  testWidgets('点当前行不跳，仍然收起/展开控件', (tester) async {
    final seeks = <Duration>[];
    final taps = <void>[];
    await tester.pumpWidget(host(seeks: seeks, taps: taps));
    await tester.pumpAndSettle();

    await tester.tap(find.text('第二句'));
    await tester.pump();

    expect(seeks, isEmpty);
    expect(taps, hasLength(1));
  });

  testWidgets('不给 onSeek 时整块仍在老行为上：点任何一行都只是收起/展开', (tester) async {
    final seeks = <Duration>[];
    final taps = <void>[];
    await tester.pumpWidget(host(seeks: seeks, taps: taps, seekable: false));
    await tester.pumpAndSettle();

    await tester.tap(find.text('第一句'));
    await tester.pump();

    expect(seeks, isEmpty);
    expect(taps, hasLength(1));
  });
}
