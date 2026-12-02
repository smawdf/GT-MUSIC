import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/play.dart';

/// 定时关闭必须是「看着列表自己挑」，不是在一个图标上盲点循环 ——
/// 盲点的时候你根本不知道点到了哪一档，想设 45 分却点成 30 分也不会察觉。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(AppState, PlayerService)> boot(WidgetTester tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);

    final state = AppState();
    final player = PlayerService(state);

    await tester.pumpWidget(
      MaterialApp(
        home: PlayView(
          state: state,
          player: player,
          palette: CoverPalette.fallback,
          onOpenEpisodes: () {},
          onClose: () {},
        ),
      ),
    );
    await tester.pump();
    return (state, player);
  }

  /// 播放页有常驻动画（封面呼吸/均衡器），pumpAndSettle 永远不会静止 ——
  /// 这里只推进固定的几帧：入场 400ms，够弹层滑到位。
  Future<void> tick(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 收尾：定时是真实 Timer，撤掉再让 toast 的 2.1s 计时器烧完。
  Future<void> settle(WidgetTester tester, PlayerService player) async {
    player.setSleep(0);
    await tester.pump(const Duration(seconds: 3));
  }

  testWidgets('定时关闭：列表里点哪一档就定哪一档', (tester) async {
    final (state, player) = await boot(tester);

    await tester.tap(find.byIcon(Icons.timer_outlined));
    await tick(tester);

    // 所有档位一次摊开，而不是点一次换一档
    for (final label in ['不开启', '10 分钟', '20 分钟', '45 分钟', '90 分钟']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }

    await tester.tap(find.text('30 分钟'));
    await tick(tester);

    expect(state.sleepMinutes, 30);
    await settle(tester, player);
  });

  testWidgets('定时关闭：自定义档可以自己填，确认后才生效', (tester) async {
    final (state, player) = await boot(tester);

    await tester.tap(find.byIcon(Icons.timer_outlined));
    await tick(tester);
    await tester.tap(find.text('自定义'));
    await tick(tester);

    // 只是展开加减档，不该立刻开始计时
    expect(state.sleepMinutes, 0);

    await tester.tap(find.byIcon(Icons.add_rounded));
    await tick(tester);
    expect(find.text('开始计时：30 分钟后停止'), findsOneWidget);

    await tester.tap(find.text('开始计时：30 分钟后停止'));
    await tick(tester);
    expect(state.sleepMinutes, 30);

    await settle(tester, player);
  });

  testWidgets('定时关闭：自定义可以直接敲数字，超范围夹到 5–180', (tester) async {
    final (state, player) = await boot(tester);

    Future<void> openCustom() async {
      await tester.tap(find.byIcon(Icons.timer_outlined));
      await tick(tester);
      await tester.tap(find.text('自定义'));
      await tick(tester);
    }

    await openCustom();
    await tester.enterText(find.byType(TextField), '47');
    await tick(tester);
    expect(find.text('开始计时：47 分钟后停止'), findsOneWidget);

    await tester.tap(find.text('开始计时：47 分钟后停止'));
    await tick(tester);
    expect(state.sleepMinutes, 47, reason: '敲多少就是多少，不该被预设档位吃掉');

    await openCustom();
    await tester.enterText(find.byType(TextField), '2');
    await tick(tester);
    expect(find.text('开始计时：5 分钟后停止'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '999');
    await tick(tester);
    expect(find.text('开始计时：180 分钟后停止'), findsOneWidget);

    await settle(tester, player);
  });
}
