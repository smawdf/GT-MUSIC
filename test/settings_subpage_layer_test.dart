/// 设置推页的「干净画布」契约：二级 / 三级页滑入时必须有与主壳同源的不透明
/// 背板 + 每层自己的 RepaintBoundary，否则透明底子页会透出底层目录的文字
/// （叠影），GPU 还要把两块整屏各画一遍再混合（双倍过绘）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/subpage_stack.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpSettings(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = AppState();
    final player = PlayerService(state);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(
            state: state,
            palette: CoverPalette.fallback,
            player: player,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('设置栈传入主题纸面背板，二级页滑入时垫一层不透明画布', (tester) async {
    await pumpSettings(tester);

    final stack = tester.widget<IosSubpageStack>(find.byType(IosSubpageStack));
    expect(stack.pageDecoration, isNotNull, reason: '必须显式传主题纸面');

    // 与主壳四个 Tab 的 tabDeco 同源（main.dart 的 MeiloSkin.pageDecoration）：
    // 落位后与主页面背景 100% 无缝一致。
    final expected = MeiloSkin.pageDecoration(false);
    expect(stack.pageDecoration!.color, expected.color);
    expect(stack.pageDecoration!.gradient, expected.gradient);

    // 目录页（根页）自己就是纸面上的内容，不额外垫。
    expect(
      find.byKey(
        const ValueKey<String>('ios-subpage-canvas-settings-root'),
        skipOffstage: false,
      ),
      findsNothing,
    );

    await tester.tap(find.text('外观与界面'));
    await tester.pumpAndSettle();

    final canvas = find.byKey(
      const ValueKey<String>('ios-subpage-canvas-settings-group-appearance'),
      skipOffstage: false,
    );
    expect(canvas, findsOneWidget, reason: '二级页要有一块不透明画布挡住父页文字');
    final decoration =
        tester.widget<DecoratedBox>(canvas).decoration as BoxDecoration;
    expect(decoration.color, expected.color);
    expect(decoration.color!.a, 1.0, reason: '背板必须完全不透明，否则文字仍会透叠');

    // 每层都套着 RepaintBoundary：推入 / 退出 350ms 全程只做位图平移。
    for (final id in <String>[
      'settings-root',
      'settings-group-appearance',
    ]) {
      expect(
        find.byKey(
          ValueKey<String>('ios-subpage-boundary-$id'),
          skipOffstage: false,
        ),
        findsOneWidget,
        reason: '$id 必须有 RepaintBoundary',
      );
    }

    // 三级页同样带背板。
    tester.widget<IosSubpageStack>(find.byType(IosSubpageStack)).onPop();
    await tester.pumpAndSettle();
    tester
        .state<SettingsViewState>(find.byType(SettingsView))
        .openGroup(SettingsGroup.sources);
    await tester.pumpAndSettle();
    await tester.tap(find.text('音源链路'));
    await tester.pumpAndSettle();
    final deepCanvas = find.byKey(
      const ValueKey<String>('ios-subpage-canvas-settings-deep-src'),
      skipOffstage: false,
    );
    expect(deepCanvas, findsOneWidget);

    // 消耗可能的 toast 定时器。
    await tester.pump(const Duration(seconds: 3));
  });
}
