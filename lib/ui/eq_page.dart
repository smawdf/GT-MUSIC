import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../audio_eq.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/skin_controller.dart';
import '../state.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'toast.dart';

/// 每支预设的一句人话解释。
///
/// 预设名（「低音增强」/「深夜」）只说了它偏向哪一头，用户真正想知道的是
/// 「打开之后我会听到什么」—— 一句副标就能省掉一次盲选。键与
/// [EqPreset.id] 一一对应，漏写的会回落成频段摘要（见 [_presetBlurb]）。
const Map<String, String> _kPresetBlurbs = <String, String>{
  'off': '原音直出，不做频响修饰',
  'acoustic': '温和自然原声还原',
  'bassBoost': '增强低频下潜与鼓点力量',
  'bassReduce': '削减低频轰鸣，留出中频空间',
  'classical': '宽阔动态与弦乐层次',
  'dance': '强化节拍与律动推进',
  'electronic': '强劲低频与清脆高频',
  'hipHop': '厚实低频突出说唱人声',
  'jazz': '柔化高频，突出器乐质感',
  'lateNight': '收紧动态适合夜间轻听',
  'pop': '均衡饱满适合流行曲',
  'rnb': '圆润低频与顺滑人声',
  'rock': '厚实吉他与立体声场',
  'vocalBoost': '突出中频人声与清晰度',
  'custom': '已手动微调 5 段频响',
};

/// Apple Music 风格均衡器页：主开关 + 一条实时频响曲线 + 5 段滑杆 + 预设列表。
///
/// 本页作为设置栈的二级页嵌入（与自建库 / 音源链路同层），自身**不建滚动容器** ——
/// 外层 SettingsView 的 CustomScrollView 负责滚动，嵌套 CustomScrollView 会拿到
/// 无界高度直接崩。只改 [AppState]（它负责持久化），原生下发由 [PlayerService]
/// 监听 state 统一完成，所以这里不需要播放器实例，也不发任何 MethodChannel。
class EqPage extends StatefulWidget {
  const EqPage({super.key, required this.state});

  final AppState state;

  @override
  State<EqPage> createState() => _EqPageState();
}

class _EqPageState extends State<EqPage> {
  double get _tracking =>
      SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;

  String dbLabel(double v) {
    final s = v.toStringAsFixed(1);
    return v > 0 ? '+$s dB' : '$s dB';
  }

  Iterable<EqPreset> get _presets => EqPreset.values;

  void _pickPreset(EqPreset preset) {
    HapticFeedback.selectionClick();
    widget.state.markEqPreset(preset.id);
  }

  void _reset() {
    HapticFeedback.selectionClick();
    widget.state.markEqPreset(EqPreset.off.id);
  }

  /// 点一下 dB 药丸把这一段归零。
  ///
  /// 调 EQ 时最常见的动作是「某一段拉过头了想放回去」，而 IosSlider 没有
  /// 「双击复位」这套手势，靠拖回正中在 0.5dB 的步进上很难对准。
  void _zeroBand(int index, List<double> bands) {
    HapticFeedback.selectionClick();
    if (bands[index].abs() < 0.001) return;
    final next = List<double>.of(bands);
    next[index] = 0;
    widget.state.markEqBands(next);
    showToast('${kEqBandLabels[index]} 已归零');
  }

