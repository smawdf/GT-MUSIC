import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/system_volume.dart';
import 'package:gt_listen/ui/am_chrome.dart';
import 'package:gt_listen/ui/am_transport.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/marquee_text.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:shared_preferences/shared_preferences.dart';

BookAudio _song(String id, String title, String artist, String rid) => BookAudio(
  id: id,
  albumId: 1,
  title: title,
  artist: artist,
  total: 1,
  cover: '',
  palette: null,
  episodes: [Episode(index: 1, rid: rid, name: title, duration: 215)],
);

class _MemoryVolumeBackend implements SystemVolumeBackend {
  _MemoryVolumeBackend(this.initial);

  double initial;
  final StreamController<double> _changes =
      StreamController<double>.broadcast();

  @override
  Future<double?> read() async => initial;

  @override
  Future<bool> write(double volume) async {
    initial = volume;
    return true;
  }

  @override
  Stream<double> watch() => _changes.stream;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  AppState freshState() {
    final state = AppState();
    state.db['m1'] = _song('m1', '晴天', '周杰伦', 'kw:1');
    state.setBook('m1');
    return state;
  }

  Future<void> pumpPage(
    WidgetTester tester, {
    required AppState state,
    bool dark = true,
    bool fullBleed = false,
    double topPadding = 0,
    SystemVolumeBridge? bridge,
  }) async {
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(
          tester.view,
        ).copyWith(padding: EdgeInsets.only(top: topPadding)),
        child: MaterialApp(
          theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
          home: Scaffold(
            body: NowPlaying(
              state: state,
              player: PlayerService(state),
              palette: CoverPalette.fallback,
              dark: dark,
              fullBleedCover: fullBleed,
              onClose: () {},
              volumeBridge: bridge,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 320));
  }

  group('AmTitleRow 像素打磨', () {
    void noop() {}

    testWidgets('歌名/歌手走 MarqueeText，歌手提亮，两颗键带圆盘背景', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: AmTitleRow(
              title: '晴天',
              artist: '周杰伦',
              dark: true,
              tracking: 0,
              liked: false,
              onLike: noop,
              onMore: noop,
            ),
          ),
        ),
      );

      // 两行文字内部都挂了 MarqueeText（不溢出时退化为普通 Text）。
      final marquees = tester.widgetList<MarqueeText>(find.byType(MarqueeText));
      expect(marquees.length, 2, reason: '歌名 + 歌手各一条跑马灯');
      final artistStyle = marquees.last.style;
      expect(artistStyle.color!.a, greaterThanOrEqualTo(0.55));

      // 星标 / 更多的 30dp 半透明圆盘：BoxShape.circle + 命中区不变。
      for (final label in <String>['收藏', '更多']) {
        final disc = find.byKey(ValueKey<String>('am-action-disc-$label'));
        expect(disc, findsOneWidget, reason: '$label 缺少玻璃圆盘');
        final container = tester.widget<Container>(disc);
        final decoration = container.decoration as BoxDecoration;
        expect(decoration.shape, BoxShape.circle);
        expect(tester.getSize(disc).width, AmLayout.actionDisc);
        expect(decoration.border!.top.width, 0.5);
      }
    });

    testWidgets('浅色模式歌手副标也提亮到 0.56', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AmTitleRow(
              title: '晴天',
              artist: '周杰伦',
              dark: false,
              tracking: 0,
              liked: false,
              onLike: noop,
            ),
          ),
        ),
      );
      final artist = tester.widgetList<MarqueeText>(find.byType(MarqueeText)).last;
      expect(artist.style.color!.a, closeTo(0.56, 0.001));
    });
  });

  testWidgets('全出血封面顶边穿透状态栏：topInset=44 时 dy==0', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await pumpPage(
      tester,
      state: freshState(),
      fullBleed: true,
      topPadding: 44,
    );

    final finder = find.byKey(const ValueKey<String>('am-full-bleed-artwork'));
    expect(finder, findsOneWidget);
    expect(tester.getTopLeft(finder).dy, 0.0);
    expect(tester.getTopLeft(finder).dx, 0.0);

    // 顶端暗纱：状态栏 + 抓手下方有一段深 → 透明的渐变。
    final scrim = find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).gradient is LinearGradient,
    );
    expect(scrim, findsWidgets);
  });

  testWidgets('歌词态/待播态出现对应选中胶囊', (tester) async {
    await pumpPage(tester, state: freshState());

    expect(find.byKey(const ValueKey<String>('am-bottom-pill-歌词')), findsNothing);
    await tester.tap(find.byIcon(AppIcons.lyrics));
    await tester.pumpAndSettle();
    final lyricsPill = find.byKey(const ValueKey<String>('am-bottom-pill-退出歌词'));
    expect(lyricsPill, findsOneWidget);
    final decoration =
        (tester.widget<Positioned>(lyricsPill).child as DecoratedBox)
            .decoration as BoxDecoration;
    expect(decoration.borderRadius, BorderRadius.circular(10));
    // Tier 1：高对比反色胶囊（深底白 0.88 / 浅底黑 0.86），不再是 0.22 的淡底。
    expect(decoration.color!.a, greaterThanOrEqualTo(0.85));

    await tester.tap(find.byIcon(AppIcons.queue));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('am-bottom-pill-待播清单')),
      findsOneWidget,
    );
  });

  testWidgets('音量喇叭贴外沿：左 Align.centerLeft、右 Align.centerRight', (
    tester,
  ) async {
    final backend = _MemoryVolumeBackend(0.5);
    final bridge = SystemVolumeBridge(backend: backend);
    addTearDown(bridge.dispose);
    await pumpPage(tester, state: freshState(), bridge: bridge);

    final speakers = find.byKey(const ValueKey<String>('am-volume-speaker-icon'));
    expect(speakers, findsNWidgets(2));
    final aligns = tester
        .widgetList<Align>(
          find.ancestor(
            of: speakers.first,
            matching: find.byType(Align),
          ),
        )
        .map((w) => w.alignment)
        .toList();
    expect(aligns.first, Alignment.centerLeft);

    final rightAligns = tester
        .widgetList<Align>(
          find.ancestor(
            of: speakers.at(1),
            matching: find.byType(Align),
          ),
        )
        .map((w) => w.alignment)
        .toList();
    expect(rightAligns.first, Alignment.centerRight);
  });

  testWidgets('AppleMusicTransportButton 按下有轻微缩放反馈', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: false),
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppleMusicTransportButton(
                semanticLabel: '测试播放键',
                onPressed: () => taps++,
                child: const SizedBox(width: 44, height: 44),
              ),
            ),
          ),
        ),
      ),
    );

    double scale() => tester
        .widget<Transform>(
          find.ancestor(
            of: find.byKey(const ValueKey<String>('transport-press-probe')),
            matching: find.byType(Transform),
          ),
        )
        .transform
        .storage[0];

    expect(scale(), closeTo(1.0, 0.001));
    final rect = tester.getRect(
      find.byKey(const ValueKey<String>('transport-press-probe')),
    );
    final gesture = await tester.startGesture(rect.center);
    // onTapDown 要等手势竞技场 100ms 判型，再让 40ms 的洗色动画走满。
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 60));
    expect(scale(), lessThan(1.0), reason: '按下要有 0.88 缩压');
    expect(scale(), greaterThan(0.87));

    await gesture.up();
    expect(taps, 1, reason: '抬手要真的触发一次点击');
    // 抬起回弹 300ms，让动画自己走完到静止帧。
    await tester.pumpAndSettle();
    expect(scale(), closeTo(1.0, 0.01));
  });
}
