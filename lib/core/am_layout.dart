import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Apple Music 版播放页（音乐模式）的几何与时间格式。
///
/// 为什么单开一份而不是复用 [MeiloSkin] 里的数值：两个场景的排版目标不同 ——
/// 听书播放页（`ui/play.dart`）要的是「隔一臂距离也能抓住进度条」，音乐播放页
/// 要的是 Apple Music Now Playing 那种「一条细线 + 一颗小圆点」。数值上两者最后
/// 走得很近（封面内距 26、圆角 12、进度 7/12，见 MeiloX `AppleMusicDimensions.kt`
/// 与 `AppleMusicProgressSlider.kt`），但派生方式不同：听书页是散落的常量，这里是
/// 一份可求和的竖向节奏表（[mainControlsHeight]）。合并不省钱，反而会把两边都
/// 绑死，所以刻意不合并。
///
/// 本文件只放常量与纯函数：任何一行都不碰 Widget，才能在
/// `test/am_layout_test.dart` 里把「剩余时间算错」这类错误钉死在单元测试层。
class AmLayout {
  const AmLayout._();

  /// 封面左右内距。MeiloX 的 artworkInset 是 26（AppleMusicDimensions.kt:7），
  /// 原来取 24 只是为了好算。
  static const double artworkInset = 26;

  /// 封面圆角。同样是 MeiloX 的 12dp；8dp 在深色玻璃背板上像被刀切过。
  static const double artworkRadius = 12;

  /// 封面下沿到歌名行顶的间距。
  ///
  /// 源码写的是 `minTopMargin = 16.dp`（AppleMusicPlayer.kt:269），但那是「封面
  /// 底到相册信息行命中框」的距离，信息行自己还有内部留白；屏幕上量到的
  /// 封面底 → 歌名字顶是 29~30（MeiloX 实拍 300.5 → 329.5）。取 30 对齐像素：
  /// 实测封面底 301、歌名 332.5，与 MeiloX 的 300.5 / 329.5 同高。
  static const double coverGap = 30;

  /// 封面顶能贴到的最高处（从安全区顶算）。
  ///
  /// 源码 `topLimit = topSafeArea + 12`；我们顶部还有抓手要躲，实拍量到
  /// MeiloX 的封面顶在状态栏下 39.5，取 40。早先用 handleHit(44) 当代价是多
  /// 让掉 4.5dp，封面整体低了一点点。
  static const double artworkTopLimit = 40;

  /// 歌名行底到进度块顶的间距。
  ///
  /// 源码写的是 `albumInfoBottomGap = 24.dp`，但它的进度块里轨道是**贴块顶**
  /// 画的，我们的 [_Scrubber] 为了手感把 28dp 的命中区居中留白，轨道因此落在
  /// 块内 +8；标签行（现为 22）也在块内。照抄 24 时实拍轨道比 MeiloX 低 16dp
  /// （409 vs 392.5）。这里对齐的是**屏幕上的像素**：24 − 16 = 8。
  static const double infoToProgress = 8;

  /// 进度条那一块的高度：轨道命中区 28 + 2 + 时间那行。
  ///
  /// 写成常量不是为了好改，是为了 [mainControlsHeight] 能被算出来 —— 封面
  /// 要从控制区头顶往回量，控制区高度必须编译期确定，否则第一帧画错位置。
  static const double scrubBlockHeight = scrubHitHeight + 2 + timeRowHeight;

  /// 时间标签那一行的高度。
  ///
  /// 源码是 heightIn(min = 22.dp)（PlayerControlsSection.kt 的时间行）。早先
  /// 取 17 是把「12sp 字 + 行高」当成了整行，字号一放大那行就贴到轨道上；22 让
  /// 时间行自己带住上下留白，与源码一致。多出来的 5dp 从 progressToTransport 里
  /// 挪（总高仍 313，传输键、动作栏、封面的绝对位置一个像素都不动）。
  static const double timeRowHeight = 22;

  /// 进度条到传输键的间距（源码两个 `Spacer(24.dp)` 中的前一个）。
  ///
  /// 这里是 19 而不是源码的 24：我们按源码把时间行抬到 min 22（+5）之后，块尾
  /// 自然长了 5dp。要让传输键那一排还停在实拍对齐的 472.5，这 5dp 只能从这里
  /// 让出来。**对齐的仍然是屏幕像素**，跟 infoToProgress 取 8 是同一个理由。
  static const double progressToTransport = 19;

  /// 传输键到音量槽位的间距。
  ///
  /// 2026-11-12：传输键与动作栏之间补上 Apple Music 那条音量条（原来这里是
  /// 一整段 [transportToActions] 40）。40 拆成「前缝 8 + 音量行 28 + 后缝 12」，
  /// 控制区因此从 313 长到 321 —— 传输键、动作栏、封面三者的相对次序不变，
  /// 只是把一段死缝换成了一条真的能调音量的槽位。
  static const double transportToVolume = 8;

  /// 音量槽位那一行的高度（命中区）。
  ///
  /// 与进度条同口径：视觉轨道 7dp（按下弹到 12）在 28dp 的命中区里垂直居中，
  /// 上下各留 10.5dp 给手指。它比进度条短得多（两侧还要各让一颗喇叭），
  /// 所以命中区不能再压。
  static const double volumeRowHeight = 28;

  /// 音量条两侧喇叭图标的尺寸（MeiloX 音量槽位是 14~16dp 这一档）。
  static const double volumeIconSize = 15;

  /// 喇叭图标与轨道之间的缝。
  static const double volumeIconGap = 12;

  /// 喇叭按钮的命中宽度。图标 15 装在 32 里，左右各留 8.5 给手指。
  static const double volumeIconHit = 32;

  /// 音量条到最底下那条动作栏的间距。
  ///
  /// 动作栏那 48dp 本身自带图标上下的留白（22 的图标居中，上下各 13），
  /// 所以这里 12 已经足够把轨道和图标分开，不会糊成一片。
  static const double volumeToActions = 12;

