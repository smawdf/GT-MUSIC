import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../audio_eq.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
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

/// 预设副标：查表，查不到就退回「5 段增益摘要」（新增预设不至于光秃秃）。
String _presetBlurb(EqPreset preset) {
  final known = _kPresetBlurbs[preset.id];
  if (known != null) return known;
  return preset.bandsDb
      .map(
        (db) => db == 0 ? '0' : (db > 0 ? '+${db.toInt()}' : '${db.toInt()}'),
      )
      .join(' / ');
}

/// dB 读数的统一写法：`+7.0 dB` / `0.0 dB` / `-2.0 dB`。
///
/// 正号不能省：一列全是「7.0 / 0.0 / 2.0」时，「2.0」到底是提还是降，得靠数轴
/// 的上下位置去猜。带符号之后，扫一眼就知道每段在加还是在减。
String eqDbLabel(double v) {
  final s = v.toStringAsFixed(1);
  return v > 0 ? '+$s dB' : '$s dB';
}

bool _sameBands(List<double> a, List<double> b) {
  for (var i = 0; i < kEqBandCount; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Apple Music 风格均衡器页：主开关 + 一体化数轴控制台（曲线 / 5 根竖向推子）+
/// 紧凑预设网格。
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

  void _pickPreset(EqPreset preset) {
    HapticFeedback.selectionClick();
    // 「自定义」不是一支可以「切过去」的固定曲线，它点下去只该做高亮。
    //
    // 曾经它会把 5 段清零：`markEqPreset('custom')` 把 `EqPreset.custom.bandsDb`
    // （全 0）写进 state。state 侧已经改成「自定义只换 id、沿用现有曲线」，这里
    // 再守一道：当前已经是自定义时根本不回调 —— 那一格的作用只是告诉用户
    // 「你现在听到的就是自定义」，不是一次操作。
    if (preset.id == EqPreset.custom.id &&
        widget.state.eqPreset == EqPreset.custom.id) {
      return;
    }
    widget.state.markEqPreset(preset.id);
  }

  void _reset() {
    HapticFeedback.selectionClick();
    widget.state.markEqPreset(EqPreset.off.id);
  }

  /// 手指拖到某个 dB：写回 state（它负责切到「自定义」并落盘）。
  ///
  /// EQ 关着时先打开再写：用户拖推子的意思就是「我要听这条曲线」，让他拖完
  /// 发现没有任何声音变化是最坏的一种反馈。打开会先恢复上次预设的 5 段，
  /// 所以这里必须在**打开之后**重新读一次 bands，再改这一根 —— 否则会拿关着
  /// 时的全 0 去覆盖刚恢复的曲线。
  void _setBand(int index, double db) {
    if (!widget.state.eqEnabled) widget.state.setEqEnabled(true);
    final next = List<double>.of(normalizeBands(widget.state.eqBands));
    next[index] = db;
    widget.state.markEqBands(next);
  }

  /// 点一下 dB 药丸把这一段归零。
  ///
  /// 调 EQ 时最常见的动作是「某一段拉过头了想放回去」，而数轴推子没有
  /// 「双击复位」之外的快捷手段，靠拖回正中在 0.5dB 的步进上很难对准。
  void _zeroBand(int index) {
    HapticFeedback.selectionClick();
    final bands = normalizeBands(widget.state.eqBands);
    if (bands[index].abs() < 0.001) return;
    final next = List<double>.of(bands);
    next[index] = 0;
    widget.state.markEqBands(next);
    showToast('${kEqBandLabels[index]} 已归零');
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
            IosPlainList(
              dark: dark,
              children: [
                KeyedSubtree(
                  key: const ValueKey<String>('eq-master-switch'),
                  child: IosListRow(
                    leading: IosGlyph(AppIcons.equalizer),
                    title: '启用均衡器',
                    subtitle: enabled ? '当前：${preset.label}' : '已关闭，打开后恢复上次预设',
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
                ),
                KeyedSubtree(
                  key: const ValueKey<String>('settings-sound-check-switch'),
                  child: IosListRow(
                    leading: IosGlyph(AppIcons.volumeUp),
                    title: '音量平衡',
                    subtitle: '自动平衡不同歌曲与音源的响度差异',
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.state.markSoundCheck(!widget.state.soundCheck);
                    },
                    trailing: ExcludeSemantics(
                      child: IgnorePointer(
                        child: IosSwitch(
                          value: widget.state.soundCheck,
                          onChanged: widget.state.markSoundCheck,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: MeiloSkin.gapCard),
            const _EqSectionTitle('5 段均衡调节'),
            KeyedSubtree(
              key: const ValueKey<String>('eq-curve-card'),
              child: _EqNumberAxisConsole(
                bands: bands,
                preset: preset,
                enabled: enabled,
                accent: accent,
                dark: dark,
                onDrag: _setBand,
                onZero: _zeroBand,
                onReset: _reset,
              ),
            ),
            const SizedBox(height: MeiloSkin.gapCard),
            const _EqSectionTitle('音效预设'),
            _EqPresetGrid(
              selected: preset,
              accent: accent,
              dark: dark,
              tracking: _tracking,
              onPick: _pickPreset,
            ),
            const SizedBox(height: 10),
            // 选中的那条预设此刻到底是什么听感：网格里的副标只有两行、字号又小，
            // 这里再用正文字号说一遍，用户在**同一屏**里就能对照上方的推子。
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  AppIcons.equalizer,
                  size: 14,
                  color: enabled ? accent : MeiloSkin.faint(dark),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${enabled ? preset.label : '已关闭'}：'
                    '${_presetBlurb(enabled ? preset : EqPreset.off)}',
                    style: MeiloType.footnote(_tracking)
                        .copyWith(color: MeiloSkin.sub(dark), height: 1.45),
                  ),
                ),
              ],
            ),
            const IosFooterText(
              '拖动任意推子会自动切到「自定义」，点 dB 读数或双击轨道可单段归零；'
              '「重置平坦」回到关闭。',
            ),
            // 音量平衡（Sound Check）与均衡器是两套独立的音效：前者按曲目响度
            // 做归一化，后者改各频段音色，两者开关都在本页顶部。
            const IosFooterText(
              '音量平衡与均衡器相互独立：音量平衡负责拉齐不同歌曲的响度，均衡器负责调节各频段音色。',
            ),
          ],
        );
      },
    );
  }
}

