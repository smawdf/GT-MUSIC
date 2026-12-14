import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/meilo_type.dart';
import '../../core/motion.dart';
import '../pressable.dart';
import 'app_icons.dart';
import 'kit.dart';

/// 分类磁贴：照 MeiloX 搜索落地页的「浏览分类」做 —— 两列渐变色块，
/// 右上角一枚放大的白色半透明图标（-8° 斜放），左下角白色粗体标题。
///
/// 为什么不用药丸 chip：12 个题材摊成一行横滑，用户永远只看见前三个，
/// 色块网格一屏能放完，而且颜色本身成了分类记忆点（MeiloX 就是这么做的）。
class IosCategoryTile {
  const IosCategoryTile({
    required this.label,
    required this.icon,
    required this.start,
    required this.end,
  });

  final String label;
  final IconData icon;
  final Color start;
  final Color end;
}

/// 12 个顶级题材 → 磁贴外观。字形取自 `AppIcons`（role-icon 层，见那里的说明），
/// 渐变对取自 MeiloX SearchLandingScreen 的分类卡，
/// 按语义挑的：评书/百家讲坛偏暖褐（老书场），养生偏青绿，车载偏靛蓝。
const Map<String, IosCategoryTile> kEchoCategoryTiles = {
  '有声小说': IosCategoryTile(
    label: '有声小说',
    icon: AppIcons.catAudioBook,
    start: Color(0xFF5B5CE2),
    end: Color(0xFF9A6BFF),
  ),
  '广播剧': IosCategoryTile(
    label: '广播剧',
    icon: AppIcons.catRadioDrama,
    start: Color(0xFFDB4B83),
    end: Color(0xFFFF8B6A),
  ),
  '评书': IosCategoryTile(
    label: '评书',
    icon: AppIcons.catStorytelling,
    start: Color(0xFF8B633B),
    end: Color(0xFFD5A86A),
  ),
  '百家讲坛': IosCategoryTile(
    label: '百家讲坛',
    icon: AppIcons.catLecture,
    start: Color(0xFF2B7A78),
    end: Color(0xFF6BCB9E),
  ),
  '养生': IosCategoryTile(
    label: '养生',
    icon: AppIcons.catWellness,
    start: Color(0xFF348F50),
    end: Color(0xFF56B4D3),
  ),
  '娱乐': IosCategoryTile(
    label: '娱乐',
    icon: AppIcons.catEntertainment,
    start: Color(0xFFFF7B39),
    end: Color(0xFFFFC34D),
  ),
  '粤语': IosCategoryTile(
    label: '粤语',
    icon: AppIcons.catCantonese,
    start: Color(0xFF008B8B),
    end: Color(0xFF43D6B2),
  ),
  '车载专区': IosCategoryTile(
    label: '车载专区',
    icon: AppIcons.catCar,
    start: Color(0xFF40506C),
    end: Color(0xFF7D9BC7),
  ),
  '戏曲': IosCategoryTile(
    label: '戏曲',
    icon: AppIcons.catOpera,
    start: Color(0xFFB92B27),
    end: Color(0xFFEB5757),
  ),
  '相声小品': IosCategoryTile(
    label: '相声小品',
    icon: AppIcons.catComedy,
    start: Color(0xFFE34B74),
    end: Color(0xFFFFA14A),
  ),
  '音乐': IosCategoryTile(
    label: '音乐',
    icon: AppIcons.catMusic,
    start: Color(0xFF1776D2),
    end: Color(0xFF55B4FF),
  ),
  '儿童': IosCategoryTile(
    label: '儿童',
    icon: AppIcons.catKids,
    start: Color(0xFFE4568E),
    end: Color(0xFFFFA4C5),
  ),
};