  /// 传输键到最底下那条动作栏的间距（= 音量槽位整段：前缝 + 行高 + 后缝）。
  ///
  /// 保留这个名字是因为它是竖向节奏表里的原始刻度：两端那一对间距
  /// （进度→传输 19、传输→动作 40）是按实拍像素定的。插入音量条之后
  /// 40 变 48，两端的绝对位置随之下移 8 —— 换来的是一整条 Apple Music 的
  /// 音量槽位，而不是把音量条硬塞进原来的 40 里（那样后缝只剩 4，轨道会
  /// 贴着动作栏的图标）。
  static const double transportToActions =
      transportToVolume + volumeRowHeight + volumeToActions;

  /// 动作栏到屏幕底的距离（源码 `Spacer(16.dp)`，导航栏 inset 由 SafeArea 给）。
  static const double bottomPad = 16;

  /// 封面态「控制区」的预留高度：歌名行 + 进度 + 传输键 + 动作条，连同它们
  /// 之间的间距，全算在内。
  ///
  /// 定高的原因不是偷懒：播放页两态是同一张封面在飞，封面的大小要从
  /// 「控制区头顶」往回算（`amArtworkFrame` 的 normal rect）。若让控制区自然
  /// 撑开，就得先量一帧才知道有多高，第一帧会画错位置；源码同样用常量
  /// （`bottomControlsHeight = 300.dp`，AppleMusicPlayer.kt:246）。
  ///
  /// 这一串数是照 MeiloX 的竖向节奏抄的（AppleMusicPlayer.kt:246-287 与
  /// PlayerControlsSection.kt:55-97）：歌名行独立于控制区，往下 24 是进度条，
  /// 再 24 是传输键（84 高），再 24 是最底下那条动作栏，最后 16 收边。
  ///
  /// 早先是「歌名行算在控制区里面，间距全挤成 14 + 4 + 10」，总高 268。结果
  /// 与 MeiloX 同一屏实拍对比，歌名低了 41dp、进度条低了 57dp、传输键低了
  /// 38dp，动作栏却几乎一样高 —— 整簇贴着底线往上摞，上半屏空出一大片。
  ///
  /// 2026-11-12：传输键与动作栏之间插入音量槽位，总高 313 → 321。音量行的
  /// 高度走 [transportToActions]（8 + 28 + 12）进表，[playPlan] 与封面落点
  /// 都是从这个和推出来的，所以不需要在渲染层另加一处常量。
  static const double mainControlsHeight =
      titleBlockHeight +
      infoToProgress +
      scrubBlockHeight +
      progressToTransport +
      transportRowHeight +
      transportToVolume +
      volumeRowHeight +
      volumeToActions +
      bottomRowHeight +
      bottomPad;

  // ── 手机分辨率自适应（2026-11-06）────────────────────────────────────────
  //
  // 目标：**同一套比例，多种分辨率**。封面永远占「可用宽」的 ~85.5%，其余
  // 元素随宽度等比放大；矮屏（16:9）放不下时，从「控制区整块」等比缩回，
  // 而不是像以前那样把封面压小 —— 旧行为 16:9 上封面只剩 71% 宽、20:9 上
  // 却吃满 87%，同一份代码两种观感（用户 2026-11-06 反馈）。
  //
  // 三个量的分工：
  //   [k]             以 360dp 设计宽为基准的等比（0.90~1.25）。大屏字更大是
  //                   期望行为，密度不同也不会错位（dp 已经吸收 density）。
  //   [controlsScale] 只吞「封面吃满宽之后放不下控制区」的差额，下限 0.80。
  //   [side]          封面边长；只有矮到连 0.80 的控制区都放不下时才让位。
  static PlayPlan playPlan(Size size) {
    final w = size.width;
    final h = size.height;
    final k = (w / 360.0).clamp(0.90, 1.25);
    final inset = artworkInset * k;
    final topLimit = artworkTopLimit * k;
    final gap = coverGap * k;
    final controlsHeight = mainControlsHeight * k;

    var side = w - inset * 2;
    var controlsScale = 1.0;
    final slack = h - topLimit - gap - side; // 封面吃满宽后，控制区能拿的高度
    if (slack < controlsHeight) {
      controlsScale = (slack / controlsHeight).clamp(0.80, 1.0);
      if (slack < controlsHeight * 0.80) {
        // 极端矮屏（例如横屏或 4:3 平板）：封面让位，控制区保 0.80 可读。
        side = (h - topLimit - gap - controlsHeight * 0.80).clamp(120.0, side);
        controlsScale = ((h - topLimit - gap - side) / controlsHeight).clamp(
          0.80,
          1.0,
        );
      }
    }
    final controlsTop = h - controlsHeight * controlsScale;
    return PlayPlan(
      scale: k,
      hPad: (w - side) / 2,
      side: side,
      topLimit: topLimit,
      coverGap: gap,
      controlsHeight: controlsHeight,
      controlsScale: controlsScale,
      controlsTop: controlsTop,
      artBottom: controlsTop - gap,
    );
  }

  /// 是否按 iOS 27 风格横屏播放页排版。
  ///
  /// 真机横屏（640×360、800×360、844×390、915×412）与宽屏平板
  /// （1024×768、1280×800）都进横屏；Flutter 默认 800×600 测试表面
  /// （宽高比 1.33、宽 < 900）仍留在竖屏，避免既有测试受影响。
  static bool isLandscapePlay(Size size) {
    final w = size.width;
    final h = size.height;
    return w > h && w >= 560 && (w / h >= 1.45 || w >= 900);
  }

  /// 横屏控制区基准高度（不含音量条）：
  /// 52 标题 + 6 + 52 进度 + 8 + 62 传输 + 4 + 48 底行。
  static const double splitControlsHeightCompact = 232.0;

  /// 横屏控制区基准高度（含音量条）：compact + 6 + 28 音量 + 6。
  static const double splitControlsHeightWithVolume = 272.0;

