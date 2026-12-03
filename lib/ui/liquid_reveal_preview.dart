/// 液体主题切换交互预览与简短音效试听页。
///
/// 用于直观检验并体验：
/// 1. 浅色↔深色双向液体动画（液柱摆动/粗细变化/液滴/底部飞溅/波浪上涨覆盖全屏）；
/// 2. 滚动后的固定（sticky）顶栏按钮触发与两层精准对齐；
/// 3. 表单文本输入、筛选条件芯片及矢量趋势图在液体经过时无缝换色且业务状态不丢失；
/// 4. 动画时长调节、同步音效开关（默认关闭）、音量调节记忆与「浅→深 / 深→浅」简短试听。
library;

import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/liquid_reveal_path.dart';
import '../core/liquid_theme_audio.dart';
import '../core/liquid_theme_reveal.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/skin_controller.dart';
import '../core/theme_controller.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'pressable.dart';
import 'surface.dart';
import 'toast.dart';

const double _previewToolbarContent = 62;
const double _previewCollapseDistance = 48;

class LiquidRevealPreviewPage extends StatefulWidget {
  const LiquidRevealPreviewPage({
    super.key,
    required this.themeController,
    this.skin,
    this.revealController,
  });

  final ThemeController themeController;
  final SkinController? skin;

  /// 可选外部控制器；未传时从上下文 [LiquidThemeRevealScope] 读取。
  final LiquidThemeRevealController? revealController;

  /// 独立推一整页：预览页有自己的一套版式（自绘顶栏 + 长列表 + 说明卡）。
  ///
  /// 与外观页同一条规矩：全 App 的独立路由一律走 [CupertinoPageRoute]，
  /// 拿原生「从右推入 + 左边缘右滑返回」，而不是 Material 的淡入上滑。
  static Route<void> route({
    required ThemeController themeController,
    SkinController? skin,
    LiquidThemeRevealController? revealController,
  }) => CupertinoPageRoute<void>(
    builder: (_) => LiquidRevealPreviewPage(
      themeController: themeController,
      skin: skin,
      revealController: revealController,
    ),
  );

  @override
  State<LiquidRevealPreviewPage> createState() =>
      _LiquidRevealPreviewPageState();
}

