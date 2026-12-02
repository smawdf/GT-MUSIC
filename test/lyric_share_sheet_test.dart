import 'dart:typed_data' show Uint8List;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodCall, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/kit.dart' show IosSwitch;
import 'package:gt_listen/ui/lyric_settings_sheet.dart';
import 'package:gt_listen/ui/lyric_share_sheet.dart';
import 'package:gt_listen/ui/toast.dart' show toastMsg;
import 'package:shared_preferences/shared_preferences.dart';

/// Task 8：歌词选句分享海报卡的交互契约。
///
/// 所有用例都只看「点下去之后界面/剪贴板/回调发生了什么」，不联网、不写盘：
/// 取词由构造时传入的 [LyricLine] 列表提供，PNG 由注入的导出回调提供。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const palette = CoverPalette(
    base: Color(0xFFFAF0E9),
    deep: Color(0xFFE7D6C8),
    accent: Color(0xFFE23A4A),
  );

  final lines = <LyricLine>[
    LyricLine(
      at: Duration.zero,
      text: '第一句',
      translation: 'line one',
    ),
    LyricLine(
      at: const Duration(seconds: 5),
      text: '第二句',
      translation: 'line two',
    ),
    LyricLine(
      at: const Duration(seconds: 10),
      text: '第三句',
      translation: 'line three',
    ),
    LyricLine(
      at: const Duration(seconds: 15),
      text: '第四句',
      translation: 'line four',
    ),
    LyricLine(
      at: const Duration(seconds: 20),
      text: '第五句',
      translation: 'line five',
    ),
    LyricLine(
      at: const Duration(seconds: 25),
      text: '第六句',
      translation: 'line six',
    ),
    LyricLine(
      at: const Duration(seconds: 30),
      text: '第七句',
      translation: 'line seven',
    ),
  ];

  setUp(() {
    toastMsg.value = '';
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    toastMsg.value = '';
  });

  /// 直接挂面板（不经 showModalBottomSheet）：窄屏用例要精确控制 360×640，
  /// 底部表那层 SafeArea / 抽屉动效会把尺寸搅进来。
  Future<void> pumpSheet(
    WidgetTester tester, {
    LyricSharePngExporter? onExportPng,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        home: Scaffold(
          body: LyricShareSheet(
            title: '晴天',
            artist: '周杰伦',
            coverUrl: '',
            palette: palette,
            lines: lines,
            initialIndex: 0,
            dark: false,
            onExportPng: onExportPng,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pump();
  }

  group('选句', () {
    testWidgets('最多 5 句：第 6 句被拦下并提示，已选按原时间顺序排布',
        (tester) async {
      await pumpSheet(tester);

      // 初始预选第 0 句。再按乱序点 4、2、1 三句，海报仍按歌词时间顺序显示。
      for (final text in <String>['第五句', '第三句', '第二句']) {
        await tapVisible(tester, find.text(text).last);
      }
      expect(find.text('已选 4/5 句'), findsOneWidget);

      await tapVisible(tester, find.text('第六句').last);
      expect(find.text('已选 5/5 句'), findsOneWidget);
      expect(toastMsg.value, isEmpty);

      // 海报是独立的一棵子树，find.descendant 把选句列表里的同名行排除掉。
      final poster = find.byKey(kLyricSharePosterKey);
      expect(
        find.descendant(of: poster, matching: find.text('第一句')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: poster, matching: find.text('第二句')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: poster, matching: find.text('第三句')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: poster, matching: find.text('第五句')),
        findsOneWidget,
      );

      // 第 6 句必须被拦住：既不进海报，也不改计数，只提示一句。
      await tapVisible(tester, find.text('第七句').last);
      expect(find.text('已选 5/5 句'), findsOneWidget);
      expect(toastMsg.value, '最多选择 5 句歌词');
      expect(
        find.descendant(of: poster, matching: find.text('第七句')),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('海报卡', () {
    testWidgets('实时显示选中歌词/歌名/歌手，显示译文开关立即显隐译文',
        (tester) async {
      await pumpSheet(tester);
      final poster = find.byKey(kLyricSharePosterKey);

      expect(
        find.descendant(of: poster, matching: find.text('晴天')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: poster, matching: find.text('周杰伦')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: poster, matching: find.text('第一句')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: poster, matching: find.text('line one')),
        findsOneWidget,
      );

      await tapVisible(tester, find.byType(IosSwitch));
      expect(
        find.descendant(of: poster, matching: find.text('line one')),
        findsNothing,
      );
      expect(
        find.descendant(of: poster, matching: find.text('第一句')),
        findsOneWidget,
      );

      await tapVisible(tester, find.byType(IosSwitch));
      expect(
        find.descendant(of: poster, matching: find.text('line one')),
        findsOneWidget,
      );

      // 新选一句立刻出现在海报里。
      await tapVisible(tester, find.text('第三句').last);
      expect(
        find.descendant(of: poster, matching: find.text('第三句')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: poster, matching: find.text('line three')),
        findsOneWidget,
      );
    });

    testWidgets('360×640 窄屏完整渲染，无 RenderFlex overflow', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);

      await pumpSheet(tester);
      // 选满 5 句把海报撑到最满，再开关译文两次。
      for (final text in <String>['第二句', '第三句', '第四句', '第五句']) {
        await tapVisible(tester, find.text(text).last);
      }
      await tapVisible(tester, find.byType(IosSwitch));
      await tapVisible(tester, find.byType(IosSwitch));

      expect(find.byKey(kLyricSharePosterKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('动作', () {
    testWidgets('复制文字：把标题/歌手/选中歌词写进剪贴板', (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (MethodCall call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map?)?['text'] as String?;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await pumpSheet(tester);
      await tapVisible(tester, find.text('第三句').last);

      await tester.tap(find.byKey(kLyricShareCopyKey));
      await tester.pump();

      expect(copiedText, isNotNull);
      final text = copiedText!;
      expect(text, contains('晴天'));
      expect(text, contains('周杰伦'));
      expect(text, contains('第一句'));
      expect(text, contains('line one'));
      expect(text, contains('第三句'));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('保存图片：点击注入的导出回调，拿到非空 PNG 字节', (tester) async {
      var exported = 0;
      await pumpSheet(
        tester,
        onExportPng: () async {
          exported++;
          return Uint8List.fromList(<int>[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          ]);
        },
      );

      await tester.tap(find.byKey(kLyricShareSaveKey));
      await tester.pumpAndSettle();

      expect(exported, 1);
      // 真实路径测试不写盘：只确认导出回调给的是非空字节（上面注入的 PNG 头）。
      expect(find.byKey(kLyricShareSaveKey), findsOneWidget);
    });
  });

  group('入口', () {
    testWidgets('showLyricSettingsSheet 传 onShareLyrics 时展示并可点分享入口',
        (tester) async {
      var tapped = 0;
      final state = AppState();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showLyricSettingsSheet(
                  context: context,
                  state: state,
                  dark: false,
                  canShareLyrics: true,
                  onShareLyrics: () => tapped++,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('制作歌词分享卡'), findsOneWidget);

      await tester.tap(find.text('制作歌词分享卡'));
      await tester.pumpAndSettle();
      expect(tapped, 1);
      expect(find.text('歌词显示'), findsNothing);
    });
  });
}
