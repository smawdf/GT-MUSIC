/// Apple Music 风格的「制作人员」底部表。
///
/// 这张表只负责画 [SongCredits]：分组卡、歌词头解析出来的词曲制作名单，以及
/// 音质 / 时长 / 来源 / 专辑。解析不出来时「创作与制作」只留一句提示 —— 不编造
/// 演职员，也不摆一叠空行。
library;

import 'package:flutter/material.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../song_credits.dart';
import 'common.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'sheet.dart' show sheetTheme;

/// 打开制作人员表。返回时表已经关掉。
Future<void> showSongCreditsSheet({
  required BuildContext context,
  required SongCredits credits,
  required bool dark,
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
            child: SongCreditsSheet(dark: dark, credits: credits),
          ),
        ),
      ),
    ),
  );
}

class SongCreditsSheet extends StatelessWidget {
  const SongCreditsSheet({super.key, required this.dark, required this.credits});

  final bool dark;
  final SongCredits credits;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IosSheetGrip(dark: dark),
        SizedBox(
          height: 44,
          child: Center(
            child: Text(
              '制作人员',
              style: MeiloType.style(
                size: 17,
                weight: FontWeight.w600,
                color: MeiloSkin.text(dark),
              ),
            ),
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(tracking),
                const SizedBox(height: 18),
                _sectionTitle(context, '表演者'),
                _card([
                  _infoRow('歌手', credits.artist.isEmpty ? '—' : credits.artist),
                ]),
                if (credits.hasProduction) ...[
                  const SizedBox(height: 18),
                  _sectionTitle(context, '创作与制作'),
                  _card([
                    for (final entry in credits.production)
                      _infoRow(
                        entry.role,
                        entry.names.join(' / '),
                      ),
                  ]),
                ] else ...[
                  const SizedBox(height: 18),
                  _sectionTitle(context, '创作与制作'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      '暂未从歌词中解析到词曲制作信息',
                      style: MeiloType.footnote(tracking).copyWith(
                        color: MeiloSkin.faint(dark),
                      ),
                    ),
                  ),
                ],
                // 四个字段全空时（本地文件 / 试听源解析不到音质、时长、平台、
                // 专辑）不要摆一条只有标题的「音频与来源」加一张 0 高的空卡：
                // 用户看到的是一个小标题下面什么都没有，像加载失败。
                if (_hasAudioInfo) ...[
                  const SizedBox(height: 18),
                  _sectionTitle(context, '音频与来源'),
                  _card([
                    if (credits.qualityLabel.isNotEmpty)
                      _infoRow('音质', credits.qualityLabel),
                    if (credits.durationSec > 0)
                      _infoRow('时长', _duration),
                    if (credits.sourceLabel.isNotEmpty)
                      _infoRow('音源平台', credits.sourceLabel),
                    if (credits.album.isNotEmpty)
                      _infoRow('专辑', credits.album),
                  ]),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// 「音频与来源」这一组有没有内容可摆。全空时整组（标题 + 卡片）都不渲染。
  bool get _hasAudioInfo =>
      credits.qualityLabel.isNotEmpty ||
      credits.durationSec > 0 ||
      credits.sourceLabel.isNotEmpty ||
      credits.album.isNotEmpty;

  String get _duration {
    final total = credits.durationSec;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
  }

  Widget _header(double tracking) {
    return Row(
      children: [
        SizedBox(
          width: 56,
          height: 56,
          child: CoverArt(
            url: credits.cover,
            size: 56,
            radius: 8,
            placeholderColor: MeiloSkin.placeholder(dark),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                credits.title.isEmpty ? '—' : credits.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: MeiloType.style(
                  size: 17,
                  weight: FontWeight.w600,
                  color: MeiloSkin.text(dark),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                credits.artist.isEmpty ? '未知歌手' : credits.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeiloType.footnote(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Text(
        text,
        style: MeiloType.footnote(iosTracking(context)).copyWith(
          color: MeiloSkin.faint(dark),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _card(List<Widget> children) => IosGroupedCard(
    dark: dark,
    dividerInset: 16,
    children: children,
  );

  Widget _infoRow(String label, String value) {
    return Padding(
      key: ValueKey<String>('credits-$label'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: MeiloType.style(
                size: 15,
                color: MeiloSkin.sub(dark),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              textAlign: TextAlign.right,
              style: MeiloType.style(
                size: 15,
                color: MeiloSkin.text(dark),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
