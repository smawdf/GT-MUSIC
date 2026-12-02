/// Apple Music 风格「歌词选句 → 海报卡」。
///
/// 契约：
/// - 最多选 [kMaxShareLyricLines] 句（与 Apple Music 一致），超出只提示、不追加；
/// - 选中句永远按歌词原始时间顺序排布，和点击先后无关；
/// - 长按单行复制是 [LyricsPane] 的老行为，这里只新增入口，不碰那一条路径；
/// - 图标只走 [AppIcons]，颜色只走 [MeiloSkin] / 封面取色板。
library;

import 'dart:async' show unawaited;
import 'dart:io' show Directory, File, Platform;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, MethodChannel, MissingPluginException;

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../models.dart';
import '../music_lyrics.dart';
import 'common.dart' show CoverArt;
import 'ios/app_icons.dart';
import 'ios/kit.dart' show IosSwitch;
import 'ios/sheet.dart' show IosSheetGrip, IosSheetPlate, iosSheetHeight;
import 'sheet.dart' show sheetTheme;
import 'toast.dart' show showToast;

/// Apple Music 的歌词海报最多选 5 句。
const int kMaxShareLyricLines = 5;

/// 海报卡的稳定 key（单测与导出共用）。
const Key kLyricSharePosterKey = ValueKey<String>('lyric-share-poster');

/// 保存图片 / 复制文字 / 系统分享海报的键。
const Key kLyricShareSaveKey = ValueKey<String>('lyric-share-save');
const Key kLyricShareCopyKey = ValueKey<String>('lyric-share-copy');
const Key kLyricShareSystemKey = ValueKey<String>('lyric-share-system-btn');

/// 系统分享处理器：把海报 PNG 交给 OS（保存相册 + 唤起分享面板）。
///
/// 返回 true 表示系统已接手；false 表示走兜底（写临时目录 + toast）。
typedef LyricShareSystemHandler =
    Future<bool> Function(Uint8List pngBytes, String title, String text);

/// 海报卡右上角「已选 N/5 句」的键。
const Key kLyricShareCountKey = ValueKey<String>('lyric-share-count');

/// 把选中的歌词行按原始时间顺序排好。
///
/// [selected] 是行下标集合（点击顺序无关），[lines] 是时间升序的歌词表。
/// 这里只做过滤，不排序集合本身 —— 顺序完全由 [lines] 决定。
List<LyricLine> orderedSelectedLines(
  List<LyricLine> lines,
  Set<int> selected,
) {
  final out = <LyricLine>[];
  for (var i = 0; i < lines.length; i++) {
    if (selected.contains(i)) out.add(lines[i]);
  }
  return out;
}

/// 导出回调：给出海报渲染出的 PNG 字节。注入点方便单测断言字节非空。
typedef LyricSharePngExporter = Future<Uint8List> Function();

/// 默认系统分享：走 MainActivity 的 MethodChannel。
///
/// 插件没注册（桌面 / 测试 / 老版本）时返回 false，调用方据此回落，绝不抛。
Future<bool> defaultLyricShareSystem(
  Uint8List pngBytes,
  String title,
  String text,
) async {
  try {
    final ok = await const MethodChannel('com.yg.gt_listen/share')
        .invokeMethod<bool>('shareImage', <String, Object>{
      'bytes': pngBytes,
      'title': title,
      'text': text,
    });
    return ok ?? false;
  } on MissingPluginException {
    return false;
  } catch (_) {
    return false;
  }
}

/// 打开「制作歌词分享卡」。
///
/// [initialIndex] 默认预选当前正在唱的那一句；越界（含 -1）则预选第 0 句。
/// [onExportPng] 非空时点「保存图片」只调它（测试断言字节），否则走真实
/// `RepaintBoundary.toImage(pixelRatio: 3.0)` 写系统临时目录并提示路径。
Future<void> showLyricShareSheet({
  required BuildContext context,
  required String title,
  required String artist,
  required String coverUrl,
  required CoverPalette palette,
  required List<LyricLine> lines,
  int initialIndex = 0,
  required bool dark,
  LyricSharePngExporter? onExportPng,
  LyricShareSystemHandler? onSystemShare,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    isScrollControlled: true,
    useRootNavigator: false,
    builder: (ctx) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: iosSheetHeight(ctx)),
        child: IosSheetPlate(
          dark: dark,
          child: Theme(
            data: sheetTheme(dark),
            child: LyricShareSheet(
              title: title,
              artist: artist,
              coverUrl: coverUrl,
              palette: palette,
              lines: lines,
              initialIndex: initialIndex,
              dark: dark,
              onExportPng: onExportPng,
              onSystemShare: onSystemShare,
            ),
          ),
        ),
      ),
    ),
  );
}

