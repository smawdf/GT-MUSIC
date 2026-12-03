import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/core/liquid_reveal_path.dart';
import 'package:gt_listen/core/liquid_sound_backend.dart';
import 'package:gt_listen/core/liquid_sound_synth.dart';
import 'package:gt_listen/core/liquid_theme_audio.dart';
import 'package:gt_listen/core/liquid_theme_reveal.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/ui/appearance.dart';
import 'package:gt_listen/ui/liquid_reveal_preview.dart';

/// 可观测的测试音频后端：记录解锁、各阶段播放、流更新与停止调用。
class _SpyAudioBackend implements LiquidAudioBackend {
  _SpyAudioBackend({this.failOnCalls = false});

  final bool failOnCalls;
  int unlockCalls = 0;
  int startFlowCalls = 0;
  int updateFlowCalls = 0;
  int stopFlowCalls = 0;
  int stopAllCalls = 0;
  int disposeCalls = 0;
  bool flowRunning = false;
  final List<(LiquidSoundStage, LiquidRevealDirection, double)> oneShots =
      <(LiquidSoundStage, LiquidRevealDirection, double)>[];
  final List<(LiquidRevealDirection, double)> flowStarts =
      <(LiquidRevealDirection, double)>[];

  @override
  Future<bool> unlock() async {
    unlockCalls++;
    if (failOnCalls) throw StateError('audio hardware unavailable');
    return true;
  }

  @override
  Future<void> playOneShot(
    LiquidSoundStage stage,
    LiquidRevealDirection direction,
    double volume,
  ) async {
    if (failOnCalls) throw StateError('play failed');
    oneShots.add((stage, direction, volume));
  }

  @override
  Future<void> startFlow(
    LiquidRevealDirection direction,
    double volume,
  ) async {
    if (failOnCalls) throw StateError('flow failed');
    startFlowCalls++;
    flowRunning = true;
    flowStarts.add((direction, volume));
  }

  @override
  void updateFlow(double waveLevel, double volume) {
    if (failOnCalls) throw StateError('update failed');
    updateFlowCalls++;
  }

  @override
  Future<void> stopFlow({bool fadeOut = true}) async {
    stopFlowCalls++;
    flowRunning = false;
  }

  @override
  Future<void> stopAll() async {
    stopAllCalls++;
    flowRunning = false;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    flowRunning = false;
  }
}

/// 搭建受控 LiquidThemeReveal 测试宿主（含固定顶栏、滚动卡片、表单、筛选与矢量图）。
class _HarnessApp extends StatefulWidget {
  const _HarnessApp({
    required this.themeController,
    required this.revealController,
    required this.skinController,
    this.disableAnimations = false,
    this.onChildBuild,
    this.boundaryKey,
  });

  final ThemeController themeController;
  final LiquidThemeRevealController revealController;
  final SkinController skinController;
  final bool disableAnimations;
  final VoidCallback? onChildBuild;
  final GlobalKey? boundaryKey;

  @override
  State<_HarnessApp> createState() => _HarnessAppState();
}

