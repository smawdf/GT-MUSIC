// `ShareBridge.clipboardWriter` 是故意留出的可注入剪贴板出口，供桌面兜底与单测。
// ignore_for_file: invalid_use_of_visible_for_testing_member

/// 「音乐回忆」海报分享弹层。
///
/// 三种可切换的海报风格共用同一张 [RepaintBoundary]，系统分享图片与保存相册
/// 都从它导出 PNG；系统分享文字 / 复制文字复用调用方生成的战报文本。
/// 平台能力统一经 [ShareBridge]；不可用时的兜底（临时 PNG、剪贴板）也在桥接层。
library;

import 'dart:typed_data' show Uint8List;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show ClipboardData;

import '../core/meilo_accent.dart';
import '../core/motion.dart' show Motion;
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/share_bridge.dart' show ShareBridge;
import '../listening_stats.dart' show ReplaySummary;
import '../models.dart' show CoverPalette;
import 'common.dart' show CoverArt;
import 'ios/app_icons.dart' show AppIcons;
import 'ios/kit.dart'
    show IosKit, IosSegmented, iosAccent, iosTracking;
import 'ios/sheet.dart'
    show IosSheetGrip, IosSheetPlate, iosSheetHeight, showIosModalSheet;
import 'sheet.dart' show sheetTheme;
import 'toast.dart' show showToast;

/// 海报渲染边界与四个分享动作的 stable key。
const Key kReplaySharePosterKey = ValueKey<String>('replay-share-poster');
const Key kReplayShareSystemImageKey =
    ValueKey<String>('replay-share-system-image');
const Key kReplayShareSaveKey = ValueKey<String>('replay-share-save');
const Key kReplayShareSystemTextKey =
    ValueKey<String>('replay-share-system-text');
const Key kReplayShareCopyKey = ValueKey<String>('replay-share-copy');

/// 三种海报风格。
enum ReplayPosterStyle {
  shimmer('流光卡片'),
  vinyl('深邃黑胶'),
  postcard('极简明信片');

  const ReplayPosterStyle(this.label);
  final String label;
}

/// 打开音乐回忆分享弹层。
Future<void> showReplayShareSheet({
  required BuildContext context,
  required ReplaySummary summary,
  required String periodLabel,
  required String reportText,
  required bool dark,
  CoverPalette? palette,
}) {
  return showIosModalSheet<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: iosSheetHeight(ctx)),
      child: IosSheetPlate(
        dark: dark,
        child: SafeArea(
          top: false,
          child: Theme(
            data: sheetTheme(dark),
            child: ReplayShareSheet(
              summary: summary,
              periodLabel: periodLabel,
              reportText: reportText,
              dark: dark,
              palette: palette,
            ),
          ),
        ),
      ),
    ),
  );
}

/// 海报预览 + 风格切换 + 四种分享动作的面板。
class ReplayShareSheet extends StatefulWidget {
  const ReplayShareSheet({
    super.key,
    required this.summary,
    required this.periodLabel,
    required this.reportText,
    required this.dark,
    this.palette,
  });

  final ReplaySummary summary;
  final String periodLabel;
  final String reportText;
  final bool dark;
  final CoverPalette? palette;

  @override
  State<ReplayShareSheet> createState() => _ReplayShareSheetState();
}

class _ReplayShareSheetState extends State<ReplayShareSheet> {
  final GlobalKey _posterKey = GlobalKey(debugLabel: 'replay-share-export');
  int _style = 0;
  bool _busy = false;

  String get _title => 'GT MUSIC · 音乐回忆 · ${widget.periodLabel}';

  Future<Uint8List?> _capture() =>
      ShareBridge.captureBoundaryPng(_posterKey);

