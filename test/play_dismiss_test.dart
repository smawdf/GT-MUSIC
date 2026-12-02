import 'package:flutter/material.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/play.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 播放页的「怎么退出」与「按钮长什么样」。
///
/// 顶部那个「⌄」撤掉之后，出口是系统返回键/返回手势（PopScope），
/// 以及整页下拉。下拉的位移只由 AnimationController 驱动、子树包在
/// RepaintBoundary 里，拖动期间不重建整页 —— 这里钉住「拉过阈值就退出、
/// 小幅下拉回弹不退出」两条，防止哪天又退回 setState 版。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpPlay(
    WidgetTester tester, {
    required VoidCallback onClose,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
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
            onOpenEpisodes: () {},
            onClose: onClose,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('顶部不放控件：没有收起箭头', (tester) async {
    await pumpPlay(tester, onClose: () {});
    expect(find.byIcon(AppIcons.chevronDown), findsNothing);
    // 「•••」还在，只是搬到了标题行右端 —— 功能不能因为撤顶栏而丢。
    expect(find.byIcon(AppIcons.more), findsOneWidget);
  });

  testWidgets('底部四枚键是纯字形，没有玻璃圆底', (tester) async {
    await pumpPlay(tester, onClose: () {});
    expect(find.byType(GlassIconButton), findsNothing);
    for (final icon in const [
      AppIcons.listArticle,
      AppIcons.listBulleted,
      AppIcons.timer,
      AppIcons.volumeUp,
    ]) {
      expect(
        find.byIcon(icon),
        findsWidgets,
        reason: icon.codePoint.toString(),
      );
    }
  });

  testWidgets('往下拉过阈值就退出播放页', (tester) async {
    var closed = 0;
    await pumpPlay(tester, onClose: () => closed++);
    // 720 高的视口，阈值是 18% = 130dp；拉 300 远超它。
    final g = await tester.startGesture(
      tester.getCenter(find.byType(PlayView)),
    );
    await g.moveBy(const Offset(0, 300));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(closed, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('小幅下拉回弹，不退出', (tester) async {
    var closed = 0;
    await pumpPlay(tester, onClose: () => closed++);
    // 60dp 只有阈值的四成半，且没有甩速，应该弹回去。
    final g = await tester.startGesture(
      tester.getCenter(find.byType(PlayView)),
    );
    await g.moveBy(const Offset(0, 60));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(closed, 0);
    expect(find.byType(PlayView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('拖动期间页面真的在跟着手指走', (tester) async {
    await pumpPlay(tester, onClose: () {});
    final before = tester.getTopLeft(find.byType(Scaffold).first).dy;
    final g = await tester.startGesture(
      tester.getCenter(find.byType(PlayView)),
    );
    await g.moveBy(const Offset(0, 120));
    await tester.pump();
    final during = tester.getTopLeft(find.byType(Scaffold).first).dy;
    expect(during - before, moreOrLessEquals(120, epsilon: 2));
    await g.up();
    await tester.pumpAndSettle();
  });

  testWidgets('退场动画跑到一半再摸一次屏，退出请求不能丢', (tester) async {
    var closed = 0;
    await pumpPlay(tester, onClose: () => closed++);
    final g = await tester.startGesture(
      tester.getCenter(find.byType(PlayView)),
    );
    await g.moveBy(const Offset(0, 300));
    await tester.pump();
    await g.up();
    // 退场动画要跑 180ms，这期间手指又落到屏幕上：旧版会在 _onPullStart 里
    // stop() 掉动画，动画 future 再也走不到 whenComplete，onClose 永远发不
    // 出去 —— 页面就卡在拉下去的位置，用户以为「卡死」。
    await tester.pump(const Duration(milliseconds: 40));
    final g2 = await tester.startGesture(const Offset(180, 400));
    await tester.pump(const Duration(milliseconds: 60));
    await g2.up();
    await tester.pumpAndSettle();
    expect(closed, 1);
    expect(tester.takeException(), isNull);
  });
}
