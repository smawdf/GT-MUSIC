import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/main.dart';
import 'package:gt_listen/ui/home.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:gt_listen/ui/music_search_view.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'set.lxSeedVersion': 999});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (call) async => call.method == 'setActive' ? true : null,
        );
  });

  Future<void> pumpShell(WidgetTester tester) async {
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
  }

  testWidgets('normal Shell opening search retains the input autofocus', (
    tester,
  ) async {
    await pumpShell(tester);
    tester.testTextInput.log.clear();
    tester.widget<MeiloDock>(find.byType(MeiloDock)).onSearch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final field = tester.widget<EditableText>(
      find.descendant(
        of: find.byType(MusicSearchView),
        matching: find.byType(EditableText),
      ),
    );
    expect(field.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(
      tester.testTextInput.log.where((call) => call.method == 'TextInput.hide'),
      isEmpty,
      reason: 'Opening search must never queue an IME hide after autofocus',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'home is stable on progress ticks and refreshes on structural changes',
    (tester) async {
      await pumpShell(tester);
      final home = tester.widget<HomeView>(find.byType(HomeView));
      final state = home.state;
      state.duration = const Duration(minutes: 4);
      for (var i = 1; i <= 4; i++) {
        state.markProgress(Duration(seconds: i), state.duration);
        await tester.pump();
        expect(tester.widget<HomeView>(find.byType(HomeView)), same(home));
      }
      state.notifyStateChanged();
      await tester.pump();
      expect(tester.widget<HomeView>(find.byType(HomeView)), isNot(same(home)));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
