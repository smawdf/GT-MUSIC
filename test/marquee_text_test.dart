import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/marquee_text.dart';

/// 迷你条那两行字要「放不下才滚」，且滚的节奏照 MeiloX
/// （`AppleMusicMarqueeText.kt`：先停 3 秒、结束时再停 3 秒、速度 = 视口宽 / 13.5）。
/// 这里锁住的都是纯函数，widget 只验「溢出才建 ticker」这一条。
void main() {
  test('速度按视口宽算，且不会低于 1dp/s', () {
    expect(marqueeVelocity(360), closeTo(26.666, 0.01));
    expect(marqueeVelocity(27), closeTo(2.0, 0.01));
    expect(marqueeVelocity(0), 1.0);
  });

  test('判据含右侧渐隐边：正好顶到边也算溢出', () {
    // 文字 300 + 边 8 = 308 < 320：放得下，不滚。
    expect(
      marqueeOverflows(textWidth: 300, viewportWidth: 320, edgeWidth: 8),
      isFalse,
    );
    // 315 + 8 = 323 > 320：最后一个字会被硬切，要滚。
    expect(
      marqueeOverflows(textWidth: 315, viewportWidth: 320, edgeWidth: 8),
      isTrue,
    );
    // 未布局的视口不判溢出（避免 0 宽时疯狂起 ticker）。
    expect(
      marqueeOverflows(textWidth: 10, viewportWidth: 0, edgeWidth: 8),
      isFalse,
    );
  });

  test('一轮只滚溢出那一截：尾巴（含右渐隐边）露出来就够', () {
    // 文字 400、视口 320、边 8：溢出 88，再加 22 的空隙 → 110。
    expect(
      marqueeTravel(
        textWidth: 400,
        viewportWidth: 320,
        edgeWidth: 8,
        spacing: 22,
      ),
      110,
    );
    // 整段推出的老做法要 422；新算法不该超过它。
    expect(
      marqueeTravel(
        textWidth: 400,
        viewportWidth: 320,
        edgeWidth: 8,
        spacing: 22,
      ),
      lessThan(400 + 22),
    );
    // 没溢出（理论上不会走到滚）时也至少留一段空隙，绝不出现负数。
    expect(
      marqueeTravel(
        textWidth: 100,
        viewportWidth: 320,
        edgeWidth: 8,
        spacing: 22,
      ),
      22,
    );
  });

  test('起点状态左端不渐隐，滚起来才渐隐；右端永远渐隐', () {
    double alpha(Color c) => c.a;
    final rest = marqueeEdgeGradient(edgeFraction: 0.05, fadeLeft: false);
    final scrolled = marqueeEdgeGradient(edgeFraction: 0.05, fadeLeft: true);
    // 起点的第一个字必须是实色，否则最开头那一下就是「看不清」。
    expect(alpha(rest.colors.first), 1.0);
    expect(alpha(scrolled.colors.first), 0.0);
    // 两端对称、右端始终从实色收到全透明（「后面还有字」的提示）。
    expect(alpha(rest.colors.last), 0.0);
    expect(alpha(scrolled.colors.last), 0.0);
    expect(rest.stops!.length, rest.colors.length);
    expect(rest.stops!.first, 0.0);
    expect(rest.stops!.last, 1.0);
  });

  test('整轮 = 起步 3 秒 + 滚动 + 收尾 3 秒', () {
    final cycle = marqueeCycle(travel: 270, velocity: 30);
    expect(cycle.inMilliseconds, 3000 + 9000 + 3000);
  });

  test('滚动只发生在中间那一段（前 3 秒与后 3 秒原地不动）', () {
    final begin = marqueeScrollBegin(travel: 270, velocity: 30);
    expect(begin, closeTo(3000 / 15000, 0.0001));
    // 视口越宽滚得越快，给定距离时长更短，起步占比更大。
    final fast = marqueeScrollBegin(travel: 270, velocity: 120);
    expect(fast, greaterThan(begin));
  });

  testWidgets('放得下时就是普通 Text：不建 ticker、不挂渐隐遮罩', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 200,
            child: MarqueeText(text: '自由的你', style: TextStyle(fontSize: 12)),
          ),
        ),
      ),
    );
    expect(find.text('自由的你'), findsOneWidget);
    expect(find.byType(ShaderMask), findsNothing);
    // 没有 ticker 在跑：pump 一帧后动画调度器应当是干净的。
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('滚到尾巴就停：最大位移等于 travel，不是整段推出去', (tester) async {
    const text = 'G.E.M.邓紫棋 · 第1回 · 很长很长的一个标题';
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 60,
            child: MarqueeText(text: text, style: TextStyle(fontSize: 12)),
          ),
        ),
      ),
    );
    await tester.pump();

    double offset() {
      final t = tester.widget<Transform>(find.byType(Transform).first);
      return t.transform.getTranslation().x;
    }

    // 起步 3 秒原地不动。
    expect(offset(), 0);
    await tester.pump(const Duration(seconds: 2));
    expect(offset(), 0, reason: '起步那 3 秒要让人读完开头，不能立刻跑');

    // 之后一路记最大位移（往左滚 → x 为负）。
    // 速度是 viewport/13.5（这里 4.4 dp/s），travel 又有两百多 dp，
    // 一轮要滚六十多秒 —— 假时钟一步 100ms，得多走几轮才看得到尾巴。
    var most = 0.0;
    for (var i = 0; i < 700; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      final v = offset();
      if (v < most) most = v;
    }

    final painter = TextPainter(
      text: const TextSpan(text: text, style: TextStyle(fontSize: 12)),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    final travel = marqueeTravel(
      textWidth: painter.width,
      viewportWidth: 60,
      edgeWidth: 8,
      spacing: 22,
    );

    expect(most, lessThan(0), reason: '溢出了就必须真的滚起来');
    expect(
      -most,
      closeTo(travel, 1.0),
      reason: '滚到 travel 就停（只滚溢出那一截），不该把整段推出视野',
    );
    expect(-most, lessThan(painter.width), reason: '文字不该整段滚出去');

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('父级每 200ms 重建、视口有亚像素抖动，也不会把跑马灯顶回起点', (tester) async {
    // 播放中迷你条会被 AppState 每 200ms 通知重建一次，宽度还可能差零点几 dp。
    // 时间线若按「duration 不相等就重建」判，这种抖动会每拍把动画归零 ——
    // 表现就是「字一直在起跑线上抖，怎么都不往前滚」。
    final n = ValueNotifier<int>(0);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<int>(
          valueListenable: n,
          builder: (context, v, _) => Center(
            child: SizedBox(
              width: 108.0 + (v.isOdd ? 0.37 : 0.0),
              height: 20,
              child: const MarqueeText(
                text: 'Hong Kong (feat. 王菲季候风)',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    var most = 0.0;
    for (var i = 0; i < 100; i++) {
      n.value++;
      await tester.pump(const Duration(milliseconds: 200));
      final t = tester.widget<Transform>(find.byType(Transform).first);
      final x = t.transform.getTranslation().x;
      if (x < most) most = x;
    }
    expect(most, lessThan(-1), reason: '20 秒里必须真的滚起来，不能被重建顶回起点');

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('放不下时挂上渐隐遮罩并开始滚动，卸载后 ticker 干净', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 60,
            child: MarqueeText(
              text: 'G.E.M.邓紫棋 · 第1回 · 很长很长的一个标题',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(ShaderMask), findsOneWidget);
    expect(tester.binding.transientCallbackCount, greaterThan(0));

    // 滚到中段不报错。
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));

    // 卸载后 ticker 必须释放，否则整个测试套会报 "A Ticker was active".
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('系统字号 1.3：行程按放大后的字宽算，停稳后尾巴不越界', (tester) async {
    // 迷你条歌词的实拍缺陷（YG 2026-11-22）：量字宽用裸 TextPainter（默认不缩放），
    // 实际绘制却吃 MediaQuery 的字号缩放，于是「算出来的尾巴」比真尾巴短一截，
    // 滚完仍有一两个字压在视口外——看着就是右侧被遮挡、没显示全。
    const text = '来临的时候在你右手边落下第一场雪';
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: const Center(
            child: SizedBox(
              width: 170,
              height: 20,
              child: MarqueeText(
                text: text,
                style: TextStyle(fontSize: 11),
                leading: Duration(milliseconds: 400),
                trailing: Duration(milliseconds: 600),
                speed: 60,
                spacing: 0,
                once: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    final box = tester.getRect(find.byType(MarqueeText));
    final tail = tester.getRect(find.text(text));
    // 量的是「字」的右缘，不是 Text 那个受约束的盒子：Text 会被父级压到视口宽，
    // 越界的字照样画出去（由 ClipRect 裁掉），所以要用同一档字号缩放自己量一遍。
    expect(
      box.right - (tail.left + _measure(text, size: 11, scaler: 1.3)),
      closeTo(8, 1.5),
    );

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('once 的超长句：滚动段压进 1.6s，换句之前尾巴已经露出来', (tester) async {
    // 固定 60dp/s 时长句要两秒多才露尾，一句歌词往往挂不到那么久。
    const text = '来临的时候在你右手边落下第一场雪再慢慢融化的那一个清晨';
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 170,
            height: 20,
            child: MarqueeText(
              text: text,
              style: TextStyle(fontSize: 11),
              leading: Duration(milliseconds: 400),
              trailing: Duration(milliseconds: 600),
              speed: 60,
              spacing: 0,
              once: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // 400ms 起步 + 最多 1600ms 滚动：2.1s 时必须已经停在尾巴上。
    await tester.pump(const Duration(milliseconds: 2100));

    final box = tester.getRect(find.byType(MarqueeText));
    final tail = tester.getRect(find.text(text));
    expect(
      box.right - (tail.left + _measure(text, size: 11, scaler: 1)),
      closeTo(8, 2),
    );

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(tester.binding.transientCallbackCount, 0);
  });
}

/// 用指定字号缩放量出真实字宽。
///
/// `Text` 的 RenderBox 会被父级压到视口宽，越界的字照样画出去（由 `ClipRect`
/// 裁掉），所以「尾巴是不是露出来了」不能拿 `Text` 的矩形判，得自己量一遍。
double _measure(String text, {required double size, required double scaler}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(fontSize: size),
    ),
    maxLines: 1,
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.linear(scaler),
  )..layout();
  return painter.width;
}