  /// 封面聚焦态控制区基准高度（含音量条）：
  /// 52 标题 + 8 + 52 进度 + 12 + 68 传输 + 8 + 28 音量 + 10 + 48 底行。
  static const double focusControlsBaseHeight = 286.0;

  /// 横屏播放页的一次性几何：分栏（p=1）与封面聚焦（p=0）两态互不重叠。
  static LandscapePlayPlan landscapePlayPlan(Size size) {
    final w = size.width;
    final h = size.height;
    final hMargin = (w * 0.032).clamp(14.0, 36.0).toDouble();
    final vMargin = (h * 0.04).clamp(10.0, 28.0).toDouble();
    final gutter = (w * 0.03).clamp(16.0, 36.0).toDouble();
    final usableW = w - hMargin * 2;
    final usableH = h - vMargin * 2;
    // 分栏态采用 Apple Music iOS 27 黄金比例：左列 ~44% 放封面与控制，右列 ~56% 放歌词/队列。
    final splitLeftW = ((usableW - gutter) * 0.44).clamp(
      220.0,
      math.min(410.0, (usableW - gutter) * 0.50),
    ).toDouble();
    final splitRightX = hMargin + splitLeftW + gutter;
    final splitRightWidth = (w - splitRightX - hMargin).clamp(200.0, usableW).toDouble();

    final splitShowVolume = usableH >= 410.0;
    final splitBase = splitShowVolume
        ? splitControlsHeightWithVolume
        : splitControlsHeightCompact;
    final splitScale = (usableH * 0.52 / splitBase).clamp(0.62, 1.04).toDouble();
    final splitControlsHeight = splitBase * splitScale;
    final artGap = (12.0 * splitScale).clamp(8.0, 18.0).toDouble();
    final splitArtSide = math.min(
      math.min(splitLeftW * 0.84, 280.0),
      math.max(88.0, usableH - splitControlsHeight - artGap),
    );
    final splitTotalH = splitArtSide + artGap + splitControlsHeight;
    final splitTopY = vMargin + math.max(0.0, (usableH - splitTotalH) / 2);
    final splitArtLeft = hMargin + (splitLeftW - splitArtSide) / 2;
    final splitArtRect = Rect.fromLTWH(
      splitArtLeft,
      splitTopY,
      splitArtSide,
      splitArtSide,
    );
    final splitControlsRect = Rect.fromLTWH(
      hMargin,
      splitTopY + splitArtSide + artGap,
      splitLeftW,
      splitControlsHeight,
    );
    final rightPaneRect = Rect.fromLTWH(splitRightX, 0, splitRightWidth, h);

    // 封面聚焦态（p=0）：左半大封面居中、右半整套控制居中（始终含音量条）。
    final focusLeftW = math.min((usableW - gutter) * 0.46, splitLeftW);
    final focusRightX = hMargin + focusLeftW + gutter;
    final focusRightAvailW = (w - focusRightX - hMargin).clamp(240.0, usableW).toDouble();
    final focusArtSide = math.min(
      focusLeftW * 0.88,
      usableH * 0.84,
    ).clamp(140.0, 380.0).toDouble();
    final focusArtRect = Rect.fromLTWH(
      hMargin + (focusLeftW - focusArtSide) / 2,
      vMargin + (usableH - focusArtSide) / 2,
      focusArtSide,
      focusArtSide,
    );
    final focusControlsW = math.min(focusRightAvailW, 400.0);
    final focusScale = (math.min(
      usableH / focusControlsBaseHeight,
      focusControlsW / 310.0,
    )).clamp(0.65, 1.08).toDouble();
    final focusControlsH = focusControlsBaseHeight * focusScale;
    final focusControlsRect = Rect.fromLTWH(
      focusRightX + (focusRightAvailW - focusControlsW) / 2,
      vMargin + (usableH - focusControlsH) / 2,
      focusControlsW,
      focusControlsH,
    );

    return LandscapePlayPlan(
      hMargin: hMargin,
      vMargin: vMargin,
      gutter: gutter,
      splitArtRect: splitArtRect,
      splitControlsRect: splitControlsRect,
      splitScale: splitScale,
      splitShowVolume: splitShowVolume,
      splitControlsBaseHeight: splitBase,
      rightPaneRect: rightPaneRect,
      focusArtRect: focusArtRect,
      focusControlsRect: focusControlsRect,
      focusScale: focusScale,
      focusControlsBaseHeight: focusControlsBaseHeight,
    );
  }

  /// 歌名行（标题 + 2dp + 歌手）的高度，给「同点插值」当起点用。
  ///
  /// 46 = 标题行高 24 + 2 + 歌手行高 19 + tracking 的余量。源码这一行是
  /// 42（两个 21sp 行高），我们用 46 是因为标题 18sp 的实际行盒比 21 高一点。
  static const double titleBlockHeight = 46;

  /// 封面投影的模糊半径。源码是 elevation 16dp，Android 的 elevation 换到
  /// Flutter 得自己给 blurRadius，28 是实拍对过的一档。
  static const double artworkShadow = 28;

  /// 标题字号（w700）。源码 `headlineSmall.copy(fontSize = 18.sp)`。
  ///
  /// 原来是 22：22 的标题配 22 的歌手，两行一样重，扫过去分不出谁是标题。
  /// 实拍图上是 18 / 17，标题只比歌手重一档、字号只大一点。
  static const double titleSize = 18;

  /// 艺人/副标题字号（w400，不透明度 .40 —— 源码 `White alpha 0.4`）。
  static const double artistSize = 17;

  /// 进度轨道静止粗细（源码 `thickness = 7.dp`，AppleMusicProgressSlider.kt:99-114）。
  ///
  /// 早先是 4：细得像一根分隔线，缩略图里几乎看不见。Apple Music 是 7，
  /// 按下时弹到 12（YG 2026-11-06：「我说的宽是上下」）。
  static const double scrubHeightIdle = 7;