/// 二级页里的分组小标题：左内距归零（外层已经有 16dp 页边距）。
class _EqSectionTitle extends StatelessWidget {
  const _EqSectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
      child: Text(
        text,
        style: MeiloType.footnote(iosTracking(context))
            .copyWith(color: MeiloSkin.sub(dark)),
      ),
    );
  }
}

// ── 数轴控制台的几何常量 ────────────────────────────────────────────────────
//
// 曲线、参考线、推子、读数全部由这一组数字推出：画笔和推子用**同一套**坐标，
// 曲线才会真的穿过 thumb，而不是「大概对着」。改任何一项，两边一起变。
const double _kAxisWidth = 36; // 左侧 dB 标尺
const double _kPillHeight = 22; // 列顶 dB 读数药丸
const double _kPillGap = 8;
const double _kTrackHeight = 176; // 竖向轨道
const double _kLabelGap = 8;
const double _kLabelBlock = 30; // 列底频率 + 通俗频段名
const double _kTrackTop = _kPillHeight + _kPillGap; // 轨道顶（含药丸行）
const double _kCoreHeight =
    _kPillHeight + _kPillGap + _kTrackHeight + _kLabelGap + _kLabelBlock;
const double _kStep = 0.5; // 吸附步进
const double _kThumb = 22;

/// 轨道内的有效行程：上下各让出半个 thumb，滑块中心才落在轨道里而不是骑在边沿。
///
/// 顶部的 `+12 dB` 对应 11dp（`_kThumb / 2`），底部的 `-12 dB` 对应
/// `_kTrackHeight - 11dp`。曲线节点、双向填充、刻度线和拇指全部由
/// [_trackY] 推出，所以这一处内缩就同时对齐了四者 —— 上一版直接从 0 铺到
/// `_kTrackHeight`，拇指中心比刻度线低 11dp，±12 dB 两端最明显。
const double _kTrackInset = _kThumb / 2;
const double _kTrackSpan = _kTrackHeight - _kThumb;

