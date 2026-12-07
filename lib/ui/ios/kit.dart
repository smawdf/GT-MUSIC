/// Apple Music / iOS 控件库 —— 全站唯一来源。
///
/// 这些控件原来长在 lib/ui/appearance.dart 里（那一轮写区只开了 appearance 与
/// settings 两个文件），常量是文件私有的，于是「设置页能用的行」和「搜索页能用的行」
/// 各写一份，观感开始分叉。抽到这里之后：页面只 import 这一个文件，数值只在这里改。
///
/// 出处仍按老规矩标在常数上方：MeiloX 的 IosLists.kt / IosControls.kt。
/// 玻璃纪律不变：卡片与行一律不透明，大面积内容区不铺 BackdropFilter
/// （docs/ui-design.md 第 3 行那条铁律）。
library;

import 'app_icons.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/meilo_accent.dart';
import '../../core/meilo_skin.dart';
import '../../core/meilo_type.dart';
import '../../core/motion.dart';
import '../../core/skin_controller.dart';
import '../pressable.dart';
import 'sheet.dart' show IosSheetPlate;

/// 分组卡的尺寸表。以前是 appearance.dart 的文件私有常量，现在全站共用。
class IosKit {
  const IosKit._();

  /// 视网膜发丝线：0.5dp。3x 屏上 1dp 会光栅成 3px 的粗黑/粗白线，
  /// 所有列表与菜单分隔线统一收敛到这个宽度。
  static const double hairline = 0.5;

  /// 分组卡圆角 26dp（GroupedListCornerRadius），不是 radiusCard 的 10。
  static const double cardRadius = 26;

  /// 行左右内距 16dp（IosPageHorizontalPadding）。
  static const double rowInset = MeiloSkin.pagePad;

  /// 行图标 23dp。
  static const double iconSize = 23;

  /// 行首裸字形盒 26dp、字形 22dp（MeiloX `GlasmioListRow` 的 systemName 位：
  /// 实测字形墨迹 20dp、盒 26dp，文字左缘 = 16 + 26 + 12 = 54dp）。
  static const double glyphSize = 26;
  static const double glyphIcon = 22;

  /// 图标与文字的间距。
  static const double iconGap = 12;

  /// 分隔线内距：只画内容区，不顶到卡片边缘。
  ///
  /// 16dp 与 MeiloX 分组卡一致（实测卡片左缘 16dp、线左起 32dp 屏坐标 =
  /// 卡内 16dp，右端同样收 16dp）。早先是 12dp 的折中值，线从图标位下方
  /// 穿过去 —— 那时每行还有 34dp 方片，对齐文字左缘（62）是对的；换成
  /// 裸字形行以后上游把线缩到 16，跟着改，别再让线自成一套缩进。
  static const double dividerInset = rowInset;

  /// 分隔线对齐**文字左缘**时的内距：行内距 16 + 方片 34 + 图标间隔 12。
  ///
  /// 12dp 那条折中值会让线从图标片下方穿过去 —— 设置页里每行都有方片，
  /// 线却比文字短一截，看着就是「没对齐」。带 leading 的卡一律用这条。
  static const double dividerTextInset =
      rowInset + IosIconTile.defaultSize + iconGap;

  /// 单行最小高 52dp；带副标 68dp。
  static const double rowHeight = 52;
  static const double rowHeightSub = 68;

  /// 顶栏内容高 62dp（不含状态栏），IosPinnedListPage.kt:212-256 的 toolbar。
  static const double toolbarContent = 62;

  /// 折叠进度分母：滚动 56dp 完成大标题 → 居中标题的交接。
  static const double collapseDistance = 56;

  /// 分组标题条高 39dp。
  static const double sectionHeaderHeight = 39;

  /// 字间距滑杆步进（源码 0..1.4 分 7 档）。
  static const double trackingStep = 0.2;
}

const Color iosTransparent = Color(0x00000000);

