import 'package:flutter/material.dart';

import '../core/lyric_style.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../state.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'lyric_rows.dart';
import 'sheet.dart' show sheetTheme;

/// 播放页「••• → 歌词显示」那张表：字号 / 对齐 / 字体 / 逐字高亮速度 / 时间轴校正
/// （全局 + 本曲）。
///
/// 四项都是「同一句歌词怎么显示」，分在设置页与播放页两处会让人改完不知道
/// 去哪看效果；收进播放页的三点菜单，调完当场就能看见歌词变。
Future<void> showLyricSettingsSheet({
  required BuildContext context,
  required AppState state,
  required bool dark,

  /// 当前这一首的 rid：本曲校正按它落盘。空串表示还没有曲目（只显示全局行）。
  String rid = '',

  /// 当前这一首是否已取到歌词。为 true 才展示「制作歌词分享卡」。
  bool canShareLyrics = false,

  /// 点「制作歌词分享卡」时先关掉本表再回调（宿主负责打开分享面板）。
  VoidCallback? onShareLyrics,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.35),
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
            child: _LyricSettingsSheet(
              state: state,
              rid: rid,
              dark: dark,
              canShareLyrics: canShareLyrics,
              onShareLyrics: onShareLyrics,
            ),
          ),
        ),
      ),
    ),
  );
}

class _LyricSettingsSheet extends StatelessWidget {
  const _LyricSettingsSheet({
    required this.state,
    required this.rid,
    required this.dark,
    required this.canShareLyrics,
    required this.onShareLyrics,
  });

  final AppState state;
  final String rid;
  final bool dark;
  final bool canShareLyrics;
  final VoidCallback? onShareLyrics;

  @override
  Widget build(BuildContext context) {
    final ink = MeiloSkin.text(dark);
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IosSheetGrip(dark: dark),
          SizedBox(
            height: 44,
            child: Center(
              child: Text(
                '歌词显示',
                style: MeiloType.style(
                  size: 17,
                  weight: FontWeight.w600,
                  color: ink,
                ),
              ),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: IosGroupedCard(
                dark: dark,
                dividerInset: IosKit.dividerTextInset,
                children: [
                  if (canShareLyrics && onShareLyrics != null)
                    IosListRow(
                      leading: IosIconTile(icon: AppIcons.image, color: ink),
                      title: '制作歌词分享卡',
                      onTap: () {
                        Navigator.of(context).pop();
                        onShareLyrics!();
                      },
                    ),
                  LyricFontSizeRow(
                    state: state,
                    leading: IosIconTile(icon: AppIcons.textSize, color: ink),
                  ),
                  IosListRow(
                    leading: IosIconTile(icon: AppIcons.alignLeft, color: ink),
                    title: '歌词对齐',
                    trailing: SizedBox(
                      width: 150,
                      child: IosSegmented(
                        labels: const ['居中', '靠左'],
                        selected: state.lyricAlign == LyricAlign.left ? 1 : 0,
                        onChanged: (i) => state.markLyricAlign(
                          i == 1 ? LyricAlign.left : LyricAlign.center,
                        ),
                      ),
                    ),
                  ),
                  IosListRow(
                    leading: IosIconTile(icon: AppIcons.font, color: ink),
                    title: '歌词字体',
                    trailing: IosPopUpButton<LyricFont>(
                      options: LyricFont.values,
                      selected: state.lyricFont,
                      labelOf: (font) => font.label,
                      onChanged: state.markLyricFont,
                    ),
                  ),
                  LyricGlowSpeedRow(
                    state: state,
                    leading: IosIconTile(icon: AppIcons.speed, color: ink),
                  ),
                  LyricOffsetRow(
                    state: state,
                    leading: IosIconTile(icon: AppIcons.timer, color: ink),
                  ),
                  LyricPerSongOffsetRow(
                    state: state,
                    rid: rid,
                    leading: IosIconTile(icon: AppIcons.timer, color: ink),
                  ),
                  LyricCursorAlignRow(
                    state: state,
                    rid: rid,
                    leading: IosIconTile(icon: AppIcons.sync, color: ink),
                  ),
                  IosListRow(
                    key: const ValueKey('lyric-setting-translation'),
                    leading: IosIconTile(
                      icon: AppIcons.catCantonese,
                      color: ink,
                    ),
                    title: '显示译文',
                    trailing: SizedBox(
                      width: 64,
                      child: GestureDetector(
                        // 吞掉开关上的点击，避免整行的 onTap 再切一次。
                        onTap: () {},
                        child: IosSwitch(
                          value: state.showLyricTranslation,
                          onChanged: state.markShowLyricTranslation,
                        ),
                      ),
                    ),
                    onTap: () => state.markShowLyricTranslation(
                      !state.showLyricTranslation,
                    ),
                  ),
                  IosListRow(
                    key: const ValueKey('lyric-setting-romaji'),
                    leading: IosIconTile(icon: AppIcons.catMandarin, color: ink),
                    title: '显示发音 / 罗马音',
                    trailing: SizedBox(
                      width: 64,
                      child: GestureDetector(
                        // 吞掉开关上的点击，避免整行的 onTap 再切一次。
                        onTap: () {},
                        child: IosSwitch(
                          value: state.showLyricRomaji,
                          onChanged: state.markShowLyricRomaji,
                        ),
                      ),
                    ),
                    onTap: () =>
                        state.markShowLyricRomaji(!state.showLyricRomaji),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
