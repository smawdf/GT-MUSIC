import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_eq.dart';
import 'package:gt_listen/core/meilo_accent.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/downloads.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/account_page.dart';
import 'package:gt_listen/ui/cache_page.dart';
import 'package:gt_listen/ui/eq_page.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secret_box_stub.dart';

class _FakeDownloadManager extends DownloadManager {
  _FakeDownloadManager({
    required super.state,
    required super.sources,
    required List<DownloadTask> tasks,
  }) : _tasks = List<DownloadTask>.of(tasks);

  final List<DownloadTask> _tasks;
  final List<List<String>> deletedBatches = <List<String>>[];

  @override
  List<DownloadTask> get tasks => List<DownloadTask>.unmodifiable(_tasks);

  @override
  Future<void> deleteTasks(Iterable<String> bookIds) async {
    final ids = bookIds.toList(growable: false);
    deletedBatches.add(ids);
    _tasks.removeWhere((t) => ids.contains(t.bookId));
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSecretBoxStub();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Widget wrap(Widget child, {SkinController? skin, bool dark = false}) {
    final app = MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      home: Scaffold(body: child),
    );
    return skin == null ? app : SkinScope(controller: skin, child: app);
  }

  testWidgets('设置页使用 BouncingScrollPhysics，大标题随滚动淡出且静止时不重复渲染', (tester) async {
    final state = AppState();
    final player = PlayerService(state);

    await tester.pumpWidget(
      wrap(
        SettingsView(
          state: state,
          palette: CoverPalette.fallback,
          player: player,
          themeController: ThemeController(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final csv = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    expect(csv.physics, isA<BouncingScrollPhysics>());
    expect(find.text('设置'), findsOneWidget);

    final titleFinder = find.byKey(const Key('settings-large-title'));
    expect(titleFinder, findsOneWidget);

    Opacity opacityOfTitle() => tester.widget<Opacity>(
      find.ancestor(of: titleFinder, matching: find.byType(Opacity)).first,
    );
    expect(opacityOfTitle().opacity, closeTo(1.0, 0.01));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
    await tester.pump();
    expect(opacityOfTitle().opacity, lessThan(0.5));
  });

  testWidgets('openGroup(SettingsGroup.account) 直达账号页并同步深层回调，返回键退回目录且不重复顶栏', (
    tester,
  ) async {
    final state = AppState();
    final player = PlayerService(state);
    final key = GlobalKey<SettingsViewState>();
    final deepEvents = <bool>[];

    await tester.pumpWidget(
      wrap(
        SettingsView(
          key: key,
          state: state,
          palette: CoverPalette.fallback,
          player: player,
          themeController: ThemeController(),
          onDeepChanged: deepEvents.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    key.currentState!.openGroup(SettingsGroup.account);
    await tester.pumpAndSettle();

    expect(key.currentState!.hasDeepPage, isTrue);
    expect(deepEvents.last, isTrue);
    expect(find.byType(AccountPage), findsOneWidget);
    // 吸顶顶栏只渲染一个返回按钮，不出现重复顶栏。
    expect(find.bySemanticsLabel('返回设置'), findsOneWidget);

    key.currentState!.closeDeepPage();
    await tester.pumpAndSettle();

    expect(key.currentState!.hasDeepPage, isFalse);
    expect(deepEvents.last, isFalse);
    expect(find.text('设置'), findsOneWidget);
  });

  testWidgets('SettingsView 监听 structuralChanges，播放进度 tick 不触发整页重建', (
    tester,
  ) async {
    final state = AppState();
    final player = PlayerService(state);
    var structuralHits = 0;
    var allHits = 0;
    state.structuralChanges.addListener(() => structuralHits++);
    state.addListener(() => allHits++);

    await tester.pumpWidget(
      wrap(
        SettingsView(
          state: state,
          palette: CoverPalette.fallback,
          player: player,
          themeController: ThemeController(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final listBuilder = tester.widget<ListenableBuilder>(
      find
          .descendant(
            of: find.byType(SettingsView),
            matching: find.byType(ListenableBuilder),
          )
          .first,
    );
    expect(listBuilder.listenable, same(state.structuralChanges));

    // 首帧固定 duration，后续纯进度 tick 只通知 state，不通知 structuralChanges。
    state.markProgress(const Duration(seconds: 1), const Duration(minutes: 3));
    final beforeStructural = structuralHits;
    final beforeAll = allHits;
    state.markProgress(const Duration(seconds: 2), const Duration(minutes: 3));
    expect(allHits, beforeAll + 1);
    expect(structuralHits, beforeStructural);

    // 结构性设置修改仍会触发重建。
    state.markSoundCheck(true);
    expect(structuralHits, beforeStructural + 1);
  });

  testWidgets('播放日志有记录时展示可点击箭头，点开弹层含复制动作', (tester) async {
    final state = AppState();
    state.logEvent('起播 晴天');
    state.logEvent('切源 网易云');
    final player = PlayerService(state);

    await tester.pumpWidget(
      wrap(
        SettingsView(
          state: state,
          palette: CoverPalette.fallback,
          player: player,
          themeController: ThemeController(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final logRow = find.ancestor(
      of: find.text('播放日志'),
      matching: find.byType(IosListRow),
    );
    expect(
      find.descendant(of: logRow, matching: find.byIcon(AppIcons.chevronRight)),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('播放日志'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放日志'));
    await tester.pumpAndSettle();

    expect(find.text('复制'), findsOneWidget);
    expect(find.textContaining('起播 晴天'), findsOneWidget);
  });

  testWidgets('平台音质改用 IosPopUpButton，且移动网络最高音质随限流开关联动启用/禁用', (tester) async {
    final state = AppState();
    final player = PlayerService(state);
    final key = GlobalKey<SettingsViewState>();

    await tester.pumpWidget(
      wrap(
        SettingsView(
          key: key,
          state: state,
          palette: CoverPalette.fallback,
          player: player,
          themeController: ThemeController(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    key.currentState!.openGroup(SettingsGroup.playback);
    await tester.pumpAndSettle();

    expect(find.byType(IosPopUpButton<MusicQuality>), findsWidgets);

    final cellularQualityKey = find.byKey(
      const ValueKey<String>('settings-cellular-quality'),
    );
    IosListRow rowOfCellular() => tester.widget<IosListRow>(
      find.descendant(
        of: cellularQualityKey,
        matching: find.byType(IosListRow),
      ),
    );
    expect(rowOfCellular().enabled, isFalse);

    state.markCellularDataSaver(true);
    await tester.pumpAndSettle();
    expect(rowOfCellular().enabled, isTrue);
  });

  testWidgets('EqPage 关闭状态下可直接拖动任意频段切到 custom，且跟随 SkinScope 强调色', (
    tester,
  ) async {
    final state = AppState();
    final skin = SkinController();
    const customSeed = Color(0xFF0A84FF);
    skin.setDynamicTheme(false);
    skin.setAccent(customSeed);
    addTearDown(skin.dispose);

    await tester.pumpWidget(
      wrap(
        SingleChildScrollView(child: EqPage(state: state)),
        skin: skin,
      ),
    );
    await tester.pumpAndSettle();

    expect(state.eqPreset, EqPreset.off.id);
    final band0 = find.byKey(const ValueKey<String>('eq-band-0'));
    final fader = tester.widget<EqBandFader>(band0);
    // 关闭状态下 5 段是全 0，但推子仍然可拖（拖一下就自动打开 EQ）。
    expect(fader.value, 0);

    final dbText = tester.widget<Text>(
      find.descendant(of: band0, matching: find.text('0.0 dB')),
    );
    // 关闭态的读数退成灰阶（不再用强调色假装这一段正在生效）。
    expect(dbText.style?.color, MeiloSkin.sub(false));

    // 竖向数轴推子：往上拖 = 正增益。轨道自带 key，避免和外层滚动抢手势。
    final track = find.byKey(const ValueKey<String>('eq-band-track-0'));
    await tester.dragFrom(tester.getCenter(track), const Offset(0, -50));
    await tester.pumpAndSettle();

    expect(state.eqPreset, EqPreset.custom.id);
    expect(state.eqBands[0], greaterThan(0));
    // 拖过之后 EQ 已经打开：读数重新用强调色。
    final enabledText = tester.widget<Text>(
      find.descendant(of: band0, matching: find.byType(Text)).first,
    );
    expect(
      enabledText.style?.color,
      MeiloAccent.forSeed(customSeed, isDark: false),
    );
  });

  testWidgets('DownloadTasksCard 批量删除后回调 onChanged 通知重算缓存', (tester) async {
    final state = AppState();
    final player = PlayerService(state);
    final task = DownloadTask(bookId: 'book-1', title: '测试书')
      ..total = 3
      ..done = 3
      ..running = false;
    final fake = _FakeDownloadManager(
      state: state,
      sources: player.sources,
      tasks: <DownloadTask>[task],
    );
    var changedCount = 0;

    await tester.pumpWidget(
      wrap(
        SingleChildScrollView(
          child: DownloadTasksCard(
            downloads: fake,
            onChanged: () => changedCount++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(find.text('删除 1 个下载任务？'), findsOneWidget);
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(fake.deletedBatches, <List<String>>[
      <String>['book-1'],
    ]);
    expect(changedCount, 1);
  });
}