  /// 按下/拖动时的轨道粗细（源码 12.dp，spring(dampingRatio .6, stiffness 200)）。
  static const double scrubHeightActive = 12;

  /// 轨道画布高（源码 Canvas 14.dp）：粗细在画布内垂直居中，按下变粗不跳位。
  static const double scrubCanvasHeight = 14;

  /// 进度条命中区高度（视觉 14 居中，上下各 7 留给手指）。
  static const double scrubHitHeight = 28;

  /// 按下时整块（轨道 + 时间行）放大的倍数（源码 1.0f → 1.05f）。
  ///
  /// 这是「按下有反应」的第一层：轨道变粗是局部，整块一起微微放大才是
  /// 手指按在实体按钮上的感觉。只放大不位移，所以松手不会跳。
  static const double scrubPressScale = 1.05;

  /// 轨道整体的不透明度档位：源码 `trackOpacity` 0.6 → 按下 0.8（.kt:99-114）。
  ///
  /// 它乘在两段颜色上，不是直接当白 α —— 源码绘制是
  /// `drawRect(White.copy(alpha = 0.5f))`（未播）与 `drawRect(White)`（已播），
  /// 再整体乘这一档。所以有效 α 是：未播 0.30 / 0.40，已播 0.60 / 0.80。
  static const double scrubTrackOpacityIdle = 0.6;
  static const double scrubTrackOpacityActive = 0.8;

  /// 未播段的白 α（源码 `Color.White.copy(alpha = 0.5f)`）。
  static const double scrubUnplayedAlpha = 0.5;

  /// 已播段的白 α（源码直接 `Color.White`，纯白）。
  static const double scrubPlayedAlpha = 1.0;

  /// 时间文字的不透明度：源码 0.45 → 按下 0.62。
  static const double scrubTimeAlphaIdle = 0.45;
  static const double scrubTimeAlphaActive = 0.62;

  /// 松手后位置锁：seek 已发出、播放器还没跟上时，UI 继续显示目标位置。
  ///
  /// 源码 pendingSeek 锁 1000ms。慢源（网易云 500 / 换源重连）要 1–3 秒才
  /// 真正开始播新位置，不锁的话进度条会先弹回旧位置、再跳一次。
  static const Duration pendingSeekHold = Duration(milliseconds: 1000);

  /// 位置流追上目标多少以内就认为「已经过去了」，不再用锁值。
  static const Duration pendingSeekSettle = Duration(milliseconds: 400);

  /// 上一/下一图标尺寸（MeiloX `skipIconSize = 44.dp`）。
  static const double transportSize = 44;

  /// 运输键的命中区直径（MeiloX `playTargetSize / skipTargetSize = 64.dp`）。
  ///
  /// 图标 44 装在 64 的可点范围里：图标大小决定视觉重量，命中区决定好不好点，
  /// 两者不是一回事 —— 之前把图标画到 56 整，「上一首」就比封面还抢眼。
  static const double playSize = 64;

  /// 运输键那一行的高度（MeiloX `height = 84.dp`）。
  static const double transportRowHeight = 84;

  /// 最底下那条动作栏的行高（源码 `PlayerActionToolbar` 48dp 命中区）。
  static const double bottomRowHeight = 48;

  /// 底部行之间的间距。
  static const double bottomGap = 8;

  /// 传输键那一行的上下留白。
  static const double transportPad = 12;

  // ── 音量槽位的手感（与进度条同一套 Apple Music 语法）────────────────────

  /// 点两侧喇叭 / 读屏增减时的一步。
  static const double volumeStep = 0.1;

  /// 喇叭图标的不透明度：常态 0.45、按下 0.85。
  ///
  /// 它同时是「指示」与「按钮」：常态比轨道（0.30/0.60）亮一档，看得见形状；
  /// 按住整行放大时再提亮到 0.85，手指知道这一条正在被操作。
  static const double volumeIconAlphaIdle = 0.45;
  static const double volumeIconAlphaActive = 0.85;

  /// 拖到 0.0 / 1.0 端点时，对应侧喇叭轻弹一次的缩放幅度与时长。
  ///
  /// 只是一次「到底了」的确认，不是循环呼吸 —— 弹簧会把值拉回 1.0，
  /// 连着拖在端点上也不会重复触发（见 `_noteVolumeEndpoint`）。
  static const double volumeEndpointPulseScale = 0.18;
  static const Duration volumeEndpointPulseDuration = Duration(
    milliseconds: 180,
  );

  /// 已播时间字号（源码左侧 12sp Medium）。
  static const double timeSize = 12;

  /// 剩余时间的字号（源码右侧 11sp Bold —— 比左侧小一号、粗一档）。
  static const double timeRemainingSize = 11;

  /// 底部行的文字字号。
  static const double bottomRowSize = 13;

  /// 队列行高。
  static const double queueRowHeight = 56;

  /// 队列行封面边长。
  static const double queueCover = 40;

  // ── 顶部抓手（MeiloX `AppleMusicPlayer.kt:407-417`）──────────────────────
  //
  // 图上那张「58×4 一根白条」不是装饰，是这个面板唯一常驻的拖拽暗示：
  // 封面态与歌词态都有它，位置一模一样，切换时才不会觉得整页跳了一下。

  /// 抓手长度。
  static const double handleWidth = 58;

  /// 抓手厚度。
  static const double handleHeight = 4;

  /// 抓手上沿距安全区顶部的距离。
  ///
  /// 源码在 topSafeArea 后再加 handleTopInset；此处已在 SafeArea 内。
  static const double handleTop = 18;

  /// 抓手的不透明度（源码 `Color.White alpha 0.3`）。
  static const double handleAlpha = 0.30;

  /// 抓手的可点高度。视觉 4dp 抓不住，命中区撑到 44。
  static const double handleHit = 44;