/// 音乐模式的 12 个曲风 → 磁贴外观。渐变对同样抄自 MeiloX
/// SearchLandingScreen.kt:109-128 的分类卡（语种一组偏冷、流派一组偏暖），
/// 只是把「排行榜/播客/学习/工作/放松/夜晚」换成更贴听歌的几档。
/// 字形照 MeiloX 的语义挑：欧美=指南针（上游 Safari）、日语=星光（上游 Sparkles）、
/// 流行=星标（上游 StarFilled）—— 原来都退成了通用语言/音符字形。
///
/// 为什么音乐模式要单独一张表：曲风词直接当关键词搜源站，点「华语」出来的
/// 是歌，点「评书」出来的是书 —— 同一格磁贴在两种模式下必须换意思，否则音乐
/// 模式的「按题材」永远是十二个听书栏目，用户会以为这个 App 只剩听书。
const Map<String, IosCategoryTile> kMusicGenreTiles = {
  '华语': IosCategoryTile(
    label: '华语',
    icon: AppIcons.catMandarin,
    start: Color(0xFF158CBA),
    end: Color(0xFF45D6C6),
  ),
  '欧美': IosCategoryTile(
    label: '欧美',
    icon: AppIcons.catWestern,
    start: Color(0xFF1776D2),
    end: Color(0xFF55B4FF),
  ),
  '日语': IosCategoryTile(
    label: '日语',
    icon: AppIcons.catJapanese,
    start: Color(0xFFE4568E),
    end: Color(0xFFFFA4C5),
  ),
  '韩语': IosCategoryTile(
    label: '韩语',
    icon: AppIcons.catKorean,
    start: Color(0xFF7E55D9),
    end: Color(0xFFC185FF),
  ),
  '粤语': IosCategoryTile(
    label: '粤语',
    icon: AppIcons.catStorytelling,
    start: Color(0xFF008B8B),
    end: Color(0xFF43D6B2),
  ),
  '流行': IosCategoryTile(
    label: '流行',
    icon: AppIcons.catPop,
    start: Color(0xFFFF7B39),
    end: Color(0xFFFFC34D),
  ),
  '摇滚': IosCategoryTile(
    label: '摇滚',
    icon: AppIcons.catRock,
    start: Color(0xFFB92B27),
    end: Color(0xFFEB5757),
  ),
  '民谣': IosCategoryTile(
    label: '民谣',
    icon: AppIcons.catFolk,
    start: Color(0xFF458C4B),
    end: Color(0xFF9CCB5B),
  ),
  '电子': IosCategoryTile(
    label: '电子',
    icon: AppIcons.catElectronic,
    start: Color(0xFF3155C6),
    end: Color(0xFF4AC4FF),
  ),
  '说唱': IosCategoryTile(
    label: '说唱',
    icon: AppIcons.catRap,
    start: Color(0xFF46318A),
    end: Color(0xFF8F68DC),
  ),
  '古典': IosCategoryTile(
    label: '古典',
    icon: AppIcons.catClassical,
    start: Color(0xFF8B633B),
    end: Color(0xFFD5A86A),
  ),
  '影视原声': IosCategoryTile(
    label: '影视原声',
    icon: AppIcons.catSoundtrack,
    start: Color(0xFF40506C),
    end: Color(0xFF7D9BC7),
  ),
};

/// 找不到就退到中性靛蓝，不让源站新增栏目时出现空白磁贴。
const IosCategoryTile kFallbackCategoryTile = IosCategoryTile(
  label: '',
  icon: AppIcons.catFallback,
  start: Color(0xFF52616B),
  end: Color(0xFF8EA7B5),
);

IosCategoryTile categoryTileOf(String name) {
  // 先查听书栏目表再查曲风表：'粤语' 两张表都有且配色相同，'音乐' 只在听书
  // 那边（它是源站栏目名），'华语/摇滚/人声流派' 只在音乐那边，顺序不影响结果。
  final hit = kEchoCategoryTiles[name] ?? kMusicGenreTiles[name];
  if (hit != null) return hit;
  return IosCategoryTile(
    label: name,
    icon: kFallbackCategoryTile.icon,
    start: kFallbackCategoryTile.start,
    end: kFallbackCategoryTile.end,
  );
}

/// 两列题材色块，直接当 sliver 用（搜索页是 CustomScrollView）。
class SliverCategoryGrid extends StatelessWidget {
  const SliverCategoryGrid({
    super.key,
    required this.labels,
    required this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
    this.asBox = false,
  });

  final List<String> labels;
  final ValueChanged<String> onTap;
  final EdgeInsetsGeometry padding;

