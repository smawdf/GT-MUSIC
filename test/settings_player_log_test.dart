import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show ClipboardData;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/player_log_sheet.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final originalWriter = playerLogClipboardWriter;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
  });

  tearDown(() => playerLogClipboardWriter = originalWriter);

  Future<AppState> pumpSettings(WidgetTester tester, {AppState? state}) async {
    final s = state ?? AppState();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(
            state: s,
            palette: CoverPalette.fallback,
            player: PlayerService(s),
            themeController: ThemeController(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return s;
  }

  Future<void> openSupport(WidgetTester tester) async {
    await tester.ensureVisible(find.text('关于与更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于与更新'));
    await tester.pumpAndSettle();
  }

  Future<void> openLog(WidgetTester tester) async {
    await tester.ensureVisible(find.text('播放日志'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(IosListRow, '播放日志'));
    await tester.pumpAndSettle();
  }

  testWidgets('支持页有播放日志入口，点开后展示倒序格式化日志与技术详情', (tester) async {
    final state = AppState();
    state.logEvent('起播 lx-wy · 晴天 (flac)');
    state.logEvent('断流 SocketException: Connection refused');
    await pumpSettings(tester, state: state);

    // 目录页没有这一行；入口在「关于与更新」二级页。
    expect(find.text('播放日志'), findsNothing);
    await openSupport(tester);
    expect(find.widgetWithText(IosListRow, '播放日志'), findsOneWidget);
    await openLog(tester);

    expect(find.byType(PlayerLogSheet), findsOneWidget);
    expect(find.text('共 2 条 · 最新在上'), findsOneWidget);
    expect(find.text('播放中断：网络连接失败'), findsOneWidget);
    expect(find.text('开始播放 晴天（无损）（来源：网易云扩展音源）'), findsOneWidget);
    // 倒序：断流条目排在起播条目前面。
    final broken = tester.getTopLeft(find.text('播放中断：网络连接失败')).dy;
    final started = tester
        .getTopLeft(find.text('开始播放 晴天（无损）（来源：网易云扩展音源）'))
        .dy;
    expect(broken, lessThan(started));

    // 分类筛选：问题分类只留断流一条（滤镜胶囊在日志列表上方，取 .first）。
    await tester.tap(find.text('问题').first);
    await tester.pumpAndSettle();
    expect(find.text('播放中断：网络连接失败'), findsOneWidget);
    expect(
      find.text('开始播放 晴天（无损）（来源：网易云扩展音源）'),
      findsNothing,
    );
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();

    // 技术原文默认收起，点开后显示原始行。
    expect(find.text('技术详情'), findsWidgets);
    expect(find.textContaining('SocketException: Connection refused'), findsNothing);
    await tester.tap(find.text('技术详情').first);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('SocketException: Connection refused'),
      findsOneWidget,
    );
    expect(find.text('收起详情'), findsOneWidget);
  });

  testWidgets('复制日志写入剪贴板并弹 toast，清空后展示空态且 state 同步清空',
      (tester) async {
    final state = AppState();
    state.logEvent('起播 晴天');
    await pumpSettings(tester, state: state);
    await openSupport(tester);
    await openLog(tester);

    ClipboardData? copied;
    playerLogClipboardWriter = (data) async {
      copied = data;
    };
    await tester.tap(find.text('复制日志'));
    await tester.pumpAndSettle();
    expect(copied?.text, contains('起播 晴天'));
    expect(toastMsg.value, '播放日志已复制');

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(state.eventLog, isEmpty);
    expect(find.text('暂无播放日志'), findsOneWidget);
    expect(toastMsg.value, '播放日志已清空');
    // 放完 toast 的 2.1s 自动消失定时器，避免退出测试时残留 pending timer。
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('播放中新增事件会实时刷新已打开的日志弹层', (tester) async {
    final state = await pumpSettings(tester);
    await openSupport(tester);
    await openLog(tester);
    expect(find.text('暂无播放日志'), findsOneWidget);

    state.logEvent('切源 网易云');
    await tester.pumpAndSettle();
    expect(find.text('切换音源：网易云'), findsOneWidget);
    expect(find.text('共 1 条 · 最新在上'), findsOneWidget);
  });
}
