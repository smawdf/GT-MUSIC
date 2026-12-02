import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:gt_listen/ui/cache_page.dart';
import 'package:gt_listen/ui/data_page.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 设置栈是**列表**，不是一叠卡片。
///
/// 这几页的背景是主题纸面 —— 封面取色时是双色渐变 —— 而卡面是一块不透明
/// 填充。整页铺满卡等于把背景盖死：用户切了主题只看到一页白/黑方块。
/// 这里把「设置栈里不许再出现 `IosGroupedCard`」钉成断言：以后谁顺手把某一段
/// 包回卡片，测试立刻红。列表本身的几何（无底、线贴左缘、卡形态未变）在
/// `test/ios_list_test.dart` 里单独锁。
void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Widget host(Widget child) => MaterialApp(
    theme: ThemeData.light(),
    home: Scaffold(body: child),
  );

  group('设置页', () {
    Future<GlobalKey<SettingsViewState>> pumpSettings(
      WidgetTester tester,
    ) async {
      final state = AppState();
      final player = PlayerService(state);
      final key = GlobalKey<SettingsViewState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsView(
              key: key,
              state: state,
              palette: CoverPalette.fallback,
              player: player,
              themeController: ThemeController(),
            ),
          ),
        ),
      );
      await tester.pump();
      return key;
    }

    testWidgets('目录页是通栏列表：一段卡都没有', (tester) async {
      await pumpSettings(tester);

      expect(find.byType(IosGroupedCard), findsNothing);
      expect(find.byType(IosPlainList), findsWidgets);
      expect(find.text('播放与歌词'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);
    });

    testWidgets('行文字左缘仍是 54：换成列表不改行内几何', (tester) async {
      await pumpSettings(tester);

      final list = find.byType(IosPlainList).first;
      final listLeft = tester.getTopLeft(list).dx;
      final rowLeft = tester.getTopLeft(find.text('播放与歌词').first).dx;
      expect(rowLeft - listLeft, closeTo(54, 0.01));
    });

    testWidgets('二级页同样是列表', (tester) async {
      final key = await pumpSettings(tester);

      await tester.tap(find.text('播放与歌词'));
      await tester.pumpAndSettle();

      expect(find.text('断点自动续听'), findsOneWidget);
      expect(find.byType(IosGroupedCard), findsNothing);

      key.currentState!.closeDeepPage();
      await tester.pumpAndSettle();
      expect(find.byType(IosGroupedCard), findsNothing);
    });

    testWidgets('外观页也是列表：色点与滑杆直接压在背景上', (tester) async {
      await tester.pumpWidget(host(const AppearancePage()));
      await tester.pump();

      expect(find.byType(IosGroupedCard), findsNothing);
      expect(find.byType(IosPlainList), findsWidgets);
    });

    /// 前几条都是「结构上没有卡」，这一条量的是结果：行与行之间那一块像素
    /// 必须还是页面背景色。以前那里是一整块白卡，采样会读到 255。
    testWidgets('背景真的透出来：列表里的空白仍是背景色', (tester) async {
      final state = AppState();
      final player = PlayerService(state);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: boundary,
            child: Stack(
              children: [
                const Positioned.fill(
                  child: ColoredBox(color: Color(0xFF00FF00)),
                ),
                Positioned.fill(
                  child: SettingsView(
                    state: state,
                    palette: CoverPalette.fallback,
                    player: player,
                    themeController: ThemeController(),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final list = tester.getRect(find.byType(IosPlainList).first);
      // 第一段首行右上角：右侧内距之内、行内文字与箭头之外的一块空地。
      final probe = Offset(list.right - 6, list.top + 8);
      final boundaryObject =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      // 栅格化要走真实事件循环：假时钟里 toImage 的 Future 不会完成。
      final shot = await tester.runAsync(() async {
        final image = await boundaryObject.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        final width = image.width;
        image.dispose();
        return (data, width);
      });
      final bytes = shot!.$1!;
      final i = ((probe.dy.round() * shot.$2) + probe.dx.round()) * 4;
      // 红通道：卡面是白（255 全通道），背景绿是 255/0/0 —— 只有红通道能区分。
      expect(
        bytes.getUint8(i),
        lessThan(40),
        reason: '这一块以前是不透明的卡面（红通道 255），现在是背景',
      );
      expect(bytes.getUint8(i + 1), greaterThan(200));
    });
  });

  group('设置栈里的独立段落', () {
    /// 这些段落各自建在自己的文件里（缓存 / 数据），也一并换成列表 ——
    /// 否则「设置是列表、点进去又是白卡」会把整页材质割成两半。
    final Map<String, Widget> blocks = <String, Widget>{
      '预加载滑杆': PreloadSlider(ahead: 3, onChanged: (_) {}),
      '缓存占用': CacheUsageRow(usage: null, clearing: false, onClear: () {}),
      '数据统计': const DataSummaryCard(
        historyCount: 0,
        favCount: 0,
        libraryCount: 0,
        episodeCount: 0,
      ),
      '备份恢复': BackupCard(
        exporting: false,
        importing: false,
        onExport: () {},
        onImport: () {},
      ),
      '清空历史': ClearHistoryRow(count: 0, onClear: () {}),
    };

    for (final entry in blocks.entries) {
      testWidgets('${entry.key}不是卡片', (tester) async {
        await tester.pumpWidget(host(entry.value));
        await tester.pump();

        expect(find.byType(IosGroupedCard), findsNothing);
        expect(find.byType(IosPlainList), findsOneWidget);
      });
    }
  });
}