class _HarnessAppState extends State<_HarnessApp> {
  @override
  Widget build(BuildContext context) {
    return SkinScope(
      controller: widget.skinController,
      child: LiquidThemeRevealScope(
        controller: widget.revealController,
        child: ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[
            widget.themeController,
            widget.revealController,
          ]),
          builder: (BuildContext context, _) {
            final bool animating = widget.revealController.isAnimating;
            final ThemeMode effectiveMode = widget.revealController
                .effectiveThemeMode(widget.themeController.themeMode);
            return MediaQuery(
              data: MediaQueryData(
                size: MediaQuery.maybeSizeOf(context) ?? const Size(390, 844),
                devicePixelRatio: 1.0,
                disableAnimations: widget.disableAnimations,
              ),
              child: MaterialApp(
                themeMode: effectiveMode,
                themeAnimationDuration: animating
                    ? Duration.zero
                    : kThemeAnimationDuration,
                theme: ThemeData.light(),
                darkTheme: ThemeData.dark(),
                builder: (BuildContext context, Widget? child) {
                  Widget content = LiquidThemeReveal(
                    controller: widget.revealController,
                    child: child ?? const SizedBox.shrink(),
                  );
                  if (widget.boundaryKey != null) {
                    content = RepaintBoundary(
                      key: widget.boundaryKey,
                      child: content,
                    );
                  }
                  return content;
                },
                home: _BuildCounterProxy(
                  onBuild: widget.onChildBuild,
                  child: LiquidRevealPreviewPage(
                    themeController: widget.themeController,
                    skin: widget.skinController,
                    revealController: widget.revealController,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _BuildCounterProxy extends StatelessWidget {
  const _BuildCounterProxy({required this.child, this.onBuild});

  final Widget child;
  final VoidCallback? onBuild;

  @override
  Widget build(BuildContext context) {
    onBuild?.call();
    return child;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('LiquidRevealGeometry 物理轮廓与阶段', () {
    test('按顺序经历 pouring -> impact -> rising -> settling，并覆盖全屏', () {
      const Size phone = Size(390, 844);
      const Offset topButton = Offset(310, 96);

      final LiquidRevealFrame fPour = LiquidRevealGeometry.evaluateFrame(
        viewportSize: phone,
        origin: topButton,
        progress: 0.10,
        direction: LiquidRevealDirection.toDark,
      );
      expect(fPour.phase, LiquidRevealPhase.pouring);
      expect(fPour.streamTipY, greaterThan(topButton.dy));
      expect(fPour.streamTipY, lessThan(phone.height));

      final Path pourPath = LiquidRevealGeometry.buildPath(fPour);
      // 液柱正下方应被覆盖，而远离液柱的左上/左下角尚未被覆盖（非圆形扩散或整屏渐隐）。
      expect(
        pourPath.contains(Offset(topButton.dx, topButton.dy + 12)),
        isTrue,
      );
      expect(pourPath.contains(const Offset(24, 24)), isFalse);
      expect(pourPath.contains(const Offset(24, 820)), isFalse);

      final LiquidRevealFrame fImpact = LiquidRevealGeometry.evaluateFrame(
        viewportSize: phone,
        origin: topButton,
        progress: fPour.impactT + 0.02,
        direction: LiquidRevealDirection.toDark,
      );
      expect(fImpact.phase, LiquidRevealPhase.impact);
      expect(fImpact.splashIntensity, greaterThan(0.1));
      final Path impactPath = LiquidRevealGeometry.buildPath(fImpact);
      expect(
        impactPath.contains(Offset(topButton.dx, phone.height - 6)),
        isTrue,
      );

      final LiquidRevealFrame fRise = LiquidRevealGeometry.evaluateFrame(
        viewportSize: phone,
        origin: topButton,
        progress: 0.58,
        direction: LiquidRevealDirection.toDark,
      );
      expect(fRise.phase, LiquidRevealPhase.rising);
      final Path risePath = LiquidRevealGeometry.buildPath(fRise);
      // 底部应已稳定覆盖，顶部角仍保持原主题，且波面左右高度有起伏而非笔直水平线。
      expect(risePath.contains(const Offset(40, 800)), isTrue);
      expect(risePath.contains(const Offset(350, 800)), isTrue);
      expect(risePath.contains(const Offset(20, 20)), isFalse);
      final double yLeft = LiquidRevealGeometry.waveSurfaceYAt(fRise, 40, 1.0);
      final double yMid = LiquidRevealGeometry.waveSurfaceYAt(fRise, 195, 1.0);
      final double yRight = LiquidRevealGeometry.waveSurfaceYAt(
        fRise,
        350,
        1.0,
      );
      expect(
        (yLeft - yMid).abs() + (yMid - yRight).abs(),
        greaterThan(3.0),
        reason: '波浪液面应有明显连续起伏',
      );
      // 液柱与波浪交汇处按 CW + nonZero 应无自交空洞。
      expect(
        risePath.contains(Offset(topButton.dx, fRise.meanWaveY + 24)),
        isTrue,
      );

      final LiquidRevealFrame fSettle = LiquidRevealGeometry.evaluateFrame(
        viewportSize: phone,
        origin: topButton,
        progress: 0.96,
        direction: LiquidRevealDirection.toDark,
      );
      expect(fSettle.phase, LiquidRevealPhase.settling);

      final LiquidRevealFrame fDone = LiquidRevealGeometry.evaluateFrame(
        viewportSize: phone,
        origin: topButton,
        progress: 1.0,
        direction: LiquidRevealDirection.toDark,
      );
      final Path donePath = LiquidRevealGeometry.buildPath(fDone);
      for (final Offset pt in const <Offset>[
        Offset(1, 1),
        Offset(389, 1),
        Offset(1, 843),
        Offset(389, 843),
        Offset(195, 422),
      ]) {
        expect(donePath.contains(pt), isTrue, reason: '终态应完全覆盖 $pt');
      }
    });

    test('不同视口（手机/平板/桌面）和按钮高度动态适配触底时间与范围', () {
      final LiquidRevealFrame topBtn = LiquidRevealGeometry.evaluateFrame(
        viewportSize: const Size(390, 844),
        origin: const Offset(200, 80),
        progress: 0.10,
        direction: LiquidRevealDirection.toLight,
      );
      final LiquidRevealFrame lowBtn = LiquidRevealGeometry.evaluateFrame(
        viewportSize: const Size(390, 844),
        origin: const Offset(200, 720),
        progress: 0.10,
        direction: LiquidRevealDirection.toLight,
      );
      expect(
        topBtn.impactT,
        greaterThan(lowBtn.impactT),
        reason: '靠上按钮下落距离更长，触底时间应晚于靠下按钮',
      );

      for (final Size viewport in const <Size>[
        Size(320, 568),
        Size(390, 844),
        Size(768, 1024),
        Size(1440, 900),
      ]) {
        final LiquidRevealFrame done = LiquidRevealGeometry.evaluateFrame(
          viewportSize: viewport,
          origin: Offset(viewport.width * 0.8, 72),
          progress: 1.0,
          direction: LiquidRevealDirection.toLight,
        );
        final Path p = LiquidRevealGeometry.buildPath(done);
        expect(
          p.contains(Offset(viewport.width - 2, viewport.height - 2)),
          isTrue,
        );
        expect(p.contains(const Offset(2, 2)), isTrue);
      }
    });
  });

  group('LiquidSoundSynth 本地程序化音效合成', () {
    test('各阶段合成有效 PCM 与 WAV，峰值克制且深→浅音色更清亮', () {
      for (final LiquidSoundStage stage in LiquidSoundStage.values) {
        final Int16List darkPcm = LiquidSoundSynth.pcmFor(
          stage,
          LiquidRevealDirection.toDark,
        );
        final Int16List lightPcm = LiquidSoundSynth.pcmFor(
          stage,
          LiquidRevealDirection.toLight,
        );
        expect(darkPcm.length, greaterThan(1500), reason: stage.name);
        expect(lightPcm.length, greaterThan(1500), reason: stage.name);

        final double peakDark = LiquidSoundSynth.peakAmplitude(darkPcm);
        final double peakLight = LiquidSoundSynth.peakAmplitude(lightPcm);
        expect(peakDark, greaterThan(0.05), reason: '${stage.name} dark 有声音');
        expect(peakDark, lessThanOrEqualTo(0.70), reason: '${stage.name} 不削波');
        expect(peakLight, greaterThan(0.05), reason: '${stage.name} light 有声音');
        expect(peakLight, lessThanOrEqualTo(0.70), reason: '${stage.name} 不削波');

        // 浅→深偏低沉，深→浅偏清亮：通过过零频率验证频谱重心差异。
        final double hzDark = LiquidSoundSynth.estimateZeroCrossingHz(darkPcm);
        final double hzLight = LiquidSoundSynth.estimateZeroCrossingHz(
          lightPcm,
        );
        expect(
          hzLight,
          greaterThan(hzDark),
          reason: '${stage.name}: 深→浅 ($hzLight Hz) 应比 浅→深 ($hzDark Hz) 更清亮',
        );

        // WAV 头校验
        final Uint8List wav = LiquidSoundSynth.wavFor(
          stage,
          LiquidRevealDirection.toDark,
        );
        expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
        expect(wav.length, 44 + darkPcm.length * 2);
      }
    });
  });

  group('LiquidThemeAudioController 同步阶段与中断清理', () {
    test('默认关闭不发声；开启后严格随帧阶段触发且同阶段不重复', () async {
      final _SpyAudioBackend spy = _SpyAudioBackend();
      final LiquidThemeAudioController audio = LiquidThemeAudioController(
        backend: spy,
      );
      expect(audio.enabled, isFalse);

      // 默认关闭时即使走完整帧流也不解锁、不播放。
      audio.onSessionStart(LiquidRevealDirection.toDark);
      for (final double p in const <double>[0.05, 0.28, 0.55, 0.95]) {
        audio.onFrame(
          LiquidRevealGeometry.evaluateFrame(
            viewportSize: const Size(390, 844),
            origin: const Offset(200, 100),
            progress: p,
            direction: LiquidRevealDirection.toDark,
          ),
        );
      }
      audio.onCompleted(LiquidRevealDirection.toDark);
      expect(spy.unlockCalls, 0);
      expect(spy.oneShots, isEmpty);
      expect(spy.startFlowCalls, 0);

      // 开启后由真实阶段驱动：pour -> splash -> flow (含实时调节) -> stopFlow + settle。
      audio.configure(enabled: true, volume: 0.7);
      audio.onSessionStart(LiquidRevealDirection.toDark);
      for (final double p in const <double>[
        0.04,
        0.10,
        0.18,
        0.26,
        0.30,
        0.42,
        0.60,
        0.82,
        0.95,
      ]) {
        audio.onFrame(
          LiquidRevealGeometry.evaluateFrame(
            viewportSize: const Size(390, 844),
            origin: const Offset(200, 100),
            progress: p,
            direction: LiquidRevealDirection.toDark,
          ),
        );
      }
      audio.onCompleted(LiquidRevealDirection.toDark);
      await Future<void>.delayed(Duration.zero);

      expect(spy.unlockCalls, 1);
      expect(
        spy.oneShots.map((e) => e.$1).toList(),
        <LiquidSoundStage>[
          LiquidSoundStage.pour,
          LiquidSoundStage.splash,
          LiquidSoundStage.settle,
        ],
      );
      expect(spy.startFlowCalls, 1);
      expect(spy.updateFlowCalls, greaterThanOrEqualTo(2));
      expect(spy.flowRunning, isFalse);
    });

    test('动画中断停止流水且不误播完成声；静音/音量归零及时停声', () async {
      final _SpyAudioBackend spy = _SpyAudioBackend();
      final LiquidThemeAudioController audio = LiquidThemeAudioController(
        backend: spy,
        enabled: true,
        volume: 0.6,
      );

      audio.onSessionStart(LiquidRevealDirection.toLight);
      for (final double p in const <double>[0.06, 0.28, 0.48]) {
        audio.onFrame(
          LiquidRevealGeometry.evaluateFrame(
            viewportSize: const Size(390, 844),
            origin: const Offset(200, 100),
            progress: p,
            direction: LiquidRevealDirection.toLight,
          ),
        );
      }
      expect(spy.flowRunning, isTrue);

      // 中断：必须停流，绝不播 settle！
      audio.onInterrupted();
      await Future<void>.delayed(Duration.zero);
      expect(spy.flowRunning, isFalse);
      expect(
        spy.oneShots.where((e) => e.$1 == LiquidSoundStage.settle),
        isEmpty,
      );

      // 新一轮运行中将音量归零：立刻停止流水并清理连接。
      audio.onSessionStart(LiquidRevealDirection.toDark);
      audio.onFrame(
        LiquidRevealGeometry.evaluateFrame(
          viewportSize: const Size(390, 844),
          origin: const Offset(200, 100),
          progress: 0.50,
          direction: LiquidRevealDirection.toDark,
        ),
      );
      expect(spy.flowRunning, isTrue);
      audio.configure(volume: 0.0);
      expect(spy.flowRunning, isFalse);
      expect(spy.stopAllCalls, greaterThanOrEqualTo(3));
    });

    test('减少动态效果模式跳过长流水，仅保留简短反馈；音频异常不抛错', () async {
      final _SpyAudioBackend spy = _SpyAudioBackend();
      final LiquidThemeAudioController audio = LiquidThemeAudioController(
        backend: spy,
        enabled: true,
        volume: 0.5,
      );

      audio.onReducedMotionSwitch(LiquidRevealDirection.toDark);
      await Future<void>.delayed(Duration.zero);
      expect(spy.startFlowCalls, 0);
      expect(spy.oneShots.map((e) => e.$1), <LiquidSoundStage>[
        LiquidSoundStage.reducedTick,
      ]);

      // 音频后端抛异常时静默容错。
      final _SpyAudioBackend broken = _SpyAudioBackend(failOnCalls: true);
      final LiquidThemeAudioController resilient = LiquidThemeAudioController(
        backend: broken,
        enabled: true,
        volume: 0.8,
      );
      resilient.onSessionStart(LiquidRevealDirection.toLight);
      resilient.onFrame(
        LiquidRevealGeometry.evaluateFrame(
          viewportSize: const Size(390, 844),
          origin: const Offset(100, 80),
          progress: 0.5,
          direction: LiquidRevealDirection.toLight,
        ),
      );
      resilient.onCompleted(LiquidRevealDirection.toLight);
      await resilient.previewSample(LiquidRevealDirection.toLight);
      await resilient.dispose();
      expect(broken.disposeCalls, 1);
    });
  });

  group('持久化记忆与备份恢复', () {
    test('音效开关与音量记忆到 SharedPreferences 并受 SettingsBackup 保护', () async {
      final SkinController skin = SkinController();
      expect(skin.liquidSound, isFalse);
      expect(
        skin.liquidSoundVolume,
        closeTo(SkinController.defaultLiquidSoundVolume, 1e-6),
      );

      await skin.setLiquidSound(true);
      await skin.setLiquidSoundVolume(0.45);

      final SkinController reloaded = await SkinController.load();
      expect(reloaded.liquidSound, isTrue);
      expect(reloaded.liquidSoundVolume, closeTo(0.45, 1e-6));

      const SettingsBackup backup = SettingsBackup();
      final String exported = await backup.exportJson();
      final Map<String, Object?> decoded = Map<String, Object?>.from(
        jsonDecode(exported) as Map,
      );
      final Map<String, Object?> prefs = Map<String, Object?>.from(
        decoded['prefs']! as Map,
      );
      expect(prefs['skin.liquid_sound'], isTrue);
      expect(prefs['skin.liquid_sound_volume'], closeTo(0.45, 1e-6));

      await reloaded.reset();
      expect(reloaded.liquidSound, isFalse);

      final SettingsRestore restored = await backup.applyJson(exported);
      expect(restored.ok, isTrue);
      await reloaded.reload();
      expect(reloaded.liquidSound, isTrue);
      expect(reloaded.liquidSoundVolume, closeTo(0.45, 1e-6));
    });
  });

  group('LiquidThemeReveal 端到端交互、对齐、性能与边界验证', () {
    testWidgets('浅↔深切换零逐帧组件重建，表单文本与筛选条件完整保留，两层像素同帧并存', (
      WidgetTester tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(390, 844);

      final ThemeController theme = ThemeController(
        initialMode: ThemeMode.light,
      );
      final SkinController skin = SkinController(
        liquidSound: true,
        liquidSoundVolume: 0.6,
      );
      final _SpyAudioBackend spy = _SpyAudioBackend();
      final LiquidThemeAudioController audio = LiquidThemeAudioController(
        backend: spy,
        enabled: true,
        volume: 0.6,
      );
      final LiquidThemeRevealController reveal = LiquidThemeRevealController(
        duration: const Duration(milliseconds: 1000),
        audioAdapter: audio,
        onCommitThemeMode: theme.setThemeMode,
      );
      final GlobalKey boundaryKey = GlobalKey();
      int childBuilds = 0;

      await tester.pumpWidget(
        _HarnessApp(
          themeController: theme,
          revealController: reveal,
          skinController: skin,
          boundaryKey: boundaryKey,
          onChildBuild: () => childBuilds++,
        ),
      );
      await tester.pumpAndSettle();

      // 输入自定义表单文本、切换筛选条件并向下滚动 220dp（测试滚动后 sticky 顶栏对齐）。
      await tester.enterText(find.byType(TextField), '保留这段输入-42');
      await tester.tap(find.text('涟漪'));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -220),
      );
      await tester.pumpAndSettle();

      final ScrollableState scrollState = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      final double scrollBefore = scrollState.position.pixels;
      expect(scrollBefore, greaterThan(100));

      // 点击固定顶栏按钮触发 浅→深 液体切换。
      await tester.tap(find.text('深色'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(reveal.isAnimating, isTrue);

      // 底层临时快照必须屏蔽无障碍与焦点；表单与筛选绝不重复出现。
      expect(find.byType(RawImage), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('保留这段输入-42'), findsOneWidget);

      // 单一 Ticker 推进中段多帧：组件树不得每帧重建！
      final int buildsAtStart = childBuilds;
      final String captureDir =
          Platform.environment['CAPTURE_LIQUID_FRAMES'] ?? '';
      Future<void> maybeSaveFrame(String name) async {
        if (captureDir.isEmpty) return;
        final RenderRepaintBoundary b =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync<void>(() async {
          final ui.Image img = await b.toImage(pixelRatio: 1.0);
          final ByteData? png = await img.toByteData(
            format: ui.ImageByteFormat.png,
          );
          img.dispose();
          if (png != null) {
            await Directory(captureDir).create(recursive: true);
            await File(
              '$captureDir/$name.png',
            ).writeAsBytes(png.buffer.asUint8List());
          }
        });
      }

      await tester.pump(const Duration(milliseconds: 90));
      await maybeSaveFrame('01_pouring');
      await tester.pump(const Duration(milliseconds: 145));
      await maybeSaveFrame('02_impact_splash');
      await tester.pump(const Duration(milliseconds: 65));
      await maybeSaveFrame('02b_splash_peak');
      await tester.pump(const Duration(milliseconds: 180));
      await maybeSaveFrame('03_rising_wave');
      expect(
        childBuilds,
        buildsAtStart,
        reason: '动画中每帧仅更新裁剪路径，不应逐帧重渲染组件树',
      );

      // 像素核验：中段画面应同时存在原浅色像素（顶部未覆盖）与新深色像素（底部液面内）。
      final RenderRepaintBoundary ro =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final ByteData? rgba = await tester.runAsync<ByteData?>(() async {
        final ui.Image img = await ro.toImage();
        final ByteData? data = await img.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        img.dispose();
        return data;
      });
      expect(rgba, isNotNull);
      int lumaAt(int x, int y) {
        final int offset = (y * 390 + x) * 4;
        return (rgba!.getUint8(offset) +
                rgba.getUint8(offset + 1) +
                rgba.getUint8(offset + 2)) ~/
            3;
      }

      // 左上角背景区域（仍属浅色原主题）与底缘液面内区域（已切深色新主题）亮度差应显著。
      final int topLeftLuma = lumaAt(12, 12);
      final int bottomMidLuma = lumaAt(195, 830);
      expect(topLeftLuma, greaterThan(200), reason: '未覆盖区保持浅色原主题');
      expect(bottomMidLuma, lessThan(40), reason: '液体覆盖区已切为深色新主题');

      // 跑完剩余动画：提交深色并移除临时快照层。
      await tester.pumpAndSettle();
      expect(reveal.isAnimating, isFalse);
      expect(theme.themeMode, ThemeMode.dark);
      expect(find.byType(RawImage), findsNothing);
      expect(find.text('保留这段输入-42'), findsOneWidget);
      expect(
        scrollState.position.pixels,
        closeTo(scrollBefore, 1.0),
        reason: '滚动位置在切换后准确保持',
      );
      expect(
        spy.oneShots.map((e) => e.$1).toList(),
        containsAllInOrder(<LiquidSoundStage>[
          LiquidSoundStage.pour,
          LiquidSoundStage.splash,
          LiquidSoundStage.settle,
        ]),
      );

      // 反向 深→浅 再走完整一轮。
      await tester.tap(find.text('浅色'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 520));
      await maybeSaveFrame('04_dark_to_light_wave');
      expect(reveal.isAnimating, isTrue);
      await tester.pumpAndSettle();
      expect(theme.themeMode, ThemeMode.light);
      expect(find.byType(RawImage), findsNothing);
      expect(find.text('保留这段输入-42'), findsOneWidget);

      await audio.dispose();
      reveal.dispose();
      skin.dispose();
      theme.dispose();
    });

    testWidgets('桌面宽屏、重复点击打断、窗口变化、切后台与卸载清理均保持一致', (
      WidgetTester tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);

      final ThemeController theme = ThemeController(
        initialMode: ThemeMode.light,
      );
      final SkinController skin = SkinController(liquidSound: true);
      final _SpyAudioBackend spy = _SpyAudioBackend();
      final LiquidThemeAudioController audio = LiquidThemeAudioController(
        backend: spy,
        enabled: true,
        volume: 0.7,
      );
      final LiquidThemeRevealController reveal = LiquidThemeRevealController(
        duration: const Duration(milliseconds: 1000),
        audioAdapter: audio,
        onCommitThemeMode: theme.setThemeMode,
      );

      await tester.pumpWidget(
        _HarnessApp(
          themeController: theme,
          revealController: reveal,
          skinController: skin,
        ),
      );
      await tester.pumpAndSettle();

      // 1. 重复点击：中段打断 浅→深，反向切回 深→浅，不误播前一次 settle 且不叠加声音。
      await tester.tap(find.text('深色'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(reveal.isAnimating, isTrue);
      expect(
        spy.oneShots.where((e) => e.$1 == LiquidSoundStage.settle),
        isEmpty,
      );

      // 揭示层此时文字已是「浅色」，再次点击立刻反向打断。
      await tester.tap(find.text('浅色'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(reveal.isAnimating, isTrue);
      expect(
        spy.oneShots.where((e) => e.$1 == LiquidSoundStage.settle),
        isEmpty,
      );
      await tester.pumpAndSettle();
      expect(theme.themeMode, ThemeMode.light);

      // 2. 窗口尺寸变化中断：立即清理临时层、停流且不误播 settle，并提交目标主题。
      final int settlesBeforeResize = spy.oneShots
          .where((e) => e.$1 == LiquidSoundStage.settle)
          .length;
      await tester.tap(find.text('深色'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 360));
      expect(reveal.isAnimating, isTrue);

      tester.view.physicalSize = const Size(800, 600);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(reveal.isAnimating, isFalse);
      expect(find.byType(RawImage), findsNothing);
      expect(theme.themeMode, ThemeMode.dark);
      expect(spy.flowRunning, isFalse);
      expect(
        spy.oneShots.where((e) => e.$1 == LiquidSoundStage.settle).length,
        settlesBeforeResize,
      );

      // 3. 页面进入后台中断：按 Flutter 合法生命周期序列转入后台，立即停流并提交。
      await tester.tap(find.text('浅色'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 360));
      expect(reveal.isAnimating, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(reveal.isAnimating, isFalse);
      expect(theme.themeMode, ThemeMode.light);
      expect(spy.flowRunning, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      // 4. 动画途中组件卸载：干净清理，不留定时器或未释放流。
      await tester.tap(find.text('深色'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(spy.flowRunning, isFalse);

      await audio.dispose();
      reveal.dispose();
      skin.dispose();
      theme.dispose();
    });

    testWidgets('减少动态效果、不支持裁剪与音频异常时均正常完成切换', (WidgetTester tester) async {
      final ThemeController theme = ThemeController(
        initialMode: ThemeMode.light,
      );
      final SkinController skin = SkinController(liquidSound: true);
      final _SpyAudioBackend spy = _SpyAudioBackend();
      final LiquidThemeAudioController audio = LiquidThemeAudioController(
        backend: spy,
        enabled: true,
        volume: 0.7,
      );
      final LiquidThemeRevealController reveal = LiquidThemeRevealController(
        audioAdapter: audio,
        onCommitThemeMode: theme.setThemeMode,
      );

      // A. 减少动态效果：直接切换主题，不挂快照、不播长流水，仅播简短反馈。
      await tester.pumpWidget(
        _HarnessApp(
          themeController: theme,
          revealController: reveal,
          skinController: skin,
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();
      expect(reveal.isAnimating, isFalse);
      expect(theme.themeMode, ThemeMode.dark);
      expect(spy.startFlowCalls, 0);
      expect(spy.oneShots.map((e) => e.$1), <LiquidSoundStage>[
        LiquidSoundStage.reducedTick,
      ]);

      // B. 不支持裁剪：直接切换主题。
      final LiquidThemeRevealController noClipReveal =
          LiquidThemeRevealController(
            isClippingSupported: () => false,
            onCommitThemeMode: theme.setThemeMode,
          );
      await tester.pumpWidget(
        _HarnessApp(
          themeController: theme,
          revealController: noClipReveal,
          skinController: skin,
          disableAnimations: false,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('浅色'));
      await tester.pumpAndSettle();
      expect(noClipReveal.isAnimating, isFalse);
      expect(theme.themeMode, ThemeMode.light);

      // C. 音频完全故障：液体动画与主题提交照常完成。
      final LiquidThemeAudioController brokenAudio = LiquidThemeAudioController(
        backend: _SpyAudioBackend(failOnCalls: true),
        enabled: true,
        volume: 0.8,
      );
      final LiquidThemeRevealController resilientReveal =
          LiquidThemeRevealController(
            duration: const Duration(milliseconds: 500),
            audioAdapter: brokenAudio,
            onCommitThemeMode: theme.setThemeMode,
          );
      await tester.pumpWidget(
        _HarnessApp(
          themeController: theme,
          revealController: resilientReveal,
          skinController: skin,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();
      expect(theme.themeMode, ThemeMode.dark);
      expect(tester.takeException(), isNull);

      await audio.dispose();
      await brokenAudio.dispose();
      reveal.dispose();
      noClipReveal.dispose();
      resilientReveal.dispose();
      skin.dispose();
      theme.dispose();
    });

    testWidgets('外观页接入完整：音效默认关闭、可开关调节音量并可打开预览页', (WidgetTester tester) async {
      final ThemeController theme = ThemeController(
        initialMode: ThemeMode.light,
      );
      final SkinController skin = SkinController();
      await tester.pumpWidget(
        SkinScope(
          controller: skin,
          child: MaterialApp(
            home: AppearancePage(themeController: theme, skin: skin),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(skin.liquidSound, isFalse);
      // 滚到「细节与切换动效」那一段再点，而不是按固定像素硬拖 ——
      // 版块顺序调过之后，写死的位移会把目标要么拖过头、要么停在顶栏底下。
      final Finder scrollable = find.byType(Scrollable).first;
      final Finder soundRow = find.text('切屏水波纹音效');
      await tester.scrollUntilVisible(soundRow, 200, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(soundRow, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(soundRow), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(soundRow);
      await tester.pumpAndSettle();
      expect(skin.liquidSound, isTrue);

      final Finder previewRow = find.text('体验切换效果');
      await tester.scrollUntilVisible(previewRow, 200, scrollable: scrollable);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
        tester.element(previewRow),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(previewRow);
      await tester.pumpAndSettle();
      expect(find.byType(LiquidRevealPreviewPage), findsOneWidget);

      skin.dispose();
      theme.dispose();
    });
  });
}
