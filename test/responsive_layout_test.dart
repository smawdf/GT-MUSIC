import 'package:flutter/material.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/play.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('播放页支持常规、小屏、横屏和 2x 字号', (tester) async {
    final state = AppState();
    final player = PlayerService(state);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final scenario in <(String, Size, double)>[
      ('standard', const Size(360, 640), 1),
      ('small', const Size(320, 480), 1),
      ('landscape', const Size(640, 360), 1),
      ('largeText', const Size(360, 640), 2),
    ]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = scenario.$2;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(
            size: scenario.$2,
            textScaler: TextScaler.linear(scenario.$3),
          ),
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

      expect(tester.takeException(), isNull, reason: scenario.$1);
      // 底部改成纯图标（无文字标签），选集胶囊里也有同一枚列表图标。
      expect(
        find.byIcon(AppIcons.listBulleted),
        findsWidgets,
        reason: scenario.$1,
      );
    }
  });

  testWidgets('FlatListRow 不在 2x 大字号下溢出', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: const MaterialApp(
          home: Scaffold(
            body: FlatListRow(
              title: 'A book title',
              subtitle: 'Narrator and chapter count',
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('设置主控制项在常规与小屏高度无需滚动即可显示', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    final player = PlayerService(state);
    final theme = ThemeController();
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final size in [const Size(390, 844), const Size(320, 568)]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: size),
          child: MaterialApp(
            home: Scaffold(
              body: SettingsView(
                key: ValueKey<String>(size.toString()),
                state: state,
                palette: CoverPalette.fallback,
                player: player,
                themeController: theme,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 一级只摆板块：功能不再平铺在最外层，也不再有手选音源。
      // 音源只剩一行入口，链路 / 脚本 / 自建库 / 体检都收进二级页。
      expect(find.text('音源'), findsWidgets);
      expect(find.text('音源链路'), findsNothing);
      expect(find.text('断点自动续听'), findsNothing);
      expect(find.text('播放与歌词'), findsOneWidget);
      expect(find.text('外观与界面'), findsOneWidget);
      expect(find.text('下载与缓存'), findsOneWidget);
      expect(find.text('数据与存储'), findsOneWidget);
      expect(find.text('服务与支持'), findsOneWidget);

      // 播放二级页：小屏高度下三项也要一次看全，不用滚。
      await tester.tap(find.text('播放与歌词'));
      await tester.pumpAndSettle();
      expect(find.text('断点自动续听'), findsOneWidget);
      // 「切集淡入」按音乐场景改名成「起播淡入」。
      expect(find.text('起播淡入'), findsOneWidget);
      expect(find.text('定时关闭'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 返回目录，再进外观。
      await tester.tap(find.byIcon(AppIcons.chevronLeft));
      await tester.pumpAndSettle();
      await tester.tap(find.text('外观与界面'));
      await tester.pumpAndSettle();
      // 玻璃开关已收进独立的外观页，这一层只留主题与环境光。
      expect(find.text('封面环境光'), findsOneWidget);
      expect(find.text('导航栏玻璃'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });
}
