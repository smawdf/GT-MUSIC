/// 播放页展开动效：MeiloX 的「共享元素 + 玻璃 morph + 背景手递手」三件套。
///
/// 逐项对照 `ui/component/sheet/PlayerSheetMotion.kt`（235 行）与
/// `PlayerTransitionGlass.kt`（61 行），全部由**同一个** progress 派生 ——
/// 这是源码里反复强调的一条：不要用多个独立的 AnimatedOpacity，否则节奏散。
///
/// 源码口径（PlayerSheetMotion.kt:20-25）：
///   stiffness 300 / dampingRatio NoBouncy → 临界阻尼，不弹；
///   0 → 0.3   只有玻璃容器在形变（胶囊 → 全屏，圆角收敛到 0）；
///   0.3 → 0.9 播放页内容 easeInCubic 淡入；
///   0.99      背景完全接管，过渡玻璃与投影消失。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/motion.dart';

/// 弹簧刚度（PlayerSheetMotion.kt:20）。
const double kPlayerSheetStiffness = 300;

/// 背景接管的进度终点（PlayerSheetMotion.kt:21）。
const double kPlayerBackgroundHandoffEnd = 0.99;

/// 迷你条内容淡净的进度终点（PlayerSheetMotion.kt:22）。
const double kPlayerMiniContentFadeEnd = 0.8;

/// 播放页内容开始淡入的进度。
///
/// 源码 PlayerSheetMotion.kt:24-25 是 0.3 → 0.9，照抄会「点开后先空白」：
/// 那一版靠**封面快照飞行**撑住前 60% 的画面，页面本身透明也看得见封面；
/// 我们这边没有跨组件的 rect 契约（见本文件顶注释第 1 条），形变期间唯一
/// 可见的就是这个容器，页面再淡就等于整块空地。所以把窗口提前到 0.2 起、
/// 0.8 满，并要求曲线前重后轻（见 [playerContentAlpha]）。
const double kPlayerContentAppearStart = 0.2;

/// 播放页内容全显的进度（源码是 0.9，提前理由同上）。
const double kPlayerContentAppearEnd = 0.8;

/// 临界阻尼：c = 2 * ζ * sqrt(k * m)，ζ = 1、m = 1 → 2*sqrt(300)。
///
/// 写成字面量是因为 `SpringDescription` 要 const；数值由 2 * math.sqrt(300) 算得，
/// 与源码 spring(dampingRatio = NoBouncy, stiffness = 300) 完全等价。
const double kPlayerSheetDamping = 34.64101615137755;

/// 源码同名弹簧（PlayerSheetMotion.kt:27-30）。
SpringDescription playerSheetSpring() => const SpringDescription(
  mass: 1,
  stiffness: kPlayerSheetStiffness,
  damping: kPlayerSheetDamping,
);

/// 灵动展开弹簧：更高的刚度（460）配轻度欠阻尼（ζ=0.87），起步利落、
/// 约 320ms 落定无拖尾，末段带极轻微的弹性呼吸（容器裁切仍夹在 [0, 1]，
/// 仅封面与层次内容吃一点自然回落）。
SpringDescription playerSheetOpenSpring() =>
    SpringDescription.withDampingRatio(mass: 1, stiffness: 460, ratio: 0.87);

/// 利落收起弹簧：高刚度近临界阻尼（520 / ζ=0.96），松手回胶囊干脆不拖泥带水，
/// 并且能无缝承接下拉甩动初速度。
SpringDescription playerSheetCloseSpring() =>
    SpringDescription.withDampingRatio(mass: 1, stiffness: 520, ratio: 0.96);

/// 点按迷你条触发的默认起步初速：消除静止弹簧前两帧的滞重感。
const double kPlayerSheetOpenLaunchVelocity = 1.15;

/// 线性插值（PlayerSheetMotion.kt:168 的 mix）。
double mix(double start, double end, double progress) =>
    start + (end - start) * progress;

/// v³（PlayerSheetMotion.kt:56）。
double easeInCubic(double value) {
  final v = value.clamp(0.0, 1.0);
  return v * v * v;
}

/// 1-(1-v)³（PlayerSheetMotion.kt:57）。
double easeOutCubic(double value) => 1 - easeInCubic(1 - value);

