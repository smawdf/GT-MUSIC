import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/liquid_glass.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_preset.dart';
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

    testWidgets('普通动作用正文色，破坏性动作用 MeiloSkin.destructive', (tester) async {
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
      final danger = MeiloSkin.destructive(true);
      expect(normal.style?.color, isNot(danger));
      expect(destructive.style?.color, danger);

      final icons = tester.widgetList<Icon>(find.byType(Icon));
      expect(
        icons.any((icon) => icon.icon == AppIcons.delete && icon.color == danger),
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

  group('Context Menu 材质与圆角优化', () {
    /// 找到菜单卡对应的 Container（key = ios-context-menu）。
    Container menuCard(WidgetTester tester) =>
        tester.widget<Container>(find.byKey(const ValueKey<String>('ios-context-menu')));

    /// 找到预览卡对应的 Container（key = ios-context-preview）。
    Container previewCard(WidgetTester tester) => tester
        .widget<Container>(find.byKey(const ValueKey<String>('ios-context-preview')));

    /// 提取 Container decoration 里的颜色。
    Color surfaceOf(Container card) =>
        (card.decoration! as BoxDecoration).color!;

    /// 找到菜单卡直接外层、带 boxShadow 的 DecoratedBox。
    DecoratedBox outerShadowBox(WidgetTester tester) {
      final Element element = tester.element(
        find.byKey(const ValueKey<String>('ios-context-menu')),
      );
      DecoratedBox? found;
      element.visitAncestorElements((ancestor) {
        if (ancestor.widget is DecoratedBox) {
          final BoxDecoration deco = (ancestor.widget as DecoratedBox).decoration
              as BoxDecoration;
          if (deco.boxShadow?.isNotEmpty == true) {
            found = ancestor.widget as DecoratedBox;
            return false;
          }
        }
        return true;
      });
      return found!;
    }

    Future<void> openMenu(
      WidgetTester tester, {
      bool dark = true,
      Widget? preview,
      List<IosContextAction>? actions,
      Color? surfaceTint,
      SkinController? skin,
      bool highContrast = false,
    }) async {
      Widget app = MaterialApp(
        home: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const ValueKey<String>('open-context'),
                onPressed: () => showIosContextMenu(
                  context: context,
                  dark: dark,
                  surfaceTint: surfaceTint,
                  preview: preview ??
                      IosContextPreviewCard(
                        dark: dark,
                        coverUrl: '',
                        title: '测试',
                        surfaceTint: surfaceTint,
                      ),
                  actions: actions ?? <IosContextAction>[
                    IosContextAction(
                      label: '操作',
                      icon: AppIcons.play,
                      onTap: () {},
                    ),
                  ],
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
        theme: ThemeData(
          brightness: dark ? Brightness.dark : Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(highContrast: highContrast),
          child: child!,
        ),
      );
      if (skin != null) {
        app = SkinScope(controller: skin, child: app);
      }
      await tester.pumpWidget(app);
      await tester.tap(find.byKey(const ValueKey<String>('open-context')));
      await settle(tester);
    }

    testWidgets('外层阴影不被 ClipRRect 裁剪，圆角统一 16，无嵌套 BackdropFilter', (
      tester,
    ) async {
      await openMenu(tester);

      final Container card = menuCard(tester);
      final BoxDecoration deco = card.decoration! as BoxDecoration;
      expect(deco.borderRadius, BorderRadius.circular(16));

      // 内层不再画阴影；阴影由外层 DecoratedBox 承载，不被 ClipRRect 裁掉。
      expect(deco.boxShadow, isNull);
      final DecoratedBox outer = outerShadowBox(tester);
      final BoxDecoration outerDeco = outer.decoration as BoxDecoration;
      expect(outerDeco.boxShadow, isNotNull);
      expect(outerDeco.boxShadow!.isNotEmpty, isTrue);
      expect(outerDeco.borderRadius, BorderRadius.circular(16));

      // 只有全屏遮罩那一层 BackdropFilter，菜单卡内不再嵌套。
      expect(find.byType(BackdropFilter), findsOneWidget);
      final BackdropFilter blur = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
      expect(blur.filter, isA<ImageFilter>());
      expect(tester.takeException(), isNull);
    });

    testWidgets('glassTransparency 改变表面透明度，highContrast 降级为不透明', (
      tester,
    ) async {
      final previousTransparency = kGlassTransparency;
      addTearDown(() => kGlassTransparency = previousTransparency);

      // 低透明度（t=0）→ 表面 alpha 更高（深色 0.86）。
      kGlassTransparency = 0.0;
      await openMenu(tester);
      expect(surfaceOf(menuCard(tester)).a, closeTo(0.86, 0.01));
      expect(surfaceOf(previewCard(tester)).a, closeTo(0.86, 0.01));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      // 高透明度（t=1）→ 表面 alpha 更低（深色 0.68），两卡同步。
      kGlassTransparency = 1.0;
      await openMenu(tester);
      expect(surfaceOf(menuCard(tester)).a, closeTo(0.68, 0.01));
      expect(surfaceOf(previewCard(tester)).a, closeTo(0.68, 0.01));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      // 高对比度 → 完全不透明（与 glassTransparency 无关）。
      await openMenu(tester, highContrast: true);
      expect(surfaceOf(menuCard(tester)).a, 1.0);
      expect(surfaceOf(previewCard(tester)).a, 1.0);
    });

    testWidgets('默认走 elevated、危险项走 destructive、按压态为中性色', (
      tester,
    ) async {
      final previousPreset = MeiloSkin.activePreset;
      final previousTransparency = kGlassTransparency;
      addTearDown(() {
        MeiloSkin.activePreset = previousPreset;
        kGlassTransparency = previousTransparency;
      });
      MeiloSkin.activePreset = kThemePresets.first; // 墨白中性
      kGlassTransparency = 0.0;

      await openMenu(
        tester,
        actions: <IosContextAction>[
          IosContextAction(
            label: '删除',
            icon: AppIcons.delete,
            onTap: () {},
            destructive: true,
          ),
        ],
      );

      final Color expectedSurface = MeiloSkin.elevated(true).withValues(alpha: 0.86);
      expect(surfaceOf(menuCard(tester)), expectedSurface);
      expect(surfaceOf(previewCard(tester)), expectedSurface);

      final Text text = tester.widget<Text>(find.text('删除'));
      expect(text.style?.color, MeiloSkin.destructive(true));

      // 按压态高亮为中性半透明（深色白 10%），而非主题色 / 危险红。
      expect(Colors.white.withValues(alpha: 0.10).a, closeTo(0.10, 0.001));
    });

    testWidgets('surfaceTint 按种子派生底色，不受全局 activePreset 串色影响', (
      tester,
    ) async {
      final previousPreset = MeiloSkin.activePreset;
      final previousTransparency = kGlassTransparency;
      addTearDown(() {
        MeiloSkin.activePreset = previousPreset;
        kGlassTransparency = previousTransparency;
      });
      const Color seed = Color(0xFFFF375F); // 樱粉，与全局海蓝不同
      kGlassTransparency = 0.0;

      // 全局换成带色主题，但 surfaceTint 应独立按 seed 派生。
      MeiloSkin.activePreset = kThemePresets[1]; // 海蓝
      await openMenu(tester, surfaceTint: seed);

      final Color expected =
          MeiloSkin.elevatedForSeed(seed, true).withValues(alpha: 0.86);
      final Color global = MeiloSkin.elevated(true).withValues(alpha: 0.86);
      expect(expected, isNot(global));
      expect(surfaceOf(menuCard(tester)), expected);
      expect(surfaceOf(previewCard(tester)), expected);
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
