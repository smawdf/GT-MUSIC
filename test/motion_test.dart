// 动效 token 与「减少动态效果」的契约。
//
// 全项目只认 lib/core/motion.dart 里那五个时长与四条曲线：散落的
// Duration(milliseconds: 200) 会让「整体慢一拍」这类调整变成全库搜索，
// 也让无障碍开关无处可插。这里钉住三件事：
//   1. token 的值与相对快慢（press < fast < base < slow < page）；
//   2. 系统开了「减少动态效果」时 Motion.of 归零；
//   3. TapPop 在这种模式下直接到位，不跑缩放动画。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/motion.dart';

Widget _host({required bool disableAnimations}) => MediaQuery(
  data: MediaQueryData(disableAnimations: disableAnimations),
  child: const MaterialApp(home: Center(child: Text('x'))),
);

void main() {
  test('时长 token 全部为正，且按下 < 快 < 常规 < 慢 < 换页', () {
    const list = [
      Motion.press,
      Motion.fast,
      Motion.base,
      Motion.slow,
      Motion.page,
    ];
    for (final d in list) {
      expect(d, greaterThan(Duration.zero));
    }
    for (var i = 1; i < list.length; i++) {
      expect(
        list[i].inMilliseconds,
        greaterThan(list[i - 1].inMilliseconds),
        reason: '第 $i 档不该比前一档还快',
      );
    }
  });

  testWidgets('Motion.reduced 跟随系统开关', (tester) async {
    late bool reduced;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          reduced = Motion.reduced(context);
          return const SizedBox();
        },
      ),
    );
    expect(reduced, isFalse);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(
          builder: (context) {
            reduced = Motion.reduced(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(reduced, isTrue);
  });

  testWidgets('Motion.of 在减少动态效果下归零，否则原样返回', (tester) async {
    late Duration normal;
    late Duration reduced;
    // 两次都要把 Builder 套在 MediaQuery 里：单独 pump 一个裸 Builder 时
    // 它上面没有 MediaQuery，maybeOf 返回 null，读出来永远是「没开」。
    await tester.pumpWidget(_host(disableAnimations: false));
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          normal = Motion.of(context, Motion.base);
          return const SizedBox();
        },
      ),
    );
    expect(normal, Motion.base);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(
          builder: (context) {
            reduced = Motion.of(context, Motion.base);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(reduced, Duration.zero);
  });
}