/// 背景透明度（PlayerSheetMotion.kt:58）：0 → 0.99 之间背景逐渐接管。
double playerBackgroundAlpha(double progress) =>
    easeInCubic(progress / kPlayerBackgroundHandoffEnd);

/// 形变期间，底下那页 Tab 要不要被 Offstage 拿掉。
///
/// 答案在绝大多数情况下是「要」：全屏层盖上去以后，底下的首页不该继续
/// 重排重绘（见 lib/main.dart 里 _TabTree 的 active/TickerMode）。
/// **唯一的例外**是播放页自己还在形变：容器从迷你条原位长出来时，底下那页
/// 必须留着可见，由本文件的 backdrop 层按 [playerBackgroundAlpha] 在 p→0.99
/// 时接走背景。否则中途屏幕上只剩第一层那块平色底 —— 浅色主题是一片空白
/// （#F2F2F7），深色主题是一片黑，用户读到的就是「点开播放条先空白/黑屏」。
bool playerHidesUnderlying(
  bool covered, {
  required bool playing,
  required double progress,
}) {
  if (!covered) return false;
  return !playing || progress >= 1;
}

/// 按下高亮（PlayerSheetMotion.kt:59）：随背景接管一起消隐。
double playerPressHighlightAlpha(double progress) =>
    1 - easeOutCubic(progress / kPlayerBackgroundHandoffEnd);

/// 迷你条内容（PlayerSheetMotion.kt:61）：0.8 之前淡净。
double playerMiniContentAlpha(double progress) =>
    1 - easeOutCubic(progress / kPlayerMiniContentFadeEnd);

/// 展开起步阶段**整条迷你胶囊**（白色玻璃壳 + 内部文字）的淡出终点。
///
/// 之前只有内部文字淡出（[playerMiniContentAlpha]，到 p=0.8 才归零），白色
/// 玻璃壳与迷你文字一直留到很后面，与长出来的播放页形成双层重影。Apple Music
/// 是迷你条整体迅速退场，所以整条壳在 `0 → 0.16` 快速柔和淡净。
const double kPlayerMiniShellFadeEnd = 0.16;

/// 整条迷你胶囊（含玻璃壳）在展开进度下的不透明度：1 → 0（p ≈ 0.16 归零）。
double playerMiniShellAlpha(double progress) {
  final t = (progress.clamp(0.0, 1.0) / kPlayerMiniShellFadeEnd).clamp(
    0.0,
    1.0,
  );
  return 1 - easeOutCubic(t);
}

/// 共享飞行封面的不透明度。
///
/// 关键：它**不乘** `playerSurfaceAlpha` —— 封面在 `p = 0 → 1` 全程 100%
/// 不透明地连续放大飞行（起飞、落地都不闪半透）。唯一的例外是队列页滚动后
/// 头部小封面本身会淡出（[headerOpacity] < 1），这时下拉关闭要在最后 5% 内
/// 平滑恢复为 1.0，避免封面凭空消失成黑盒。
double playerFlightArtworkAlpha(double sheet, double headerOpacity) {
  final reveal = ((1.0 - sheet.clamp(0.0, 1.0)) / 0.05).clamp(0.0, 1.0);
  return mix(headerOpacity.clamp(0.0, 1.0), 1.0, easeOutCubic(reveal));
}

/// Hand the last part of the morph back to the original glass capsule.
double playerSurfaceAlpha(double progress) =>
    easeOutCubic(progress / kPlayerContentAppearStart);

/// 音乐模式（`childOwnsContentFade`）收起/展开末段，背景层让位给底下真实液态玻璃
/// 迷你条的不透明度曲线。
///
/// - `p >= kPlayerMiniShellFadeEnd (0.16)` 时恒为 `1.0`：`RenderOpacity` 短路零
///   `saveLayer`，并严丝合缝盖住底下真实玻璃壳在 `p = 0.16` 处的显隐交接点。
/// - `0.16 → 0.02` 按二次缓入迅速融化为 `0.0`，让真实液态玻璃胶囊、歌名和按钮在
///   弹簧减速尾段清晰浮现；同时外层不套 `Opacity`，共享飞行封面仍全程 100% 不透明。
double playerBackdropHandoffAlpha(double progress) {
  const double fadeStart = 0.02;
  final double t =
      ((progress - fadeStart) / (kPlayerMiniShellFadeEnd - fadeStart))
          .clamp(0.0, 1.0);
  return t * t;
}

