/// 退到后台时立刻强存断点。
///
/// [AppState.savePlayback] 平时按 10 秒节流：用户没点暂停就直接划掉 App，
/// 最后一次写盘之后听到的那几秒到十几秒会全部丢掉，下次续播退回去一截。
/// 这条用例从真实的 Shell 入口验证 `didChangeAppLifecycleState` 里那次
/// `savePlayback(force: true)` 真的落到了盘上。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/main.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/home.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

const BookAudio _audiobook = BookAudio(
  id: '580137',
  albumId: 101176,
  title: '白眉大侠',
  artist: '单田芳',
  total: 2,
  cover: '',
  palette: null,
  episodes: <Episode>[
    Episode(index: 1, rid: '580137:1', name: '第一回', duration: 1500),
    Episode(index: 2, rid: '580137:2', name: '第二回', duration: 1600),
    Episode(index: 3, rid: '580137:3', name: '第三回', duration: 1700),
  ],
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (call) async => call.method == 'setActive' ? true : null,
        );
  });

  Future<AppState> pumpShell(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final theme = ThemeController(initialMode: ThemeMode.light);
    final mode = ModeController();
    addTearDown(theme.dispose);
    addTearDown(mode.dispose);
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        child: ModeScope(
          controller: mode,
          child: PingshuApp(themeController: theme),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return tester.widget<HomeView>(find.byType(HomeView)).state;
  }

  testWidgets('inactive 一到就强存：不点暂停直接划掉 App 也不丢最后几秒', (tester) async {
    final state = await pumpShell(tester);

    state.adoptRemote(_audiobook);
    state.bookId = _audiobook.id;
    state.epIndex = 3;
    state.position = const Duration(minutes: 2, seconds: 7);
    // 关键前提：用户**没有**点暂停。
    state.playing = false;

    // 退后台的第一个状态（inactive → hidden → paused 会连着来）。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('pb.book'), _audiobook.id);
    expect(prefs.getInt('pb.ep'), 3);
    expect(prefs.getInt('pb.pos'), 127, reason: '最后不到 10 秒也要落盘');
    // 逐书断点同样写到了内存（书库行与 _openBookFromLibrary 读它）。
    final resume = state.resumeOf(_audiobook.id);
    expect(resume, isNotNull);
    expect(resume!.ep, 3);
    expect(resume.seconds, 127);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('还没开书（bookId 为空）时退后台不写盘：不能把真断点覆盖成空书', (tester) async {
    final state = await pumpShell(tester);
    expect(state.bookId, isEmpty);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('pb.book'), isNull);
    expect(prefs.containsKey('pb.bookResume.v1'), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