  Future<void> _guard(Future<void> Function() action) async {
    if (_busy || !mounted) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareImage() => _guard(() async {
    final png = await _capture();
    if (png == null) return;
    final ok = await ShareBridge.shareImage(
      png,
      title: '我的音乐回忆',
      text: widget.reportText,
    );
    if (!ok) {
      final file = await ShareBridge.writeTempPng(png);
      showToast(
        file == null ? '海报分享失败' : '系统暂不支持图片分享，已保存海报到临时目录',
      );
    }
  });

  Future<void> _saveImage() => _guard(() async {
    final png = await _capture();
    if (png == null) return;
    final ok = await ShareBridge.saveImage(png);
    if (ok) {
      showToast('回忆海报已保存到相册');
    } else {
      await ShareBridge.writeTempPng(png);
    }
  });

  Future<void> _shareText() => _guard(() async {
    final ok = await ShareBridge.shareText(
      title: '我的音乐回忆',
      text: widget.reportText,
    );
    if (!ok) {
      await ShareBridge.clipboardWriter(
        ClipboardData(text: widget.reportText),
      );
    }
  });

  Future<void> _copyText() => _guard(() async {
    await ShareBridge.clipboardWriter(ClipboardData(text: widget.reportText));
    showToast('音乐回忆已复制到剪贴板');
  });

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    final accent = widget.palette?.accent ?? iosAccent(context);
    final disabled = _busy;
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          IosKit.rowInset,
          8,
          IosKit.rowInset,
          IosKit.rowInset,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: IosSheetGrip()),
            const SizedBox(height: 12),
            Text(
              '分享音乐回忆',
              textAlign: TextAlign.center,
              style: MeiloType.title3(tracking)
                  .copyWith(color: MeiloSkin.text(widget.dark)),
            ),
            const SizedBox(height: 14),
            IosSegmented(
              labels: ReplayPosterStyle.values.map((s) => s.label).toList(),
              selected: _style,
              onChanged: (i) {
                if (disabled || i == _style) return;
                setState(() => _style = i);
              },
            ),
            const SizedBox(height: 18),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: KeyedSubtree(
                  key: kReplaySharePosterKey,
                  child: RepaintBoundary(
                    key: _posterKey,
                    child: AnimatedSwitcher(
                      duration: Motion.reduced(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 260),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: child,
                      ),
                      child: _ReplayPoster(
                        key: ValueKey<int>(_style),
                        summary: widget.summary,
                        title: _title,
                        style: ReplayPosterStyle.values[_style],
                        dark: widget.dark,
                        accent: accent,
                        palette: widget.palette,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            _ActionButton(
              key: kReplayShareSystemImageKey,
              icon: AppIcons.share,
              label: '分享海报',
              primary: true,
              accent: accent,
              dark: widget.dark,
              onTap: disabled ? null : _shareImage,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _ActionButton(
                    key: kReplayShareSaveKey,
                    icon: AppIcons.download,
                    label: '保存相册',
                    accent: accent,
                    dark: widget.dark,
                    onTap: disabled ? null : _saveImage,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _ActionButton(
                    key: kReplayShareSystemTextKey,
                    icon: AppIcons.share,
                    label: '分享文字',
                    accent: accent,
                    dark: widget.dark,
                    onTap: disabled ? null : _shareText,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _ActionButton(
              key: kReplayShareCopyKey,
              icon: AppIcons.copy,
              label: '复制文字',
              accent: accent,
              dark: widget.dark,
              onTap: disabled ? null : _copyText,
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    super.key,
    required this.icon,
    required this.label,
    this.primary = false,
    required this.accent,
    required this.dark,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool primary;
  final Color accent;
  final bool dark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return FilledButton(
      key: key,
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: primary ? accent : MeiloSkin.elevated(dark),
        foregroundColor: primary
            ? MeiloAccent.content(accent)
            : MeiloSkin.text(dark),
        minimumSize: const Size.fromHeight(46),
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Text(
            label,
            style: MeiloType.body(tracking).copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _ReplayPoster extends StatelessWidget {
  const _ReplayPoster({
    super.key,
    required this.summary,
    required this.title,
    required this.style,
    required this.dark,
    required this.accent,
    this.palette,
  });

  final ReplaySummary summary;
  final String title;
  final ReplayPosterStyle style;
  final bool dark;
  final Color accent;
  final CoverPalette? palette;

  static const List<Color> _shimmer = <Color>[
    Color(0xFF4B3FE0),
    Color(0xFF7638D8),
    Color(0xFFC8285D),
  ];

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    final vinyl = style == ReplayPosterStyle.vinyl;
    final postcard = style == ReplayPosterStyle.postcard;
    final colors = switch (style) {
      ReplayPosterStyle.shimmer => _shimmer,
      ReplayPosterStyle.vinyl => <Color>[
        const Color(0xFF151515),
        Color.lerp(const Color(0xFF151515), accent, 0.28)!,
        const Color(0xFF272727),
      ],
      ReplayPosterStyle.postcard => <Color>[
        palette?.base ?? const Color(0xFFF7F5F0),
        palette?.deep ?? const Color(0xFFECE7DD),
        palette?.accent ?? const Color(0xFFE23A4A),
      ],
    };
    final textColor = vinyl || style == ReplayPosterStyle.shimmer
        ? Colors.white
        : const Color(0xFF1C1C1E);
    final subColor = postcard
        ? const Color(0xB31C1C1E)
        : const Color(0xD9FFFFFF);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(vinyl ? 22 : IosKit.cardRadius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        boxShadow: vinyl
            ? <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ]
            : const <BoxShadow>[],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 2,
            style: MeiloType.caption1(tracking).copyWith(color: subColor),
          ),
          const SizedBox(height: 18),
          Text(
            '你的总聆听时长',
            style: MeiloType.subheadline(tracking).copyWith(color: subColor),
          ),
          const SizedBox(height: 6),
          Text(
            summary.formattedTotalTime,
            style: MeiloType.style(
              size: postcard ? 34 : 42,
              lineHeight: postcard ? 42 : 50,
              weight: FontWeight.w700,
              tracking: tracking,
              color: textColor,
              tabular: true,
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              _Metric(
                value: '${summary.totalPlays}',
                label: '次播放',
                color: textColor,
                subColor: subColor,
              ),
              _Metric(
                value: '${summary.uniqueTracks}',
                label: '首曲目',
                color: textColor,
                subColor: subColor,
              ),
              _Metric(
                value: '${summary.uniqueArtists}',
                label: '位歌手',
                color: textColor,
                subColor: subColor,
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            '最常听单曲 TOP 3',
            style: MeiloType.caption1(tracking).copyWith(color: subColor),
          ),
          const SizedBox(height: 10),
          if (summary.topTracks.isEmpty)
            Text('还没有足够的歌曲数据', style: MeiloType.footnote(tracking).copyWith(color: subColor))
          else
            ...summary.topTracks.take(3).map(
              (track) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: CoverArt(url: track.cover, size: 40, radius: 6),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeiloType.footnote(tracking).copyWith(
                              color: textColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeiloType.caption2(tracking).copyWith(
                              color: subColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: textColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${track.playCount} 次',
                        style: MeiloType.caption2(tracking).copyWith(
                          color: textColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (summary.topArtists.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '最常听歌手 · ${summary.topArtists.first.artist}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.footnote(tracking).copyWith(color: subColor),
            ),
          ],
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              'GT Music',
              style: MeiloType.caption1(tracking).copyWith(color: subColor),
            ),
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.value,
    required this.label,
    required this.color,
    required this.subColor,
  });

  final String value;
  final String label;
  final Color color;
  final Color subColor;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: MeiloType.withTabular(
              MeiloType.style(
                size: 20,
                lineHeight: 24,
                weight: FontWeight.w700,
                tracking: tracking,
                color: color,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: MeiloType.caption2(tracking).copyWith(color: subColor),
          ),
        ],
      ),
    );
  }
}