/// dB → 控制台内的纵坐标（+12 在轨道顶内缩 11dp，-12 在轨道底内缩 11dp）。
double _trackY(double db) {
  final v = db.clamp(kEqBandMinDb, kEqBandMaxDb);
  final ratio = (kEqBandMaxDb - v) / (kEqBandMaxDb - kEqBandMinDb);
  return _kTrackTop + _kTrackInset + ratio * _kTrackSpan;
}

/// 第 [index] 根推子的横向中心（与 `Row` 等分 5 列完全一致）。
double _columnCenter(int index, double width) {
  final usable = width - _kAxisWidth;
  if (usable <= 0) return _kAxisWidth;
  return _kAxisWidth + usable * (index + 0.5) / kEqBandCount;
}

/// 一体化数轴均衡控制台。
///
/// 一张面里同时给出三件事：**当前预设是什么**（顶部徽章 + 一句听感）、
/// **曲线长什么样**（背景实时频响曲线）、**每一段是多少**（5 根竖向推子）。
/// 上一版把曲线和滑杆拆成两张卡，曲线横着画、滑杆也横着排，两者差 90°，
/// 用户看不出「拖这根推子时曲线在动哪一段」。
class _EqNumberAxisConsole extends StatefulWidget {
  const _EqNumberAxisConsole({
    required this.bands,
    required this.preset,
    required this.enabled,
    required this.accent,
    required this.dark,
    required this.onDrag,
    required this.onZero,
    required this.onReset,
  });

  final List<double> bands;
  final EqPreset preset;
  final bool enabled;
  final Color accent;
  final bool dark;

  /// 拖动某一段到新的 dB。
  final void Function(int index, double db) onDrag;

  /// 单段归零。
  final void Function(int index) onZero;

  /// 重置平坦（回到关闭）。
  final VoidCallback onReset;

  @override
  State<_EqNumberAxisConsole> createState() => _EqNumberAxisConsoleState();
}

