import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/lyrics_view.dart';

/// 重播 / 拖回开头：歌词列表必须跟着回到首句落点。
///
/// 回归自 YG 2026-11-19 实拍：一首歌放完（或暂停在中间）再从头播，歌词区
/// 整块空了 —— 只剩间奏的三个呼吸点在飘。根因是 position 回到 0 时
/// `indexAt` 给出 -1，而 `_center(-1)` 直接 return，ListView 停在上一次的
/// 末尾：视口里是尾部那几句或整片 padding 空白，首句根本没建出来。
void main() {
  setUp(clearLyricFallbackCache);

  /// 20 句、每句 5 秒、首句 5 秒起（对应真实的「有前奏」歌词）。
  final withIntro = LyricParser.parse(
    [
      for (var i = 0; i < 20; i++)
        '[00:${(i * 5 + 5).toString().padLeft(2, '0')}.00]第${i + 1}句',
    ].join('\n'),
  );

  Widget pane(Duration position, {Lrc? lrc}) => MaterialApp(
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
            loader: (id) async => lrc ?? withIntro,
            controlsTop: 200,
          ),
        ),
      ),
    ),
  );

  double centerInPane(WidgetTester t, String text) =>
      t.getCenter(find.text(text)).dy -
      t.getTopLeft(find.byType(LyricsPane)).dy;

  final focus = AmLayout.lyricFocusY(
    height: 308,
    topFade: 20,
    controlsTop: 200,
  );

  testWidgets('播到末尾再从头播（首句在 5s，进度 0 时没有当前行）', (tester) async {
    await tester.pumpWidget(pane(const Duration(seconds: 96)));
    await tester.pumpAndSettle();
    expect(find.text('第19句'), findsOneWidget);

    await tester.pumpWidget(pane(Duration.zero));
    await tester.pumpAndSettle();

    // 首句必须重新建出来，并且落在同一条视觉落点上。
    expect(find.text('第1句'), findsOneWidget);
    expect(centerInPane(tester, '第1句'), closeTo(focus, 12));
  });

  testWidgets('播到末尾再从头播（首句在 0s，进度 0 时已有当前行）', (tester) async {
    final fromZero = LyricParser.parse(
      [
        for (var i = 0; i < 20; i++)
          '[00:${(i * 5).toString().padLeft(2, '0')}.00]第${i + 1}句',
      ].join('\n'),
    );
    await tester.pumpWidget(pane(const Duration(seconds: 96), lrc: fromZero));
    await tester.pumpAndSettle();
    expect(find.text('第20句'), findsOneWidget);

    await tester.pumpWidget(pane(Duration.zero, lrc: fromZero));
    await tester.pumpAndSettle();

    expect(centerInPane(tester, '第1句'), closeTo(focus, 12));
  });
}
