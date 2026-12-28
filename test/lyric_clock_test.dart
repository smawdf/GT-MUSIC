import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/lyrics_view.dart';

/// 歌词时间轴：**展示时钟**而不是「上报值」。
///
/// just_audio 的 `positionStream` 是 200ms 一档的量化快照，一条上报到达界面时
/// 真实进度已经又走了 0–200ms；早先那一套还多一层「上报之间最多外推 320ms，
/// 到顶就冻住」。两件事叠起来就是用户说的「歌词慢半拍、换句一卡一卡」。
///
/// 现在：上报只负责对齐，两次上报之间 Ticker 让时钟自己走，行切换也读这个时钟。
/// 这一组用例钉住四条：(1) 换行不等下一次上报；(2) 落后一道量化的上报不许把
/// 时钟拽回去（否则每 200ms 退一次）；(3) 暂停时绝不自走；(4) 倍速要跟着缩放。
void main() {
  setUp(clearLyricFallbackCache);

  /// 第一句 0s、第二句 1.6s：间隔取 1.6s，好让「落后 200ms」这种量化误差
  /// 正好跨在两句中间（1.5s 落在第一句、1.7s 已经到第二句）。
  final lrc = LyricParser.parse('[00:00.00]甲句\n[00:01.60]乙句\n[00:04.00]丙句');

  Widget host({
    required Duration position,
    bool playing = false,
    double speed = 1.0,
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
            playing: playing,
            speed: speed,
            tracking: 0.7,
            onTap: () {},
            loader: (id) async => lrc,
            controlsTop: 200,
          ),
        ),
      ),
    ),
  );

  /// 这一行「是不是当前行」：读外层 [AnimatedDefaultTextStyle] 的目标透明度。
  ///
  /// 当前行改为持续挂载 `_LyricBlurLayer` 做平滑色/模糊渐变后，切行首帧渲染值
  /// 仍在从 0.44 起步过渡，因此断言时钟切换瞬间要读 [AnimatedDefaultTextStyle]
  /// 的目标样式（α=1.0 当前行、0.44 邻行），避免把平滑过渡误判成时钟没走。
  double? sizeOf(WidgetTester tester, String text) => tester
      .widget<AnimatedDefaultTextStyle>(
        find
            .ancestor(
              of: find.text(text),
              matching: find.byType(AnimatedDefaultTextStyle),
            )
            .first,
      )
      .style
      .color
      ?.a;

  /// 时钟在转，pumpAndSettle 永远等不到静止：一律按帧推进。
  Future<void> settleLoad(WidgetTester tester) async {
    await tester.pump(); // 取词的 Future 落定
    await tester.pump(const Duration(milliseconds: 16));
  }

  testWidgets('换行不等下一次 200ms 上报：时钟走到 1.6s 就换', (tester) async {
    await tester.pumpWidget(
      host(position: Duration.zero, playing: true),
    );
    await settleLoad(tester);
    expect(sizeOf(tester, '甲句'), 1.0, reason: '起点在第一句');

    // 一条新上报都没有，只有时钟在走：1.7s 已经该到第二句了。
    await tester.pump(const Duration(milliseconds: 1700));
    expect(sizeOf(tester, '乙句'), 1.0, reason: '时钟走到 1.6s 之后就该换行');
    expect(sizeOf(tester, '甲句'), closeTo(0.44, 0.01));
  });

  testWidgets('落后一道量化的上报不把时钟拽回去，行号不回退', (tester) async {
    await tester.pumpWidget(
      host(position: Duration.zero, playing: true),
    );
    await settleLoad(tester);
    await tester.pump(const Duration(milliseconds: 1700));
    expect(sizeOf(tester, '乙句'), 1.0);

    // 下一条上报是 1.5s（量化滞后 200ms 的典型值）：不许退回到第一句。
    await tester.pumpWidget(
      host(position: const Duration(milliseconds: 1500), playing: true),
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(sizeOf(tester, '乙句'), 1.0, reason: '量化滞后不是 seek，不许回退');
  });

  testWidgets('真 seek 回去要硬对齐：落后超过 260ms 就重排行号', (tester) async {
    await tester.pumpWidget(
      host(position: Duration.zero, playing: true),
    );
    await settleLoad(tester);
    await tester.pump(const Duration(milliseconds: 1700));
    expect(sizeOf(tester, '乙句'), 1.0);

    // 用户拖回开头：这一条差了一秒多，属于真跳，必须回退。
    await tester.pumpWidget(
      host(position: const Duration(milliseconds: 200), playing: true),
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(sizeOf(tester, '甲句'), 1.0, reason: 'seek 回去必须跟上');
  });

  testWidgets('暂停时时钟不自走：位置不动，行号就不动', (tester) async {
    await tester.pumpWidget(
      host(position: Duration.zero, playing: false),
    );
    await settleLoad(tester);
    expect(sizeOf(tester, '甲句'), 1.0);

    await tester.pump(const Duration(seconds: 2));
    expect(sizeOf(tester, '甲句'), 1.0, reason: '没在放，歌词不许自己往前爬');
    expect(sizeOf(tester, '乙句'), closeTo(0.44, 0.01));
  });

  testWidgets('倍速 2.0x：时钟跟着快一倍，歌词不会越听越落后', (tester) async {
    await tester.pumpWidget(
      host(position: Duration.zero, playing: true, speed: 2.0),
    );
    await settleLoad(tester);
    expect(sizeOf(tester, '甲句'), 1.0);

    // 墙钟只走了 0.9s，媒体时间已到 1.8s —— 该在第二句上。
    await tester.pump(const Duration(milliseconds: 900));
    expect(sizeOf(tester, '乙句'), 1.0, reason: '2.0x 下 0.9s 墙钟 = 1.8s 媒体时间');
  });

  testWidgets('扫光走完就停帧，靠边界定时器醒来（幕间不再烧 60fps）', (tester) async {
    await tester.pumpWidget(
      host(position: Duration.zero, playing: true),
    );
    await settleLoad(tester);
    expect(sizeOf(tester, '甲句'), 1.0);

    // 两个字 → 700ms 扫光；扫完到第二句（1.6s）之间不该再逐帧推进。
    await tester.pump(const Duration(milliseconds: 900));
    final before = LyricsPane.debugTickCount;
    await tester.pump(const Duration(milliseconds: 16));
    expect(LyricsPane.debugTickCount, before, reason: '幕间还在跑帧就是白烧电');

    // 边界到点必须自己醒来换行：这会儿 Ticker 是停的，只有定时器能把行换过来。
    await tester.pump(const Duration(milliseconds: 800));
    expect(sizeOf(tester, '乙句'), 1.0, reason: '边界定时器得把时钟叫醒');
  });
}