class _EqNumberAxisConsoleState extends State<_EqNumberAxisConsole>
    with SingleTickerProviderStateMixin {
  /// 切换预设时的曲线 / 推子过渡（180ms）。拖动时它被短路成「立即到终态」，
  /// 手指底下不能有一帧延迟。
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: MeiloSkin.fast,
    value: 1,
  );

  late List<double> _from = List<double>.of(widget.bands);
  late List<double> _to = List<double>.of(widget.bands);

  /// 手指是不是正按在推子上。拖动期间新值直接落位（0ms 跟手）。
  bool _dragging = false;

  @override
  void dispose() {
    _morph.dispose();
    super.dispose();
  }

  /// 当前显示的 5 段：在起点与终点之间做 Apple 弹性归位插值。
  List<double> get _shown => List<double>.generate(
    kEqBandCount,
    (i) =>
        _from[i] +
        (_to[i] - _from[i]) * Motion.springSettle.transform(_morph.value),
    growable: false,
  );

  @override
  void didUpdateWidget(covariant _EqNumberAxisConsole oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_sameBands(oldWidget.bands, widget.bands)) return;
    // 从「此刻显示的位置」接着走：连续点两支预设时不会跳回上一支的终点。
    _from = _shown;
    _to = List<double>.of(widget.bands);
    if (_dragging || Motion.reduced(context)) {
      _morph.value = 1;
    } else {
      _morph.forward(from: 0);
    }
  }

  void _setDragging(bool value) {
    // 刻意不走 setState：这个标志只影响下一次插值从哪儿开始，不改变任何像素。
    _dragging = value;
  }

  bool get _canReset =>
      widget.enabled && widget.bands.any((v) => v.abs() > 0.001);

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final radius = BorderRadius.circular(MeiloSkin.radiusCard);
    return Container(
      decoration: BoxDecoration(
        // 跟着主题走，不再写死 0xFF1C1C1E / 0xFFF6F6F9：主题是彩纸时，
        // 一块中性灰卡会像贴上去的补丁。
        color: MeiloSkin.card(dark).withValues(alpha: dark ? 0.72 : 0.88),
        borderRadius: radius,
        border: Border.all(
          color: MeiloSkin.hairline(dark).withValues(alpha: 0.7),
          width: 0.5,
        ),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context),
              const SizedBox(height: 10),
              AnimatedBuilder(
                animation: _morph,
                builder: (context, _) {
                  final shown = _shown;
                  return SizedBox(
                    height: _kCoreHeight,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _EqAxisPainter(
                              bands: shown,
                              accent: widget.accent,
                              enabled: widget.enabled,
                              dark: dark,
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: _kAxisWidth,
                                height: _kCoreHeight,
                                child: _dbAxis(),
                              ),
                              for (var i = 0; i < kEqBandCount; i++)
                                Expanded(
                                  child: EqBandFader(
                                    // 每列一个稳定 key：测试据此数「一列一根」，
                                    // 也方便以后做「单段高亮」时按段定位。
                                    key: ValueKey<String>('eq-band-$i'),
                                    index: i,
                                    value: shown[i],
                                    enabled: widget.enabled,
                                    accent: widget.accent,
                                    dark: dark,
                                    onChanged: (db) => widget.onDrag(i, db),
                                    onZero: () => widget.onZero(i),
                                    onDragState: _setDragging,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 顶部状态栏：常规宽度保持「徽标 + 听感 + 重置」同一行；窄屏或放大
  /// 字号时改为「徽标 + 重置」一行、听感左对齐另起一行，整句自然折行。
  Widget _header(BuildContext context) {
    final tracking = iosTracking(context);
    final dark = widget.dark;
    final accent = widget.accent;
    final label = widget.enabled ? widget.preset.label : '已关闭';
    final blurb = widget.enabled
        ? _presetBlurb(widget.preset)
        : _kPresetBlurbs['off']!;
    final style = MeiloType.footnote(tracking)
        .copyWith(color: MeiloSkin.sub(dark));
    final badge = Container(
      key: const ValueKey<String>('eq-preset-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: (widget.enabled ? accent : MeiloSkin.faint(dark)).withValues(
          alpha: widget.enabled ? 0.14 : 0.12,
        ),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        style: MeiloType.style(
          size: 12,
          weight: FontWeight.w600,
          tracking: tracking,
          color: widget.enabled ? accent : MeiloSkin.sub(dark),
        ),
      ),
    );
    final reset = _ResetFlatButton(
      enabled: _canReset,
      accent: accent,
      dark: dark,
      tracking: tracking,
      onTap: widget.onReset,
    );
    Widget blurbText() => Text(blurb, textAlign: TextAlign.left, style: style);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final stacked = constraints.maxWidth < 310 || scale > 1.1;
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: badge,
                    ),
                  ),
                  const SizedBox(width: 6),
                  reset,
                ],
              ),
              const SizedBox(height: 5),
              blurbText(),
            ],
          );
        }
        return Row(
          children: [
            badge,
            const SizedBox(width: 8),
            Expanded(child: blurbText()),
            const SizedBox(width: 6),
            reset,
          ],
        );
      },
    );
  }

  /// 左侧纵向 dB 标尺：`+12 / +6 / 0 / -6 / -12`，单位 `dB` 只写一次。
  Widget _dbAxis() {
    final dark = widget.dark;
    final style = MeiloType.style(
      size: 10,
      weight: FontWeight.w600,
      tracking: 0,
      color: MeiloSkin.sub(dark),
      tabular: true,
    );
    return Stack(
      children: [
        Positioned(
          left: 0,
          top: 2,
          child: Text(
            'dB',
            // 数轴刻度是「仪表上的字」，不吃系统字号：它们的位置由 +12…-12
            // 的固定行程决定，跟着放大就会与刻度线错位并顶出 36dp 的轴宽。
            textScaler: TextScaler.noScaling,
            style: MeiloType.style(
              size: 9,
              weight: FontWeight.w500,
              tracking: 0,
              color: MeiloSkin.faint(dark),
            ),
          ),
        ),
        for (final db in const <double>[12, 6, 0, -6, -12])
          Positioned(
            left: 0,
            right: 8,
            top: _trackY(db) - 6,
            child: Text(
              db == 0 ? '0' : (db > 0 ? '+${db.toInt()}' : '${db.toInt()}'),
              textAlign: TextAlign.right,
              maxLines: 1,
              textScaler: TextScaler.noScaling,
              style: style,
            ),
          ),
      ],
    );
  }
}