  // ── 标题行右侧两颗钮（源码 `Title.kt:118-172`）─────────────────────────

  /// 两颗钮里那层 Apple Music 半透明玻璃圆盘的直径。
  ///
  /// 命中区仍是 [actionDot]（34dp），只是内衬缩到 30dp，四周留 2dp 给高光边
  /// 与按压扩散；深色白 14%、浅色黑 8%，0.5dp 白 10% 高光细边。
  static const double actionDisc = 30;

  /// 两颗钮的命中区（源码 `Box(34.dp)`）。
  ///
  /// 2026-11-06 改回源码：早先我们画了 40dp 磨砂圆底（怕星星落在浅色唱片封面
  /// 上消失），实拍对比 Apple 是无底盘纯图标 —— 那个灰圆在纯色封面上反而更脏，
  /// 而且 40dp 比源码大一圈、把歌名挤窄了。命中区仍按 34 给，够手指点。
  static const double actionDot = 34;

  /// 星星图标尺寸（源码 24dp）。
  static const double actionGlyphStar = 24;

  /// 「更多」图标尺寸（源码 22dp）。
  static const double actionGlyph = 22;

  /// 两颗钮之间的距离（源码 `spacedBy(12.dp)`）。
  static const double actionGap = 12;

  /// 图标本体的不透明度（源码 `Color.White alpha 0.8`）。
  static const double actionIconAlpha = 0.8;

  // ── 歌词 / 队列态顶部的小封面行（源码 `:291-321, :484-534`）──────────────

  /// 小封面边长。
  static const double lyricHeaderSize = 68;

  /// 小封面圆角。
  static const double lyricHeaderCorner = 10;

  /// 小封面行距抓手底部的距离。
  static const double lyricHeaderTop = 14;

  /// 小封面行的左右内缩（源码 `headerInset = 28.5.dp`）。
  static const double lyricHeaderInset = 28.5;

  /// 封面与文字之间的距离。
  static const double lyricHeaderGap = 12;

  /// 小封面行里的歌名 / 歌手字号（源码 16 / 15）。
  static const double lyricHeaderTitleSize = 16;
  static const double lyricHeaderArtistSize = 15;

  // ── 底部动作条（源码 `PlayerActionToolbar.kt:95-103`）────────────────────

  /// 整行的不透明度。源码注释：弱化工具条、突出控制排。
  // 0.5 在深色封面上只有约 2:1 对比度（低于图形 3:1）；抬到 0.72 仍弱于
  // 传输键，但看得清。2026-11-10 实拍调整。
  static const double actionRowAlpha = 0.72;

  /// 每颗动作的命中区。
  static const double actionHit = 48;

  // ── 歌词行的视觉（源码 `PlayerLyricsView.kt:257-382`）────────────────────

  /// 当前行字号（源码主行 `28.sp` Bold）。
  static const double lyricMainSize = 28;

  /// 非当前行的字号。源码各行同字号、只靠模糊与透明度分层；实拍图里能看出
  /// 上下行更小，折中取 20（原实现是 15，太小，一屏能塞十几行，像目录）。
  static const double lyricOtherSize = 20;

  /// 译文字号（源码 LyricScreen.kt:145 默认 18sp Bold）。
  static const double lyricTransSize = 18;

  /// 歌词模糊半径表（**渲染像素**，不是 dp），取自 AM++ 的
  /// `BidirectionalBlurPolicy`（源头 a23bc/amlyricblur，MIT）。
  ///
  /// 关键点是**双向不等距**：还没唱到的行每一档都比唱过的行更小 —— 视线往上
  /// 扫（已经唱过的）能看清更远，往下扫（还没到的）很快就虚掉，眼睛就会停
  /// 在当前句上。原实现是等距 `2.0 × 档数`，上下对称，读起来像一条平推的
  /// 渐变，没有「焦点」。
  static const List<double> lyricBlurPastPx = <double>[0, 13, 17, 22];

  /// 未来方向（还没唱到）的模糊表。
  static const List<double> lyricBlurFuturePx = <double>[0, 8, 13, 17, 22];

  /// 单行可见模糊的上限（px）。超过它的区域交给渐隐，再糊只是一团灰。
  static const double lyricBlurMaxPx = 22;

  /// 渲染层兜底上限（px）：任何计算失误都不许超过它。
  static const double lyricRenderBlurMaxPx = 32;

  /// 模糊档位切换的过渡时长。直接跳档会「闪」一下，300ms 才像镜头在对焦。
  static const Duration lyricBlurTransition = Duration(milliseconds: 300);

  /// 透明度分层的档数上限。再远的行交给渐隐，字号/模糊都不用继续加码。
  static const int lyricDimCap = 3;

  /// 手动滚歌词后多久恢复自动跟随（accompanist-lyrics-ui 的
  /// autoScrollResumeDelay = 2500ms；AMLL 是 500ms，太急，手指还没离开屏幕
  /// 就被拽回去）。用户主动滑动时暂停自动居中，停手 2.5s 再回到当前行。
  static const Duration lyricFollowResume = Duration(milliseconds: 2500);

  /// 跨行滚动的时长（KLyrics ElasticCatchUp + AMLL spring 的时长化）。
  ///
  /// 原实现固定 320ms：跳 1 行和跳 6 行一个速度，跳远了像瞬移。
  /// 这里做两件事：
  /// 1. 距离项照 KLyrics 的弹性追赶 `stagger×√distance`（stagger=100ms，
  ///    基准 300ms）——跳得越远给得越久，但增幅收敛；
  /// 2. 行间隔项照 AMLL `base/spring.ts` 的 interval→stiffness 映射：
  ///    interval 越短（快歌）越硬越干脆，越长（慢歌）越软越慢。
  ///
  /// AMLL 原式：ratio = (1 − (clamp(interval,100,800) − 100)/700)^0.2，
  /// stiffness = 170 + ratio×50，damping = √stiffness × 2.2。刚度和时长反比，
  /// 所以这里用 `1 − ratio^0.2` 去调时长：短间隔 0.80×，长间隔 1.20×。
  static Duration lyricScrollDuration(int distance, {Duration? interval}) {
    final d = distance.abs().clamp(1, 12);
    final base = 300.0 + 100.0 * math.sqrt(d.toDouble());
    var factor = 1.0;
    if (interval != null && interval > Duration.zero) {
      final ms = interval.inMilliseconds.clamp(100, 800).toDouble();
      final ratio = 1 - (ms - 100) / 700;
      factor = 0.80 + 0.40 * (1 - math.pow(ratio, 0.2).toDouble());
    }
    final total = (base * factor).clamp(240.0, 900.0);
    return Duration(milliseconds: total.round());
  }