  /// 预设副标：查表，查不到就退回「5 段增益摘要」（新增预设不至于光秃秃）。
  String _presetBlurb(EqPreset preset) {
    final known = _kPresetBlurbs[preset.id];
    if (known != null) return known;
    return preset.bandsDb
        .map((db) => db == 0 ? '0' : (db > 0 ? '+${db.toInt()}' : '${db.toInt()}'))
        .join(' / ');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) {
        final preset = EqPreset.fromId(widget.state.eqPreset);
        final enabled = widget.state.eqEnabled;
        final bands = normalizeBands(widget.state.eqBands);
        final accent = iosAccent(context);
        final dark = iosIsDark(context);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            KeyedSubtree(
              key: const ValueKey<String>('eq-master-switch'),
              child: IosGroupedCard(
                children: [
                  IosListRow(
                    leading: IosGlyph(AppIcons.equalizer),
                    title: '启用均衡器',
                    subtitle: enabled
                        ? '当前：${preset.label}'
                        : '已关闭，打开后恢复上次预设',
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.state.setEqEnabled(!enabled);
                    },
                    trailing: ExcludeSemantics(
                      child: IgnorePointer(
                        child: IosSwitch(
                          value: enabled,
                          onChanged: widget.state.setEqEnabled,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: MeiloSkin.gapSection),
            KeyedSubtree(
              key: const ValueKey<String>('eq-curve-card'),
              child: _EqCurveCard(
                bands: bands,
                accent: accent,
                enabled: enabled,
                dark: dark,
              ),
            ),
            const IosSectionHeader('5 段频响调节'),
            IosGroupedCard(
              children: [
                for (var i = 0; i < kEqBandCount; i++)
                  KeyedSubtree(
                    key: ValueKey<String>('eq-band-$i'),
                    child: IosListRow(
                      title: kEqBandLabels[i],
                      // 药丸本身就是「归零」按钮：点一下把这一段放回 0 dB。
                      // 语义上仍是一段读数，所以读屏念的是标题与当前 dB。
                      trailing: Semantics(
                        button: true,
                        label: '${kEqBandLabels[i]} 归零',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _zeroBand(i, bands),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(
                                alpha: enabled ? 0.12 : 0.07,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              dbLabel(bands[i]),
                              style: MeiloType.body(_tracking).copyWith(
                                color: accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                      footer: IosSlider(
                        value: bands[i],
                        min: kEqBandMinDb,
                        max: kEqBandMaxDb,
                        step: 0.5,
                        onChanged: (value) {
                          HapticFeedback.selectionClick();
                          final next = List<double>.of(bands);
                          next[i] = value;
                          widget.state.markEqBands(next);
                        },
                      ),
                    ),
                  ),
                IosListRow(
                  leading: IosGlyph(AppIcons.restore),
                  title: '重置平坦',
                  onTap: _reset,
                  trailing: const SizedBox(width: 26),
                ),
              ],
            ),
            const IosSectionHeader('预设'),
            IosGroupedCard(
              children: [
                for (final item in _presets)
                  KeyedSubtree(
                    key: ValueKey<String>('eq-preset-${item.id}'),
                    child: IosListRow(
                      leading: const IosGlyph(AppIcons.equalizer),
                      title: item.label,
                      subtitle: _presetBlurb(item),
                      onTap: () => _pickPreset(item),
                      trailing: item == preset
                          ? Icon(
                              AppIcons.check,
                              size: 20,
                              color: accent,
                            )
                          : const SizedBox(width: 20),
                    ),
                  ),
              ],
            ),
            const IosFooterText(
              '拖动任意频段会自动切换到「自定义」，点 dB 数值可单段归零，'
              '重置平坦回到关闭。',
            ),
          ],
        );
      },
    );
  }
}

/// 实时频响曲线卡：5 段 dB 折成一条平滑曲线 + 曲线下的柔和渐变。
///
/// 为什么值得一张图：五根滑杆只能一段一段地读，「这条曲线是什么形状」才是
/// 用户真正在调的东西（低音鼓包 / 人声驼峰 / 高频滚降）。关闭时整条曲线退成
/// 灰阶 —— 一眼看出「这条 EQ 现在没有生效」。
class _EqCurveCard extends StatelessWidget {
  const _EqCurveCard({
    required this.bands,
    required this.accent,
    required this.enabled,
    required this.dark,
  });

  final List<double> bands;
  final Color accent;
  final bool enabled;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Container(
      height: 132,
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1C1C1E) : const Color(0xFFF6F6F9),
        borderRadius: radius,
        border: Border.all(
          color: MeiloSkin.hairline(dark).withValues(alpha: 0.7),
          width: 0.5,
        ),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: CustomPaint(
          size: Size.infinite,
          painter: _EqCurvePainter(
            bands: bands,
            accent: accent,
            enabled: enabled,
            dark: dark,
          ),
        ),
      ),
    );
  }
}

/// 曲线画笔：网格 / 三段 dB 标签 / 五条频率刻度 / 贝塞尔曲线 / 渐变填充 / 节点。
class _EqCurvePainter extends CustomPainter {
  _EqCurvePainter({
    required this.bands,
    required this.accent,
    required this.enabled,
    required this.dark,
  });

  final List<double> bands;
  final Color accent;
  final bool enabled;
  final bool dark;

  /// 频率刻度文案：与 [kEqBandLabels] 同序的短写（窄屏放得下 kHz）。
  static const List<String> _freqTicks = <String>[
    '60',
    '230',
    '910',
    '3.6k',
    '14k',
  ];

  static const double _padTop = 12;
  static const double _padBottom = 24;
  static const double _padLeft = 28;
  static const double _padRight = 16;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final plot = Rect.fromLTRB(
      _padLeft,
      _padTop,
      size.width - _padRight,
      size.height - _padBottom,
    );
    if (plot.width <= 0 || plot.height <= 0) return;

    final gridPaint = Paint()
      ..color = MeiloSkin.hairline(dark).withValues(alpha: 0.55)
      ..strokeWidth = 0.5;