/// 「重置平坦」：全 0 或未启用时置灰且点不动（没有可重置的东西）。
class _ResetFlatButton extends StatelessWidget {
  const _ResetFlatButton({
    required this.enabled,
    required this.accent,
    required this.dark,
    required this.tracking,
    required this.onTap,
  });

  final bool enabled;
  final Color accent;
  final bool dark;
  final double tracking;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = enabled ? accent : MeiloSkin.faint(dark);
    return Semantics(
      button: true,
      enabled: enabled,
      label: '重置平坦',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.restore, size: 14, color: color),
                const SizedBox(width: 3),
                Text(
                  '重置平坦',
                  maxLines: 1,
                  softWrap: false,
                  style: MeiloType.style(
                    size: 12,
                    weight: FontWeight.w600,
                    tracking: tracking,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 一根竖向数轴推子：药丸读数 + 双向轨道 + 22dp 圆形 thumb + 频率标签。
///
/// 公开（不是 `_EqBandFader`）是为了让 widget 测试能按类型数「一列一根」，
/// 不必摸内部实现。
class EqBandFader extends StatelessWidget {
  const EqBandFader({
    super.key,
    required this.index,
    required this.value,
    required this.enabled,
    required this.accent,
    required this.dark,
    required this.onChanged,
    required this.onZero,
    required this.onDragState,
  });

  final int index;

  /// 当前 dB（已含过渡插值，拖动时就是手指位置）。
  final double value;

  /// EQ 是否生效。关闭时轨道与曲线退成灰阶，但手势仍然可用（拖一下就会打开）。
  final bool enabled;
  final Color accent;
  final bool dark;
  final ValueChanged<double> onChanged;
  final VoidCallback onZero;

  /// 拖动开始 / 结束。控制台据此决定「立即落位」还是「180ms 过渡」。
  final ValueChanged<bool> onDragState;

  Color get _tint => enabled ? accent : MeiloSkin.faint(dark);

  /// 把轨道上的纵坐标映射成吸附过步进的 dB。
  ///
  /// 反函数必须和 [_trackY] 完全一致：先把上下各 11dp 的死区减掉，再按
  /// [_kTrackSpan] 归一。否则手指压着滑块顶端时读数会比滑块本身高半格。
  void _emit(double dy, double height) {
    if (height <= _kThumb) return;
    final t = ((dy - _kTrackInset) / (height - _kThumb)).clamp(0.0, 1.0);
    final raw = kEqBandMaxDb - t * (kEqBandMaxDb - kEqBandMinDb);
    var next = (raw / _kStep).roundToDouble() * _kStep;
    next = next.clamp(kEqBandMinDb, kEqBandMaxDb).toDouble();
    if ((next - value).abs() < 0.0001) return;
    // 越过 0 dB 给一下轻反馈：正负两侧的手感在这里「过零」，用户不必盯着读数。
    if (value != 0 && (next == 0 || value.sign != next.sign)) {
      HapticFeedback.selectionClick();
    }
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: _kPillHeight,
          child: Center(child: _pill()),
        ),
        const SizedBox(height: _kPillGap),
        SizedBox(height: _kTrackHeight, child: _track()),
        const SizedBox(height: _kLabelGap),
        SizedBox(height: _kLabelBlock, child: _labels(tracking)),
      ],
    );
  }