  /// 窄视口阈值（dp）。窄屏上行宽小、行距也小，同样的模糊半径会把邻行糊成
  /// 一条灰带，所以按 AMLL 的 narrowViewport 规则整体乘 [lyricNarrowBlurScale]。
  static const double lyricNarrowWidth = 400;

  /// 窄视口下的模糊系数（AMLL base/index.ts resolveBlurLevel：窄屏 level×0.8）。
  static const double lyricNarrowBlurScale = 0.8;

  /// 距离当前行 [offset] 行时的模糊半径（渲染像素）。
  ///
  /// [offset] < 0 是已经唱过的行，> 0 是还没唱到的行，0 是当前行（不糊）。
  /// [narrow] 为 true（视口宽 < [lyricNarrowWidth]）时整表乘 0.8。
  ///
  /// 还没到第一句（前奏）时调用方要以**首行**为锚算 offset（0 = 首句），
  /// 首句清晰、越往后越糊。早先这里有个「hasCurrent=false → 整页 22px」的
  /// 分支，前奏一进来整片糊成灰带、一个字都读不出（YG 2026-11-06 实拍发现），
  /// 已删。上游 AMLL 的 resolveBlurLevel 同样以首行为锚。
  static double lyricBlurPx(int offset, {bool narrow = false}) {
    final k = narrow ? lyricNarrowBlurScale : 1.0;
    final d = offset.abs();
    if (d == 0) return 0;
    final table = offset < 0 ? lyricBlurPastPx : lyricBlurFuturePx;
    final v = d < table.length ? table[d] : lyricBlurMaxPx;
    return (v * k).clamp(0, lyricRenderBlurMaxPx).toDouble();
  }

  /// 歌词顶部淡出高度。
  ///
  /// 源码 AppleMusicPlayer.kt:554 实际传入的是 AppleMusicDimensions.lyricTopFade (100.dp)。
  /// 此前误抄 LyricScreen.kt:121 的默认形参 20.dp。
  static const double lyricTopFade = 100;

  /// 歌词底部淡出高度。
  ///
  /// 源码 AppleMusicPlayer.kt:555 实际传入的是 AppleMusicDimensions.lyricBottomFade (0.dp)。
  /// 音乐播放页底部不设固定渐隐（靠 controlsFadeRange 动态处理或贴底不遮）；此前误抄
  /// LyricScreen.kt:122 的默认形参 100.dp。
  static const double lyricBottomFade = 0;

  /// 歌词区滚动预留/保持活动区（源码 LyricScreen.kt:242，PlayerLyricsView 默认 100dp）。
  static const double lyricKeepAliveZone = 100;

  /// 渐隐带末端之后保留的那一档不透明度。
  ///
  /// 原样照抄上游时，带子末端直接抹成 0，控制区下面那块就整片空白 —— 控制条
  /// 五秒自动收起后更明显，屏幕下半屏一个字都没有，像空了一块（YG 原话：
  /// 「应该把虚化直接延伸到底部」）。这里让带子末端只降到 [lyricTailAlpha]，
  /// 再一路淡到视口底：底部始终有后续的句子在，但足够淡，不跟控件抢。
  static const double lyricTailAlpha = 0.2;

  /// 渐隐带的起点：末端往上 15% 视口高。
  static double lyricBandStart({
    required double height,
    required double bandEnd,
  }) => bandEnd - height * 0.15;

  /// 当前行的垂直锚点：源码 `offset = 48.dp`（`LyricScreen.kt:269-362`、
  /// `PlayerLyricsView.kt:288-353`：`scrollBy` 把焦点行对齐到
  /// `viewportStart + 48.dp + keepAliveZone`）。
  static const double lyricFocusOffset = 48;

  /// 当前行该落在视口的哪一条水平线上（从视口顶算起，dp）。
  ///
  /// **源码口径**：`topFade + 48dp` —— 当前行贴着歌词视口的上部，下面一大片
  /// 全是未唱行。不是整屏中点，也不是「可视窗口中点」。
  /// 2026-11-07 由「可视窗口中点」改成这一版（YG：「应该是上中部」；A 档）。
  ///
  /// 两处防御（为了让 320×568 到 393×852 都不出错）：
  /// 1. 不低于 [topFade]：48dp 落在顶部渐隐里就等于把当前行淡掉一半；
  /// 2. 不高于「渐隐带起点 − 半行」：矮屏上进度条顶一压上来，48dp 会把当前行
  ///    推进底部渐隐带。夹到带子之前，宁可贴边也不让当前行被淡掉。
  ///
  /// 落点只由 [controlsTop]（进度条轨道顶）决定，**与控件收起进度无关**：控制区
  /// 五秒无操作自动隐藏后歌词不跟着下移（YG：「底部回缩之后也不变」）。
  ///
  /// [controlsTop] 为 null（听书页、纯展示场景）时退回视口中点，与旧行为一致。
  static double lyricFocusY({
    required double height,
    required double topFade,
    required double? controlsTop,
  }) {
    if (controlsTop == null) return height / 2;
    final lo = topFade.clamp(0.0, height);
    final hi = lyricBandStart(
      height: height,
      bandEnd: controlsTop.clamp(0.0, height),
    ).clamp(lo, height);
    // 源码：视口顶 + topFade + 48dp。
    final want = lo + lyricFocusOffset;
    // 留出半行，别让当前行压在渐隐带上（矮屏兜底）。
    final safeHi = (hi - lyricMainSize / 2).clamp(lo, hi);
    return want.clamp(lo, safeHi);
  }

