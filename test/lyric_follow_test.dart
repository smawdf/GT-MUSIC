import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/lyrics_view.dart';

/// 手动翻歌词时暂停自动跟随，停手 2.5s 后回到当前行。
///
/// 修复前：手指刚把列表拖上去，下一行时间一到（320ms 动画）就被拽回当前句，
/// 长间奏想往上翻着看后面几句根本翻不动。
void main() {
  setUp(clearLyricFallbackCache);

  final lrc = LyricParser.parse(
    List.generate(
      12,
      (i) => '[00:${(i * 3).toString().padLeft(2, '0')}.00]第$i句',
    ).join('\n'),
  );

  Widget host(Duration position) => MaterialApp(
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
            loader: (id) async => lrc,
          ),
        ),
      ),
    ),
  );

  double pixels(WidgetTester tester) => tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position
      .pixels;

  testWidgets('拖动期间换行不拽回；停手 2.5s 后自己回到当前行', (tester) async {
    await tester.pumpWidget(host(Duration.zero));
    await tester.pump();
    await tester.pump();
    final rest = pixels(tester);

    // 往上拖 = 看后面的句子
    await tester.drag(find.byType(ListView), const Offset(0, -160));
    await tester.pump();
    final dragged = pixels(tester);
    expect(dragged, greaterThan(rest));

    // 悬挂期间换行：位置必须原地不动
    await tester.pumpWidget(host(const Duration(seconds: 30)));
    await tester.pump(const Duration(milliseconds: 60));
    expect(pixels(tester), closeTo(dragged, 0.5));

    // 2.5s 后恢复：动画把当前行送回焦点
    await tester.pump(AmLayout.lyricFollowResume);
    await tester.pump(const Duration(milliseconds: 900));
    expect(pixels(tester), isNot(closeTo(dragged, 1.0)));
    // 再等一帧让 whenComplete 的校正也走完，别把 Timer 留在树上
    await tester.pump(const Duration(milliseconds: 60));
  });

  testWidgets('自己发起的 animateTo 不带 dragDetails，不会被当成手动滑动', (tester) async {
    await tester.pumpWidget(host(Duration.zero));
    await tester.pump();
    await tester.pump();
    final from = pixels(tester);
    await tester.pumpWidget(host(const Duration(seconds: 9)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    // 程序滚动应该已经在动了：不能因为收到 ScrollStart 通知而自我挂起
    expect(pixels(tester), isNot(closeTo(from, 0.5)));
    await tester.pump(const Duration(milliseconds: 900));
  });
}