/// 播放页内容（PlayerSheetMotion.kt:62-64）：0.2 起淡入，0.8 全显。
///
/// 曲线是 **easeOutCubic**，不是源码的 easeInCubic。源码的 easeIn 把 0.3–0.9
/// 里的前一多半都压成接近 0（p=0.6 才 0.125），配合「遮罩 = 1 − content」就等于
/// 整个中段铺一块纯色 —— 用户看到的就是「展开的时候先空白一下」。我们靠遮罩
/// 混色做交叉淡入（不建 saveLayer），所以曲线必须前重后轻：p=0.5 时内容已
/// 87% 可见，p=0.6 时 93%，弹簧的实际节奏里这大约是 90ms 与 130ms 处。
double playerContentAlpha(double progress) => easeOutCubic(
  (progress - kPlayerContentAppearStart) /
      (kPlayerContentAppearEnd - kPlayerContentAppearStart),
);

/// 内容淡入时盖在页面上的底色不透明度（= 1 − [playerContentAlpha]）。
///
/// 为什么不用 `Opacity`：那会给整页（封面的 BackdropFilter、玻璃卡、长列表）
/// 每一帧开一次 `saveLayer`，展开这半秒里等于每帧重绘整屏两次 —— m21114
/// 用户说的「点展开很卡」就是这条链路。改成「页面照常不透明绘制，上面盖一层
/// 底色」：遮罩是普通混合，不建层。视觉上等价 —— 内容本来就是往 backdrop
/// 这块色里淡出去，两种做法在纯色底上给出同一张画面。
double playerContentVeil(double content) => 1 - content.clamp(0.0, 1.0);

double _intervalEaseOut(double progress, double start, double end) {
  final t = ((progress - start) / (end - start)).clamp(0.0, 1.0);
  return easeOutCubic(t);
}

/// 标题行展开进度（早于控制排进场，接在封面之后自然浮出）。
double playerTitleAlpha(double progress) =>
    _intervalEaseOut(progress, 0.18, 0.72);

/// 标题行向上微滑位移（dp）：18 → 0。
double playerTitleSlideY(double progress) =>
    (1 - playerTitleAlpha(progress)) * 18;

/// 底部控制簇（进度条 / 传输键 / 动作栏）展开进度（与标题错峰形成流动感）。
double playerControlsAlpha(double progress) =>
    _intervalEaseOut(progress, 0.26, 0.84);

/// 控制簇向上浮入位移（dp）：30 → 0。
double playerControlsSlideY(double progress) =>
    (1 - playerControlsAlpha(progress)) * 30;

/// 控制簇舒展缩放：0.965 → 1.0。
double playerControlsScale(double progress) =>
    0.965 + 0.035 * playerControlsAlpha(progress);

/// 顶部抓手淡入进度：中后段轻柔浮出。
double playerHandleAlpha(double progress) =>
    _intervalEaseOut(progress, 0.42, 0.92);

/// 展开时底层页面（首页/书库）后退缩放：1.0 → 0.94（Apple Music 叠卡景深）。
double playerUnderlayScale(double progress) =>
    1.0 - 0.06 * easeOutCubic(progress.clamp(0.0, 1.0));

/// 展开时底层页面轻微压暗遮罩：0 → 0.16。
double playerUnderlayDim(double progress) =>
    0.16 * easeOutCubic(progress.clamp(0.0, 1.0));

/// 弹簧末段过冲（p > 1）给封面的微弹性呼吸缩放（p ≤ 1 恒为 1.0，不破坏对齐路径）。
double playerArtworkOvershootScale(double progress) {
  final over = (progress - 1.0).clamp(0.0, 0.04);
  return 1.0 + over * 1.6;
}

/// 弹簧末段过冲（p > 1）给封面的轻微上浮（dp，p ≤ 1 恒为 0）。
double playerArtworkOvershootLift(double progress) {
  final over = (progress - 1.0).clamp(0.0, 0.04);
  return -over * 110;
}