/// 深浅判断只有一处：Theme.of(context).brightness（见 theme_controller.dart）。
bool iosIsDark(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

/// 全局字间距（绝对值 sp）；没有 SkinScope 时退回源码默认值。
double iosTracking(BuildContext context) =>
    SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;

/// 当前强调色：皮肤给了就用皮肤，没给用源码默认色。
Color iosAccent(BuildContext context) {
  final dark = iosIsDark(context);
  return SkinScope.maybeOf(context)?.accentFor(dark) ??
      MeiloAccent.defaultSeed(dark);
}

/// 通栏列表：没有卡面、没有圆角，行与行之间只留一根发丝线。
///
/// 设置栈（设置 / 外观 / 账号 / 缓存 / 数据）用它替换 [IosGroupedCard]。
/// 理由只有一条：这几页的背景是主题纸面 —— 封面取色时是双色渐变 —— 而卡面是
/// 一块不透明填充，整页铺满卡就等于把背景盖死，用户切了主题只看到一页白/黑
/// 方块。列表形态直接坐在纸面上，分组靠分组小标题与组间留白表达。
///
/// 分隔线默认 **0** 内距（不是卡里的 16）：卡要留出圆角，线必须内缩；列表的
/// 线从这一列的左边缘起，读起来才是一条列表而不是一叠没画完的卡。
class IosPlainList extends StatelessWidget {
  const IosPlainList({
    super.key,
    required this.children,
    this.dark,
    this.dividerInset = 0,
    this.dividerColor,
  });

  final List<Widget> children;
  final bool? dark;
  final double dividerInset;
  final Color? dividerColor;

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? iosIsDark(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      // 同 [IosGroupedCard]：分隔线是 SizedBox(height: 1) 套 ColoredBox，宽度
      // 靠父级拉伸决定，Column 一旦居中，线就塌成 0 宽。
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: dividerInset),
              // 外层保持 1dp 命中/布局高度（守门测试与既有行距按此对齐），
              // 真正的发丝线在内层收成 0.5dp。
              child: SizedBox(
                height: 1,
                child: Center(
                  child: SizedBox(
                    height: IosKit.hairline,
                    child: ColoredBox(
                      color: dividerColor ?? MeiloSkin.hairline(isDark),
                    ),
                  ),
                ),
              ),
            ),
          children[i],
        ],
      ],
    );
  }
}

/// 分组列表卡：行与行之间只画内缩的分隔线。
class IosGroupedCard extends StatelessWidget {
  const IosGroupedCard({
    super.key,
    required this.children,
    this.dark,
    this.dividerInset,
    this.color,
    this.dividerColor,
  });

  final List<Widget> children;

  /// 卡底色。不传走 [MeiloSkin.card]；铺在取色底上的页面（歌手页）传半透明
  /// 白，让底下的颜色透上来 —— Apple Music 的 Top Songs 就是直接坐在色面上，
  /// 没有一层不透明的卡。
  final Color? color;

  /// 显式指定深浅；不传就看主题（裸 pump 的测试也能画对）。
  final bool? dark;

  /// 分隔线左右内距。不传走 [IosKit.dividerInset]；每行都有图标方片的卡
  /// 传 [IosKit.dividerTextInset]，线就与行文字同一条左缘。
  final double? dividerInset;

  /// 分隔线颜色。不传走 [MeiloSkin.hairline]。铺在取色底上的页面（歌手页）
  /// 需要更淡的线：那里的底是中明度彩色面，17% 白在中灰上比在墨底上显眼
  /// 得多，同一根线看着就像被人用尺子划了一道。
  final Color? dividerColor;

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? iosIsDark(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        // 坐在半透明磨砂抽屉里时自动换成柔和半透明叠层：显式传的 color
        // （歌手页那种取色底）优先级更高，不受影响。
        color: color ?? IosSheetPlate.cardColor(context, isDark),
        borderRadius: BorderRadius.circular(IosKit.cardRadius),
        // MeiloX 的分组卡两侧都不描边：浅色靠 #F2F2F7 页底与白卡的明度差，
        // 深色靠 #1C1C1E 与纯黑的差；多一圈发丝边会让 26dp 圆角显脏。
        border: null,
      ),
      // 行体复用 [IosPlainList]：卡与非卡只差一层皮，行距 / 分隔线 / 拉伸
      // 行为必须是同一份实现，否则两处迟早各画一套。
      child: ClipRRect(
        borderRadius: BorderRadius.circular(IosKit.cardRadius),
        child: IosPlainList(
          dark: isDark,
          dividerInset: dividerInset ?? IosKit.dividerInset,
          dividerColor:
              dividerColor ?? IosSheetPlate.cardDividerColor(context, isDark),
          children: children,
        ),
      ),
    );
  }
}

