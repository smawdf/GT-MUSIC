import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_update.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/disclaimer_sheet.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:gt_listen/ui/update_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  AppUpdateService fakeService({String tag = 'v1.2.0-4300'}) =>
      AppUpdateService(
        jsonFetcher: (_) async => jsonEncode(<Object?>[
          <String, Object?>{
            'tag_name': tag,
            'name': 'GT Music $tag',
            'body': '- 新增免责声明与自动更新提醒',
            'published_at': '2026-12-16T00:00:00Z',
            'html_url': 'https://github.com/smawdf/GT-MUSIC/releases/tag/$tag',
            'draft': false,
            'prerelease': false,
            'assets': <Map<String, Object?>>[
              <String, Object?>{
                'name': 'GTMusic-1.2.0-arm64-release.apk',
                'browser_download_url': 'https://example.com/gtmusic.apk',
                'size': 30 * 1024 * 1024,
                'content_type': 'application/vnd.android.package-archive',
              },
            ],
          },
        ]),
        updatesDir: () async => Directory.systemTemp.path,
      );

  group('AppState 免责声明与更新提醒持久化', () {
    test('免责声明默认未同意，同意后持久化且 resetAllSettings 保留已同意状态', () async {
      final s1 = AppState();
      await s1.loadSettings();
      expect(s1.disclaimerAccepted, isFalse);

      await s1.acceptDisclaimer();
      expect(s1.disclaimerAccepted, isTrue);

      final s2 = AppState();
      await s2.loadSettings();
      expect(s2.disclaimerAccepted, isTrue);

      await s2.resetAppDefaults();
      expect(s2.disclaimerAccepted, isTrue);
    });

    test('自动更新开关与跳过版本持久化，以及 shouldAutoRemindUpdate 判定', () async {
      final s1 = AppState();
      await s1.loadSettings();
      expect(s1.autoCheckUpdate, isTrue);
      expect(s1.shouldAutoRemindUpdate('v1.2.0-4300'), isTrue);

      await s1.ignoreUpdateTag('v1.2.0-4300');
      expect(s1.shouldAutoRemindUpdate('v1.2.0-4300'), isFalse);
      expect(s1.shouldAutoRemindUpdate('v1.2.0-4301'), isTrue);

      await s1.setAutoCheckUpdate(false);
      expect(s1.shouldAutoRemindUpdate('v1.2.0-4301'), isFalse);

      final s2 = AppState();
      await s2.loadSettings();
      expect(s2.autoCheckUpdate, isFalse);
      expect(s2.ignoredUpdateTag, 'v1.2.0-4300');
    });

    test('歌词转简体不会改写更新提醒持久化设置', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AppState.keyAutoCheckUpdate: false,
        AppState.keyIgnoredUpdateTag: 'v1.2.0-4300',
      });
      final s = AppState();
      await s.setLyricSimplified(false);
      await s.loadSettings();
      expect(s.autoCheckUpdate, isFalse);
      expect(s.ignoredUpdateTag, 'v1.2.0-4300');
      expect(s.lyricSimplified, isFalse);
    });
  });

  group('DisclaimerSheet 交互', () {
    testWidgets('首次启动强制确认模式：展示条款，点同意返回 true，点不同意返回 false', (
      tester,
    ) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showDisclaimerSheet(
                    context,
                    requireAcceptance: true,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey<String>('disclaimer-title')), findsOneWidget);
      expect(find.text('不内置音源与内容免责'), findsOneWidget);
      expect(find.text('我已阅读并同意'), findsOneWidget);
      expect(find.text('不同意并退出'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('disclaimer-accept')));
      await tester.pumpAndSettle();
      expect(result, isTrue);

      // 再测一次「不同意并退出」返回 false。
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('disclaimer-decline')));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    });

    testWidgets('设置页查阅模式：显示「我知道了」且可关闭', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: DisclaimerSheet(requireAcceptance: false)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('免责声明'), findsOneWidget);
      expect(find.text('我知道了'), findsOneWidget);
      expect(find.text('不同意并退出'), findsNothing);
    });
  });

  group('AppUpdateSheet 自动更新提醒模式', () {
    testWidgets('autoPrompt=true 显示「更新提醒 / 稍后提醒 / 跳过此版本」并触发回调', (
      tester,
    ) async {
      String? skipped;
      final service = fakeService(tag: 'v1.2.0-4300');
      final check = await service.checkForUpdate();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppUpdateSheet(
              service: service,
              initialCheck: check,
              autoPrompt: true,
              onSkipVersion: (tag) => skipped = tag,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('更新提醒'), findsOneWidget);
      expect(find.text('稍后提醒'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('update-skip-version')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('update-skip-version')));
      await tester.pumpAndSettle();
      expect(skipped, 'v1.2.0-4300');
    });
  });

  group('设置页「关于与更新」新增入口', () {
    testWidgets('显示自动检查更新开关、免责声明入口，并共享已检测到的新版提示', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = AppState();
      final service = fakeService();
      state.setLatestUpdateCheck(await service.checkForUpdate());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsView(
              state: state,
              palette: CoverPalette.fallback,
              player: PlayerService(state),
              themeController: ThemeController(),
              appUpdateService: service,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('关于与更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关于与更新'));
      await tester.pumpAndSettle();

      expect(find.text('发现新版'), findsOneWidget);
      expect(find.text('启动时自动检查更新'), findsOneWidget);
      expect(find.text('免责声明'), findsOneWidget);

      await tester.tap(find.text('免责声明'));
      await tester.pumpAndSettle();
      expect(find.byType(DisclaimerSheet), findsOneWidget);
      expect(find.text('不内置音源与内容免责'), findsOneWidget);
    });
  });
}