/// 容器矩形：四边线性 mix（PlayerSheetMotion.kt:66-72）。
Rect playerContainerRect(Rect source, Rect target, double progress) {
  final p = progress.clamp(0.0, 1.0);
  return Rect.fromLTRB(
    mix(source.left, target.left, p),
    mix(source.top, target.top, p),
    mix(source.right, target.right, p),
    mix(source.bottom, target.bottom, p),
  );
}

/// Apple Music 两阶段下拉时「厚卡片」的锚点进度。
///
/// 下拉收起不是把满屏矩形线性缩回胶囊：先保持一张几乎满宽、四角 36dp 的
/// 厚卡片跟手下沉（到 [kPlayerInteractiveCardPivot]），再在最后一段收成胶囊。
const double kPlayerInteractiveCardPivot = 0.65;

/// 交互下拉态的容器矩形：以 [kPlayerInteractiveCardPivot] 为锚点的两阶段插值。
///
/// - `p == 0` 精确回到 [source]（胶囊），`p == 1` 精确回到 [target]（满屏）；
/// - 锚点处两阶段共用同一个矩形，左右 / 上下 / 宽高都连续；
/// - 顶边严格单调上升、宽度严格单调收窄（推导见 test/player_sheet_apple_motion_test.dart）；
/// - `p > pivot` 阶段四边留在靠近满屏的「厚卡片」上，不再是线性缩窄——
///   这就是 Apple Music 下拉时那张 36dp 圆角大卡片的质感。
Rect playerInteractiveDragRect(Rect source, Rect target, double progress) {
  final p = progress.clamp(0.0, 1.0);
  if (p <= 0) return source;
  if (p >= 1) return target;

  final pivotLeft = mix(target.left, source.left, 0.28);
  final pivotRight = mix(target.right, source.right, 0.28);
  final pivotTop = mix(target.top, source.top, 0.24);
  final pivotBottom = mix(target.bottom, source.bottom, 0.14);

  if (p >= kPlayerInteractiveCardPivot) {
    // 满屏 → 厚卡片：横向用 easeOutCubic（先慢后快，卡片保持满宽更久），
    // 顶边用线性 u（和顶部的共享封面路径同节奏，不出现突然上跳）。
    final u = (1.0 - p) / (1.0 - kPlayerInteractiveCardPivot);
    final e = easeOutCubic(u);
    return Rect.fromLTRB(
      mix(target.left, pivotLeft, e),
      mix(target.top, pivotTop, u),
      mix(target.right, pivotRight, e),
      mix(target.bottom, pivotBottom, e),
    );
  }

  // 厚卡片 → 胶囊：横向先快后慢，让最后一段有「吸回胶囊」的收束感。
  final t = p / kPlayerInteractiveCardPivot;
  final e = easeOutCubic(t);
  return Rect.fromLTRB(
    mix(source.left, pivotLeft, e),
    mix(source.top, pivotTop, t),
    mix(source.right, pivotRight, e),
    mix(source.bottom, pivotBottom, e),
  );
}

/// 容器圆角：p 到 1 直接归零，其余线性 mix（PlayerSheetMotion.kt:74-75）。
///
/// 注意：这个函数是旧单测钉死的纯函数契约，保持原样不动。交互下拉态使用
/// [playerInteractiveCornerRadius]，不要在这里叠加动画曲线。
double playerContainerCornerRadius(
  double source,
  double target,
  double progress,
) => progress >= 1 ? 0 : mix(source, target, math.max(progress, 0));

/// 交互拖动时的容器圆角（Apple Music 收起手感）。
///
/// **单调平滑**：胶囊半高 [pillRadius]（≈25dp）→ 0，全程不再先涨到 36 再在
/// 最后 4.5% 突兀收平（旧曲线 `25 → 36 → 0` 在 p≈0.95 有一段断层）。
///
/// - `p == 0`：精确等于 [pillRadius]，与静止收起态逐像素一致；
/// - `0 < p < 1`：`pillRadius × (1 − p²)`，二次缓收，四角一路柔和张平；
/// - `p >= 1`：0，与 [playerContainerCornerRadius] 在终态一致。
const double kPlayerInteractiveScreenRadius = 36.0;
const double kPlayerInteractiveFlattenStart = 0.95;
const double kPlayerInteractiveSettled = 0.995;

