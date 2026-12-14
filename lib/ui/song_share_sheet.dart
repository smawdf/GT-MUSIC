/// 「歌曲分享」：三款海报卡面 + 系统分享图 / 存相册 / 分享文字 / 复制信息。
///
/// 所有系统能力统一走 [ShareBridge]；桌面 / 单测下 MethodChannel 缺席时
/// 自动写临时 PNG / 剪贴板兜底，绝不抛异常。海报本体是一颗
/// [RepaintBoundary]，稳定 key 便于单测与像素导出共用。
library;

import 'dart:typed_data' show Uint8List;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show ClipboardData;

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/share_bridge.dart';
import '../models.dart' show CoverPalette;
import 'common.dart' show CoverArt;
import 'ios/app_icons.dart' show AppIcons;
import 'ios/kit.dart' show IosSegmented;
import 'ios/sheet.dart'
    show IosSheetGrip, IosSheetPlate, iosSheetHeight, showIosModalSheet;
import 'sheet.dart' show sheetTheme;
import 'toast.dart' show showToast;

/// 海报卡 / 四个操作的稳定 key（单测与调用方共用）。
const Key kSongSharePosterKey = ValueKey<String>('song-share-poster');
const Key kSongShareSystemImageKey = ValueKey<String>('song-share-system-image');
const Key kSongShareSaveKey = ValueKey<String>('song-share-save');
const Key kSongShareSystemTextKey = ValueKey<String>('song-share-system-text');
const Key kSongShareCopyKey = ValueKey<String>('song-share-copy');

/// 三款卡面：封面弥散 / 液态黑胶 / 极简明信片。
enum _PosterStyle {
  diffuse('封面弥散'),
  vinyl('液态黑胶'),
  postcard('极简明信片');

  const _PosterStyle(this.label);
  final String label;
}

/// 打开歌曲分享抽屉。所有分享参数都是可选的，缺省时海报仍有兜底文案。
Future<void> showSongShareSheet({
  required BuildContext context,
  required String title,
  String artist = '',
  String coverUrl = '',
  String rid = '',
  String qualityLabel = '',
  String platformLabel = '',
  CoverPalette? palette,
  required bool dark,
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
            child: SongShareSheet(
              title: title,
              artist: artist,
              coverUrl: coverUrl,
              rid: rid,
              qualityLabel: qualityLabel,
              platformLabel: platformLabel,
              palette: palette,
              dark: dark,
            ),
          ),
        ),
      ),
    ),
  );
}

/// 可单测的歌曲分享面板本体。
class SongShareSheet extends StatefulWidget {
  const SongShareSheet({
    super.key,
    required this.title,
    this.artist = '',
    this.coverUrl = '',
    this.rid = '',
    this.qualityLabel = '',
    this.platformLabel = '',
    this.palette,
    required this.dark,
  });

  final String title;
  final String artist;
  final String coverUrl;
  final String rid;
  final String qualityLabel;
  final String platformLabel;
  final CoverPalette? palette;
  final bool dark;

  @override
  State<SongShareSheet> createState() => _SongShareSheetState();
}

class _SongShareSheetState extends State<SongShareSheet> {
  // 海报边界必须用 GlobalKey 才能取到 RenderRepaintBoundary；stable key
  // kSongSharePosterKey 只是给外部查找用的 ValueKey，不能反过来 cast。
  final GlobalKey _posterKey = GlobalKey(debugLabel: 'song-share-export');
  var _style = 0;
  bool _busy = false;

  CoverPalette get _palette => widget.palette ?? CoverPalette.fallback;

  String get _shareTextValue => ShareBridge.buildSongShareText(
    title: widget.title,
    artist: widget.artist,
    rid: widget.rid,
    qualityLabel: widget.qualityLabel,
    platformLabel: widget.platformLabel,
  );

