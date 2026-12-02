import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/app_colors.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/context_menu.dart';
import 'package:gt_listen/ui/music_playlist.dart';

/// Apple Music 长按 Context Menu：全屏毛玻璃 + 悬浮预览 + 贴边菜单。
///
/// 测试分两层：原语本身（渲染 / 颜色 / 点击 / 矮屏不溢出）与真实页面接入
/// （歌单页长按曲目行 → 菜单 → 「下一首播放」生效）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Widget host({
    required Widget child,
    bool dark = true,
    Size size = const Size(390, 844),
  }) {
    return MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: child,
        ),
      ),
      theme: ThemeData(
        brightness: dark ? Brightness.dark : Brightness.light,
      ),
    );
  }

  Widget trigger({
    required List<IosContextAction> actions,
    Rect? anchorRect,
    bool dark = true,
    Widget? preview,
  }) {
    return Builder(
      builder: (context) => Center(
        child: TextButton(
          key: const ValueKey<String>('open-context'),
          onPressed: () => showIosContextMenu(
            context: context,
            dark: dark,
            anchorRect: anchorRect,
            preview: preview ?? const IosContextPreviewCard(
              dark: true,
              coverUrl: '',
              title: '漠河舞厅',
              subtitle: '柳爽',
            ),
            actions: actions,
          ),
          child: const Text('打开'),
        ),
      ),
    );
  }

  group('showIosContextMenu 原语', () {
    testWidgets('渲染全屏毛玻璃、预览卡与菜单卡', (tester) async {
      await tester.pumpWidget(
        host(
          child: trigger(
            actions: <IosContextAction>[
              IosContextAction(
                label: '下一首播放',
                icon: AppIcons.play,
                onTap: () {},
              ),
            ],
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey<String>('open-context')));
      await settle(tester);

      expect(find.byType(BackdropFilter), findsWidgets);
      expect(find.byKey(const ValueKey<String>('ios-context-preview')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('ios-context-menu')), findsOneWidget);
      expect(find.text('下一首播放'), findsOneWidget);
    });

    testWidgets('普通动作用正文色，破坏性动作用 AppColors.danger', (tester) async {
      await tester.pumpWidget(
        host(
          child: trigger(
            actions: <IosContextAction>[
              IosContextAction(
                label: '加入队列',
                icon: AppIcons.queue,
                onTap: () {},
              ),
              IosContextAction(
                label: '从歌单移除',
                icon: AppIcons.delete,
                onTap: () {},
                destructive: true,
              ),
            ],
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey<String>('open-context')));
      await settle(tester);

      final normal = tester.widget<Text>(find.text('加入队列'));
      final destructive = tester.widget<Text>(find.text('从歌单移除'));
      expect(normal.style?.color, isNot(AppColors.danger));
      expect(destructive.style?.color, AppColors.danger);

      final icons = tester.widgetList<Icon>(find.byType(Icon));
      expect(
        icons.any((icon) => icon.icon == AppIcons.delete && icon.color == AppColors.danger),
        isTrue,
      );
    });

    testWidgets('点动作：先关弹窗再触发 onTap', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        host(
          child: trigger(
            actions: <IosContextAction>[
              IosContextAction(
                label: '下一首播放',
                icon: AppIcons.play,
                onTap: () => tapped++,
              ),
            ],
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey<String>('open-context')));
      await settle(tester);
      expect(find.byKey(const ValueKey<String>('ios-context-menu')), findsOneWidget);

      await tester.tap(find.text('下一首播放'));
      await tester.pump();
      expect(tapped, 1);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('ios-context-menu')),
        findsNothing,
      );
    });

    testWidgets('点背景空白处：关掉弹窗但不触发任何动作', (tester) async {
      var tapped = 0;
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        host(
          size: const Size(360, 640),
          child: trigger(
            dark: false,
            anchorRect: const Rect.fromLTWH(100, 500, 40, 52),
            actions: <IosContextAction>[
              IosContextAction(
                label: '下一首播放',
                icon: AppIcons.play,
                onTap: () => tapped++,
              ),
            ],
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey<String>('open-context')));
      await settle(tester);

      expect(
        find.byKey(const ValueKey<String>('ios-context-backdrop')),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(tapped, 0);
      expect(find.byKey(const ValueKey<String>('ios-context-menu')), findsNothing);
    });

    testWidgets('360×640 矮屏 + 底部锚点：预览与菜单完整落在屏内，零 overflow', (
      tester,
    ) async {
      const size = Size(360, 640);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        host(
          size: size,
          child: trigger(
            anchorRect: const Rect.fromLTWH(12, 575, 80, 52),
            actions: <IosContextAction>[
              IosContextAction(
                label: '下一首播放',
                icon: AppIcons.play,
                onTap: () {},
              ),
              IosContextAction(
                label: '加入队列',
                icon: AppIcons.queue,
                onTap: () {},
              ),
              IosContextAction(
                label: '添加到歌单',
                icon: AppIcons.playlistAdd,
                onTap: () {},
              ),
            ],
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey<String>('open-context')));
      await settle(tester);

      for (final key in <String>['ios-context-preview', 'ios-context-menu']) {
        final rect = tester.getRect(find.byKey(ValueKey<String>(key)));
        expect(rect.top, greaterThanOrEqualTo(0), reason: '$key 顶出屏幕');
        expect(rect.bottom, lessThanOrEqualTo(size.height), reason: '$key 底出屏幕');
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$key 左出屏幕');
        expect(rect.right, lessThanOrEqualTo(size.width), reason: '$key 右出屏幕');
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('MusicPlaylistPage 接入', () {
    const playlist = MusicPlaylist(id: 9, name: '深夜书房', trackCount: 1);
    const songs = <MusicSong>[
      MusicSong(id: 1, name: '漠河舞厅', artist: '柳爽', seconds: 221),
    ];

    setUp(() {
      final view = TestWidgetsFlutterBinding.ensureInitialized()
          .platformDispatcher
          .views
          .first;
      view.physicalSize = const Size(900, 2000);
      view.devicePixelRatio = 1.0;
      addTearDown(view.reset);
    });

    testWidgets('长按曲目行：弹出 iOS Context Menu，「下一首播放」生效', (tester) async {
      final state = AppState();
      final opened = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          home: ModeScope(
            controller: ModeController(),
            child: MusicPlaylistPage(
              playlist: playlist,
              state: state,
              onOpenBook: (id) async => opened.add(id),
              onClose: () {},
              fetcher: (_) async => songs,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.longPress(find.byKey(const ValueKey<String>('playlist-song-row-1')));
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('ios-context-preview')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('ios-context-menu')), findsOneWidget);

      await tester.tap(find.text('下一首播放'));
      await tester.pump();

      expect(state.queue.items.length, 1);
      expect(state.queue.items.single.bookId, 'w1');
      // 长按菜单只排队，不起播 —— 短按的链路不能被抢。
      expect(opened, isEmpty);
      // toast 的 2100ms 定时器会挡住 pumpAndSettle，先走完再等路由退场。
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('ios-context-menu')), findsNothing);
    });
  });
}
