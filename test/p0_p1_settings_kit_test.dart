import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_store.dart';
import 'package:gt_listen/app_info.dart';
import 'package:gt_listen/app_update.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/core/meilo_accent.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/downloads.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/song_credits.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/subsonic.dart';
import 'package:gt_listen/ui/account_page.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:gt_listen/ui/cache_page.dart';
import 'package:gt_listen/ui/credits_sheet.dart';
import 'package:gt_listen/ui/data_page.dart';
import 'package:gt_listen/ui/ios/sheet.dart';
import 'package:gt_listen/ui/music_source_sheet.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:gt_listen/ui/subsonic_page.dart';
import 'package:gt_listen/ui/update_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secret_box_stub.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSecretBoxStub();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('1. update_sheet.dart', () {
    Map<String, Object?> releaseJson({
      required String tag,
      required String publishedAt,
      bool prerelease = false,
      bool withApk = true,
    }) => <String, Object?>{
      'tag_name': tag,
      'name': 'GT Music $tag',
      'body': '- 修复与优化',
      'published_at': publishedAt,
      'html_url': 'https://github.com/smawdf/GT-MUSIC/releases/tag/$tag',
      'draft': false,
      'prerelease': prerelease,
      'assets': withApk
          ? <Map<String, Object?>>[
              <String, Object?>{
                'name': 'GT-Music-arm64-$tag.apk',
                'browser_download_url': 'https://example.com/$tag.apk',
                'size': 1024 * 1024,
                'content_type': 'application/vnd.android.package-archive',
              },
            ]
          : const <Map<String, Object?>>[],
    };

    testWidgets('深色默认纯白强调色下，主填充按钮使用反差色前景色（非白字白底）', (tester) async {
      final service = AppUpdateService(
        jsonFetcher: (_) async => jsonEncode(<Object?>[
          releaseJson(tag: 'v9.9.0-9900', publishedAt: '2026-06-01T00:00:00Z'),
        ]),
        updatesDir: () async => Directory.systemTemp.path,
      );
      final check = await service.checkForUpdate();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: AppUpdateSheet(service: service, initialCheck: check),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final text = tester.widget<Text>(find.text('下载并安装'));
      expect(text.style?.color, MeiloAccent.content(MeiloAccent.darkSeed));
      expect(text.style?.color, isNot(Colors.white));
    });

    testWidgets('下载准备期连点不并发，取消等待旧任务退出后才清状态', (tester) async {
      final tempDir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('gt_upd_p0_'),
      );
      addTearDown(() {
        try {
          if (tempDir != null && tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        } catch (_) {
          // 同步清理失败时忽略，避免 tearDown 在 FakeAsync 中挂死。
        }
      });

      final canInstallCompleter = Completer<bool>();
      const testChannel = MethodChannel('gt_listen/test_update_p0');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
            if (call.method == 'canInstallPackages') {
              return canInstallCompleter.future;
            }
            return 'ok';
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(testChannel, null);
      });

      var openCount = 0;
      final opened = Completer<void>();
      final chunkController = StreamController<List<int>>.broadcast();
      addTearDown(() {
        if (!chunkController.isClosed) chunkController.close();
      });

      final service = AppUpdateService(
        channel: testChannel,
        jsonFetcher: (_) async => jsonEncode(<Object?>[
          releaseJson(tag: 'v9.9.0-9900', publishedAt: '2026-06-01T00:00:00Z'),
        ]),
        updatesDir: () async => tempDir!.path,
        downloadOpener: (_) async {
          openCount++;
          if (!opened.isCompleted) opened.complete();
          return AppDownloadStream(
            bytes: chunkController.stream,
            statusCode: 200,
            totalBytes: 1024,
          );
        },
      );
      final check = await service.checkForUpdate();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppUpdateSheet(service: service, initialCheck: check),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 准备期连点两次「下载并安装」，只应发起一次下载。
      await tester.tap(find.text('下载并安装'));
      await tester.tap(find.text('下载并安装'));
      await tester.pump();

      canInstallCompleter.complete(true);
      // downloadAsset 内部会依次 await dir.create 与 cleanupStaleDownloads(dir)
      // （真实磁盘 I/O）后才调用 downloadOpener；在 FakeAsync 测试中需交替
      // runAsync 推进真实 I/O 与 pump 推进微任务。
      for (var i = 0; i < 30 && !opened.isCompleted; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pump();

      expect(openCount, 1);
      expect(find.text('取消下载'), findsOneWidget);

      // 点取消：在流还没退出前仍处于取消中状态，不会立即恢复「下载并安装」。
      await tester.tap(find.text('取消下载'));
      await tester.pump();
      expect(find.text('正在取消…'), findsOneWidget);
      expect(find.text('下载并安装'), findsNothing);

      // 流继续吐一块后触发 cancelToken 检查，旧任务退出并恢复按钮。
      // downloadAsset 内部有真实 I/O（sink.close / _deleteQuietly(part)），
      // 同样交替 runAsync 与 pump 直到按钮恢复，避免脆弱的固定延迟。
      chunkController.add(<int>[1, 2, 3, 4]);
      for (var i = 0;
          i < 30 && find.text('下载并安装').evaluate().isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      expect(find.text('下载并安装'), findsOneWidget);
      expect(find.text('正在取消…'), findsNothing);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('更新日志 360dp 窄屏多徽章不溢出，且已是最新版不显示「下载最新版」', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = AppUpdateService(
        jsonFetcher: (_) async => jsonEncode(<Object?>[
          releaseJson(
            tag: 'v$kAppVersion-$kAppBuild',
            publishedAt: '2026-06-01T00:00:00Z',
            prerelease: true,
          ),
        ]),
        updatesDir: () async => Directory.systemTemp.path,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AppChangelogSheet(service: service)),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('当前版本'), findsOneWidget);
      expect(find.text('最新版'), findsOneWidget);
      expect(find.text('预发布'), findsOneWidget);
      expect(find.text('下载最新版'), findsNothing);
    });
  });

  group('2. subsonic_page.dart', () {
    // 设置页专辑行走 CoverArt → CachedNetworkImage，默认缓存目录要问
    // path_provider；单测里没有平台实现，不 mock 会抛 MissingPluginException。
    const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async {
        return Directory.systemTemp.path;
      });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
    });

    testWidgets('测试连接进行中时禁用「清除配置」，避免并发清库', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(800, 1200);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final holdPing = Completer<void>();
      final pingReceived = Completer<void>();
      final server = (await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      ))!;
      addTearDown(() {
        if (!holdPing.isCompleted) holdPing.complete();
        unawaited(server.close(force: true));
      });
      server.listen((req) async {
        if (!pingReceived.isCompleted) pingReceived.complete();
        await holdPing.future;
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(
            '{"subsonic-response":{"status":"ok","version":"1.16.1"}}',
          );
        await req.response.close();
      });

      final cfg = SubsonicConfig(
        baseUrl: 'http://127.0.0.1:${server.port}',
        user: 'u',
        password: 'p',
      );
      final state = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SubsonicPage(state: state, config: cfg),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('测试连接'));
      await tester.pump();
      // 真实本地 HTTP 请求要在 runAsync 的 event loop 里跑，页面状态又要靠
      // pump 推进微任务；单个 runAsync 里 await completer 会与新 Flutter
      // binding 的 FakeAsync 互相等待而超时，改为交替推进。
      for (var i = 0; i < 30 && !pingReceived.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pump();

      expect(find.text('测试中…'), findsOneWidget);
      // 测试中点「清除配置」不应弹出确认框。
      await tester.tap(find.text('清除配置'), warnIfMissed: false);
      await tester.pump();
      expect(find.text('清除自建库配置？'), findsNothing);

      await tester.runAsync(() async {
        holdPing.complete();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('读取专辑或入库途中清除配置，过期响应直接丢弃且不入库', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(800, 1200);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final holdAlbum = Completer<void>();
      final albumReceived = Completer<void>();
      final server = (await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      ))!;
      addTearDown(() {
        if (!holdAlbum.isCompleted) holdAlbum.complete();
        unawaited(server.close(force: true));
      });
      server.listen((req) async {
        if (req.uri.path.endsWith('getAlbumList2.view')) {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              '{"subsonic-response":{"status":"ok","version":"1.16.1",'
              '"albumList2":{"album":[{"id":"al-1","name":"旧服专辑","artist":"甲","songCount":1,"duration":60}]}}}',
            );
          await req.response.close();
          return;
        }
        if (req.uri.path.endsWith('getAlbum.view')) {
          if (!albumReceived.isCompleted) albumReceived.complete();
          await holdAlbum.future;
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              '{"subsonic-response":{"status":"ok","version":"1.16.1",'
              '"album":{"id":"al-1","name":"旧服专辑","artist":"甲","songCount":1,"duration":60,'
              '"song":[{"id":"s-1","title":"第1首","duration":60}]}}}',
            );
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final cfg = SubsonicConfig(
        baseUrl: 'http://127.0.0.1:${server.port}',
        user: 'u',
        password: 'p',
      );
      final state = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SubsonicPage(state: state, config: cfg),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 读取曲库，拿到「旧服专辑」。本地 HTTP 是真实 I/O，与 pump 交替推进。
      await tester.tap(find.text('同步曲库'));
      for (var i = 0;
          i < 30 && find.text('旧服专辑').evaluate().isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('旧服专辑'), findsOneWidget);

      // 点击「旧服专辑」开始入库（挂在 holdAlbum 上）。
      await tester.tap(find.text('旧服专辑'));
      await tester.pump();
      for (var i = 0; i < 30 && !albumReceived.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      // 趁入库在途清除配置。
      await tester.tap(find.text('清除配置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清除配置').last);
      await tester.pumpAndSettle();

      // 放行旧请求：epoch 已递增，绝不能 adoptRemote 入库。
      await tester.runAsync(() async {
        holdAlbum.complete();
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump();
      expect(state.db.containsKey('sal-1'), isFalse);

      // CoverArt → CachedNetworkImage → flutter_cache_manager 的清理定时器约 10s，
      // 推进足够时间让 FakeAsync 不残留 pending timer。
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 15));
    });
  });

  group('3. appearance.dart', () {
    testWidgets('套用方案期间退页不抛 setState after dispose', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = AppState();
      final skin = SkinController();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => Navigator.of(ctx).push(
                AppearancePage.route(skin: skin, state: state),
              ),
              child: const Text('打开外观'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开外观'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('轻盈省电'));
      await tester.pumpAndSettle();
      // 连续点两个风格方案后立即退页。
      await tester.tap(find.text('轻盈省电'));
      await tester.tap(find.text('立体玻璃'));
      Navigator.of(tester.element(find.byType(AppearancePage))).pop();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));

      expect(tester.takeException(), isNull);
    });
  });

  group('4. ios/kit.dart', () {
    testWidgets('IosSwitch 深色纯白轨道配深色滑块，深色红轨与关闭态保持白滑块', (tester) async {
      // 深色默认纯白强调色 + 开启态 -> 深色滑块。
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Center(
              child: IosSwitch(value: true, onChanged: (_) {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final containers = tester
          .widgetList<AnimatedContainer>(
            find.descendant(
              of: find.byType(IosSwitch),
              matching: find.byType(AnimatedContainer),
            ),
          )
          .toList();
      expect(containers.length, 2);
      final thumbColorDarkWhite =
          (containers[1].decoration! as BoxDecoration).color;
      expect(thumbColorDarkWhite, MeiloAccent.content(MeiloAccent.darkSeed));
      expect(thumbColorDarkWhite, isNot(Colors.white));

      // 深色 + 关闭态 -> 白色滑块。
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Center(
              child: IosSwitch(value: false, onChanged: (_) {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final offContainers = tester
          .widgetList<AnimatedContainer>(
            find.descendant(
              of: find.byType(IosSwitch),
              matching: find.byType(AnimatedContainer),
            ),
          )
          .toList();
      expect(
        (offContainers[1].decoration! as BoxDecoration).color,
        Colors.white,
      );

      // 深色 + 红色强调色 + 开启态 -> 白色滑块。
      final redSkin = SkinController(
        dynamicTheme: false,
        accent: const Color(0xFFFF453A),
      );
      addTearDown(redSkin.dispose);
      await tester.pumpWidget(
        SkinScope(
          controller: redSkin,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Center(
                child: IosSwitch(value: true, onChanged: (_) {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final redContainers = tester
          .widgetList<AnimatedContainer>(
            find.descendant(
              of: find.byType(IosSwitch),
              matching: find.byType(AnimatedContainer),
            ),
          )
          .toList();
      expect(
        (redContainers[1].decoration! as BoxDecoration).color,
        Colors.white,
      );
    });

    testWidgets('IosPopUpButton 菜单打开后宿主被卸载不触发回调也不异常', (tester) async {
      var changed = 0;
      var showButton = true;
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (ctx, setState) {
              setHostState = setState;
              return Scaffold(
                body: Center(
                  child: showButton
                      ? IosPopUpButton<String>(
                          options: const <String>['a', 'b'],
                          selected: 'a',
                          labelOf: (v) => '选项 $v',
                          onChanged: (_) => changed++,
                        )
                      : const SizedBox.shrink(),
                ),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('选项 a'));
      await tester.pumpAndSettle();

      // 菜单还在，先卸载 IosPopUpButton，再点菜单项。
      setHostState(() => showButton = false);
      await tester.pump();
      await tester.tap(find.text('选项 b'));
      await tester.pumpAndSettle();

      expect(changed, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('5. data_page.dart', () {
    testWidgets('确认弹窗期间卸载 ClearHistoryRow / ClearListeningStatsRow / ResetDefaultsRow 不误回调', (tester) async {
      var clearedHistory = 0;
      var clearedStats = 0;
      var resetCount = 0;
      var mountedRows = true;
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (ctx, setState) {
              setHostState = setState;
              return Scaffold(
                body: mountedRows
                    ? Column(
                        children: <Widget>[
                          ClearHistoryRow(
                            count: 3,
                            onClear: () => clearedHistory++,
                          ),
                          ClearListeningStatsRow(
                            count: 5,
                            onClear: () => clearedStats++,
                          ),
                          ResetDefaultsRow(
                            onReset: () async => resetCount++,
                          ),
                        ],
                      )
                    : const SizedBox.shrink(),
              );
            },
          ),
        ),
      );

      // 点「恢复」弹出确认框，随后卸载行，再点确认按钮。
      await tester.tap(find.text('恢复'));
      await tester.pumpAndSettle();
      setHostState(() => mountedRows = false);
      await tester.pump();
      await tester.tap(find.text('恢复默认'));
      await tester.pumpAndSettle();

      expect(resetCount, 0);
      expect(clearedHistory, 0);
      expect(clearedStats, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('6. settings.dart', () {
    testWidgets('无 Scaffold 宿主下键盘弹起时，设置页列表底部留白纳入 viewInsets.bottom + 24', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = AppState();
      final player = PlayerService(state);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              viewInsets: EdgeInsets.only(bottom: 320),
            ),
            child: Material(
              child: SettingsView(
                state: state,
                palette: CoverPalette.fallback,
                player: player,
                themeController: ThemeController(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final paddings = tester
          .widgetList<SliverPadding>(find.byType(SliverPadding))
          .map((s) => s.padding.resolve(TextDirection.ltr).bottom)
          .toList();
      expect(
        paddings.any((b) => b >= 344),
        isTrue,
        reason: '底部留白必须至少覆盖 viewInsets.bottom(320) + 24 = 344，实际：$paddings',
      );

      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('6b. 音源与媒体库四组分离', () {
    testWidgets('音乐音源 / 听书源 / 自建媒体库 / 可用性检测各自成组', (tester) async {
      final state = AppState();
      final player = PlayerService(state);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsView(
              state: state,
              palette: CoverPalette.fallback,
              player: player,
              themeController: ThemeController(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(
        find.text('音源与媒体库').last,
        find.byType(CustomScrollView),
        const Offset(0, -160),
      );
      await tester.tap(find.text('音源与媒体库').last);
      await tester.pumpAndSettle();

      for (final section in <String>[
        '音乐音源',
        '听书源',
        '自建媒体库',
        '可用性检测',
      ]) {
        expect(find.text(section), findsOneWidget, reason: section);
      }
      expect(find.text('扩展音源'), findsOneWidget);
      expect(find.text('智能换源'), findsOneWidget);
      expect(find.text('音源优先级'), findsOneWidget);
      expect(find.text('听书播放线路'), findsOneWidget);
      expect(find.text('音源检测'), findsOneWidget);
      expect(
        find.text('歌曲播不了时自动切换其他音源或平台'),
        findsOneWidget,
      );
      expect(
        find.text('检测音乐音源与听书源是否可用'),
        findsOneWidget,
      );
    });
  });

  group('7. account_page.dart', () {
    Future<String> fakeGet(Uri uri, Map<String, String> headers) async => '{}';
    Future<List<String>> noCookies(
      Uri uri,
      Map<String, String> headers,
    ) async => const <String>[];

    testWidgets('失效行尾退出键为 44×44dp 独立热区，点击触发退出确认而非整行重登，且连点不叠弹', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.prefsKey: jsonEncode(
          AccountBook.empty
              .withSession(
                const AccountSession(
                  platform: 'netease',
                  cookie: 'MUSIC_U=dead',
                  savedAt: 1,
                  expiredAt: 2,
                ),
              )
              .toJson(),
        ),
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AccountPage(get: fakeGet, setCookies: noCookies),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final logoutBtn = find.bySemanticsLabel('退出 网易云');
      expect(logoutBtn, findsOneWidget);
      final size = tester.getSize(logoutBtn);
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));

      // 同帧连点关闭图标边缘（仍在 44×44 热区内）：应弹一张退出确认表，
      // 既不误触整行重登，也不叠弹两张确认框。
      final topLeft = tester.getTopLeft(logoutBtn);
      await tester.tapAt(topLeft + const Offset(4, 4));
      await tester.tapAt(topLeft + const Offset(4, 4));
      await tester.pumpAndSettle();

      expect(find.text('退出网易云？'), findsOneWidget);
    });
  });

  group('8. credits_sheet.dart', () {
    testWidgets('SafeArea 位于 IosSheetPlate 内部，底衬贴底不悬空', (tester) async {
      final credits = SongCredits.fromLines(
        lines: const <LyricLine>[],
        title: '晴天',
        artist: '周杰伦',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showSongCreditsSheet(
                  context: ctx,
                  credits: credits,
                  dark: true,
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(IosSheetPlate),
          matching: find.byType(SafeArea),
        ),
        findsOneWidget,
      );
    });
  });

  group('9. music_source_sheet.dart', () {
    testWidgets('SafeArea 在底衬内；点禁用箭头与禁用开关不穿透到父级 IosListRow', (tester) async {
      var current = MusicSources.defaults;
      var changes = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showMusicSourceSheet(
                  ctx,
                  sources: current,
                  onChanged: (next) {
                    current = next;
                    changes++;
                  },
                ),
                child: const Text('打开来源'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开来源'));
      await tester.pumpAndSettle();

      // SafeArea 在 IosSheetPlate 内部。
      expect(
        find.descendant(
          of: find.byType(IosSheetPlate),
          matching: find.byType(SafeArea),
        ),
        findsOneWidget,
      );

      // 第一行（网易云）的上移箭头是禁用态，且热区至少 36×44dp。
      final firstRow = find.byKey(const ValueKey<String>('rec-source-wy'));
      final upBtn = find
          .descendant(of: firstRow, matching: find.bySemanticsLabel('上移'));
      expect(upBtn, findsOneWidget);
      final upSize = tester.getSize(upBtn);
      expect(upSize.width, greaterThanOrEqualTo(36));
      expect(upSize.height, greaterThanOrEqualTo(44));

      // 点击禁用的上移箭头：绝不穿透到父级 IosListRow 把网易云关掉。
      await tester.tap(upBtn);
      await tester.pumpAndSettle();
      expect(changes, 0);
      expect(current.isOn(MusicPlatform.netease), isTrue);

      // 关闭 QQ 与酷狗，只留网易云（最后一个源的开关变成禁用态）。
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey<String>('rec-source-qq')),
          matching: find.byType(IosSwitch),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey<String>('rec-source-kg')),
          matching: find.byType(IosSwitch),
        ),
      );
      await tester.pumpAndSettle();
      expect(changes, 2);

      // 点击已禁用的网易云开关：被外层手势吸收，不穿透、不再触发 onChanged。
      final disabledSwitch = find.descendant(
        of: firstRow,
        matching: find.byType(IosSwitch),
      );
      expect(tester.widget<IosSwitch>(disabledSwitch).enabled, isFalse);
      await tester.tap(disabledSwitch);
      await tester.pumpAndSettle();
      expect(changes, 2);
      expect(current.isOn(MusicPlatform.netease), isTrue);
    });
  });

  group('10. cache_page.dart', () {
    testWidgets('下载任务行暂停/继续按钮具备 44×44dp 热区与语义标签', (tester) async {
      final tempDir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('gt_cache_p0_'),
      ))!;
      AudioCache.useDirectory(tempDir);
      addTearDown(() {
        AudioCache.useDirectory(null);
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } catch (_) {
          // 同步清理，避免 FakeAsync 中 await delete 挂死。
        }
      });

      const fakeSpec = SourceSpec(
        id: 'fake',
        platform: '测试',
        name: '测试链路',
        desc: '',
        seed: 0,
        fetch: _unusedFetch,
      );

      final state = AppState();
      final gate = Completer<int>();
      final fetchStarted = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete(0);
      });

      final downloads = DownloadManager(
        state: state,
        sources: SourceRouter(),
        resolve: (rid, {exclude}) async =>
            Resolved('https://example.com/$rid.mp3', fakeSpec, 1),
        fetch: (uri, headers, part, canceled, [onProgress]) {
          if (!fetchStarted.isCompleted) fetchStarted.complete();
          return gate.future;
        },
      );
      addTearDown(downloads.dispose);

      // startSingle 内部先 await AudioCache.ready（真实磁盘 I/O）才调到 fetch；
      // 同样交替 runAsync 与 pump，不能在一个 runAsync 里直接 await completer。
      unawaited(downloads.startSingle(bookId: 'b1', rid: 'wy:1', title: '晴天'));
      for (var i = 0; i < 30 && !fetchStarted.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DownloadTasksCard(downloads: downloads),
            ),
          ),
        ),
      );
      await tester.pump();

      final pauseBtn = find.bySemanticsLabel('暂停下载');
      expect(pauseBtn, findsOneWidget);
      final pauseSize = tester.getSize(pauseBtn);
      expect(pauseSize.width, greaterThanOrEqualTo(44));
      expect(pauseSize.height, greaterThanOrEqualTo(44));

      // 点击暂停后变为「继续下载」，热区同样 44×44dp。
      await tester.tap(pauseBtn);
      await tester.runAsync(() async {
        gate.complete(0);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();

      final resumeBtn = find.bySemanticsLabel('继续下载');
      expect(resumeBtn, findsOneWidget);
      final resumeSize = tester.getSize(resumeBtn);
      expect(resumeSize.width, greaterThanOrEqualTo(44));
      expect(resumeSize.height, greaterThanOrEqualTo(44));
    });
  });
}

Future<String> _unusedFetch(String rid) async =>
    throw StateError('test uses custom resolve');