double playerInteractiveCornerRadius(double pillRadius, double progress) {
  final p = progress.clamp(0.0, 1.0);
  if (p <= 0) return pillRadius;
  if (p >= 1) return 0;
  return pillRadius * (1 - p * p);
}

/// 封面矩形（PlayerSheetMotion.kt:77-85）。
///
/// 源码在这里做了两件事：x 用 easeOutCubic 先归位，y 用 easeInCubic 与线性
/// 按 0.4 混合 —— 于是展开时封面「先横向归位、纵向略滞后」，不是两个方向同时到。
Rect playerArtworkRect(Rect source, Rect target, double progress) {
  final p = progress.clamp(0.0, 1.0);
  final centerX = mix(source.center.dx, target.center.dx, easeOutCubic(p));
  final centerY = mix(
    source.center.dy,
    target.center.dy,
    mix(easeInCubic(p), p, 0.4),
  );
  final scale = mix(1, target.width / math.max(source.width, 1), p);
  final width = source.width * scale;
  final height = mix(source.height, target.height, p);
  return Rect.fromLTWH(
    centerX - width / 2,
    centerY - height / 2,
    width,
    height,
  );
}

/// 封面在容器顶边锚定（PlayerSheetMotion.kt:87-103）。
Rect playerTopAnchoredArtworkRect(
  Rect source,
  Rect target,
  Rect sourceContainer,
  Rect targetContainer,
  double progress,
) {
  final p = progress.clamp(0.0, 1.0);
  final artwork = playerArtworkRect(source, target, p);
  final container = playerContainerRect(sourceContainer, targetContainer, p);
  final top =
      container.top +
      mix(
        source.top - sourceContainer.top,
        target.top - targetContainer.top,
        p,
      );
  return Rect.fromLTWH(artwork.left, top, artwork.width, artwork.height);
}

/// 拖拽方向判定（PlayerSheetMotion.kt:105-111）：
/// 速度为负往上 → 开；为正往下 → 关；速度为 0 看最后一段位移；全零保持原状。
bool playerDragOpens({
  required double velocityY,
  required double lastDeltaY,
  required bool originOpen,
}) {
  if (velocityY < 0) return true;
  if (velocityY > 0) return false;
  if (lastDeltaY < 0) return true;
  if (lastDeltaY > 0) return false;
  return originOpen;
}

/// Apple 动量投影版的播放器展开/收起判定：
/// 用松手瞬时速度经指数衰减投影到自然落点，再与开/关阈值比较，
/// 轻拂与慢拖中途反悔都更跟手自然。
bool playerDragShouldOpenProjected({
  required double progress,
  required double velocityY,
  required double lastDeltaY,
  required double dragSpan,
  required bool startedOpen,
}) {
  if (velocityY < -420) return true;
  if (velocityY > 420) return false;
  final span = dragSpan <= 0 ? 1.0 : dragSpan;
  // velocityY 向上为负，对应进度 p 增大。
  final projectedP =
      progress + Motion.projectMomentum(-velocityY) / span;
  if (startedOpen) {
    return projectedP >= 0.78;
  }
  return projectedP >= 0.22 ||
      (playerDragOpens(
            velocityY: velocityY,
            lastDeltaY: lastDeltaY,
            originOpen: false,
          ) &&
          progress > 0.08);
}

/// 拖拽位移（PlayerSheetMotion.kt:113-114），按密度换算回逻辑像素。
double playerDragValue({
  required double value,
  required double deltaPx,
  required double density,
  required double collapsed,
  required double expanded,
}) =>
    (value - deltaPx / density).clamp(collapsed, math.max(expanded, collapsed));