  /// 默认作为 sliver 用在 CustomScrollView；开启后返回同类型的 box 变体，
  /// 供 AnimatedSwitcher 等基于 RenderBox 的过渡直接使用。
  final bool asBox;

  @override
  Widget build(BuildContext context) {
    // 12 块全部建出来：懒加载的 SliverGrid 只会建视口内那两行，
    // 首屏看不到的题材既不在无障碍树里，也不利于「一眼看全」的初衷。
    final grid = GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.55,
      children: [
        for (final label in labels)
          _CategoryCard(
            tile: categoryTileOf(label),
            onTap: () => onTap(label),
          ),
      ],
    );
    if (asBox) return Padding(padding: padding, child: grid);
    return SliverPadding(
      padding: padding,
      sliver: SliverToBoxAdapter(child: grid),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.tile, required this.onTap});

  final IosCategoryTile tile;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    final reduced = Motion.reduced(context);
    // Apple Music 的 Browse 卡是"手指落下即贴住"的短促手感：130ms easeOut，
    // 缩放、阴影、图标与压暗同源，松手沿同一条曲线还原；系统要求减弱动态时
    // 直接停在终态，不留任何位移/叠色。
    final duration = reduced ? Duration.zero : const Duration(milliseconds: 130);
    const curve = Curves.easeOutCubic;
    return Pressable(
      onTap: onTap,
      builder: (context, pressed) {
        final active = pressed && !reduced;
        return AnimatedScale(
          scale: active ? 0.96 : 1.0,
          duration: duration,
          curve: curve,
          child: AnimatedContainer(
            duration: duration,
            curve: curve,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              // Apple Music Browse 卡：三段对角渐变，中间一段是两头的混合，
              // 色彩过渡比两段线性更绵密，不会出现突兀的接缝。
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  tile.start,
                  Color.lerp(tile.start, tile.end, 0.52)!,
                  tile.end,
                ],
              ),
              // 按下时阴影收短、变浅，再补一道 0.5px 镜面发丝边当作玻璃边缘。
              border: Border.all(
                color: Colors.white.withValues(alpha: active ? 0.28 : 0.16),
                width: 0.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: tile.start.withValues(alpha: active ? 0.10 : 0.22),
                  blurRadius: active ? 8 : 18,
                  offset: Offset(0, active ? 2 : 6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                children: [
                  // 右上角的大气高光球：白色 24% 化到透明，给色块一层
                  // Apple Music 那种"光从玻璃后面透出来"的纵深。
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: Alignment.topRight,
                          radius: 0.9,
                          colors: <Color>[
                            Color(0x3DFFFFFF),
                            Color(0x00FFFFFF),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // 英雄图标后面的一圈同心半透明装饰环，旋转图标就有了落脚点。
                  Positioned(
                    right: -14,
                    top: -18,
                    child: Container(
                      width: 116,
                      height: 116,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.10),
                          width: 1,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 2,
                    top: 2,
                    child: Transform.rotate(
                      angle: -10 * math.pi / 180,
                      child: AnimatedScale(
                        scale: active ? 1.06 : 1.0,
                        duration: duration,
                        curve: curve,
                        child: Icon(
                          tile.icon,
                          size: 66,
                          color: Colors.white.withValues(alpha: 0.26),
                        ),
                      ),
                    ),
                  ),
                  // 底部压暗蒙版：从底缘向上到 55% 由黑 22% 化到透明，
                  // 保证任何渐变对上的白字都有足够对比度。
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment(0, -0.1),
                          colors: <Color>[
                            Color(0x38000000),
                            Color(0x00000000),
                          ],
                          stops: <double>[0, 0.55],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 12,
                    child: Text(
                      tile.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.headline(tracking).copyWith(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        shadows: const <Shadow>[
                          Shadow(
                            color: Color(0x33000000),
                            blurRadius: 4,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // 只在视觉按压开启时叠色：减弱动态效果下完全不动。
                  if (!reduced)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedContainer(
                          duration: duration,
                          curve: curve,
                          color: Colors.black.withValues(
                            alpha: pressed ? 0.08 : 0.0,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