/// 长分组列表的按需构建版本；与 [IosGroupedCard] 共用底色、圆角和分隔线。
class IosGroupedSliver extends StatelessWidget {
  const IosGroupedSliver({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.dark,
    this.color,
    this.dividerInset,
    this.dividerColor,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final bool? dark;
  final Color? color;
  final double? dividerInset;
  final Color? dividerColor;

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? iosIsDark(context);
    const corner = Radius.circular(IosKit.cardRadius);
    return DecoratedSliver(
      decoration: BoxDecoration(
        color: color ?? IosSheetPlate.cardColor(context, isDark),
        borderRadius: BorderRadius.circular(IosKit.cardRadius),
      ),
      sliver: SliverList.separated(
        itemCount: itemCount,
        itemBuilder: (context, index) {
          final row = itemBuilder(context, index);
          if (index != 0 && index != itemCount - 1) return row;
          // 只裁切首尾行；中间行仍可独立布局和回收。
          return ClipRRect(
            borderRadius: BorderRadius.only(
              topLeft: index == 0 ? corner : Radius.zero,
              topRight: index == 0 ? corner : Radius.zero,
              bottomLeft: index == itemCount - 1 ? corner : Radius.zero,
              bottomRight: index == itemCount - 1 ? corner : Radius.zero,
            ),
            child: row,
          );
        },
        separatorBuilder: (context, index) => Padding(
          padding: EdgeInsets.symmetric(
            horizontal: dividerInset ?? IosKit.dividerInset,
          ),
          child: SizedBox(
            height: 1,
            child: Center(
              child: SizedBox(
                height: IosKit.hairline,
                child: ColoredBox(
                  color:
                      dividerColor ??
                      IosSheetPlate.cardDividerColor(context, isDark),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 行首的图标片：34dp 方片 + 强调色 12% 底 + 19dp 字形。
///
/// 这张方片决定了行文字的**左缘**。以前只有目录行用方片，其余行丢一颗 23dp
/// 裸图标，两处的标题就差了 11dp 起排 —— 卡片之间的内容左右不对齐，整页看着
/// 「乱」。设置页各层现在一律用它，行内文字都从同一个 x 起排。
class IosIconTile extends StatelessWidget {
  const IosIconTile({
    super.key,
    required this.icon,
    required this.color,
    this.size = defaultSize,
    this.iconSize = defaultIconSize,
  });

  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;

  static const double defaultSize = 34;
  static const double defaultIconSize = 19;
  static const double radius = 10;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(icon, size: iconSize, color: color),
    );
  }
}

/// 行首裸字形：26dp 盒 + 22dp 单色图标，没有底色方片。
///
/// 这是 MeiloX 分组卡里的行首形态（`GlasmioListRow.systemName`）：字形与标题
/// 同为正文墨色，层级感靠「有没有底片」而不是靠把字形调灰。设置栈（设置 / 外观 / 缓存 / 数据）一律用它，
/// 行文字左缘因此从 62dp 收到 54dp，与上游一致。
///
/// 底色方片 [IosIconTile] 保留给「更多操作」这类弹层：那里一行一个动作，
/// 彩色方片能帮人扫读；设置页是一整列，彩色方片连成两道竖色带反而吵。
class IosGlyph extends StatelessWidget {
  const IosGlyph(this.icon, {super.key, this.dark, this.color});

  final IconData icon;

  /// 显式指定深浅；不传就看主题（裸 pump 的测试也能画对）。
  final bool? dark;

  /// 覆盖字形颜色；不传走「正文色压一档」。
  final Color? color;

  static const double box = IosKit.glyphSize;
  static const double glyph = IosKit.glyphIcon;

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? iosIsDark(context);
    return SizedBox(
      width: box,
      height: box,
      child: Center(
        child: Icon(
          icon,
          size: glyph,
          // 一律走正文墨色（浅色纯黑 / 深色纯白），不再压透明度。
          // 旧值 0.30 / 0.42 是照 SF Symbol 的观感抄的，但 Material 字形笔画更细、
          // 22dp 又小，压在 30% 只剩 #B3B3B3，实机上像「禁用态」。上游 SF Symbol
          // 本身带层级着色（.secondary 仍是实色），照搬透明度是错的。
          color: color ?? MeiloSkin.text(isDark),
        ),
      ),
    );
  }
}

/// 一行：图标 + 标题(+副标) + 右侧控件，整行可点。
class IosListRow extends StatelessWidget {
  const IosListRow({
    super.key,
    this.leading,
    this.title,
    this.subtitle,
    this.trailing,
    this.subtitleWidget,
    this.footer,
    this.onTap,
    this.onLongPress,
    this.enabled = true,
    this.titleColor,
    this.titleWeight,
    this.titleMaxLines,
    this.subtitleMaxLines,
    this.titleScaleDown = false,
  });

  final Widget? leading;
  final String? title;
  final String? subtitle;
  final Widget? trailing;

  /// 自定义副标题：需要把「歌曲 · 歌手 · 平台」拆成独立文本段时用。
  /// 给了它就忽略 [subtitle]，其余排版与行高完全一致。
  final Widget? subtitleWidget;

  /// 行下方的附加内容（滑杆、色点条），左右与行同内距。
  final Widget? footer;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool enabled;
  final Color? titleColor;

  /// 标题字重。当前播放曲的音乐列表行用它加粗，普通行走正文默认字重。
  final FontWeight? titleWeight;

  /// 标题按行数截断。源站书名常带一串「| 完结|全站最热」，不截就会把行撑到
  /// 三四行高，一屏只剩两条；设了这里才加省略号，否则保持整段换行。
  final int? titleMaxLines;

  /// 副标按行数截断。合唱曲的歌手名单能有五十多人，不截会占满一屏；
  /// 设 1 就只留第一行 + 省略号，行高与普通曲目一致。
  final int? subtitleMaxLines;

  /// 标题**不换行、必要时整行缩字**。给「一排档位 / 一排开关」这类表格用：
  /// 标题一折行，七行就从「一排档次」变成「七段说明」，行高也不再齐。
  /// 与 [titleMaxLines] 二选一 —— 那个是截断，这个是缩字，缩字不丢字。
  final bool titleScaleDown;

  /// 标题本体：默认整段换行；给了 [titleMaxLines] 就省略号截断；给了
  /// [titleScaleDown] 就压成一行、放不下时缩字。
  Widget _rowTitle(double tracking, bool dark) {
    final style = MeiloType.body(tracking).copyWith(
      color: titleColor ?? MeiloSkin.text(dark),
      fontWeight: titleWeight,
    );
    if (titleScaleDown) {
      return SizedBox(
        width: double.infinity,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(title!, maxLines: 1, softWrap: false, style: style),
        ),
      );
    }
    return Text(
      title!,
      maxLines: titleMaxLines,
      overflow: titleMaxLines == null ? null : TextOverflow.ellipsis,
      style: style,
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final minHeight =
        (subtitle == null ? IosKit.rowHeight : IosKit.rowHeightSub) - 16;

    // 禁用行内部的交互件（右侧档位菜单 / 开关，行下滑杆）必须一起失去手势：
    // `Pressable(onTap: null)` 只挡得住整行那一次点击，`trailing` 里的
    // IosPopUpButton / IosSwitch 自带 GestureDetector，照样能点开改值 ——
    // 界面看着是灰的，值却变了，比不能点更糟。
    final trailingChild = trailing == null
        ? null
        : IgnorePointer(ignoring: !enabled, child: trailing!);
    final footerChild = footer == null
        ? null
        : IgnorePointer(ignoring: !enabled, child: footer!);

    final row = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: IosKit.rowInset,
        vertical: 8,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Row(
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: IosKit.iconGap),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null) _rowTitle(tracking, dark),

                  if (subtitleWidget != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: subtitleWidget!,
                    )
                  else if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        subtitle!,
                        maxLines: subtitleMaxLines,
                        overflow: subtitleMaxLines == null
                            ? null
                            : TextOverflow.ellipsis,
                        style: MeiloType.footnote(tracking)
                            .copyWith(color: MeiloSkin.sub(dark)),
                      ),
                    ),
                ],
              ),
            ),
            if (trailingChild != null) ...[
              const SizedBox(width: 12),
              trailingChild,
            ],
          ],
        ),
      ),
    );

    final content = footerChild == null
        ? row
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              row,
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  IosKit.rowInset,
                  0,
                  IosKit.rowInset,
                  8,
                ),
                child: footerChild,
              ),
            ],
          );

    return Opacity(
      opacity: enabled ? 1 : 0.38,
      child: Pressable(
        onTap: enabled ? onTap : null,
        onLongPress: enabled ? onLongPress : null,
        builder: (context, pressed) => ColoredBox(
          color: pressed && onTap != null
              ? MeiloSkin.segmentTrack(dark)
              : iosTransparent,
          child: content,
        ),
      ),
    );
  }
}