/// 展开/收起用的形变容器。
///
/// 设计取舍（两处都不按源码照抄，理由写在下面）：
///
/// 1. **不搬封面快照**。MeiloX 让封面从迷你条飞进播放页，要同时量出迷你条与
///    播放页两处封面的 rect；我们这边播放页封面尺寸由视口算、迷你条由胶囊算，
///    任一处布局变化（换机型、字号、歌词页切换）就错位。这里改用「整页跟着容器
///    一起长出来」：容器 rect 从胶囊插到全屏，页内布局按最终尺寸不变，视觉上
///    封面同样是从下方升起，但没有任何跨组件的坐标约定。
/// 2. **内容透明度只在动画期间存在**。p 到 1 立刻摘掉 Opacity —— 这一页顶着
///    一层 44 sigma 的封面模糊，常驻 Opacity 会强制整页离屏合成（play.dart 的
///    下拉注释里记过这条坑）。
class PlayerSheetTransition extends StatelessWidget {
  const PlayerSheetTransition({
    super.key,
    required this.progress,
    required this.source,
    required this.target,
    required this.backdrop,
    required this.reduced,
    required this.child,
    this.background,
    this.childOwnsContentFade = false,
    this.interactiveDrag = false,
  });

  /// 0..1 的展开进度。首页 → 播放页是 0→1，收起是反向。
  final Animation<double> progress;

  /// 迷你条胶囊在覆盖层坐标系里的矩形；拿不到时（没有播放条）直接硬切。
  final Rect? source;

  /// 全屏矩形。
  final Rect target;

  /// 播放页底色（playerBackdropColor）。
  ///
  /// 两处都用它：① 全屏「背景接管」层 —— p 到 0.99 时整屏已经是这一块色，
  /// 于是播放页自己的背景接上时不会有色差；② 容器内部的过渡底 —— 形变期间
  /// 胶囊里不会透出下层正文。源码这两处分别用 background 与 glassColors.container，
  /// 我们统一成同一块色：这一页恒为暗场，玻璃色与底色本来就是一个色系。
  final Color backdrop;

  /// 系统开了「减少动态效果」：直接给整页，不做形变。
  final bool reduced;

  final Widget child;
  final Widget? background;
  final bool childOwnsContentFade;

  /// 手指正在把播放页往回拉时走 [playerInteractiveDragRect]（两阶段厚卡片），
  /// 其余开合动画仍走 [playerContainerRect]，保证既有像素级契约不动。
  final bool interactiveDrag;