  /// 构造与 MeiloX [PlayerLyricsView.kt] 完全对齐的垂直渐隐渐变。
  ///
  /// 当 [topFade] > 0 时顶部淡入（0f 为透明，topFade 处为纯白）；
  /// 当 [bottomFade] > 0 时底部淡出（1 - bottomFade 处为纯白，1f 为透明）；
  /// 若某侧淡出高度为 0，则该侧不设透明过渡，保持不透明。
  ///
  /// [bandStart] / [bandEnd] 是上游的 `controlsFadeRange`（源码
  /// `AppleMusicArtworkMotion.kt:50-60` 的 `appleMusicLyricsControlsFadeRange`）：
  /// 控制区可见时，歌词在**轨道顶**前方 15% 视口高度内淡出；控制区收起时这条
  /// 渐隐带整体下移，歌词就一路铺到屏幕底。传 null 表示这一侧不设动态带。
  /// 单位与 [height] 相同（dp），从视口顶算起。
  static LinearGradient? lyricFadeGradient({
    required double height,
    double topFade = lyricTopFade,
    double bottomFade = lyricBottomFade,
    double? bandStart,
    double? bandEnd,
    double bandTailAlpha = 0,
  }) {
    if (height <= 0) {
      return null;
    }
    // 带子整段掉到视口下方（控制区收起到最底）时等于没有带。
    // 这时不能退回「贴着底边硬淡出」——那会在最后几像素抹掉下一句。
    final hasBand =
        bandStart != null &&
        bandEnd != null &&
        bandEnd > bandStart &&
        bandStart < height;
    if (topFade <= 0 && bottomFade <= 0 && !hasBand) {
      return null;
    }

    const clear = Color(0x00FFFFFF);
    const solid = Color(0xFFFFFFFF);
    final stops = <double>[];
    final colors = <Color>[];
    void add(double pos, Color color) {
      final p = pos.clamp(0.0, 1.0);
      if (stops.isNotEmpty && p <= stops.last) {
        // 同位置或倒序：以最后一次写入为准（后面的段落优先级更高）。
        if (p == stops.last) {
          colors[colors.length - 1] = color;
        }
        return;
      }
      stops.add(p);
      colors.add(color);
    }

    if (topFade > 0) {
      add(0, clear);
      add(topFade / height, solid);
    } else {
      add(0, solid);
    }
    if (bottomFade > 0 && !hasBand) {
      add(1 - bottomFade / height, solid);
      add(1, clear);
    } else if (!hasBand) {
      // 无底部渐隐时把「实心」显式写到视口底：与旧实现逐 stop 相同，
      // 现有 lyrics_pane_test 直接比对 stops 列表，不能少这一点。
      add(1, solid);
    }
    if (hasBand) {
      final bandEndClamped = bandEnd.clamp(0.0, height);
      add(bandStart / height, solid);
      if (bandEndClamped < height && bandTailAlpha > 0) {
        // 末端留一档余量再淡到视口底，避免控制区下面整片空白。
        add(
          bandEndClamped / height,
          solid.withValues(alpha: bandTailAlpha.clamp(0.0, 1.0)),
        );
        add(1, clear);
      } else {
        add(bandEndClamped / height, clear);
        if (bandEndClamped < height) add(1, clear);
      }
    }

    if (stops.length < 2) return null;
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: colors,
      stops: stops,
    );
  }

  /// 已播时间：`0:07` / `1:02:33`（永不显示小时位为 0 的 `0:03:41`）。
  static String amPosition(Duration pos) {
    final p = pos.isNegative ? Duration.zero : pos;
    final h = p.inHours;
    final m = p.inMinutes.remainder(60);
    final s = p.inSeconds.remainder(60);
    final ss = s.toString().padLeft(2, '0');
    if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
    return '$m:$ss';
  }

  /// 剩余时间：AM 右侧显示的是「还剩多久」，带减号。
  ///
  /// 越界（位置比总时长还大，换集瞬间的常见状态）夹到 `-0:00`，
  /// 而不是溢出成 `-1:59:59` 那种一眼假的数字。
  static String amRemaining(Duration total, Duration pos) {
    final left = total - pos;
    if (left <= Duration.zero) return '-0:00';
    return '-${amPosition(left)}';
  }

  /// 进度比例 0..1。总时长未知时返回 0 —— 让进度条停在起点，
  /// 而不是画出 NaN 那种整条变红的崩法。
  static double amScrubFraction(Duration total, Duration pos) {
    if (total <= Duration.zero) return 0;
    final f = pos.inMicroseconds / total.inMicroseconds;
    if (f.isNaN || f.isInfinite) return 0;
    return f.clamp(0.0, 1.0);
  }

  /// 队列态的「即将播放 · N 首」文案。
  static String upcomingLabel(int count) =>
      count <= 0 ? '即将播放 · 队列是空的' : '即将播放 · $count 首';
}

/// AM 播放页的颜色：全部从既有皮肤派生，不新造色值。
class AmColors {
  const AmColors._();

  static Color title(bool dark) => dark ? Colors.white : Colors.black;

  static Color subtitle(bool dark) => dark
      ? Colors.white.withValues(alpha: 0.60)
      : Colors.black.withValues(alpha: 0.60);

  /// 次要文字（空态说明等），固定 0.36。
  static Color faint(bool dark) =>
      (dark ? Colors.white : Colors.black).withValues(alpha: 0.36);

  /// 时间行文字：源码 0.45 → 按下 0.62（.kt:99-114）。
  static Color timeLabel(bool dark, {double press = 0}) => _alpha(
    dark,
    AmLayout.scrubTimeAlphaIdle,
    AmLayout.scrubTimeAlphaActive,
    press,
  );