    double yOf(double db) =>
        plot.center.dy - (db / kEqBandMaxDb) * (plot.height / 2);
    double xOf(int i) => plot.left + plot.width * i / (kEqBandCount - 1);

    // ── 横向网格：+12 / 0 / -12 ─────────────────────────────────────────
    for (final db in const <double>[12, 0, -12]) {
      final y = yOf(db);
      if (db == 0) {
        // 0 dB 是「没做任何修饰」的基准线：画成虚线并在两端各留一点空隙，
        // 与实线网格区分开，扫一眼就知道曲线现在整体抬高还是压低。
        _dashedLine(
          canvas,
          Offset(plot.left, y),
          Offset(plot.right, y),
          gridPaint..strokeWidth = 0.8,
        );
      } else {
        canvas.drawLine(
          Offset(plot.left, y),
          Offset(plot.right, y),
          gridPaint,
        );
      }
      _label(
        canvas,
        db > 0 ? '+12' : (db < 0 ? '-12' : '0'),
        Offset(plot.left - 5, y),
        MeiloSkin.faint(dark),
        align: _LabelAlign.rightCenter,
      );
    }

    // ── 纵向频率刻度 ────────────────────────────────────────────────────
    final tickPaint = Paint()
      ..color = MeiloSkin.hairline(dark).withValues(alpha: 0.28)
      ..strokeWidth = 0.5;
    for (var i = 0; i < kEqBandCount; i++) {
      final x = xOf(i);
      canvas.drawLine(
        Offset(x, plot.top),
        Offset(x, plot.bottom),
        tickPaint,
      );
      _label(
        canvas,
        _freqTicks[i],
        Offset(x, plot.bottom + 5),
        MeiloSkin.faint(dark),
        align: _LabelAlign.topCenter,
      );
    }

    // ── 曲线 ────────────────────────────────────────────────────────────
    final values = normalizeBands(bands);
    final points = <Offset>[
      for (var i = 0; i < kEqBandCount; i++) Offset(xOf(i), yOf(values[i])),
    ];
    final curve = _smoothPath(points);

    final tint = enabled ? accent : MeiloSkin.faint(dark);
    final fill = Path.from(curve)
      ..lineTo(points.last.dx, plot.bottom)
      ..lineTo(points.first.dx, plot.bottom)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            tint.withValues(alpha: enabled ? 0.30 : 0.14),
            tint.withValues(alpha: 0.02),
          ],
        ).createShader(plot),
    );
    canvas.drawPath(
      curve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = tint.withValues(alpha: enabled ? 1 : 0.7),
    );

    // ── 节点：白环 + 实心点，压在曲线上，读得出「这五点是可拖的」 ─────────
    final nodeBase = dark ? const Color(0xFF1C1C1E) : const Color(0xFFF6F6F9);
    for (final point in points) {
      canvas.drawCircle(point, 4.4, Paint()..color = nodeBase);
      canvas.drawCircle(
        point,
        3.0,
        Paint()..color = tint.withValues(alpha: enabled ? 1 : 0.75),
      );
    }
  }

  /// Catmull-Rom 转三次贝塞尔：过点且切线连续，五点之间不会出现折角。
  Path _smoothPath(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final p0 = i == 0 ? points[0] : points[i - 1];
      final p1 = points[i];
      final p2 = points[i + 1];
      final p3 = i + 2 < points.length ? points[i + 2] : p2;
      final c1 = p1 + (p2 - p0) / 6;
      final c2 = p2 - (p3 - p1) / 6;
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path;
  }

  void _dashedLine(Canvas canvas, Offset from, Offset to, Paint paint) {
    const dash = 3.0;
    const gap = 3.0;
    final total = (to - from).distance;
    if (total <= 0) return;
    final dir = (to - from) / total;
    var travelled = 0.0;
    while (travelled < total) {
      final end = (travelled + dash).clamp(0.0, total);
      canvas.drawLine(
        from + dir * travelled,
        from + dir * end,
        paint,
      );
      travelled = end + gap;
    }
  }

  void _label(
    Canvas canvas,
    String text,
    Offset anchor,
    Color color, {
    required _LabelAlign align,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.w500,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final offset = switch (align) {
      _LabelAlign.rightCenter => Offset(
        anchor.dx - painter.width,
        anchor.dy - painter.height / 2,
      ),
      _LabelAlign.topCenter => Offset(
        anchor.dx - painter.width / 2,
        anchor.dy,
      ),
    };
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter old) {
    if (old.enabled != enabled || old.dark != dark || old.accent != accent) {
      return true;
    }
    for (var i = 0; i < kEqBandCount; i++) {
      if (old.bands[i] != bands[i]) return true;
    }
    return false;
  }
}

enum _LabelAlign { rightCenter, topCenter }