/// 选句 + 实时海报预览的一体化面板。
class LyricShareSheet extends StatefulWidget {
  const LyricShareSheet({
    super.key,
    required this.title,
    required this.artist,
    required this.coverUrl,
    required this.palette,
    required this.lines,
    this.initialIndex = 0,
    required this.dark,
    this.onExportPng,
    this.onSystemShare,
  });

  final String title;
  final String artist;
  final String coverUrl;
  final CoverPalette palette;
  final List<LyricLine> lines;
  final int initialIndex;
  final bool dark;
  final LyricSharePngExporter? onExportPng;
  final LyricShareSystemHandler? onSystemShare;

  @override
  State<LyricShareSheet> createState() => _LyricShareSheetState();
}

class _LyricShareSheetState extends State<LyricShareSheet> {
  /// 全局 key 挂在海报外的 RepaintBoundary 上，导出时定位渲染盒子。
  final GlobalKey _posterBoundary = GlobalKey(debugLabel: 'lyric-share-export');

  late final Set<int> _selected;
  bool _showTranslation = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final i = widget.initialIndex;
    final initial = (i >= 0 && i < widget.lines.length) ? i : 0;
    _selected = <int>{if (widget.lines.isNotEmpty) initial};
  }

  List<LyricLine> get _ordered => orderedSelectedLines(widget.lines, _selected);

  void _toggle(int index) {
    setState(() {
      if (_selected.contains(index)) {
        _selected.remove(index);
      } else if (_selected.length >= kMaxShareLyricLines) {
        showToast('最多选择 5 句歌词');
        return;
      } else {
        _selected.add(index);
      }
    });
  }

  String _plainText() {
    final b = StringBuffer()
      ..writeln(widget.title)
      ..writeln('— ${widget.artist}')
      ..writeln();
    for (final line in _ordered) {
      b.writeln(line.text);
      final tr = line.translation;
      if (_showTranslation && tr != null && tr.trim().isNotEmpty) {
        b.writeln(tr);
      }
    }
    return b.toString().trimRight();
  }

  void _copy() {
    unawaited(Clipboard.setData(ClipboardData(text: _plainText())));
    showToast('已复制歌词');
  }

  Future<Uint8List> _exportPng() async {
    final injected = widget.onExportPng;
    if (injected != null) return injected();
    final boundary = _posterBoundary.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) {
      throw StateError('海报卡还没画出来');
    }
    final image = await boundary.toImage(pixelRatio: 3.0);
    try {
      final byteData = await image.toByteData(format: ImageByteFormat.png);
      if (byteData == null) throw StateError('PNG 导出失败');
      return byteData.buffer.asUint8List();
    } finally {
      // ui.Image 持有原生纹理：不释放的话每导出一次就漏一张 3x 海报，
      // 连点几次「保存图片」就能把内存顶到 OOM。
      image.dispose();
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final bytes = await _exportPng();
      // 权限失败一律回落到临时目录：绝不因为写不进相册把页面炸掉。
      Directory dir;
      try {
        dir = Directory.systemTemp;
      } catch (_) {
        dir = Directory.current;
      }
      final name = 'lyric-${DateTime.now().millisecondsSinceEpoch}.png';
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(bytes, flush: true);
      showToast('歌词海报已保存：${file.path}');
    } catch (_) {
      showToast('歌词海报保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 系统分享：先把 PNG 交给 OS handler（保存相册 + 唤起 chooser）；
  /// 返回 false 就回落到原来的「写临时目录 + toast」，绝不沉默失败。
  Future<void> _shareSystem() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final bytes = await _exportPng();
      final handler = widget.onSystemShare ?? defaultLyricShareSystem;
      final ok = await handler(bytes, widget.title, _plainText());
      // 只有「系统没接手」(false) 才回落。`!mounted` 不构成回落条件：
      // 面板已经被关掉还去写文件、再弹一条没人看得见的 toast，纯属白费。
      if (!ok) {
        // 回落：把字节写进临时目录并给出路径提示。
        Directory dir;
        try {
          dir = Directory.systemTemp;
        } catch (_) {
          dir = Directory.current;
        }
        final name = 'lyric-${DateTime.now().millisecondsSinceEpoch}.png';
        final file = File('${dir.path}${Platform.pathSeparator}$name');
        await file.writeAsBytes(bytes, flush: true);
        if (mounted) showToast('歌词海报已保存：${file.path}');
      }
    } catch (_) {
      if (mounted) showToast('歌词海报分享失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ink = MeiloSkin.text(widget.dark);
    final sub = MeiloSkin.sub(widget.dark);
    final selected = _ordered;
    // 强调色要按这张表的深浅解一次：浅色主题下直接用封面取色会调出近黑，
    // 勾选圆点、选中行文字与底部三颗按钮全糊在深色卡片上看不清。
    final accent = MeiloAccent.resolve(
      widget.palette.accent,
      isDark: widget.dark,
    );
    // 一句都没选时（用户把预选那句点掉了）海报是空的：三个动作全部禁用，
    // 否则「保存图片」导出的是一张只有歌名的空白卡。
    final hasSelection = _selected.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IosSheetGrip(dark: widget.dark),
        SizedBox(
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Text(
                '制作歌词分享卡',
                style: MeiloType.style(
                  size: 17,
                  weight: FontWeight.w600,
                  color: ink,
                ),
              ),
              Positioned(
                right: 16,
                child: Text(
                  '已选 ${_selected.length}/$kMaxShareLyricLines 句',
                  key: kLyricShareCountKey,
                  style: MeiloType.footnote(0.7).copyWith(color: sub),
                ),
              ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 海报卡：RepaintBoundary 与稳定 key 是导出与单测共用的锚点。
                RepaintBoundary(
                  key: _posterBoundary,
                  child: LyricSharePosterCard(
                    key: kLyricSharePosterKey,
                    title: widget.title,
                    artist: widget.artist,
                    coverUrl: widget.coverUrl,
                    palette: widget.palette,
                    lines: selected,
                    showTranslation: _showTranslation,
                    dark: widget.dark,
                  ),
                ),
                const SizedBox(height: 16),
                IosGroupedCardLike(
                  dark: widget.dark,
                  child: IosSwitchRow(
                    label: '显示译文',
                    value: _showTranslation,
                    dark: widget.dark,
                    onChanged: (v) => setState(() => _showTranslation = v),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '挑选要放进海报的歌词（最多 $kMaxShareLyricLines 句）',
                  style: MeiloType.footnote(0.7).copyWith(color: sub),
                ),
                const SizedBox(height: 8),
                IosGroupedCardLike(
                  dark: widget.dark,
                  child: Column(
                    children: [
                      for (var i = 0; i < widget.lines.length; i++)
                        _LyricPickRow(
                          line: widget.lines[i],
                          index: i,
                          selected: _selected.contains(i),
                          showTranslation: _showTranslation,
                          dark: widget.dark,
                          accent: accent,
                          onTap: () => _toggle(i),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: MeiloSkin.hairline(widget.dark)),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: _ActionButton(
                  key: kLyricShareSystemKey,
                  icon: AppIcons.share,
                  label: '分享海报',
                  dark: widget.dark,
                  accent: accent,
                  onTap: (_saving || !hasSelection) ? null : _shareSystem,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ActionButton(
                  key: kLyricShareSaveKey,
                  icon: AppIcons.image,
                  label: '保存图片',
                  dark: widget.dark,
                  accent: accent,
                  onTap: (_saving || !hasSelection) ? null : _save,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ActionButton(
                  key: kLyricShareCopyKey,
                  icon: AppIcons.copy,
                  label: '复制文字',
                  dark: widget.dark,
                  accent: accent,
                  onTap: hasSelection ? _copy : null,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Apple Music 风格海报卡：22dp 圆角、斜向柔和双色渐变、白色高对比文字。
class LyricSharePosterCard extends StatelessWidget {
  const LyricSharePosterCard({
    super.key,
    required this.title,
    required this.artist,
    required this.coverUrl,
    required this.palette,
    required this.lines,
    required this.showTranslation,
    required this.dark,
  });

  final String title;
  final String artist;
  final String coverUrl;
  final CoverPalette palette;
  final List<LyricLine> lines;
  final bool showTranslation;
  final bool dark;

  /// 让白字始终压得住底：深色底压暗，浅色底也往深里走一档。
  static Color _safeBase(Color c, {required bool dark}) {
    final hsl = HSLColor.fromColor(c);
    final targetL = dark ? 0.24 : 0.34;
    return hsl
        .withLightness(hsl.lightness > targetL ? targetL : hsl.lightness)
        .withSaturation((hsl.saturation * 0.92).clamp(0.0, 1.0))
        .toColor();
  }

  @override
  Widget build(BuildContext context) {
    final base = _safeBase(palette.accent, dark: dark);
    final second = _safeBase(
      palette.accent2 ?? palette.deep,
      dark: dark,
    );
    final white = Colors.white;

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 260),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[base, second],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CoverArt(
                    url: coverUrl,
                    size: 48,
                    radius: 10,
                    // 海报以 3x 像素比导出，解码尺寸给到 360 才能让封面在
                    // 导出卡片里保持锐利；逻辑排版尺寸（size/radius）不变。
                    decodeSize: 360,
                    placeholderColor: base,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.style(
                            size: 16,
                            weight: FontWeight.w600,
                            color: white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.style(
                            size: 13,
                            color: white.withValues(alpha: 0.78),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final line in lines) ...[
                    Text(
                      line.text,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.style(
                        size: 22,
                        weight: FontWeight.w700,
                        lineHeight: 30,
                        color: white,
                      ),
                    ),
                    if (showTranslation &&
                        line.translation != null &&
                        line.translation!.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        line.translation!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MeiloType.style(
                          size: 14,
                          lineHeight: 19,
                          color: white.withValues(alpha: 0.75),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    AppIcons.musicNote,
                    size: 14,
                    color: white.withValues(alpha: 0.65),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'gt_music',
                    style: MeiloType.style(
                      size: 12,
                      weight: FontWeight.w500,
                      color: white.withValues(alpha: 0.65),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 设置表里那种圆角分组卡（本文件私有，避免为一张小卡再开一个通用文件）。
class IosGroupedCardLike extends StatelessWidget {
  const IosGroupedCardLike({super.key, required this.dark, required this.child});

  final bool dark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        // 与抽屉里其它卡片同一套色：玻璃态走柔和半透明叠层（让底下流光透
        // 上来），纯色态才用不透明卡面。直接写 `MeiloSkin.card` 在玻璃抽屉
        // 里会出现一块比周围暗一档的实心板。
        color: IosSheetPlate.cardColor(context, dark),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: IosSheetPlate.cardDividerColor(context, dark),
          width: 0.5,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: child,
      ),
    );
  }
}

class IosSwitchRow extends StatelessWidget {
  const IosSwitchRow({
    super.key,
    required this.label,
    required this.value,
    required this.dark,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final bool dark;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: MeiloType.body(0.7).copyWith(color: MeiloSkin.text(dark)),
            ),
          ),
          IosSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _LyricPickRow extends StatelessWidget {
  const _LyricPickRow({
    required this.line,
    required this.index,
    required this.selected,
    required this.showTranslation,
    required this.dark,
    required this.accent,
    required this.onTap,
  });

  final LyricLine line;
  final int index;
  final bool selected;
  final bool showTranslation;
  final bool dark;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = MeiloSkin.text(dark);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 22,
              height: 22,
              margin: const EdgeInsets.only(top: 2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? accent : Colors.transparent,
                border: Border.all(
                  color: selected ? accent : MeiloSkin.hairline(dark),
                  width: 1.5,
                ),
              ),
              child: selected
                  ? Icon(
                      AppIcons.check,
                      size: 14,
                      color: MeiloAccent.content(accent),
                    )
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    line.text,
                    style: MeiloType.body(0.7).copyWith(
                      color: selected ? accent : ink,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  if (showTranslation &&
                      line.translation != null &&
                      line.translation!.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      line.translation!,
                      style: MeiloType.footnote(0.7)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  ],
                ],
              ),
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
    required this.dark,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool dark;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // 不可用时整颗压淡：留着满亮的字形，用户会一直点一个没反应的东西。
    final enabled = onTap != null;
    final tint = enabled ? accent : accent.withValues(alpha: 0.38);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          // 46 → 最小 46，但高度随字号长：1.3× 字号下 15sp→19.5sp，写死
          // 46 会直接 overflow（三颗等分一行，每颗只有 ~110dp 宽）。
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: tint.withValues(alpha: enabled ? 0.14 : 0.07),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: tint),
              const SizedBox(width: 6),
              // Flexible + FittedBox：文字宁可等比缩一点也不换行 / 溢出。
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.center,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: MeiloType.style(
                      size: 15,
                      weight: FontWeight.w600,
                      color: tint,
                    ),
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