  @override
  Widget build(BuildContext context) {
    final from = source;
    if (reduced) {
      return Stack(fit: StackFit.expand, children: [?background, child]);
    }
    // 没有测到迷你条胶囊（例如键盘刚收起、或宿主页面还没画出播放条）时，
    // 不再「啪」地硬切，而是按 progress 做一段 iOS 纵向滑下 / 升起的退场：
    // 顶部保留屏幕圆角，整页从屏幕下方推入、收起时滑回屏幕下方。
    if (from == null) {
      // 背景与页面**装在同一个滑入容器里**：背景单独留在原地淡入的话，收起
      // 时会出现「页面已经滑到屏幕外，一块底色还赖在屏幕上」的分离感。
      return AnimatedBuilder(
        animation: progress,
        child: RepaintBoundary(child: child),
        builder: (context, page) {
          final p = progress.value.clamp(0.0, 1.0);
          final slide = (1 - p) * target.height;
          // 顶角**必须跟着 p 归零**：这条路径没有胶囊可回，落定（p→1）就是
          // 一整块满屏。早先写死 36dp 圆角，滑到位以后上沿左右两角被永久
          // 裁掉 36dp —— 顶栏与歌词小标题贴着那两刀圆口，看着像页面缺了一角。
          final radius = p >= kPlayerInteractiveSettled
              ? 0.0
              : kPlayerInteractiveScreenRadius * (1 - p);
          final bgAlpha = playerBackgroundAlpha(p).clamp(0.0, 1.0);
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: Transform.translate(
                  offset: Offset(0, slide),
                  child: ClipRRect(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(radius),
                    ),
                    clipBehavior:
                        radius > 0.5 ? Clip.antiAlias : Clip.none,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (background != null)
                          // 背景始终以不透明度 1 绘制：这里若包 Opacity(bgAlpha)，
                          // 全屏 shader 背景每帧都会触发一次 saveLayer。改用和
                          // playerContentVeil 同款的不透明底色叠加：背景照常直绘，
                          // 上面盖一层 backdrop 色的普通混合遮罩，视觉等价且
                          // open/close 全程零全屏 Opacity 层。
                          RepaintBoundary(child: background!),
                        if (background != null)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: bgAlpha < 1
                                  ? ColoredBox(
                                      color: backdrop.withValues(
                                        alpha: 1 - bgAlpha,
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ),
                        page!,
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    }
    return AnimatedBuilder(
      animation: progress,
      child: RepaintBoundary(child: child),
      builder: (context, page) {
        final p = progress.value.clamp(0.0, 1.0);
        final rect = interactiveDrag
            ? playerInteractiveDragRect(from, target, p)
            : playerContainerRect(from, target, p);
        final radius = playerInteractiveCornerRadius(
          from.height / 2,
          p,
        ).clamp(0.0, rect.shortestSide / 2);
        final content = playerContentAlpha(p);
        final surface = playerSurfaceAlpha(p);
        final backdropHandoff = playerBackdropHandoffAlpha(p);
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: backdrop.withValues(
                    alpha: playerBackgroundAlpha(p) * surface,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Transform.translate(
                offset: rect.topLeft - target.topLeft,
                child: ClipRRect(
                  key: const ValueKey<String>('player-sheet-viewport'),
                  clipBehavior: Clip.antiAlias,
                  clipper: _PlayerViewportClipper(
                    Rect.fromLTWH(0, 0, rect.width, rect.height),
                    radius,
                  ),
                  child: _maybeFade(
                    // 音乐模式（`childOwnsContentFade`）的页面**自己**负责内容
                    // 淡入（歌词 / 标题 / 控制区都挂 playerContentAlpha），
                    // 外层的 `Opacity(surface)` 只会把共享飞行封面一起做成
                    // 半透明：p=0.02 时封面才 27% 不透明，起飞/落地明显闪一下。
                    // 于是这一档**不套**外层 Opacity，只给下层 background 单独乘
                    // backdropHandoff，既让封面从 p=0 起 100% 连续飞行，又在收起
                    // 末段把背景平滑融化回真实液态玻璃迷你条，不再闪纯灰空白胶囊。
                    opacity: childOwnsContentFade ? null : surface,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (background != null && childOwnsContentFade)
                          Opacity(
                            opacity: backdropHandoff,
                            child: RepaintBoundary(child: background!),
                          )
                        else if (background != null)
                          // 同一个 p 直接算 alpha，不再每帧新建 Animation
                          // （旧写法在 builder 里 `_PlayerAlpha(...).animate`
                          // 一次，等于每帧一次曲线对象 + 一次订阅）。
                          Opacity(
                            opacity: playerBackgroundAlpha(
                              p,
                            ).clamp(0.0, 1.0),
                            child: RepaintBoundary(child: background!),
                          )
                        else
                          ColoredBox(
                            color: childOwnsContentFade
                                ? backdrop.withValues(
                                    alpha: backdrop.a * backdropHandoff,
                                  )
                                : backdrop,
                          ),
                        if (background != null && !childOwnsContentFade)
                          Opacity(
                            opacity: content.clamp(0.0, 1.0),
                            child: page,
                          )
                        else
                          page!,
                        if (background == null && content < 1)
                          IgnorePointer(
                            child: ColoredBox(
                              color: backdrop.withValues(
                                alpha: playerContentVeil(content),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// [opacity] 为 null 时**原样返回** child（不建 RenderOpacity 图层）。
///
/// 音乐模式的展开容器靠它跳过整层 saveLayer：页面自己已经按
/// `playerContentAlpha` 做了内容淡入，外层再叠一层只会把共享封面弄成半透明。
Widget _maybeFade({required double? opacity, required Widget child}) {
  if (opacity == null) return child;
  return Opacity(opacity: opacity.clamp(0.0, 1.0), child: child);
}

class _PlayerViewportClipper extends CustomClipper<RRect> {
  const _PlayerViewportClipper(this.rect, this.radius);
  final Rect rect;
  final double radius;

  @override
  RRect getClip(Size size) =>
      RRect.fromRectAndRadius(rect, Radius.circular(radius));

  @override
  bool shouldReclip(_PlayerViewportClipper old) =>
      old.rect != rect || old.radius != radius;
}