  /// 列顶读数药丸：点一下这一段归零。
  ///
  /// 药丸宽度只有列宽（320dp 屏上约 50dp），`-12.0 dB` 在默认字距下就会横向
  /// 溢出：这里把 tracking 归零，再套一层 `FittedBox(scaleDown)` 兜底 ——
  /// 文字只会被整体缩一点点，不会溢出到邻列。关闭态退成灰阶，不再用强调色
  /// 假装「这一段正在生效」。
  Widget _pill() {
    final fg = enabled ? accent : MeiloSkin.sub(dark);
    return Semantics(
      button: true,
      label: '${kEqBandLabels[index]} 归零',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onZero,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: BoxDecoration(
            color: enabled
                ? accent.withValues(alpha: 0.14)
                : MeiloSkin.faint(dark).withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(7),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              eqDbLabel(value),
              maxLines: 1,
              softWrap: false,
              // 读数挤在 22dp 的固定药丸里，跟着系统字号放大就会顶出药丸、
              // 再被裁成「+7.0 …」。这一格的宽度是几何的一部分，不吃缩放。
              textScaler: TextScaler.noScaling,
              style: MeiloType.style(
                size: 9.5,
                weight: FontWeight.w600,
                tracking: 0,
                color: fg,
                tabular: true,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 竖向双向轨道：细轨 + 5 档刻度 + 从 0 dB 向两侧展开的彩色填充。
  Widget _track() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final width = constraints.maxWidth;
        // thumb 落在读数对应的纵坐标上：曲线在同一处穿过它。
        final centerY = _trackY(value) - _kTrackTop;
        return GestureDetector(
          key: ValueKey<String>('eq-band-track-$index'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _emit(d.localPosition.dy, height),
          onVerticalDragStart: (d) {
            onDragState(true);
            _emit(d.localPosition.dy, height);
          },
          onVerticalDragUpdate: (d) => _emit(d.localPosition.dy, height),
          onVerticalDragEnd: (_) => onDragState(false),
          onVerticalDragCancel: () => onDragState(false),
          onDoubleTap: onZero,
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _EqFaderTrackPainter(
                    value: value,
                    enabled: enabled,
                    accent: accent,
                    dark: dark,
                  ),
                ),
              ),
              Positioned(
                // thumb 落在读数对应的纵坐标上：曲线在同一处穿过它。
                top: (centerY - _kThumb / 2).clamp(0.0, height - _kThumb),
                left: (width - _kThumb) / 2,
                child: ExcludeSemantics(
                  child: Container(
                    width: _kThumb,
                    height: _kThumb,
                    decoration: BoxDecoration(
                      color: MeiloSkin.card(dark),
                      shape: BoxShape.circle,
                      border: Border.all(color: _tint, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.14),
                          blurRadius: 5,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 列底：精确频率 + 通俗频段名（两行都给，谁都不用猜）。
  Widget _labels(double tracking) {
    Widget line(String text, TextStyle style) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.topCenter,
      // 标签是固定 30dp 那一格里的一行字，和刻度一样不吃系统字号 —— 放大后
      // 两行加起来会顶破格子（4dp 也是溢出），而列宽也放不下放大的「3.6 kHz」。
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        textScaler: TextScaler.noScaling,
        style: style,
      ),
    );
    return Column(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        line(
          kEqBandLabels[index],
          MeiloType.style(
            size: 9.5,
            weight: FontWeight.w600,
            tracking: 0,
            color: MeiloSkin.sub(dark),
            tabular: true,
          ),
        ),
        const SizedBox(height: 2),
        line(
          kEqBandNicknames[index],
          MeiloType.style(
            size: 9,
            weight: FontWeight.w400,
            tracking: 0,
            color: MeiloSkin.faint(dark),
          ),
        ),
      ],
    );
  }
}

/// 推子轨道的画笔：细轨 / 5 档刻度 / 从 0 dB 向两侧展开的填充。
class _EqFaderTrackPainter extends CustomPainter {
  _EqFaderTrackPainter({
    required this.value,
    required this.enabled,
    required this.accent,
    required this.dark,
  });

  final double value;
  final bool enabled;
  final Color accent;
  final bool dark;

  static const double _railWidth = 3;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final cx = size.width / 2;
    final tint = enabled ? accent : MeiloSkin.faint(dark);

    // 细轨：从 +12 到 -12 的整条行程。
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(cx - _railWidth / 2, 0, _railWidth, size.height),
        const Radius.circular(_railWidth / 2),
      ),
      Paint()..color = MeiloSkin.segmentTrack(dark),
    );

    // 5 档刻度：0 dB 那一档略宽，中心线一眼可辨。
    final tick = Paint()
      ..color = MeiloSkin.hairline(dark).withValues(alpha: 0.9)
      ..strokeWidth = 0.5;
    for (final db in const <double>[12, 6, 0, -6, -12]) {
      final y = _trackY(db) - _kTrackTop;
      if (y < 0 || y > size.height) continue;
      final half = db == 0 ? 8.0 : 5.0;
      canvas.drawLine(Offset(cx - half, y), Offset(cx + half, y), tick);
    }

    // 双向填充：从 0 dB 中点向上（正增益）或向下（负衰减）展开。
    final zeroY = _trackY(0) - _kTrackTop;
    final valueY = _trackY(value) - _kTrackTop;
    if (valueY < zeroY - 0.01) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(cx - 2.5, valueY, cx + 2.5, zeroY),
          const Radius.circular(2.5),
        ),
        Paint()..color = tint,
      );
    } else if (valueY > zeroY + 0.01) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(cx - 2.5, zeroY, cx + 2.5, valueY),
          const Radius.circular(2.5),
        ),
        Paint()..color = tint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EqFaderTrackPainter old) =>
      old.value != value ||
      old.enabled != enabled ||
      old.accent != accent ||
      old.dark != dark;
}

