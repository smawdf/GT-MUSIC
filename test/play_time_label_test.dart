// 时间行右端那一段：默认「-剩余」，点一下换成「完 HH:mm」，跨零点写「明」。
//
// 睡前听书问的是「还剩多久」和「几点能完」，两段都摆上去会挤掉中间的回次
// 胶囊，所以做成同一位置就地互换。时钟由 PlayView.clock 注入 —— 不注入的话
// 断言得靠 DateTime.now()，测试会在半夜 00:00 前后随机红/绿。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/play.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> pumpPlay(
    WidgetTester tester, {
    required DateTime now,
    required Duration duration,
    Duration position = Duration.zero,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    state.duration = duration;
    state.position = position;
    final player = PlayerService(state);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(360, 720)),
        child: MaterialApp(
          home: PlayView(
            state: state,
            player: player,
            palette: CoverPalette.fallback,
            clock: () => now,
            onOpenEpisodes: () {},
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    return state;
  }

  testWidgets('默认显示剩余时长', (tester) async {
    await pumpPlay(
      tester,
      now: DateTime(2026, 10, 26, 23, 40),
      duration: const Duration(minutes: 5),
    );
    expect(find.text('-05:00'), findsOneWidget);
    expect(find.textContaining('完 '), findsNothing);
  });

  testWidgets('点一下换成预计播完的钟点，再点一下换回来', (tester) async {
    await pumpPlay(
      tester,
      now: DateTime(2026, 10, 26, 23, 40),
      duration: const Duration(minutes: 5),
    );
    await tester.tap(find.text('-05:00'));
    await tester.pump();
    expect(find.text('完 23:45'), findsOneWidget);
    expect(find.text('-05:00'), findsNothing);

    await tester.tap(find.text('完 23:45'));
    await tester.pump();
    expect(find.text('-05:00'), findsOneWidget);
  });

  testWidgets('跨过零点写「明」，而不是一个看不出哪天的「完 00:03」', (tester) async {
    await pumpPlay(
      tester,
      now: DateTime(2026, 10, 26, 23, 58),
      duration: const Duration(minutes: 5),
    );
    await tester.tap(find.text('-05:00'));
    await tester.pump();
    expect(find.text('明 00:03'), findsOneWidget);
  });

  testWidgets('已经播到一半时剩余跟着走', (tester) async {
    await pumpPlay(
      tester,
      now: DateTime(2026, 10, 26, 22, 0),
      duration: const Duration(minutes: 30),
      position: const Duration(minutes: 12, seconds: 30),
    );
    expect(find.text('-17:30'), findsOneWidget);
    await tester.tap(find.text('-17:30'));
    await tester.pump();
    expect(find.text('完 22:17'), findsOneWidget);
  });

  testWidgets('时长未知（还没加载出来）时不显示负数', (tester) async {
    await pumpPlay(
      tester,
      now: DateTime(2026, 10, 26, 22, 0),
      duration: Duration.zero,
      position: const Duration(seconds: 3),
    );
    expect(find.text('-00:00'), findsOneWidget);
  });
}