  Future<void> _guard(Future<void> Function() action) async {
    if (_busy) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List?> _capture() =>
      ShareBridge.captureBoundaryPng(_posterKey);

  Future<void> _shareImage() => _guard(() async {
    final png = await _capture();
    if (png == null || png.isEmpty) {
      showToast('海报生成失败，请重试');
      return;
    }
    final ok = await ShareBridge.shareImage(
      png,
      title: widget.title,
      text: _shareTextValue,
    );
    if (!ok) {
      final file = await ShareBridge.writeTempPng(png);
      showToast(
        file == null ? '当前设备不支持系统分享' : '已保存到临时目录：${file.path}',
      );
    }
  });

  Future<void> _saveImage() => _guard(() async {
    final png = await _capture();
    if (png == null || png.isEmpty) {
      showToast('海报生成失败，请重试');
      return;
    }
    final ok = await ShareBridge.saveImage(png);
    if (ok) {
      showToast('海报已保存到相册');
      return;
    }
    final file = await ShareBridge.writeTempPng(png, prefix: 'gt_music_poster');
    showToast(
      file == null ? '当前设备不支持保存相册' : '已保存到临时目录：${file.path}',
    );
  });

  Future<void> _shareText() => _guard(() async {
    final ok = await ShareBridge.shareText(
      title: widget.title,
      text: _shareTextValue,
    );
    if (!ok) {
      // ignore: invalid_use_of_visible_for_testing_member
      await ShareBridge.clipboardWriter(ClipboardData(text: _shareTextValue));
      showToast('当前设备不支持分享文字，信息已复制');
    }
  });

  Future<void> _copyInfo() => _guard(() async {
    // ignore: invalid_use_of_visible_for_testing_member
    await ShareBridge.clipboardWriter(ClipboardData(text: _shareTextValue));
    showToast('歌曲信息已复制');
  });

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    final ink = MeiloSkin.text(widget.dark);
    final sub = MeiloSkin.sub(widget.dark);
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const IosSheetGrip(),
            const SizedBox(height: 14),
            Text(
              '分享歌曲',
              textAlign: TextAlign.center,
              style: MeiloType.style(size: 17, weight: FontWeight.w600, color: ink),
            ),
            const SizedBox(height: 16),
            IosSegmented(
              labels: const ['封面弥散', '液态黑胶', '极简明信片'],
              selected: _style,
              onChanged: (i) => setState(() => _style = i),
            ),
            const SizedBox(height: 20),
            Center(
              child: KeyedSubtree(
                key: kSongSharePosterKey,
                child: RepaintBoundary(
                  key: _posterKey,
                  child: AnimatedSwitcher(
                    duration: reduced ? Duration.zero : Motion.base,
                    switchInCurve: Motion.enter,
                    switchOutCurve: Motion.exit,
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: child,
                    ),
                    child: _buildPoster(_PosterStyle.values[_style]),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            _ActionButton(
              key: kSongShareSystemImageKey,
              icon: AppIcons.share,
              label: '分享海报',
              primary: true,
              dark: widget.dark,
              onTap: _shareImage,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _ActionButton(
                    key: kSongShareSaveKey,
                    icon: AppIcons.restore,
                    label: '保存相册',
                    dark: widget.dark,
                    onTap: _saveImage,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _ActionButton(
                    key: kSongShareSystemTextKey,
                    icon: AppIcons.share,
                    label: '分享文字',
                    dark: widget.dark,
                    onTap: _shareText,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _ActionButton(
              key: kSongShareCopyKey,
              icon: AppIcons.copy,
              label: '复制信息',
              dark: widget.dark,
              onTap: _copyInfo,
            ),
            const SizedBox(height: 12),
            Text(
              _shareTextValue,
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.style(size: 12, color: sub),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPoster(_PosterStyle style) {
    final palette = _palette;
    final accent = palette.accent;
    final size = 260.0;
    Widget cover(double side, double radius) => CoverArt(
      url: widget.coverUrl,
      size: side,
      radius: radius,
      placeholderColor: accent.withValues(alpha: 0.25),
    );
    final title = widget.title.trim().isEmpty ? '未知歌曲' : widget.title.trim();
    final meta = <String>[
      if (widget.platformLabel.trim().isNotEmpty) widget.platformLabel.trim(),
      if (widget.qualityLabel.trim().isNotEmpty) widget.qualityLabel.trim(),
    ].join('  ·  ');

    return SizedBox(
      key: ValueKey<String>('song-poster-${style.name}'),
      width: size,
      height: size + 96,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: style == _PosterStyle.postcard
                  ? <Color>[Colors.white, const Color(0xFFF3F0EB)]
                  : <Color>[palette.base, palette.deep],
            ),
          ),
          child: Stack(
            children: [
              if (style == _PosterStyle.diffuse) ...[
                Positioned(
                  left: -30,
                  top: -40,
                  child: Opacity(
                    opacity: 0.55,
                    child: cover(180, 90),
                  ),
                ),
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[
                          Colors.transparent,
                          palette.deep.withValues(alpha: 0.9),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (style == _PosterStyle.vinyl)
                      Center(
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Container(
                              width: 176,
                              height: 176,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(
                                  colors: <Color>[
                                    Colors.black.withValues(alpha: 0.85),
                                    const Color(0xFF0B0B0D),
                                  ],
                                  stops: const <double>[0.55, 1],
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: ClipOval(child: cover(136, 68)),
                              ),
                            ),
                            Container(
                              width: 16,
                              height: 16,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: palette.base,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.7),
                                  width: 1,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else if (style == _PosterStyle.postcard)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: cover(216, 14),
                      )
                    else
                      const SizedBox(height: 176),
                    const SizedBox(height: 14),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.style(
                        size: 21,
                        weight: FontWeight.w700,
                        color: style == _PosterStyle.postcard
                            ? const Color(0xFF1C1C1E)
                            : Colors.white,
                      ),
                    ),
                    if (widget.artist.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        widget.artist.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeiloType.style(
                          size: 13,
                          color: style == _PosterStyle.postcard
                              ? const Color(0xFF6B6B70)
                              : Colors.white.withValues(alpha: 0.82),
                        ),
                      ),
                    ],
                    const Spacer(),
                    Row(
                      children: [
                        if (meta.isNotEmpty)
                          Expanded(
                            child: Text(
                              meta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeiloType.style(
                                size: 11,
                                color: style == _PosterStyle.postcard
                                    ? const Color(0xFF8A8A8E)
                                    : Colors.white.withValues(alpha: 0.75),
                              ),
                            ),
                          )
                        else
                          const Spacer(),
                        if (widget.qualityLabel.trim().isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              widget.qualityLabel.trim(),
                              style: MeiloType.style(
                                size: 10,
                                weight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 13,
                          color: style == _PosterStyle.postcard
                              ? const Color(0xFF8A8A8E)
                              : Colors.white.withValues(alpha: 0.7),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'GT Music',
                          style: MeiloType.style(
                            size: 11,
                            weight: FontWeight.w600,
                            color: style == _PosterStyle.postcard
                                ? const Color(0xFF8A8A8E)
                                : Colors.white.withValues(alpha: 0.7),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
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
    required this.dark,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final bool dark;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: primary
          ? const Color(0xFFE23A4A)
          : MeiloSkin.elevated(dark),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 13),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: primary ? Colors.white : MeiloSkin.text(dark),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: MeiloType.style(
                  size: 14,
                  weight: FontWeight.w600,
                  color: primary ? Colors.white : MeiloSkin.text(dark),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
