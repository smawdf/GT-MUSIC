import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/play.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 音量条：底部那枚音量键不该只是 0/1 开关。
///
/// 之前的实现只切静音，用户想「小声一点」只能去按系统音量键 —— 而
/// `AppState.volume` / `PlayerService.setVolume` 一直是完整的 0..1 通道。
/// 这组测试钉住两件事：默认收起（不占版面），点一下能展开滑杆。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpPlay(WidgetTester tester) async {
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
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump();
  }

  // 进度条是 Material Slider（无拇指，玻璃槽垫底），音量条是库原生 GlassSlider。
  // 收起音量时页面上只剩进度条那一条。
  testWidgets('默认收起：只有进度条一条滑杆，没有百分比读数', (tester) async {
    await pumpPlay(tester);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.byType(GlassSlider), findsNothing);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('点音量键展开滑杆与百分比，再点收起', (tester) async {
    await pumpPlay(tester);
    await tester.tap(find.bySemanticsLabel('音量'));
    await tester.pumpAndSettle();
    expect(find.byType(GlassSlider), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('收起音量条'));
    await tester.pumpAndSettle();
    expect(find.byType(GlassSlider), findsNothing);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('100%'), findsNothing);
  });
}
