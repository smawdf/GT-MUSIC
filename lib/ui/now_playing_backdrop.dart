import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/motion.dart';
import '../core/net_image.dart';
import '../music_platform.dart';
import '../models.dart';

/// 音乐播放页的底：**封面自身放大模糊**，不是取色，也不是纯黑。
///
/// 配方来自 Misuzu（`blurred_artwork_background.dart`）：封面铺满 + 45 模糊，
/// 暗色再压一层 0.22 的黑、浅色提一层 0.20 的白，最后三道竖向遮罩按主题同色压深/提亮，
/// 中间留出封面的那口气。选它而不是自己取色的理由很实际：Apple Music 的播放页
/// 背景就是「这张专辑的颜色在发光」，而取色只能拿到三族主色，画不出封面上那层
/// 渐变与光斑。模糊封面连构图一起搬过来了，换歌时整片底色跟着换，不需要重新算
/// 调色板，也不会像取色那样在两首歌色相接近时看不出切换。
///
/// 性能上只许一层：[ImageFiltered] 的模糊是整块位图重采样，如果叠在会被每帧
/// 重绘的内容上，滚动/进度条一动就会掉帧。所以这个 widget 只画静态背景，
/// 上面的控件全在它外面。
class NowPlayingBackdrop extends StatelessWidget {
  const NowPlayingBackdrop({
    super.key,
    required this.coverUrl,
    required this.palette,
    required this.dark,
  });

  final String coverUrl;
  final CoverPalette palette;
  final bool dark;

  /// 模糊半径。Misuzu 用 45，这里同值 —— 再低就能看出封面构图（像加载失败的
  /// 半透明图），再高整片变成一块单色，等于又回到了取色。
  static const double blurSigma = 45;

  /// 暗色压黑的量 / 浅色提白的量。浅色那档原本是 0.28，实机看整片发灰 ——
  /// 白封面的专辑被提成水泥色。现在 0.20 + 白色遮罩（见 [scrimColor]），
  /// 封面的粉彩留得住，黑字对比也够（浅色主题下正文是纯黑）。
  static const double darken = 0.22;

  /// 浅色提白的量。压到 0.14：白色叠得越厚，彩度掉得越狠（白 = 三通道加同一
  /// 个数，色差不变而基色变亮 → 饱和下降），0.20 那档实机看整片是灰粉。
  static const double screen = 0.14;

  /// 彩度倍数：浅色要更高。模糊 + 提白两道都在掉彩度，浅色底子又亮，
  /// 不补回来就是一层灰。暗色本来就压黑，1.35 够。
  double get saturate => dark ? 1.35 : 2.0;

  /// 三道遮罩的不透明度（上 / 中 / 下）。
  ///
  /// 两道遮罩是**同色不同向**的：暗色压黑（把白字托起来），浅色提白（把黑字
  /// 托起来）。早先浅色也压黑，结果白封面被提亮后又盖了一层灰，整片走成水泥色
  /// —— 实机上「难解」那张奶油金封面在中间段读出来是 (196,190,178)，脏。
  List<double> get scrimAlphas =>
      dark ? const [0.62, 0.30, 0.55] : const [0.52, 0.14, 0.28];

  /// 遮罩色：暗色黑、浅色白（Misuzu 的 screen 层也是白的）。
  Color get scrimColor => dark ? Colors.black : Colors.white;

  @override
  Widget build(BuildContext context) {
    // 兜底色：封面还没解码时先出这一块（与播放页背景色同一公式），
    // 不用纯黑 —— 否则换歌瞬间整页先黑一下再亮起来。
    final fallback = playerBackdropBaseColor(palette, dark: dark);
    // 封面升 https，并按「铺满屏幕再糊 45σ」的背景需求取一张够用的图：
    // 原图既慢又占显存，模糊之后根本看不出差值。
    final int backdropPx =
        (MediaQuery.sizeOf(context).width *
                MediaQuery.devicePixelRatioOf(context) *
                0.55)
            .round();
    final String cover = coverRequestUrl(coverUrl, px: backdropPx);
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: fallback),
        if (cover.isNotEmpty)
          // 换歌时交叉淡入：同一首歌重进页面不该闪，换歌才过渡。
          AnimatedSwitcher(
            duration: Motion.of(context, const Duration(milliseconds: 480)),
            // 展开/收起形变期间把模糊整个摘掉（σ0 在 Skia 里退化成恒等）：
            // 一张整屏底图被每帧重采样一次，再叠上过渡自己的缩放与裁剪，
            // 就是用户说的「点展开很卡」。静止时挂回去，看不出区别。
            child: KeyedSubtree(
              key: ValueKey<String>(cover),
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(
                  sigmaX: blurSigma,
                  sigmaY: blurSigma,
                ),
                child: ColorFiltered(
                  colorFilter: _saturateMatrix(saturate),
                  child: Transform.scale(
                    // 模糊会把边缘吸成透明，放大 1.18 让四边出血。
                    scale: 1.18,
                    child: CachedNetworkImage(
                      imageUrl: cover,
                      fit: BoxFit.cover,
                      memCacheWidth: backdropPx,
                      httpHeaders: imageHeadersFor(cover),
                      placeholder: (context, url) => const SizedBox.shrink(),
                      errorWidget: (context, url, error) =>
                          const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        // 明暗修正：暗色压黑把白封面的字托起来，浅色提白让黑字站得住。
        Positioned.fill(
          child: ColoredBox(
            color: (dark ? Colors.black : Colors.white).withValues(
              alpha: dark ? darken : screen,
            ),
          ),
        ),
        // 竖向遮罩：顶部给状态栏/标题让位，底部给传输键让位，中间保留亮度。
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  for (final a in scrimAlphas) scrimColor.withValues(alpha: a),
                ],
                stops: const [0.0, 0.46, 1.0],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 播放页背景的**底色**：主色相，暗色 饱和 0.30 / 亮度 0.10，浅色 饱和 0.20 /
/// 亮度 0.58。
///
/// 与 `lib/ui/play.dart:119` 的 playerBackdropColor 同一个公式 —— 那一份是给
/// 听书播放页与展开动画用的，这份给音乐页的兜底垫色。两处都改会漂，所以
/// test/now_playing_test.dart 直接钉住这里的结果。
///
/// [dark] 要跟着播放页主题走：浅色下这一档是「封面提白」后的亮底（实测中位
/// 亮度 ~130），拿暗色那一档去垫，换歌或封面没解码时会先闪一块近黑。
Color playerBackdropBaseColor(CoverPalette palette, {bool dark = true}) {
  final seed = palette.accent2 ?? palette.accent;
  return HSLColor.fromAHSL(
    1,
    HSLColor.fromColor(seed).hue % 360,
    dark ? 0.30 : 0.20,
    dark ? 0.10 : 0.58,
  ).toColor();
}

/// 饱和度矩阵（[s] 为倍数）。只动彩度，不动明度 —— 明度另有暗压 / 提白两层。
ColorFilter _saturateMatrix(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
  return ColorFilter.matrix(<double>[
    sr + s, sg, sb, 0, 0, //
    sr, sg + s, sb, 0, 0, //
    sr, sg, sb + s, 0, 0, //
    0, 0, 0, 1, 0, //
  ]);
}