/// 曲线画笔：参考线 / 0 dB 虚线中轴 / Catmull-Rom 曲线 / 以 0 dB 为基准的
/// 双向渐变填充。
class _EqAxisPainter extends CustomPainter {
  _EqAxisPainter({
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
  void paint(Canvas canvas, Size size) {
    if (size.width <= _kAxisWidth + 8 || size.height < _kCoreHeight) return;
    final left = _kAxisWidth;
    final right = size.width;
    final yZero = _trackY(0);

    // ── 横向参考线：+12 / +6 / -6 / -12 细发丝，0 dB 醒目虚线 ────────────
    final grid = Paint()
      ..color = MeiloSkin.hairline(dark).withValues(alpha: 0.5)
      ..strokeWidth = 0.5;
    for (final db in const <double>[12, 6, 0, -6, -12]) {
      final y = _trackY(db);
      if (db == 0) {
        _dashedLine(
          canvas,
          Offset(left, y),
          Offset(right, y),
          Paint()
            ..color = MeiloSkin.hairline(dark).withValues(alpha: 0.95)
            ..strokeWidth = 0.9,
        );
      } else {
        canvas.drawLine(Offset(left, y), Offset(right, y), grid);
      }
    }

    // ── 曲线：穿过 5 根推子的当前 thumb 坐标 ──────────────────────────────
    final values = normalizeBands(bands);
    final points = <Offset>[
      for (var i = 0; i < kEqBandCount; i++)
        Offset(_columnCenter(i, size.width), _trackY(values[i])),
    ];
    final curve = _smoothPath(points);
    final tint = enabled ? accent : MeiloSkin.faint(dark);

    // 填充以 0 dB 为基准双向渐隐：正增益向下填到中轴，负衰减向上填到中轴，
    // 绝不会一路糊到 -12 dB 去（那会让「整体压低」看起来像「满增益」）。
    final fill = Path.from(curve)
      ..lineTo(points.last.dx, yZero)
      ..lineTo(points.first.dx, yZero)
      ..close();
    final top = Rect.fromLTRB(left, _kTrackTop, right, yZero);
    final bottom = Rect.fromLTRB(
      left,
      yZero,
      right,
      _kTrackTop + _kTrackHeight,
    );
    if (top.height > 0) {
      canvas.save();
      canvas.clipRect(top);
      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              tint.withValues(alpha: enabled ? 0.28 : 0.12),
              tint.withValues(alpha: 0.02),
            ],
          ).createShader(top),
      );
      canvas.restore();
    }
    if (bottom.height > 0) {
      canvas.save();
      canvas.clipRect(bottom);
      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              tint.withValues(alpha: 0.02),
              tint.withValues(alpha: enabled ? 0.26 : 0.11),
            ],
          ).createShader(bottom),
      );
      canvas.restore();
    }

    canvas.drawPath(
      curve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = tint.withValues(alpha: enabled ? 0.95 : 0.55),
    );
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
    const dash = 4.0;
    const gap = 3.0;
    final total = (to - from).distance;
    if (total <= 0) return;
    final dir = (to - from) / total;
    var travelled = 0.0;
    while (travelled < total) {
      final end = (travelled + dash).clamp(0.0, total);
      canvas.drawLine(from + dir * travelled, from + dir * end, paint);
      travelled = end + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _EqAxisPainter old) {
    if (old.enabled != enabled || old.dark != dark || old.accent != accent) {
      return true;
    }
    for (var i = 0; i < kEqBandCount; i++) {
      if (old.bands[i] != bands[i]) return true;
    }
    return false;
  }
}