  /// 未播轨道：白 α0.5 × trackOpacity（0.6 → 按下 0.8），即 0.30 / 0.40。
  static Color track(bool dark, {double press = 0}) => _alpha(
    dark,
    AmLayout.scrubUnplayedAlpha * AmLayout.scrubTrackOpacityIdle,
    AmLayout.scrubUnplayedAlpha * AmLayout.scrubTrackOpacityActive,
    press,
  );

  /// 已播轨道：白 α1.0 × trackOpacity，即 0.60 / 0.80。
  static Color trackPlayed(bool dark, {double press = 0}) => _alpha(
    dark,
    AmLayout.scrubPlayedAlpha * AmLayout.scrubTrackOpacityIdle,
    AmLayout.scrubPlayedAlpha * AmLayout.scrubTrackOpacityActive,
    press,
  );

  /// 音量条两侧的喇叭：常态 0.45 → 按住 0.85（[AmLayout.volumeIconAlphaIdle]）。
  ///
  /// 比未播轨道亮，是因为它是可点的按钮而不只是一条基准线；又不到纯白，
  /// 免得比传输键还抢眼。
  static Color volumeIcon(bool dark, {double press = 0}) => _alpha(
    dark,
    AmLayout.volumeIconAlphaIdle,
    AmLayout.volumeIconAlphaActive,
    press,
  );

  /// 按 [press] 在两档 α 之间线性插值（spring 会过冲，所以夹到 0..1）。
  static Color _alpha(bool dark, double idle, double active, double press) =>
      (dark ? Colors.white : Colors.black).withValues(
        alpha: (idle + (active - idle) * press).clamp(0.0, 1.0),
      );
}

/// [AmLayout.playPlan] 的结果：一次算清封面与控制区各自的落点，渲染层不再自己
/// 夹 clamp。字段都是 dp，用的时候直接进 Padding/SizedBox。
class PlayPlan {
  const PlayPlan({
    required this.scale,
    required this.hPad,
    required this.side,
    required this.topLimit,
    required this.coverGap,
    required this.controlsHeight,
    required this.controlsScale,
    required this.controlsTop,
    required this.artBottom,
  });

  /// 宽度基准倍率（360dp → 1.0），给需要跟随放大的小件（圆角、字距）用。
  final double scale;

  /// 封面左右外边距（= (宽 − 边长) / 2），控制区也用它做左右内缩。
  final double hPad;

  /// 封面边长。
  final double side;

  /// 封面上沿的最小留白（顶部安全区之下）。
  final double topLimit;

  /// 封面底 → 歌名行顶的间距。
  final double coverGap;

  /// 控制区未缩放高度（= mainControlsHeight × scale）。
  final double controlsHeight;

  /// 控制区缩放（1.0 常态；矮屏最大缩到 0.80）。
  final double controlsScale;

  /// 控制区（含歌名行）顶边 y。
  final double controlsTop;

  /// 封面底边 y。
  final double artBottom;

  /// 进度条轨道顶 —— 歌词渐隐带（controlsFadeRange）的锚点必须用它，
  /// 否则歌名块会被算进带子里、正中那句被抹淡。
  double get progressTop =>
      controlsTop +
      (AmLayout.titleBlockHeight + AmLayout.infoToProgress) * controlsScale;
}

/// [AmLayout.landscapePlayPlan] 的结果：横屏两态的精确、互不重叠的几何。
///
/// `p = 1` 为分栏（Split View），`p = 0` 为封面聚焦（Cover-Focus）；
/// [artRectAt] / [controlsRectAt] 在两态之间做同点插值。
class LandscapePlayPlan {
  const LandscapePlayPlan({
    required this.hMargin,
    required this.vMargin,
    required this.gutter,
    required this.splitArtRect,
    required this.splitControlsRect,
    required this.splitScale,
    required this.splitShowVolume,
    required this.splitControlsBaseHeight,
    required this.rightPaneRect,
    required this.focusArtRect,
    required this.focusControlsRect,
    required this.focusScale,
    required this.focusControlsBaseHeight,
  });

  final double hMargin;
  final double vMargin;
  final double gutter;

  /// 分栏态封面（正方形，在左列水平居中）。
  final Rect splitArtRect;

  /// 分栏态控制区（紧接封面下方）。
  final Rect splitControlsRect;

  /// 分栏态左列控制区统一缩放。
  final double splitScale;

  /// 可用高度足够时显示音量条。
  final bool splitShowVolume;

  /// 分栏态控制区未缩放基准高度（222 / 262）。
  final double splitControlsBaseHeight;

  /// 右栏（歌词 / 队列）全高矩形。
  final Rect rightPaneRect;

  /// 封面聚焦态左半大封面。
  final Rect focusArtRect;

  /// 封面聚焦态右半完整控制区（含音量条）。
  final Rect focusControlsRect;

  /// 聚焦态控制区统一缩放。
  final double focusScale;

  /// 聚焦态控制区未缩放基准高度（276）。
  final double focusControlsBaseHeight;

  /// 按过渡进度 `p`（0 = 聚焦，1 = 分栏）插值封面矩形。
  Rect artRectAt(double p) =>
      Rect.lerp(focusArtRect, splitArtRect, p.clamp(0.0, 1.0))!;

  /// 按过渡进度 `p`（0 = 聚焦，1 = 分栏）插值控制区矩形。
  Rect controlsRectAt(double p) =>
      Rect.lerp(focusControlsRect, splitControlsRect, p.clamp(0.0, 1.0))!;

  /// 封面圆角：16..12 随封面边长柔和缩放。
  double artCornerRadiusAt(double p) {
    final side = artRectAt(p).width;
    final soft = (side / 300.0).clamp(0.75, 1.15);
    return (12.0 + 4.0 * (1.0 - p.clamp(0.0, 1.0))) * soft;
  }
}
