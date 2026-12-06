/// P2 收尾回归：五条修复点，快速、无网络依赖。
///
/// 只用有界 pump(Duration)，不用 pumpAndSettle 等动画自然结束；showToast 的
/// 2100ms Timer 通过 pump 一次大步进消化，不让它变成 pending timer。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/downloads.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/am_transport.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:gt_listen/ui/download_pill.dart';
import 'package:gt_listen/ui/ios/subpage_stack.dart';
import 'package:gt_listen/ui/play.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 1. AppleMusicTransportButton：禁用态长按无效；按压中变禁用要复位按下态。
  testWidgets('transport: disabled blocks long press and resets wash mid-press',
      (tester) async {
    var longPresses = 0;
    var enabled = false;
    late StateSetter setHost;

    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) {
          setHost = setState;
          return Center(
            child: AppleMusicTransportButton(
              enabled: enabled,
              onPressed: () {},
              onLongPress: () => longPresses++,
              semanticLabel: 'transport',
              child: const SizedBox(width: 24, height: 24),
            ),
          );
        },
      ),
    ));

    final button = find.byType(AppleMusicTransportButton);
    // 禁用态：命中区还在，但手势竞技场里没有长按识别器。
    final press = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 600));
    await press.up();
    await tester.pump(const Duration(milliseconds: 40));
    expect(longPresses, 0);
    expect(tester.takeException(), isNull);

    // 按压过程中动态禁用：didUpdateWidget 把 _wash 直接归零，不抛错。
    setHost(() => enabled = true);
    await tester.pump();
    final down = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 20));
    setHost(() => enabled = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(tester.takeException(), isNull);
    await down.up();
    await tester.pump(const Duration(milliseconds: 40));
    expect(longPresses, 0);
  });

  // 2. IosSubpageStack：退场动画进行到一半时重新打开同 id 子页，State 保留。
  testWidgets('subpage stack: reopening same id mid-pop preserves State identity',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var depth = 1;
    late StateSetter setHost;
    final rootKey = GlobalKey<_CounterState>();
    List<IosSubpageEntry> pages() => <IosSubpageEntry>[
          IosSubpageEntry(
            id: 'root',
            builder: (_) => _CounterPage(key: rootKey),
          ),
          if (depth >= 2)
            const IosSubpageEntry(
              id: 'group',
              builder: _blankPage,
            ),
        ];

    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) {
          setHost = setState;
          return IosSubpageStack(pages: pages(), onPop: () {});
        },
      ),
    ));
    await tester.pump();

    setHost(() => depth = 2);
    await tester.pump(const Duration(milliseconds: 175));
    final original = rootKey.currentState;
    expect(original, isNotNull);
    original!.increment();
    expect(original.count, 1);

    // 退到一半：宿主把顶层页撤回，栈必须就地反向而非 finishPop 卸载重建。
    setHost(() => depth = 1);
    await tester.pump(const Duration(milliseconds: 160));
    // 反向过程中又重新打开同 id 子页。
    setHost(() => depth = 2);
    await tester.pump(const Duration(milliseconds: 80));

    expect(rootKey.currentState, same(original));
    expect(rootKey.currentState!.count, 1);
    // 收尾由 pushing 动画的统一 _onStatus 处理，不留悬挂回调。
    await tester.pump(const Duration(milliseconds: 350));
    expect(rootKey.currentState, same(original));
    expect(tester.takeException(), isNull);
  });

  // 3. PlayView：短屏 360×520 与横屏 840×390 均无 RenderFlex overflow。
  testWidgets('play view: 360x520 short and 840x390 landscape render without overflow',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    final player = PlayerService(state);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<void> pumpAt(Size size) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(size: size),
        child: MaterialApp(
          home: PlayView(
            state: state,
            player: player,
            palette: CoverPalette.fallback,
            onOpenEpisodes: () {},
            onClose: () {},
          ),
        ),
      ));
      await tester.pump();
      // RenderFlex overflow 会以 FlutterError 落进 takeException。
      expect(tester.takeException(), isNull, reason: '$size');
    }

    await pumpAt(const Size(360, 520));
    expect(find.byType(PlayView), findsOneWidget);
    await pumpAt(const Size(840, 390));
    // 横屏右列包含音量面板（玻璃滑杆）。
    expect(find.byType(Slider), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  // 4. DownloadBadge：单曲字节下载显示非 0 进度（progressRatio 而非集数进度）。
  testWidgets('download pill: single-song byte progress is non-zero', (tester) async {
    final episode = Episode(
      index: 0,
      rid: 'local:0',
      name: '一首歌',
      duration: 200,
    );
    final task = DownloadTask(
      bookId: 'b#local:0',
      title: '一首歌',
      single: <Episode>[episode],
    )
      ..expectedBytes = 1000
      ..receivedBytes = 250
      ..prepared = true
      ..running = true;

    expect(task.isSingle, isTrue);
    expect(task.progress, 0.0); // 集数进度始终是 0/1。
    expect(task.progressRatio, closeTo(0.25, 1e-6));

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: DownloadBadge(
            task: task,
            more: 0,
            dark: false,
            onTap: () {},
          ),
        ),
      ),
    ));

    final indicator = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(indicator.value, isNotNull);
    expect(indicator.value, greaterThan(0));
    expect(indicator.value, closeTo(0.25, 1e-6));
    expect(tester.takeException(), isNull);
  });

  // 5. AppearancePage：点「恢复外观默认设置」后 ThemeMode 回到 system。
  testWidgets('appearance: restore defaults resets ThemeMode.system', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(initialMode: ThemeMode.dark);
    final skin = SkinController();
    addTearDown(skin.dispose);
    addTearDown(theme.dispose);

    await tester.pumpWidget(MaterialApp(
      home: AppearancePage(skin: skin, themeController: theme),
    ));
    await tester.pump(const Duration(milliseconds: 50));

    expect(theme.themeMode, ThemeMode.dark);
    final reset = find.text('恢复外观默认设置');
    await tester.scrollUntilVisible(reset, 200);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(reset);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 3)); // 消化 showToast 2100ms Timer

    expect(theme.themeMode, ThemeMode.system);
    expect(tester.takeException(), isNull);
  });
}

Widget _blankPage(BuildContext context) => const SizedBox.shrink();

class _CounterPage extends StatefulWidget {
  const _CounterPage({super.key});

  @override
  State<_CounterPage> createState() => _CounterState();
}

class _CounterState extends State<_CounterPage> {
  int _count = 0;

  int get count => _count;

  void increment() => setState(() => _count++);

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
