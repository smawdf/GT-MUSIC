import 'package:flutter/material.dart';

import '../core/lyric_style.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../music_platform.dart';
import '../state.dart';
import 'ios/kit.dart';
import 'toast.dart';

/// 播放页与设置页共用的「歌词字号」滑杆行。
///
/// 两处都改的是 [AppState.lyricScale]；滑杆显示的是换算后的整数 sp，
/// 存盘仍是系数，老用户的 0.9/1.0/1.15/1.3 不必迁移。
class LyricFontSizeRow extends StatelessWidget {
  const LyricFontSizeRow({super.key, required this.state, this.leading});

  final AppState state;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final size = lyricFontSizeOf(state.lyricScale);
    final label = '$size sp';

    return IosListRow(
      leading: leading,
      title: '歌词字号',
      trailing: Text(
        label,
        style: MeiloType.body(tracking).copyWith(color: MeiloSkin.sub(dark)),
      ),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 滑动本身没有文字，读屏需要知道这一轨叫什么、当前值多少。
          Semantics(
            label: '歌词字号',
            value: label,
          child: IosSlider(
            value: size.toDouble(),
            min: kLyricFontSizeMin,
            max: kLyricFontSizeMax,
            step: 1,
            valueLabel: (v) => '${v.round()} sp',
            onChanged: (value) =>
                  state.markLyricScale(lyricScaleForFontSize(value)),
          ),
          ),
          Row(
            children: [
              Text(
                '${kLyricFontSizeMin.round()} sp',
                style: MeiloType.caption1(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
              const Spacer(),
              Text(
                '${kLyricFontSizeMax.round()} sp',
                style: MeiloType.caption1(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 播放页与设置页共用的「逐字高亮速度」滑杆行。步进 0.1，范围 0.5–2.0。
class LyricGlowSpeedRow extends StatelessWidget {
  const LyricGlowSpeedRow({super.key, required this.state, this.leading});

  final AppState state;
  final Widget? leading;

  static String speedLabel(double v) {
    final text = v.toStringAsFixed(2);
    final trimmed = text.endsWith('0')
        ? text.substring(0, text.length - 1)
        : text;
    return '${trimmed}x';
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final speed = state.lyricGlowSpeed;
    final label = speedLabel(speed);

    return IosListRow(
      leading: leading,
      title: '逐字高亮速度',
      trailing: Text(
        label,
        style: MeiloType.body(tracking).copyWith(color: MeiloSkin.sub(dark)),
      ),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: '逐字高亮速度',
            value: label,
            child: IosSlider(
              value: speed,
              min: 0.5,
              max: 2.0,
              step: kLyricGlowSpeedStep,
              valueLabel: speedLabel,
              onChanged: (value) =>
                  state.markLyricGlowSpeed((value * 10).round() / 10),
            ),
          ),
          Row(
            children: [
              Text(
                '0.5x',
                style: MeiloType.caption1(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
              const Spacer(),
              Text(
                '2.0x',
                style: MeiloType.caption1(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 播放页「歌词显示」里的时间轴校正滑杆：±3s、100ms 一格。
///
/// 校正量存的是毫秒（[AppState.lyricOffsetMs]），滑杆直接以毫秒为单位滑动；
/// 界面读数是秒（`+0.5s`），因为用户调的是「差半句」这种听感量。
class LyricOffsetRow extends StatelessWidget {
  const LyricOffsetRow({super.key, required this.state, this.leading});

  final AppState state;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final ms = state.lyricOffsetMs;
    final label = lyricOffsetLabel(ms);

    return IosListRow(
      leading: leading,
      title: '时间轴校正',
      trailing: Text(
        label,
        style: MeiloType.body(tracking).copyWith(color: MeiloSkin.sub(dark)),
      ),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: '歌词时间轴校正',
            value: label,
            child: IosSlider(
              value: ms.toDouble(),
              min: kLyricOffsetMin.toDouble(),
              max: kLyricOffsetMax.toDouble(),
              step: kLyricOffsetStep.toDouble(),
              valueLabel: (v) => lyricOffsetLabel(v.round()),
              onChanged: (value) => state.markLyricOffset(value.round()),
            ),
          ),
          Row(
            children: [
              Text(
                '提前 3s',
                style: MeiloType.caption1(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
              const Spacer(),
              Text(
                '延后 3s',
                style: MeiloType.caption1(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 播放页「歌词显示」里的**本曲**校正：0.1s 一格，按 rid 落盘。
///
/// 全局滑杆解决的是「这一批歌都偏」；更多时候只有某一首现场版撞上了同名的录音室
/// 版本，整首偏半秒。用全局滑杆调会把别的歌一起带偏，所以另开一行按曲记住。
class LyricPerSongOffsetRow extends StatelessWidget {
  const LyricPerSongOffsetRow({
    super.key,
    required this.state,
    required this.rid,
    this.leading,
  });

  final AppState state;
  final String rid;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    if (rid.trim().isEmpty) return const SizedBox.shrink();
    // 点一下就要看见读数变，而且下一次点击要基于新值加 —— 所以整行跟着
    // state 重建（尺寸由 IosListRow 定，不会因为重建跳高）。
    return AnimatedBuilder(
      animation: state.structuralChanges,
      builder: (context, _) => _buildRow(context),
    );
  }

  Widget _buildRow(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final ms = state.lyricOffsetForRid(rid);
    final global = state.lyricOffsetMs;

    Widget step(String label, int next, String semantic) => _OffsetChip(
      label: label,
      dark: dark,
      semanticLabel: semantic,
      onTap: () => state.markLyricOffsetForRid(rid, next),
    );

    return IosListRow(
      leading: leading,
      title: '本曲校正',
      subtitle: global == 0
          ? '只对这一首生效，换歌各自记。'
          : '全局 ${lyricOffsetLabel(global)} 也同时在生效。',
      trailing: Text(
        lyricOffsetLabel(ms),
        style: MeiloType.body(tracking).copyWith(color: MeiloSkin.sub(dark)),
      ),
      footer: Row(
        children: <Widget>[
          step('-0.1s', ms - kLyricOffsetStep, '本曲歌词提前 0.1 秒'),
          const Spacer(),
          step('归零', 0, '本曲校正归零'),
          const Spacer(),
          step('+0.1s', ms + kLyricOffsetStep, '本曲歌词延后 0.1 秒'),
        ],
      ),
    );
  }
}

/// 「一键对齐当前句」：把歌词页此刻那一句对到点击的这一刻。
///
/// 为什么需要它：滑杆一格 0.1s，整首偏 1.5 秒要点十五下还不一定对；而源站词与
/// 这一版母带的相位差常常就是这个量级（换源拿到的镜像、蓝牙耳机、现场版）。
/// 这里做一次打点：拿歌词页报上来的当前句显示时间（[AppState.lyricCursorAt]）
/// 和点击那一刻的播放位置一减，一次就把整条时间轴摆正。
///
/// 只动**本曲**校正 —— 全局那份管的是整批歌。误差来自人的反应时间与 200ms 的
/// 位置上报，量级约 0.2s，对齐完还能用 ±0.1s 再推一把。
class LyricCursorAlignRow extends StatelessWidget {
  const LyricCursorAlignRow({
    super.key,
    required this.state,
    required this.rid,
    this.leading,
  });

  final AppState state;
  final String rid;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    // 听书没有词条（永远落空态）：摆一个点了只弹提示的按钮就是假按钮。
    final hasLyrics = MusicPlatform.fromRid(rid) != null || rid.startsWith('bili:');
    if (rid.trim().isEmpty || !hasLyrics) return const SizedBox.shrink();
    return IosListRow(
      leading: leading,
      title: '一键对齐当前句',
      subtitle: '听到这一句开口时点这里：按「此刻」重算本曲校正，一次顶几十下 ±0.1s。',
      onTap: () {
        final next = state.alignLyricToCursor(rid, state.position);
        if (next == null) {
          showToast('先在播放页把歌词唱到要调的那一句');
          return;
        }
        showToast(
          next == 0 ? '已对齐：本曲校正归零' : '已对齐：本曲 ${lyricOffsetLabel(next)}',
        );
      },
    );
  }
}

/// 设置页歌词子页顶部的**实时预览卡**。
///
/// 与滑杆共用同一份 [AppState]：字号走 [lyricFontSizeOf]，字体走
/// [LyricFont.family]，对齐走 [LyricAlign.textAlign]，偏移复用页面原有的
/// [lyricOffsetLabel] 文案口径。只是一次性静态示例，没有 `repeat()` 动画；
/// 偏移胶囊在 180ms 内平滑出现/消失，减弱动态效果时直接落到终态。
class LyricLivePreviewCard extends StatefulWidget {
  const LyricLivePreviewCard({
    super.key,
    required this.state,
    required this.dark,
  });

  final AppState state;
  final bool dark;

  @override
  State<LyricLivePreviewCard> createState() => _LyricLivePreviewCardState();
}

class _LyricLivePreviewCardState extends State<LyricLivePreviewCard> {
  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChanged);
  }

  @override
  void didUpdateWidget(LyricLivePreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      oldWidget.state.removeListener(_onStateChanged);
      widget.state.addListener(_onStateChanged);
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final dark = widget.dark;
    final tracking = iosTracking(context);
    final align = state.lyricAlign.textAlign;
    final font = state.lyricFont.family;
    final size = lyricFontSizeOf(state.lyricScale).toDouble();
    final offset = lyricOffsetLabel(state.lyricOffsetMs);
    final hasOffset = state.lyricOffsetMs != 0;
    final duration =
        Motion.reduced(context) ? Duration.zero : const Duration(milliseconds: 180);

    Text line(String text, {required bool active}) => Text(
          text,
          textAlign: align,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MeiloType.style(
            size: active ? size : size * 0.68,
            weight: active ? FontWeight.w600 : FontWeight.w500,
            lineHeight: (active ? size * 1.34 : size * 0.68 * 1.35) /
                (active ? size : size * 0.68),
            tracking: tracking,
            fontFamily: font,
            color: active
                ? MeiloSkin.text(dark)
                : MeiloSkin.sub(dark).withValues(alpha: 0.62),
          ),
        );

    return Semantics(
      label: '歌词实时预览',
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: dark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.035),
            borderRadius: BorderRadius.circular(IosKit.cardRadius),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      '实时预览',
                      style: MeiloType.caption1(tracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                    const Spacer(),
                    AnimatedOpacity(
                      opacity: hasOffset ? 1 : 0,
                      duration: duration,
                      child: AnimatedScale(
                        scale: hasOffset ? 1 : 0.92,
                        duration: duration,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: dark
                                ? Colors.white.withValues(alpha: 0.12)
                                : Colors.black.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            '偏移 $offset',
                            style: MeiloType.footnote(tracking).copyWith(
                              color: MeiloSkin.sub(dark),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                line('让每一个字都落在心跳上', active: true),
                const SizedBox(height: 4),
                line('这一句唱完，下一句就会亮起', active: false),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 32dp 的中性胶囊按钮：只做「一步」的加减，不做选中态。
class _OffsetChip extends StatelessWidget {
  const _OffsetChip({
    required this.label,
    required this.dark,
    required this.onTap,
    required this.semanticLabel,
  });

  final String label;
  final bool dark;
  final VoidCallback onTap;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: dark
                ? Colors.white.withValues(alpha: 0.12)
                : Colors.black.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            label,
            style: MeiloType.footnote(tracking).copyWith(
              color: MeiloSkin.text(dark),
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