/// 分组小标题：灰色小字，内距与行左沿对齐（AM 的「资料库」那种）。
class IosSectionHeader extends StatelessWidget {
  const IosSectionHeader(this.text, {super.key, this.padding});

  final String text;

  /// 不传就走 16/上 28/下 8。
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    return Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(16, 28, 16, 8),
      child: Text(
        text.toUpperCase(),
        style: MeiloType.footnote(iosTracking(context))
            .copyWith(color: MeiloSkin.sub(dark), letterSpacing: 0.4),
      ),
    );
  }
}

/// 分组脚注：卡片下方那句灰话（AM 的「此设置仅对 Wi-Fi 生效」位）。
class IosFooterText extends StatelessWidget {
  const IosFooterText(this.text, {super.key, this.padding});

  final String text;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    return Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Text(
        text,
        style: MeiloType.footnote(iosTracking(context))
            .copyWith(color: MeiloSkin.sub(dark), height: 1.45),
      ),
    );
  }
}

/// 空态：图标 + 一句话 + 一句解释，居中。
class IosEmpty extends StatelessWidget {
  const IosEmpty({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 44, color: MeiloSkin.faint(dark)),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: MeiloType.title3(tracking)
                .copyWith(color: MeiloSkin.text(dark)),
          ),
          if (message != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                message!,
                textAlign: TextAlign.center,
                style: MeiloType.subheadline(tracking)
                    .copyWith(color: MeiloSkin.sub(dark), height: 1.45),
              ),
            ),
          if (action != null)
            Padding(padding: const EdgeInsets.only(top: 20), child: action!),
        ],
      ),
    );
  }
}

