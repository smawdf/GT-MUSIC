import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_info.dart';
import 'package:gt_listen/app_update.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:gt_listen/ui/update_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 设置页「检查更新 / 更新日志 / 播放日志」三块新入口的契约。
///
/// 网络全部注入假数据（[AppUpdateService] 的 jsonFetcher / updatesDir），
/// 所以这一组测试既不打 GitHub，也不碰真实 cache 目录。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  void useTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Map<String, Object?> release({
    required String tag,
    required String publishedAt,
    String body = '- 修复了一些问题',
    bool prerelease = false,
    bool withApk = true,
  }) => <String, Object?>{
    'tag_name': tag,
    'name': 'GT Music $tag',
    'body': body,
    'published_at': publishedAt,
    'html_url': 'https://github.com/smawdf/GT-MUSIC/releases/tag/$tag',
    'draft': false,
    'prerelease': prerelease,
    'assets': withApk
        ? <Map<String, Object?>>[
            <String, Object?>{
              'name': 'GT-Music-arm64-$tag.apk',
              'browser_download_url': 'https://example.com/$tag.apk',
              'size': 24 * 1024 * 1024,
              'content_type': 'application/vnd.android.package-archive',
            },
          ]
        : const <Map<String, Object?>>[],
  };

  AppUpdateService fakeService({Object? payload}) => AppUpdateService(
    jsonFetcher: (_) async => jsonEncode(
      payload ??
          <Object?>[
            release(tag: 'v1.1.0-4200', publishedAt: '2026-05-01T00:00:00Z'),
            release(
              tag: 'v$kAppVersion-$kAppBuild',
              publishedAt: '2026-01-01T00:00:00Z',
            ),
          ],
    ),
    updatesDir: () async => Directory.systemTemp.path,
  );

  Widget host(AppState state, {AppUpdateService? service}) => MaterialApp(
    home: Scaffold(
      body: SettingsView(
        state: state,
        palette: CoverPalette.fallback,
        player: PlayerService(state),
        themeController: ThemeController(),
        appUpdateService: service ?? fakeService(),
      ),
    ),
  );

  group('关于与更新 · 检查更新 / 更新日志', () {
    testWidgets('两个新入口都在，原有版本 / 曲库 / 复制诊断信息一条不少', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      await tester.pumpWidget(host(state));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('关于与更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关于与更新'));
      await tester.pumpAndSettle();

      expect(find.text('版本'), findsOneWidget);
      expect(find.text(kAppVersionLabel), findsOneWidget);
      expect(find.text('曲库'), findsOneWidget);
      expect(find.text('复制诊断信息'), findsOneWidget);
      expect(find.text('检查更新'), findsOneWidget);
      expect(find.text('更新日志'), findsOneWidget);
      expect(find.text('查看 GitHub 历史版本记录'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('检查到新版：行尾亮「发现新版」，并弹出对比表（当前/最新/大小）', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      await tester.pumpWidget(host(state));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('关于与更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关于与更新'));
      await tester.pumpAndSettle();

      // 检查之前行尾没有状态字（只剩披露箭头）。
      expect(find.text('发现新版'), findsNothing);
      expect(find.text('检查中…'), findsNothing);

      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();

      expect(find.byType(AppUpdateSheet), findsOneWidget);
      expect(find.text('发现新版本'), findsOneWidget);
      expect(find.text('当前版本'), findsOneWidget);
      expect(find.text('最新版本'), findsOneWidget);
      expect(find.text('1.1.0 (4200)'), findsOneWidget);
      expect(find.text('安装包大小'), findsOneWidget);
      expect(find.text('24.0 MB'), findsOneWidget);
      expect(find.text('下载并安装'), findsOneWidget);
      expect(find.text('浏览器下载'), findsOneWidget);
      expect(find.text('更新说明'), findsOneWidget);
      expect(find.text('修复了一些问题'), findsWidgets);

      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();

      // 弹窗关掉之后行尾仍然记得「上次检查的结论」。
      expect(find.text('发现新版'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('已是最新时明确写出来，不给「下载并安装」', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      await tester.pumpWidget(
        host(
          state,
          service: fakeService(
            payload: <Object?>[
              release(
                tag: 'v$kAppVersion-$kAppBuild',
                publishedAt: '2026-01-01T00:00:00Z',
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('关于与更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关于与更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();

      expect(find.text('当前已是最新版本'), findsWidgets);
      expect(find.text('下载并安装'), findsNothing);
      expect(find.text('发现新版'), findsNothing);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('更新日志弹窗列出时间线，最新版有「下载最新版」', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      await tester.pumpWidget(host(state));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('关于与更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关于与更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('更新日志'));
      await tester.pumpAndSettle();

      expect(find.byType(AppChangelogSheet), findsOneWidget);
      expect(find.text('v1.1.0 · 4200'), findsOneWidget);
      expect(find.text('v$kAppVersion · $kAppBuild'), findsOneWidget);
      expect(find.text('当前版本'), findsOneWidget);
      expect(find.text('最新版'), findsOneWidget);
      expect(find.text('下载最新版'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('网络失败时给出重试与浏览器兜底', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      final failing = AppUpdateService(
        jsonFetcher: (_) async => throw const AppUpdateException('离线'),
        updatesDir: () async => Directory.systemTemp.path,
      );
      await tester.pumpWidget(host(state, service: failing));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('关于与更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关于与更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('更新日志'));
      await tester.pumpAndSettle();

      expect(find.text('更新日志加载失败'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('在浏览器打开 Releases'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('音源 · 智能换源', () {
    testWidgets('行尾不再出现绿色配置摘要，只剩披露箭头', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      await tester.pumpWidget(host(state));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.widgetWithText(IosListRow, '音源与媒体库'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(IosListRow, '音源与媒体库'));
      await tester.pumpAndSettle();

      final row = find.byWidgetPredicate(
        (w) => w is IosListRow && w.title == '智能换源',
      );
      expect(row, findsOneWidget);
      // 之前这里印的是 cfg.summary()（「母带失败自动降级 · …」那一长串）。
      expect(
        find.descendant(
          of: row,
          matching: find.text(state.smartFailover.summary()),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: row, matching: find.byType(Text)),
        findsNWidgets(2),
        reason: '这一行只该有标题与副标题，不该再有一段值文本',
      );

      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('播放日志弹层', () {
    testWidgets('最新在上、分类胶囊、原文可展开、可清空', (tester) async {
      useTallSurface(tester);
      final state = AppState();
      state.logEvent('起播 网易云·扩展音源 · 晴天 (无损)');
      state.logEvent('僵死重建（第 1 次）续听 93s');

      await tester.pumpWidget(host(state));
      await tester.pumpAndSettle();

      await tester.tap(find.text('播放日志'));
      await tester.pumpAndSettle();

      // 顶部：条数副标题 + 复制 + 清空。
      expect(find.text('共 2 条 · 最新在上'), findsOneWidget);
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('清空'), findsOneWidget);

      // 通俗说明与分类胶囊都在。
      expect(find.text('播放器卡顿，已自动恢复并从 01:33 继续播放'), findsOneWidget);
      expect(find.text('开始播放 晴天（无损）（来源：网易云·扩展音源）'), findsOneWidget);
      expect(find.text('恢复'), findsOneWidget);
      expect(find.text('播放'), findsOneWidget);

      // 最新一条排在最上：自愈那行在播放那行之上。
      final healedY = tester.getTopLeft(find.text('恢复')).dy;
      final playbackY = tester.getTopLeft(find.text('播放')).dy;
      expect(healedY, lessThan(playbackY));

      // 展开原文能看到技术细节。
      await tester.tap(find.text('技术详情').first);
      await tester.pumpAndSettle();
      expect(find.text('僵死重建（第 1 次）续听 93s'), findsOneWidget);
      expect(find.text('收起详情'), findsOneWidget);

      // 清空：内存与弹层同时回到空态。
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(state.eventLog, isEmpty);
      expect(find.text('共 2 条 · 最新在上'), findsNothing);
      // 目录页的「播放日志」行也会跟着退回「暂无记录」，所以这里用 findsWidgets。
      expect(find.text('暂无记录'), findsWidgets);

      await tester.pump(const Duration(seconds: 3));
    });
  });
}
