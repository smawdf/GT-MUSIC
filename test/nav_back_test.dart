import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/play.dart';
import 'package:gt_listen/ui/search.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 系统返回键的归属。
///
/// Shell 里搜索页与播放页可能同时挂载（点开一本书时搜索页只是被盖住），
/// 而同一路由上每一个 PopScope 都会收到 onPopInvoked —— 两层各自处理就会
/// 一次返回关掉两页。所以 Shell 把返回键收到了自己身上，给这两页传
/// handleSystemBack: false；这两页单独使用时仍默认自己处理。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 发一次真实的系统返回事件（和实体返回键/返回手势同一条通道）。
  Future<void> pressSystemBack(WidgetTester tester) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
      (_) {},
    );
    await tester.pump();
  }

  testWidgets('搜索页默认自己处理返回键：一次返回关掉一页', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    var closed = 0;
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: SearchView(
            state: state,
            palette: CoverPalette.fallback,
            onOpenBook: (id) async {},
            onClose: () => closed++,
          ),
        ),
      ),
    );
    await tester.pump();

    await pressSystemBack(tester);
    expect(closed, 1);
  });

  testWidgets('handleSystemBack=false 时搜索页让出返回键（交给 Shell 收口）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    var closed = 0;
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: SearchView(
            state: state,
            palette: CoverPalette.fallback,
            onOpenBook: (id) async {},
            onClose: () => closed++,
            handleSystemBack: false,
          ),
        ),
      ),
    );
    await tester.pump();

    await pressSystemBack(tester);
    expect(closed, 0);
  });

  testWidgets('播放页 handleSystemBack=false 时同样不抢返回键', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    final player = PlayerService(state);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var closed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PlayView(
          state: state,
          player: player,
          palette: CoverPalette.fallback,
          onOpenEpisodes: () {},
          onClose: () => closed++,
          handleSystemBack: false,
        ),
      ),
    );
    await tester.pump();

    await pressSystemBack(tester);
    expect(closed, 0);
  });
}