/// iOS 开关：轨道 64x28、滑块 40x24、行程 20dp、内距 2dp。
///
/// 滑块比轨道高度的一半还宽 —— 这是 MeiloX 的原样（IosSwitch），不是画错：
/// 长条形滑块在 64dp 的轨道里给了手指更大的按压面积。
class IosSwitch extends StatelessWidget {
  const IosSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.enabled = true,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  static const double _trackWidth = 64;
  static const double _trackHeight = 28;
  static const double _thumbWidth = 40;
  static const double _thumbHeight = 24;
  static const double _travel = 20;
  static const double _inset = 2;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final accent = iosAccent(context);
    final active = enabled && onChanged != null;
    // 亮色/纯白强调色（如深色模式默认纯白）配深色滑块，避免白滑块压白轨道糊成一片；
    // 暗/红/彩轨道与关闭态仍用白滑块，保持 iOS 原生观感。
    final thumbColor =
        value && accent.computeLuminance() > 0.5
        ? MeiloAccent.content(accent)
        : Colors.white;
    return Semantics(
      toggled: value,
      enabled: active,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active
            ? () {
                HapticFeedback.selectionClick();
                onChanged!(!value);
              }
            : null,
        child: SizedBox(
          width: _trackWidth,
          height: _trackHeight,
          child: Stack(
            children: [
              AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.standard,
                decoration: BoxDecoration(
                  color: value ? accent : MeiloSkin.segmentTrack(dark),
                  borderRadius: BorderRadius.circular(_trackHeight / 2),
                ),
              ),
              AnimatedPositioned(
                duration: Motion.fast,
                curve: Motion.standard,
                left: value ? _inset + _travel : _inset,
                top: (_trackHeight - _thumbHeight) / 2,
                width: _thumbWidth,
                height: _thumbHeight,
                child: AnimatedContainer(
                  duration: Motion.fast,
                  curve: Motion.standard,
                  decoration: BoxDecoration(
                    color: thumbColor,
                    borderRadius: BorderRadius.circular(_thumbHeight / 2),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 4,
                        offset: const Offset(0, 1),
                      ),
                    ],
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

/// iOS 滑杆：轨道 6dp、容器高 40dp、拇指 28dp 白圆。
class IosSlider extends StatelessWidget {
  const IosSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.step = 0,
    this.enabled = true,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final double min;
  final double max;

  /// 0 表示连续；大于 0 时按步进吸附。
  final double step;
  final bool enabled;

  static const double _trackHeight = 6;
  static const double _thumb = 28;

  void _emit(double dx, double width) {
    final usable = width - _thumb;
    if (usable <= 0) return;
    final ratio = ((dx - _thumb / 2) / usable).clamp(0.0, 1.0);
    var next = min + ratio * (max - min);
    if (step > 0) next = (next / step).roundToDouble() * step;
    next = next.clamp(min, max);
    if ((next - value).abs() < 0.0001) return;
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final accent = iosAccent(context);
    return SizedBox(
      height: 40,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final usable = width - _thumb;
          final ratio = max <= min
              ? 0.0
              : ((value.clamp(min, max) - min) / (max - min)).clamp(0.0, 1.0);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: enabled ? (d) => _emit(d.localPosition.dx, width) : null,
            onHorizontalDragStart: enabled
                ? (d) => _emit(d.localPosition.dx, width)
                : null,
            onHorizontalDragUpdate: enabled
                ? (d) => _emit(d.localPosition.dx, width)
                : null,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: _trackHeight,
                  margin: const EdgeInsets.symmetric(horizontal: _thumb / 2),
                  decoration: BoxDecoration(
                    color: MeiloSkin.segmentTrack(dark),
                    borderRadius: BorderRadius.circular(_trackHeight / 2),
                  ),
                ),
                Positioned(
                  left: _thumb / 2,
                  child: Container(
                    height: _trackHeight,
                    width: usable * ratio,
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(_trackHeight / 2),
                    ),
                  ),
                ),
                Positioned(
                  left: usable * ratio,
                  child: Container(
                    width: _thumb,
                    height: _thumb,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.16),
                          blurRadius: 6,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// iOS 分段控件：容器高 32dp，选中块滑过去。
class IosSegmented extends StatelessWidget {
  const IosSegmented({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;

  static const double _height = 32;
  static const double _inset = 2;

  /// 圆角一律 = 高的一半，和 `SurfaceSegmented`、搜索框、药丸同一个口径：
  /// 这一屏里其它控件都是全圆胶囊，分段控件若按设计稿留 9/7 的定值小圆角，
  /// 在 420dpi 实拍上就明显比邻座偏方（滑块左上角实测只推进 7dp 就收住了）。
  static const double _trackRadius = _height / 2;
  static const double _thumbRadius = (_height - 2 * _inset) / 2;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final thumb = MeiloSkin.segmentThumb(dark);
    return Container(
      height: _height,
      padding: const EdgeInsets.all(_inset),
      decoration: BoxDecoration(
        color: MeiloSkin.segmentTrack(dark),
        borderRadius: BorderRadius.circular(_trackRadius),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cell = constraints.maxWidth / labels.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: Motion.of(
                  context,
                  const Duration(milliseconds: 240),
                ),
                curve: const Cubic(0.22, 1.08, 0.36, 1.0),
                left: cell * selected,
                top: 0,
                bottom: 0,
                width: cell,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: thumb,
                    borderRadius: BorderRadius.circular(_thumbRadius),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: dark ? 0.16 : 0.72),
                      width: 0.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: dark ? 0.28 : 0.10,
                        ),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < labels.length; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (i == selected) return;
                          HapticFeedback.selectionClick();
                          onChanged(i);
                        },
                        child: Center(
                          child: Text(
                            labels[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeiloType.footnote(tracking).copyWith(
                              fontWeight: i == selected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: i == selected
                                  ? MeiloSkin.text(dark)
                                  : MeiloSkin.sub(dark),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// iOS 弹出选择按钮：高 44dp，点开菜单贴在按钮下方。
class IosPopUpButton<T> extends StatelessWidget {
  const IosPopUpButton({
    super.key,
    required this.options,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.enabled = true,
  });

  final List<T> options;
  final T selected;
  final String Function(T value) labelOf;
  final ValueChanged<T> onChanged;
  final bool enabled;

  static const double _height = 44;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final anchor = Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: overlay),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
    );
    HapticFeedback.selectionClick();
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    // 菜单弹出前先撤掉已有焦点：否则菜单关闭后 PopupMenuRoute 会把焦点
    // 归还给父 FocusScope，在那里下钻到同页唯一 TextField，白弹一次键盘。
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showMenu<T>(
      context: context,
      position: RelativeRect.fromRect(anchor, Offset.zero & overlay.size),
      requestFocus: false,
      color: MeiloSkin.elevated(dark),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
      ),
      items: [
        for (final option in options)
          PopupMenuItem<T>(
            value: option,
            height: _height,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    labelOf(option),
                    style: MeiloType.body(tracking)
                        .copyWith(color: MeiloSkin.text(dark)),
                  ),
                ),
                if (option == selected)
                  Icon(AppIcons.check, size: 18, color: MeiloSkin.sub(dark)),
              ],
            ),
          ),
      ],
    );
    if (!context.mounted) return;
    // 菜单关闭后兜底再撤一次焦：route 归还焦点后若下钻到了输入框，
    // 这里一并清掉，保证回调与重建不会带出软键盘。
    FocusManager.instance.primaryFocus?.unfocus();
    if (picked == null || picked == selected) return;
    onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => _open(context) : null,
        child: SizedBox(
          height: _height,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                labelOf(selected),
                style: MeiloType.body(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
              const SizedBox(width: 2),
              Icon(AppIcons.expandVert, size: 18, color: MeiloSkin.faint(dark)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 行尾的文字动作（「清空」「复制」「粘贴」这类）。
///
/// 不用 TextButton：Material 按钮自带水波纹、minWidth 和 tapTargetSize，会把
/// 分组卡右侧 16dp 的内距顶成 10dp，和左边的标题对不齐。`onTap == null` 时
/// 只置灰、不响应 —— 调用方自己决定灰到什么程度（destructive / faint）。
class IosRowAction extends StatelessWidget {
  const IosRowAction({
    super.key,
    required this.label,
    required this.onTap,
    required this.color,
  });

  final String label;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    return Pressable(
      onTap: onTap,
      builder: (context, pressed) => Container(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(left: 8),
        color: pressed ? MeiloSkin.segmentTrack(dark) : iosTransparent,
        child: Text(
          label,
          style: MeiloType.body(iosTracking(context))
              .copyWith(fontWeight: FontWeight.w600, color: color),
        ),
      ),
    );
  }
}