/// 紧凑预设网格：3 列胶囊卡，替代原来 15 行把整页拉成一米长的列表。
///
/// 过滤掉 [EqPreset.off]：关不关由上面那颗主开关管，网格里再摆一行「关闭」
/// 会让人以为「关掉」是一支音效曲线。`custom` 保留 —— 它是当前状态的落点，
/// 高亮它才说得通「你现在听到的是自定义」。
class _EqPresetGrid extends StatelessWidget {
  const _EqPresetGrid({
    required this.selected,
    required this.accent,
    required this.dark,
    required this.tracking,
    required this.onPick,
  });

  final EqPreset selected;
  final Color accent;
  final bool dark;
  final double tracking;
  final ValueChanged<EqPreset> onPick;

  @override
  Widget build(BuildContext context) {
    final presets = <EqPreset>[
      for (final item in EqPreset.values)
        if (item != EqPreset.off) item,
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        // 320dp 屏放大到 1.3 倍文字后，3 列只剩约 86dp，副标第二个字就会被
        // 裁掉。窄屏且字号放大时退到 2 列；常规 390dp 仍是原来的 3 列。
        final scale = MediaQuery.textScalerOf(context).scale(14);
        final compact = constraints.maxWidth < 360 && scale > 14;
        final columns = compact ? 2 : 3;
        // 向下取整到整 dp：`(411.4 - 16) / 3 = 131.8` 这类小数宽度乘 3 再
        // 加上两个 gap 会比可用宽度多半像素，`Wrap` 只好把第 3 个挤到下一行，
        // 3 列网格就断成 2+1 的孤行。取整后 `3 * 131 + 16 = 409 <= 411.4`。
        final width = ((constraints.maxWidth - gap * (columns - 1)) / columns)
            .floorToDouble();
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final item in presets)
              SizedBox(
                width: width,
                child: KeyedSubtree(
                  key: ValueKey<String>('eq-preset-${item.id}'),
                  child: _EqPresetTile(
                    preset: item,
                    selected: item.id == selected.id,
                    accent: accent,
                    dark: dark,
                    tracking: tracking,
                    onTap: () => onPick(item),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _EqPresetTile extends StatelessWidget {
  const _EqPresetTile({
    required this.preset,
    required this.selected,
    required this.accent,
    required this.dark,
    required this.tracking,
    required this.onTap,
  });

  final EqPreset preset;
  final bool selected;
  final Color accent;
  final bool dark;
  final double tracking;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
      1.0,
      2.0,
    );
    final height = 68 + 40 * (scale - 1);
    return Semantics(
      button: true,
      selected: selected,
      label: preset.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: height,
          padding: const EdgeInsets.fromLTRB(9, 8, 8, 8),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: dark ? 0.20 : 0.11)
                : MeiloSkin.card(dark).withValues(alpha: dark ? 0.72 : 0.88),
            borderRadius: BorderRadius.circular(MeiloSkin.radiusCard + 2),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.55)
                  : MeiloSkin.hairline(dark).withValues(alpha: 0.7),
              width: selected ? 1 : 0.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      preset.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.style(
                        size: 12.5,
                        weight: FontWeight.w600,
                        tracking: tracking,
                        color: selected ? accent : MeiloSkin.text(dark),
                      ),
                    ),
                  ),
                  if (selected) ...[
                    const SizedBox(width: 2),
                    Icon(AppIcons.check, size: 12, color: accent),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Expanded(
                child: Text(
                  _presetBlurb(preset),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.style(
                    size: 9.5,
                    lineHeight: 13,
                    tracking: 0,
                    color: MeiloSkin.sub(dark),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
