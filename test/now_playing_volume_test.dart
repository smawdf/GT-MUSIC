import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/system_volume.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「单集专辑」= 音乐模式里的一首歌（与 now_playing_test 同一份 fixture）。
BookAudio song(String id, String title, String artist, String rid) => BookAudio(
  id: id,
  albumId: 1,
  title: title,
  artist: artist,
  total: 1,
  cover: '',
  palette: null,
  episodes: [Episode(index: 1, rid: rid, name: title, duration: 215)],
);

/// 内存版音量后端：不用碰 MethodChannel，读/写/推事件全都可断言。
class _FakeVolumeBackend implements SystemVolumeBackend {
  _FakeVolumeBackend({this.initial});

  /// 系统音量初值。null = 平台不可用（非 Android 的降级路径）。
  double? initial;

  /// write 是否成功。false 用来模拟「平台不认这条调用」→ 走 fallback。
  bool available = true;

  final List<double> writes = <double>[];
  final StreamController<double> changes = StreamController<double>.broadcast();

  @override
  Future<double?> read() async => initial;

  @override
  Future<bool> write(double volume) async {
    writes.add(volume);
    if (available) initial = volume;
    return available;
  }

  @override
  Stream<double> watch() => changes.stream;

  Future<void> close() => changes.close();
}