class _LiquidRevealPreviewPageState extends State<LiquidRevealPreviewPage> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _scrollProgress = ValueNotifier<double>(0);
  final TextEditingController _noteCtrl = TextEditingController(
    text: '极听主题液态测试',
  );
  final GlobalKey _stickyToggleKey = GlobalKey();
  final GlobalKey _inlineToggleKey = GlobalKey();
  final SkinController _fallbackSkin = SkinController();

  int _selectedFilter = 0;
  double _durationMs = LiquidRevealGeometry.defaultDuration.inMilliseconds
      .toDouble();

  static const List<String> _filters = <String>['全部', '流光', '涟漪', '音色'];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    final LiquidThemeRevealController? ctrl = widget.revealController;
    if (ctrl != null) {
      _durationMs = ctrl.duration.inMilliseconds.toDouble();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final LiquidThemeRevealController? ctrl = _revealOf(context);
    if (ctrl != null) {
      _durationMs = ctrl.duration.inMilliseconds.toDouble();
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _scrollProgress.dispose();
    _noteCtrl.dispose();
    _fallbackSkin.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final double next = (_scroll.offset / _previewCollapseDistance).clamp(
      0.0,
      1.0,
    );
    if ((next - _scrollProgress.value).abs() < 0.002) return;
    _scrollProgress.value = next;
  }

  LiquidThemeRevealController? _revealOf(BuildContext context) =>
      widget.revealController ?? LiquidThemeRevealScope.readOf(context);

  SkinController _skinOf(BuildContext context) {
    final SkinController? scoped = SkinScope.maybeOf(context);
    return widget.skin ?? scoped ?? _fallbackSkin;
  }

  void _triggerToggle(GlobalKey buttonKey) {
    HapticFeedback.selectionClick();
    final LiquidThemeRevealController? reveal = _revealOf(context);
    final ThemeController theme = widget.themeController;
    final Offset? origin = LiquidThemeRevealController.originFromKey(buttonKey);
    if (reveal != null) {
      reveal.toggleLightDark(
        context: context,
        currentMode: theme.themeMode,
        origin: origin,
        onCommit: theme.setThemeMode,
      );
    } else {
      final bool isDark = theme.isDarkMode(context);
      theme.setThemeMode(isDark ? ThemeMode.light : ThemeMode.dark);
    }
  }

  Future<void> _previewAudio(LiquidRevealDirection direction) async {
    HapticFeedback.selectionClick();
    final LiquidThemeRevealController? reveal = _revealOf(context);
    final LiquidThemeAudioAdapter? audio = reveal?.audioAdapter;
    if (audio == null) {
      showToast('当前环境未挂载音效引擎');
      return;
    }
    await audio.previewSample(direction);
    if (!mounted) return;
    showToast(
      direction == LiquidRevealDirection.toDark
          ? '试听：浅色 → 深色（偏低沉水滴）'
          : '试听：深色 → 浅色（偏清亮水滴）',
    );
  }

  @override
  Widget build(BuildContext context) {
    final SkinController skin = _skinOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[skin, widget.themeController]),
      builder: (BuildContext context, _) => _buildPage(context, skin),
    );
  }

  Widget _buildPage(BuildContext context, SkinController skin) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final double tracking = skin.letterSpacing;
    final Color accent = skin.accentFor(dark);
    final EdgeInsets insets = MediaQuery.viewPaddingOf(context);
    final double toolbar = insets.top + _previewToolbarContent;

    // 画布与全站同源（纯色 / 渐变 / 封面取色），Scaffold 自己透明显式露出它。
    return DecoratedBox(
      decoration: MeiloSkin.pageDecoration(dark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: <Widget>[
            Positioned.fill(
              child: SingleChildScrollView(
                controller: _scroll,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                padding: EdgeInsets.fromLTRB(
                  MeiloSkin.pagePad,
                  toolbar + 12,
                  MeiloSkin.pagePad,
                  insets.bottom + 32,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      '液体切换预览',
                      style: MeiloType.largeTitle(tracking)
                          .copyWith(color: MeiloSkin.text(dark)),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '点击右上角固定按钮或下方按钮体验从按钮下方流出的液体主题切换，滚动后两层仍严格对齐。',
                      style: MeiloType.footnote(tracking)
                          .copyWith(color: MeiloSkin.sub(dark), height: 1.45),
                    ),
                    const SizedBox(height: 20),

                    // 1. 卡片 + 实时触发 + 动画时长
                    SurfaceCard(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      dark ? '当前：深色主题' : '当前：浅色主题',
                                      style: MeiloType.headline(
                                        tracking,
                                      ).copyWith(color: MeiloSkin.text(dark)),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '支持连点打断与反向切换',
                                      style: MeiloType.footnote(tracking)
                                          .copyWith(color: MeiloSkin.sub(dark)),
                                    ),
                                  ],
                                ),
                              ),
                              _TogglePillButton(
                                key: _inlineToggleKey,
                                dark: dark,
                                accent: accent,
                                tracking: tracking,
                                label: dark ? '切至浅色' : '切至深色',
                                onTap: () => _triggerToggle(_inlineToggleKey),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: <Widget>[
                              Text(
                                '动画时长',
                                style: MeiloType.body(tracking)
                                    .copyWith(color: MeiloSkin.text(dark)),
                              ),
                              const Spacer(),
                              Text(
                                '${_durationMs.round()} ms',
                                style: MeiloType.footnote(tracking)
                                    .copyWith(color: MeiloSkin.sub(dark)),
                              ),
                            ],
                          ),
                          IosSlider(
                            value: _durationMs,
                            min: 600,
                            max: 1800,
                            step: 50,
                            onChanged: (double ms) {
                              setState(() => _durationMs = ms);
                              final LiquidThemeRevealController? reveal =
                                  _revealOf(context);
                              if (reveal != null) {
                                reveal.duration = Duration(
                                  milliseconds: ms.round(),
                                );
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // 2. 同步音效控制与简短试听
                    SurfaceCard(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Icon(
                                skin.liquidSound
                                    ? AppIcons.volumeUp
                                    : AppIcons.volumeOff,
                                size: 20,
                                color: MeiloSkin.text(dark),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '液体同步音效',
                                  style: MeiloType.headline(tracking)
                                      .copyWith(color: MeiloSkin.text(dark)),
                                ),
                              ),
                              IosSwitch(
                                value: skin.liquidSound,
                                onChanged: skin.setLiquidSound,
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Opacity(
                            opacity: skin.liquidSound ? 1.0 : 0.42,
                            child: Column(
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Text(
                                      '音效音量',
                                      style: MeiloType.body(
                                        tracking,
                                      ).copyWith(color: MeiloSkin.text(dark)),
                                    ),
                                    const Spacer(),
                                    Text(
                                      '${(skin.liquidSoundVolume * 100).round()}%',
                                      style: MeiloType.footnote(tracking)
                                          .copyWith(color: MeiloSkin.sub(dark)),
                                    ),
                                  ],
                                ),
                                IosSlider(
                                  value: skin.liquidSoundVolume,
                                  min: 0.0,
                                  max: 1.0,
                                  step: 0.05,
                                  enabled: skin.liquidSound,
                                  onChanged: skin.setLiquidSoundVolume,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: <Widget>[
                              SurfaceChip(
                                label: '试听 浅→深（低沉）',
                                icon: Icon(
                                  AppIcons.play,
                                  size: 16,
                                  color: MeiloSkin.text(dark),
                                ),
                                labelStyle: MeiloType.footnote(tracking)
                                    .copyWith(color: MeiloSkin.text(dark)),
                                onTap: () =>
                                    _previewAudio(LiquidRevealDirection.toDark),
                              ),
                              SurfaceChip(
                                label: '试听 深→浅（清亮）',
                                icon: Icon(
                                  AppIcons.play,
                                  size: 16,
                                  color: MeiloSkin.text(dark),
                                ),
                                labelStyle: MeiloType.footnote(tracking)
                                    .copyWith(color: MeiloSkin.text(dark)),
                                onTap: () => _previewAudio(
                                  LiquidRevealDirection.toLight,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // 3. 表单与筛选状态保持卡片
                    SurfaceCard(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '表单与筛选状态保持',
                            style: MeiloType.headline(tracking)
                                .copyWith(color: MeiloSkin.text(dark)),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _noteCtrl,
                            style: MeiloType.body(tracking)
                                .copyWith(color: MeiloSkin.text(dark)),
                            decoration: InputDecoration(
                              hintText: '输入任意文本并在切换主题后核对内容保留',
                              hintStyle: MeiloType.body(tracking)
                                  .copyWith(color: MeiloSkin.faint(dark)),
                              filled: true,
                              fillColor: dark
                                  ? MeiloSkin.elevated(true)
                                  : MeiloSkin.page(false),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: MeiloSkin.hairline(dark),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: MeiloSkin.hairline(dark),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              for (int i = 0; i < _filters.length; i++)
                                SurfaceChip(
                                  label: _filters[i],
                                  selected: _selectedFilter == i,
                                  selectedColor: accent,
                                  labelStyle: MeiloType.footnote(tracking)
                                      .copyWith(
                                        color: _selectedFilter == i
                                            ? (accent.computeLuminance() > 0.5
                                                  ? Colors.black
                                                  : Colors.white)
                                            : MeiloSkin.text(dark),
                                        fontWeight: _selectedFilter == i
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                  onTap: () =>
                                      setState(() => _selectedFilter = i),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // 4. 主题响应式矢量图表卡片（观察液体扫过图表时的逐像素主题切换）
                    SurfaceCard(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              // 标题占满剩余宽度并单行省略：320dp × 1.3 倍字号时
                              // 「流体液面与帧耗示例图表」会把右侧档位名挤出卡片。
                              Expanded(
                                child: Text(
                                  '流体液面与帧耗示例图表',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeiloType.headline(tracking)
                                      .copyWith(color: MeiloSkin.text(dark)),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _filters[_selectedFilter],
                                style: MeiloType.footnote(tracking)
                                    .copyWith(color: MeiloSkin.sub(dark)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            height: 132,
                            child: CustomPaint(
                              painter: _PreviewWaveChartPainter(
                                dark: dark,
                                accent: accent,
                                seed: _selectedFilter,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // 5. 额外滚动卡用于测试深度滚动后 sticky 顶栏与两层对齐
                    for (int idx = 1; idx <= 3; idx++) ...<Widget>[
                      SurfaceCard(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                AppIcons.glass,
                                size: 20,
                                color: accent,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    '滚动对齐验证卡片 #$idx',
                                    style: MeiloType.body(tracking).copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: MeiloSkin.text(dark),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '下滑后点击固定顶栏切换按钮，液体经过背景、卡片、文字与边框时实时切换。',
                                    style: MeiloType.footnote(tracking)
                                        .copyWith(color: MeiloSkin.sub(dark)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                ),
              ),
            ),

            // 固定顶栏（sticky header）：包含返回键与实时可点击的主题切换按钮。
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AnimatedBuilder(
                animation: _scrollProgress,
                builder: (BuildContext context, _) {
                  final double p = _scrollProgress.value;
                  return SizedBox(
                    height: toolbar,
                    child: Stack(
                      children: <Widget>[
                        if (p > 0)
                          Positioned.fill(
                            // 只是视觉层，不参与命中：滚上来的卡片会滑到顶栏底下，
                            // 这一层一旦吃掉点击，「返回」键以外的上半屏就点不动了。
                            child: IgnorePointer(
                              child: ColoredBox(
                                // 取页面渐变的第一站，避免与画布顶端差一档形成接缝。
                                color: MeiloSkin.pageTop(
                                  dark,
                                ).withValues(alpha: (p * 1.6).clamp(0.0, 1.0)),
                              ),
                            ),
                          ),
                        Positioned(
                          top: insets.top,
                          left: MeiloSkin.pagePad,
                          right: MeiloSkin.pagePad,
                          height: _previewToolbarContent,
                          child: Row(
                            children: <Widget>[
                              Semantics(
                                button: true,
                                label: '返回外观',
                                child: Pressable(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    Navigator.of(context).maybePop();
                                  },
                                  builder:
                                      (
                                        BuildContext context,
                                        bool pressed,
                                      ) => Container(
                                        width: MeiloSkin.iconButton,
                                        height: MeiloSkin.iconButton,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color:
                                              (dark
                                                      ? MeiloSkin.elevated(true)
                                                      : MeiloSkin.card(false))
                                                  .withValues(
                                                    alpha: pressed ? 0.8 : 1.0,
                                                  ),
                                          shape: BoxShape.circle,
                                        ),
                                        child: Icon(
                                          AppIcons.chevronLeft,
                                          size: 24,
                                          color: MeiloSkin.text(dark),
                                        ),
                                      ),
                                ),
                              ),
                              Expanded(
                                child: Center(
                                  child: Opacity(
                                    opacity: p,
                                    child: Text(
                                      '液体切换预览',
                                      style: MeiloType.headline(
                                        tracking,
                                      ).copyWith(color: MeiloSkin.text(dark)),
                                    ),
                                  ),
                                ),
                              ),
                              _TogglePillButton(
                                key: _stickyToggleKey,
                                dark: dark,
                                accent: accent,
                                tracking: tracking,
                                label: dark ? '浅色' : '深色',
                                onTap: () => _triggerToggle(_stickyToggleKey),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TogglePillButton extends StatelessWidget {
  const _TogglePillButton({
    super.key,
    required this.dark,
    required this.accent,
    required this.tracking,
    required this.label,
    required this.onTap,
  });

  final bool dark;
  final Color accent;
  final double tracking;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color fg = accent.computeLuminance() > 0.5
        ? Colors.black
        : Colors.white;
    return Semantics(
      button: true,
      label: label,
      child: Pressable(
        onTap: onTap,
        builder: (BuildContext context, bool pressed) => Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: pressed ? 0.78 : 1.0),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(AppIcons.theme, size: 16, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: MeiloType.footnote(tracking)
                    .copyWith(color: fg, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 响应式主题矢量图表（柱状 + 平滑折线），随液体经过即时从浅色绘至深色或反之。
class _PreviewWaveChartPainter extends CustomPainter {
  const _PreviewWaveChartPainter({
    required this.dark,
    required this.accent,
    required this.seed,
  });

  final bool dark;
  final Color accent;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Paint gridPaint = Paint()
      ..color = MeiloSkin.hairline(dark)
      ..strokeWidth = 1;
    for (int i = 1; i <= 3; i++) {
      final double y = size.height * (i / 4);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    const int bars = 10;
    final double gap = 8.0;
    final double barW = math.max(6.0, (size.width - gap * (bars - 1)) / bars);
    final Paint barPaint = Paint()
      ..color = accent.withValues(alpha: dark ? 0.34 : 0.24);
    final Path linePath = Path();

    for (int i = 0; i < bars; i++) {
      final double v =
          0.26 + 0.62 * (0.5 + 0.5 * math.sin(i * 0.85 + seed * 1.15));
      final double h = size.height * v;
      final double x = i * (barW + gap);
      final Rect rect = Rect.fromLTWH(x, size.height - h, barW, h);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(6)),
        barPaint,
      );
      final Offset pt = Offset(x + barW * 0.5, size.height - h);
      if (i == 0) {
        linePath.moveTo(pt.dx, pt.dy);
      } else {
        linePath.lineTo(pt.dx, pt.dy);
      }
    }

    final Paint linePaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, linePaint);
  }

  @override
  bool shouldRepaint(covariant _PreviewWaveChartPainter oldDelegate) =>
      oldDelegate.dark != dark ||
      oldDelegate.accent != accent ||
      oldDelegate.seed != seed;
}