void main() {
  late AppState state;
  late PlayerService player;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    state = AppState();
    state.db['m1'] = song('m1', '晴天', '周杰伦', 'kw:1');
    state.setBook('m1');
    player = PlayerService(state);
  });

  /// 起一页播放页。默认 390×844（常规屏）；`size` / `textScale` 换矮屏与
  /// 200% 系统字号。`bridge` 为空时走页面自己建的那只（测试环境里会静默降级）。
  Future<void> pumpPage(
    WidgetTester tester, {
    SystemVolumeBridge? bridge,
    Size size = const Size(390, 844),
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: textScale == 1.0
            ? null
            : (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: NowPlaying(
            state: state,
            player: player,
            palette: CoverPalette.fallback,
            dark: true,
            onClose: () {},
            volumeBridge: bridge,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 320));
  }

  final slider = find.byKey(const ValueKey<String>('am-volume-slider'));

  /// 已播段的实际宽度 / 整条轨道宽 —— 用它断言 UI 上那条轨道画到了几分之几，
  /// 而不是去读私有 widget 的字段。
  ({double track, double played}) trackGeometry(WidgetTester tester) {
    final track = tester.getSize(slider).width;
    final played = tester
        .getSize(
          find.descendant(of: slider, matching: find.byType(FractionallySizedBox)),
        )
        .width;
    return (track: track, played: played);
  }

  testWidgets('音量条在传输键与动作栏之间：稳定 key + 左右喇叭图标', (tester) async {
    final backend = _FakeVolumeBackend(initial: 0.5);
    final bridge = SystemVolumeBridge(backend: backend);
    addTearDown(bridge.dispose);
    await pumpPage(tester, bridge: bridge);

    expect(slider, findsOneWidget);
    expect(find.byIcon(AppIcons.volumeDown), findsOneWidget);
    expect(find.byIcon(AppIcons.volumeUp), findsOneWidget);
    // 位置：在传输键（播放键）之下、底部动作栏（待播清单）之上。
    final y = tester.getCenter(slider).dy;
    expect(y, greaterThan(tester.getCenter(find.byIcon(AppIcons.more)).dy));
    expect(y, lessThan(tester.getCenter(find.byIcon(AppIcons.queue)).dy));
    // 轨道常态 7dp（与进度条同一档），按下才弹到 12。
    final track = tester.getSize(
      find.descendant(of: slider, matching: find.byType(Container)).first,
    );
    expect(track.height, closeTo(AmLayout.scrubHeightIdle, 0.1));
    // 外部初值（0.5）已经对齐到轨道上。
    final g = trackGeometry(tester);
    expect(g.played, closeTo(g.track * 0.5, 1.0));
  });

  testWidgets('水平拖动：音量跟手，并按比例下发到系统音量通道', (tester) async {
    final backend = _FakeVolumeBackend(initial: 1.0);
    final bridge = SystemVolumeBridge(backend: backend);
    addTearDown(bridge.dispose);
    await pumpPage(tester, bridge: bridge);

    final rect = tester.getRect(slider);
    // 从 80% 拖到 25%：起点在轨道右侧，终点在中左。
    await tester.dragFrom(
      Offset(rect.left + rect.width * 0.8, rect.center.dy),
      Offset(-rect.width * 0.55, 0),
    );
    await tester.pump();

    expect(bridge.volume, closeTo(0.25, 0.03));
    expect(backend.writes, isNotEmpty);
    // 松手时补发的最后一帧必须就是落点（节流不许把最后一格吞掉）。
    expect(backend.writes.last, closeTo(bridge.volume, 0.001));
    // UI 也跟着落到了同一个比例。
    final g = trackGeometry(tester);
    expect(g.played, closeTo(g.track * bridge.volume, 1.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('按下：弹簧变粗（7→12）+ 整行放大 1.05，松手弹回', (tester) async {
    final backend = _FakeVolumeBackend(initial: 0.6);
    final bridge = SystemVolumeBridge(backend: backend);
    addTearDown(bridge.dispose);
    await pumpPage(tester, bridge: bridge);

    double trackHeight() => tester
        .getSize(
          find.descendant(of: slider, matching: find.byType(Container)).first,
        )
        .height;
    // 离 key 最近的那个 Transform 就是整行的 1.05 缩放（再往外是整块控制区
    // 的 controlsScale，不能拿那一层来断言）。
    double rowScale() => tester
        .widget<Transform>(
          find.ancestor(of: slider, matching: find.byType(Transform)).first,
        )
        .transform
        .storage[0];

    expect(trackHeight(), closeTo(AmLayout.scrubHeightIdle, 0.1));
    expect(rowScale(), closeTo(1.0, 0.001));

    final g = await tester.startGesture(tester.getCenter(slider));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      trackHeight(),
      greaterThan(AmLayout.scrubHeightIdle + 1),
      reason: '按下要变粗（spring 到 12）',
    );
    expect(
      rowScale(),
      greaterThan(1.01),
      reason: '整行要按 1.05 放大',
    );

    await g.up();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump(const Duration(seconds: 1));
    expect(trackHeight(), closeTo(AmLayout.scrubHeightIdle, 0.5));
    expect(rowScale(), closeTo(1.0, 0.002));
    expect(tester.takeException(), isNull);
  });

  testWidgets('实体音量键的变化推回来：轨道跟着动，不用再点页面', (tester) async {
    final backend = _FakeVolumeBackend(initial: 1.0);
    final bridge = SystemVolumeBridge(backend: backend);
    addTearDown(bridge.dispose);
    await pumpPage(tester, bridge: bridge);
    expect(bridge.volume, 1.0);

    // 模拟 MainActivity 的 EventChannel 推送。
    backend.changes.add(0.35);
    await tester.pump();
    await tester.pump();

    expect(bridge.volume, closeTo(0.35, 0.0001));
    final g = trackGeometry(tester);
    expect(g.played, closeTo(g.track * 0.35, 1.0), reason: 'UI 音量条同步到 35%');
  });

  testWidgets('360×640 + 200% 系统字号：零 overflow', (tester) async {
    await pumpPage(
      tester,
      size: const Size(360, 640),
      textScale: 2.0,
    );
    // RenderFlex overflow 会以 FlutterError 的形式落到这里；有就是红。
    expect(tester.takeException(), isNull);
    expect(slider, findsOneWidget);
    expect(find.byIcon(AppIcons.volumeUp), findsOneWidget);
    // 音量条仍完整落在屏内（矮屏上是等比缩，不是被裁掉）。
    final rect = tester.getRect(slider);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(640));
    expect(rect.width, greaterThan(0));
  });

  testWidgets('点两侧喇叭：步进 0.1，并在 [0,1] 两端夹住', (tester) async {
    final backend = _FakeVolumeBackend(initial: 0.95);
    final bridge = SystemVolumeBridge(backend: backend);
    addTearDown(bridge.dispose);
    await pumpPage(tester, bridge: bridge);
    expect(bridge.volume, closeTo(0.95, 0.0001));

    await tester.tap(find.byKey(const ValueKey('am-volume-wave-arcs')));
    await tester.pump();
    expect(bridge.volume, 1.0, reason: '0.95 + 0.1 夹到 1.0');

    // 已经在顶：再点一次还是 1.0，不会溢出成 1.05。
    await tester.tap(find.byKey(const ValueKey('am-volume-wave-arcs')));
    await tester.pump();
    expect(bridge.volume, 1.0);

    await tester.tap(find.byIcon(AppIcons.volumeDown));
    await tester.pump();
    expect(bridge.volume, closeTo(0.9, 0.0001));

    // 减到 0：左喇叭换成「打叉」那一颗，再点仍然停在 0。
    bridge.setVolume(0.05, flush: true);
    await tester.pump();
    await tester.tap(find.byIcon(AppIcons.volumeDown));
    await tester.pump();
    expect(bridge.volume, 0.0);
    expect(find.byIcon(AppIcons.volumeOff), findsOneWidget);
    expect(find.byIcon(AppIcons.volumeDown), findsNothing);
    await tester.tap(find.byIcon(AppIcons.volumeOff));
    await tester.pump();
    expect(bridge.volume, 0.0);

    // 下发出去的值全部落在 0..1，且记录到了一次 0.0 与一次 1.0。
    expect(backend.writes.every((v) => v >= 0.0 && v <= 1.0), isTrue);
    expect(backend.writes, contains(0.0));
    expect(backend.writes, contains(1.0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有原生音量通道：静默降级到 player.setVolume，不抛异常', (tester) async {
    // 不注入桥 = 页面自己建一只 PlatformVolumeBackend。flutter test 里
    // MethodChannel / EventChannel 都不存在，必须静默降级。
    await pumpPage(tester);
    expect(tester.takeException(), isNull);

    final rect = tester.getRect(slider);
    await tester.dragFrom(
      Offset(rect.left + rect.width * 0.9, rect.center.dy),
      Offset(-rect.width * 0.65, 0),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    // 降级路径写的是应用自己的播放音量（AppState.volume）。
    expect(state.volume, closeTo(0.25, 0.05));
    expect(tester.takeException(), isNull);
  });
}
