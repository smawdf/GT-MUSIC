# MeiloX 播放页 / 迷你条 / 歌词页 / 封面取色流体背景 —— 源码规格

> 用途：Flutter 端（`D:/kaifa/gt_listen`）一比一移植时照抄。
> 源码根：`D:/kaifa/apks/meilox_src/`；应用代码 `src/app/src/main/java/com/ljyh/mei/`；玻璃库 `gla/glasmio-{core,glass,scaffold}`。
> 单位：Compose 的 `dp` / `sp` 与 Flutter 逻辑像素、`fontSize` 同尺度，**不做 density 换算**。行内出现的 `px` 只用于渲染管线（Canvas / Shader / 位图）。
> 出处格式：`文件:行`（文件名省略公共前缀 `ui/component/player/` 时会在小节标题处补全）。

## 0. 最容易抄错的 12 个数值（先看这张表）

| 项目 | MeiloX 源码值 | 出处 | 常见误抄 |
| --- | --- | --- | --- |
| 封面水平内缩 | `artworkInset = 26.dp`（左右各 26） | `AppleMusicDimensions.kt:7` | 抄成 24 / 28 |
| 封面边长 | `min(视口宽 - 52, bottomLimit - topLimit)`，**底对齐正方形、水平居中** | `AppleMusicArtworkMotion.kt:91-102` | 抄成按比例算 |
| 封面圆角 | `12.dp` | `AppleMusicPlayer.kt:346` | 抄成 24 |
| 封面阴影 | `shadowElevation = 16.dp` | `AppleMusicPlayer.kt:347` | 抄成 blur 24 |
| 播放页标题字号 | `18.sp / lineHeight 21.sp / Bold` | `AppleMusicPlayer.kt:589-591` | 抄成 22 |
| 歌手字号 | `17.sp / lineHeight 21.sp / Normal` | `AppleMusicPlayer.kt:592-594` | 抄成 15 |
| 进度条常态粗细 | `7.dp`（按下 `12.dp`），轨道容器高 `14.dp` | `AppleMusicProgressSlider.kt:99-114, 213` | 抄成 3 |
| 主播放键命中区 | `playTargetSize = 64.dp`，图标 `44.dp` | `PlayerControls.kt:61-76`, `AppleMusicPlaybackMotion.kt:51-62` | 抄成 72 按钮 |
| 控制排固定高 | `84.dp` | `PlayerControls.kt:80` | — |
| 迷你条高度 | `44.dp`，`Capsule()` 胶囊 | `constants/Dimensions.kt:42`, `MiniPlayer.kt:175-197` | 抄成 56 |
| 歌词主行字号 | `28.sp Bold`（可调 18–32），`offset = 48.dp` | `LyricScreen.kt:137-148, 418-439` | 抄成 20 |
| 玻璃按钮尺寸 | `GlassDimensions.iconButtonSize = 44.dp` | `gla/glasmio-core/.../GlassTokens.kt:53` | — |

> ⚠ 关键事实：**MeiloX 播放页没有「44dp 磨砂玻璃圆按钮」。** 收藏（星标）与更多（•••）在 `applemusic/Title.kt` 里是 `34.dp` 透明命中区 + `24/22 dp` 图标（白色 alpha 0.8），没有任何 `GlassSurface` / BackdropFilter。播放器子树里真正用玻璃的只有两处：迷你条（`MiniPlayer.kt:175`）与液体歌词页的容器（`LiquidLyricsViews.kt:235`）。Flutter 侧要求的「两颗 44dp 磨砂圆按钮」是移植期新增设计，规格见 §8 与 §10。

---

## 1. 播放器总装：三种落点与 backdrop 分层（`Player.kt`，190 行）

### 1.1 样式与朝向的路由（`Player.kt:129-172`）

```
playerStyle == AppleMusic 且 非横屏 -> AppleMusicPlayer        (Player.kt:132-157)
playerStyle == AppleMusic 且 横屏   -> ClassicPlayer            (Player.kt:132-133)
playerStyle == Classic               -> ClassicPlayer            (Player.kt:160-172)
```

- 默认样式 `PlayerStyle.AppleMusic`（`Player.kt:88`，`rememberEnumPreference(PlayerStyleKey, defaultValue = PlayerStyle.AppleMusic)`）。
- 横屏一律走经典布局，经典布局再按设备分三种：
  - `device.isTablet && isLandscape -> PlayerLayoutMode.Tablet`（`classic/ClassicPlayer.kt:96`）
  - `!isTablet && isLandscape -> PlayerLayoutMode.ImmersiveLandscape`（`classic/ClassicPlayer.kt:97`）
  - 否则 `PlayerLayoutMode.PhonePortrait`（`classic/ClassicPlayer.kt:98`）
- 结论：**iPhone 竖屏才见到 Apple Music 布局**；iPad 竖屏仍是 AppleMusicPlayer（只是视口更宽），iPad 横屏是双栏 Tablet。

### 1.2 三层 backdrop（这是玻璃能在播放页正确工作的前提，`Player.kt:73-85`）

| backdrop | 内容 | 用途 |
| --- | --- | --- |
| `playerBackgroundBackdrop` | 流体背景（网格） | 给前景玻璃采样 |
| `playerContentBackdrop` | 前景内容层 | 容器玻璃采样 |
| `playerCoverBackdrop` | 封面层（画在内容之上） | 队列/歌词滚动时封面参与采样 |
| `playerBackdrop` | `rememberCombinedBackdrop(rasterized ×3)` | 对外只暴露这一个（`LocalGlassBackdrop` / `LocalBlurBackdrop`，`Player.kt:125-126`） |

注释原文点明动机：前景层要单独一层，「keep glass out of its own sample source」（避免玻璃采样到自己）。

### 1.3 封面位图请求（`Player.kt:107-117`）

```kotlin
ImageRequest.Builder(context).data(url).size(1440).precision(Precision.INEXACT)
```

`1440` 是解码目标边长（px），`INEXACT` 允许解码器就近取尺寸；流体背景另有一路 `size(256)`（见 §5.1）。

---

## 2. AppleMusic 播放页骨架（`applemusic/AppleMusicPlayer.kt`，1005 行）

### 2.1 三页状态与返回

- 页枚举：`private enum class AppleMusicPlayerPage { Artwork, Lyrics, Queue }`（`:115`）。
- `page` 用 `remember` 持有，`lastDetailPage` 记住上次详情页（`:135-139`）。
- 系统返回键：`BackHandler(enabled = sheetExpanded && showDetail) { page = Artwork }`（`:179-181`）——回封面页而不是关面板。
- 点封面：`Artwork <-> Lyrics`（`:808-812`）；歌词页点左上角小封面回 `Artwork`（`:492-494`）。
- 详情页之间（歌词↔队列）用交叉淡入，不是路由切换（见 §2.8）。

### 2.2 视口与安全区（`:237-258`）

```kotlin
isLandscape     = LocalConfiguration.orientation == ORIENTATION_LANDSCAPE   // :237
isCompactHeight = constraints.maxHeight < 600.dp                            // :238
showAlbumInfo   = !isCompactHeight && !isLandscape                         // :253
bottomControlsHeightDp = if (isCompactHeight || isLandscape) 220.dp else 300.dp  // :246
```

- `bottomControlsHeightDp` 是**预算值**，用来给封面留出下方空间；实际控件高度另算（`:708-757`）。
- 横屏或矮屏：封面区被压缩，专辑信息行直接不画（`showAlbumInfo = false`），信息并到 header 行。

### 2.3 顶部抓手（`:407-417`）

| 属性 | 值 |
| --- | --- |
| 尺寸 | `58.dp × 4.dp` |
| 位置 | `align(TopCenter)`，`top = topSafeArea + handleTopInset(18.dp)` |
| 形状 / 颜色 | `Capsule()`，`Color.White alpha 0.3` |
| 混合 | `playerAdditiveBlend()` = `blendMode BlendMode.Plus` + `CompositingStrategy.Offscreen`（`AppleMusicPlayer.kt:968-971`） |

> `playerAdditiveBlend` 是真·叠加混合，不是 alpha 叠加：在深色流体背景上会把白提亮到过曝边缘，这是「液态玻璃」质感的关键之一。

### 2.4 封面几何（`:272-288` + `AppleMusicArtworkMotion.kt:91-102`）

```kotlin
normalPaddingH   = PlayerHorizontalPadding(24.dp) + 24.dp = 48.dp      // 只是上限参考，非最终内缩
maxAvailableWidth = viewportWidth - 2 * 48.dp
normalBounds = appleMusicAlbumBounds(
    previous, viewportWidth,
    horizontalInset = AppleMusicDimensions.artworkInset = 26.dp,       // AppleMusicDimensions.kt:7
    topLimit        = topSafeArea + 12.dp,
    bottomLimit     = if (showAlbumInfo) albumTop - 16.dp
                      else maxHeight - controlsHeight - 16.dp,
)
```

`appleMusicAlbumBounds` 的实现（`AppleMusicArtworkMotion.kt:91-102`）：

```kotlin
bottom = min(previous.bottom, bottomLimit).coerceAtLeast(topLimit)
size   = min(max(viewportWidth - 2 * horizontalInset, 0), bottom - topLimit)
left   = (viewportWidth - size) / 2                // 水平居中
return Rect(left, bottom - size, left + size, bottom)   // 底对齐正方形
```

- 360dp 宽设备：`size = min(360 - 52, ...) = 308.dp`，占宽 `0.856`。
- 大屏用手册：宽 411dp → `359.dp`；宽 768dp（iPad 竖屏）→ `716.dp`，但被 `bottom - topLimit` 夹住，所以**高屏上封面会停在「顶到专辑信息行」的高度**而不是无限变大。
- 圆角与阴影：`normalRadius = 12.dp`、`normalShadow = 16.dp`（`:346-347`）。
- 播放/暂停联动缩放：`appleMusicPlaybackScale` 见 §7.1（暂停时封面缩到 `0.75`）。
- 内容：`ContentScale.Crop`，背景占位色 `MaterialTheme.colorScheme.surfaceVariant`（深色 `0xFF1C1C1E` / 浅色 `0xFFF2F2F7`，`ui/theme/Theme.kt:84,107`）。

封面帧函数 `appleMusicArtworkFrame`（`AppleMusicArtworkMotion.kt:105-125`）在封面↔header 小图之间插值：

```kotlin
width/height  = lerp(normal, header, p)
scale         = lerp(playbackScale, 1f, p)
left/top      = lerp + size * (1 - scale) / 2      // 以中心缩放
cornerRadius  = lerp(normalRadius, headerRadius, p) * scale
shadowElevation = normalShadow * (1 - p) * scale   // 变小时阴影同步衰减
```

### 2.5 专辑信息行（封面下方，`:585-630`）

| 属性 | 值 | 出处 |
| --- | --- | --- |
| 行水平内缩 | `albumInfoInset = 28.dp` | `AppleMusicDimensions.kt:9` |
| 行宽 | `screenWidth - 28*2` | `AppleMusicPlayer.kt:606` |
| 与封面底边间距 | `albumInfoBottomGap = 24.dp` | `AppleMusicDimensions.kt:21` |
| 行高 | `max(标题行高 + 副标题行高, 动作区高)` = `max(42, actionsHeight)` | `:596-601` |
| 标题 | `18.sp / 21.sp / Bold`，白色 | `:589-591` |
| 歌手 | `17.sp / 21.sp / Normal`，`Color.White alpha 0.4` | `:592-594`, `Title.kt:98-106` |
| 文字阴影 | `needShadow = false`（大图页不投影，靠背景压暗） | `:629` 附近 |
| 行垂直位置 | `albumTop = max(maxHeight - controlsHeight - infoHeight - 24.dp, topSafeArea)` | `AppleMusicArtworkMotion.kt:63-69` |

信息行由 `Title.kt` 渲染（详见 §2.6）。

### 2.6 `Title.kt`（188 行）：标题 + 星标 + 更多

签名要点：`Title(title, subTitle, isLiked, onLikeClick, onMoreClick, onTitleClick, titleStyle = headlineSmall, subTitleStyle = titleMedium, needShadow = true, iconColor = White, marqueeEdgeWidth = 28.dp, marqueeEnabled = true, showLikeButton = true, ...)`（`Title.kt:27-45`）。

```kotlin
shadowStyle = Shadow(color = Color.Black.copy(alpha = 0.3f),
                     offset = Offset(2f, 2f), blurRadius = 12f)      // :63-67
Row(horizontalArrangement = SpaceBetween, verticalAlignment = CenterVertically)   // :69-73
左 Column.weight(1f)，padding(end = if (showLikeButton) 0.dp else 2.dp)           // :76
标题 color = Color.White                                                // :88-97
副标题 color = Color.White.copy(alpha = 0.4f)                           // :98-106
右 actions Row(spacedBy(12.dp))                                         // :111
```

**星标（收藏）三件套**（`:118-148`）：

| 部件 | 值 |
| --- | --- |
| 命中区 | `Box 34.dp`，`absoluteOffset(x = 1.dp)`（注释：图标变大后左边缘保持不动） |
| 已收藏时的外发光 | `SfIcon StarFilled`，`Modifier.blur(2.dp, BlurredEdgeTreatment.Unbounded)`，`tint = iconColor alpha 0.28`，`24.dp`，`weight Bold` |
| 主图标 | `StarFilled`（已收藏）/ `Star`（未收藏），`tint = iconColor alpha 0.8`，`24.dp`，`weight Bold` |
| 点击反馈 | `indication = null`（无涟漪），靠 §8 的按下光学变化 |

**更多**（`:153-172`）：`Box 34.dp` + `SfIcon Ellipsis 22.dp` + `tint = iconColor alpha 0.8`，同样 `indication = null`。

锚点回调 `playerMetadataAnchorBounds(textCoordinates, rowCoordinates)`（`:177-188`）返回「左右取 row、上下取 text」的 `Rect`，供底部弹层做 origin 动画。

### 2.7 歌词/队列页 header（小封面行，`:291-321`, `:484-534`）

| 属性 | 值 | 出处 |
| --- | --- | --- |
| 小封面边长 | `headerSize = 68.dp` | `AppleMusicDimensions.kt:19` |
| 小封面圆角 | `headerCorner = 10.dp` | `AppleMusicDimensions.kt:20` |
| 顶部位置 | `topSafeArea + headerTopInset(42.dp)` | `AppleMusicDimensions.kt:17` |
| 左内缩 | `headerInset = 28.5.dp` | `AppleMusicDimensions.kt:12` |
| 文字左边 | `headerStart + 68 + 12` | `AppleMusicPlayer.kt:495` |
| 行高 | `68.dp` | `AppleMusicPlayer.kt:488` |
| 标题 | `16.sp / 20.sp / Bold`（`titleMedium.copy`） | `:514-516` |
| 副标题 | `15.sp / 19.sp / Normal`（`bodyMedium.copy`） | `:517-519` |
| 跑马灯边缘 | `headerMarqueeEdgeWidth = 12.dp` | `AppleMusicDimensions.kt:11` |
| 文字阴影 | `needShadow = false` | `:520` |

小封面槽位本身是 `Spacer(68.dp).clickable { page = Artwork }`（`:492-494`）——真正的图像是常驻封面图层画在此位置上（共享元素），所以点击代理放在 Spacer 上。

### 2.8 详情页交叉淡入（`:849-934`）

```kotlin
outgoing: fadeOut(tween(250))
incoming: fadeIn(tween(250, delayMillis = 50))          // 与 outgoing 重叠 50..250ms
容器: graphicsLayer { alpha; scale = 0.92f + 0.08f * alpha; ModulateAlpha }
```

即：新页从 `scale 0.92` + alpha 0 长到 `1.0` + alpha 1；alpha 用 `ModulateAlpha` 合成策略（避免离屏）。

### 2.9 控件条显隐（`:708-757`）

```kotlin
Column(align = BottomCenter, fillMaxWidth, windowInsetsPadding(systemBars.only(Horizontal)))
AnimatedVisibility(visible = controlsShown,
    enter = slideInVertically { it }, exit = slideOutVertically { it })
内部 alpha = transition.animateFloat(spring(stiffness = Spring.StiffnessMediumLow)) { if (visible) 1f else 0f }
```

- 显隐条件 `controlsShown = !showLyrics || stateContainer.controlsVisible`（`:258`）。
- 歌词页控件隐藏时，歌词额外上移：`controlsFadeShift` 目标 `0.6`，弹簧 `appleMusicControlsFadeSpring` = `dampingRatio 1f, stiffness 显示 405f / 隐藏 105f`（`AppleMusicArtworkMotion.kt:44-47`）。

---

## 3. 进度条（`component/PlayerControlsSection.kt` + `applemusic/AppleMusicProgressSlider.kt`）

### 3.1 挂载与内缩（`PlayerControlsSection.kt:103-135`）

```kotlin
progressPadding = if (AppleMusic && progressBarStyle == LINEAR)
                      AppleMusicDimensions.progressInset = 26.dp     // AppleMusicDimensions.kt:8
                  else PlayerHorizontalPadding + 8.dp
整块进度区 Modifier.playerAdditiveBlend()                            // :123-126
```

段落顺序（`:44-98`）：`PlayerProgressSection -> Spacer(spacerHeight) -> PlayerControls -> [非 compact: Spacer + PlayerActionToolbar] -> Spacer(navigationBars) -> Spacer(16.dp)`，`spacerHeight = if (isCompact) 8.dp else 24.dp`（`:50`）。

### 3.2 轨道（`AppleMusicProgressSlider.kt:148-250`）

| 属性 | 常态 | 按下 | 动效 |
| --- | --- | --- | --- |
| 轨道容器高 | `20.dp`（Column 第一段） | 同 | — (`.kt:150`) |
| Canvas 高 | `14.dp` | 同 | — (`.kt:213`) |
| 粗细 `thickness` | `7.dp` | `12.dp` | `spring(dampingRatio = 0.6f, stiffness = 200f)` (`.kt:99-114`) |
| `trackOpacity` | `0.6` | `0.8` | 同上 |
| 文字 opacity | `0.45` | `0.62` | 同上 |
| 整体 scale | `1.0` | `1.05` | 同上 |

绘制（`.kt:220-234`）：

```kotlin
trackHeight = thickness.toPx()
top         = (14.dp.toPx() - trackHeight) / 2f
path        = 整条圆角矩形，cornerRadius = trackHeight / 2f
clipPath(path) {
    drawRect(Color.White.copy(alpha = 0.5f))              // 未播：白 50%
    drawRect(Color.White, size = Size(fraction * width, trackHeight))   // 已播：纯白
}
```

注释点明：只 clip 一次，保证已播段在圆角端点处是「平口」而不是圆头。RTL 时从右端起画。

### 3.3 交互与无障碍（`.kt:125-131, 151-210, 302-319`）

- 双通道 `pointerInput`：Initial pass 只置 `pointerPressed`；`detectHorizontalDragGestures` 维护预览值 `AppleMusicSeekGesture`。
- `appleMusicSeekFraction(x, width, isRtl) = (if (isRtl) 1 - x else x).coerceIn(0,1)`（`:302-319`）。
- **松手才 seek**，同时触发 `HapticFeedbackType.LongPress`（`:191-200`）。
- seek 后 `pendingSeek` 锁 `1000ms` 等播放时钟跟上，避免滑块回弹（`:125-131`）。
- 键盘：`←/→` 每次 `±0.05`，`HOME/END` 到 `0/1`（`:151-176`）。

### 3.4 时间与音质（`.kt:238-289`）

| 元素 | 字号 / 字重 | 颜色 |
| --- | --- | --- |
| 左：当前位置 | `12.sp` / Medium，letterSpacing = `LocalInterfaceLetterSpacing` | 白 |
| 右：`-剩余时间`（带前缀减号） | `12.sp` 基础上 copy `11.sp` / Bold | 白 |
| 时间行容器 | `heightIn(min = 22.dp)`，`padding(horizontal = 1.dp)`（`.kt:247`） | — |
| 中：音质胶囊 | `11.sp` | 文字 `White alpha 0.45`，底 `0xFF14FFFFFF`，圆角 `5.dp` |

`LocalInterfaceLetterSpacing` 默认 `0.7`（sp），上限 `1.4`（`constants/PreferenceKeys.kt:55-56`，`ui/theme/Theme.kt:44`）。整站字距都吃这个值。

---

## 4. 传输控制（`component/PlayerControls.kt`，209 行）

### 4.1 AppleMusic 分支尺寸（`PlayerControls.kt:61-76, 147`）

| 属性 | AppleMusic | 其它样式 | 出处 |
| --- | --- | --- | --- |
| `skipTargetSize`（上一首/下一首命中区） | `64.dp` | `48.dp` | `:61` |
| `playTargetSize`（主键命中区） | `64.dp` | `84.dp` | `:62` |
| `skipIconSize` | `44.dp` | `32.dp` | `:63` |
| `playIconSize` | `44.dp` | `48.dp` | `:64` |
| Row 固定高 | `84.dp` | 不固定 | `:71` |
| 行内排布 | 两端各 `Spacer(weight = 0.4f)`，中间三颗各 `Box(weight = 1f)` 居中 | 同 | `:73, :76, :147` |

> ⚠ **MeiloX 的传输控制排里没有 shuffle / repeat**：`Row` 只有三颗（prev / play / next）。播放模式（`repeat` / `repeat.1` / `shuffle`）在底部动作条 `PlayerActionToolbar` 的 `PLAY_MODE` 里。Flutter 侧若要在控制排画 shuffle/repeat，属于新增设计。

### 4.2 按下水洗（`:153-208`）

```kotlin
washAlpha = animateFloatAsState(target = if (pressed || clickFeedback) 0.1f else 0f,
    tween(durationMillis = if (target > 0) 40 else 300, easing = EaseOutQuad))
drawBehind { drawCircle(Color.White.copy(alpha = washAlpha)) }
// 点击反馈最短可见 40ms: LaunchedEffect { delay(40) }
// clip(CircleShape) + indication = null + semantics { role = Button }
// prev 的圆形水洗 absoluteOffset(x = +2.dp)，next 为 -2.dp，内容反向偏移抵消
```

即：按下 40ms 起亮、松开 300ms 退净，水洗是**白色圆**而不是 Material ripple。

### 4.3 图标（`applemusic/AppleMusicPlaybackMotion.kt`）

- 主键图标 `AppleMusicPlayPauseIcon`：容器 `44.dp`，`SfIcon 44.dp` 白色，`play.fill` 额外 `offset(x = 2.dp)`（`:51-62`）——三角形的视觉重心补偿。
- 切歌图标 `AppleMusicSkipIcon(forward, clickCount, size = 44.dp)`：整体 `scaleX = forward ? 1 : -1` 镜像；内部三颗三角形按 `size * 24.75/44` 缩放、`(position - 0.5) * size*19.32/44` 平移（`:229-266`）。

---

## 5. 底部动作条（`component/PlayerActionToolbar.kt`，325 行）

### 5.1 结构（`:95-103`）

```kotlin
Spacer(16.dp)
Row(horizontalArrangement = SpaceEvenly,
    modifier = Modifier.alpha(if (AppleMusic) 0.5f else 1f).playerAdditiveBlend())
```

- **整行 alpha 0.5**（AppleMusic 专属）——这是「弱化工具条、突出控制排」的关键，Flutter 侧常漏。
- 外层固定 `padding(horizontal = PlayerHorizontalPadding = 24.dp)`（`PlayerControlsSection.kt:82`）。
- 每个动作是 `ShadowedIconButton`：命中区 `48.dp`，按下 alpha → `pressedAlpha`（AppleMusic `0.6f` / 其它 `0.3f`），`indication = null`（`:294-325`）。

### 5.2 默认三颗（`ui/model/PlayerAction.kt:28`）

```kotlin
val defaultActions = listOf(LYRICS, PLAY_MODE, QUEUE)
```

| 动作 | 图标（SF Symbol 名） | 说明 |
| --- | --- | --- |
| `PLAY_MODE` | `repeat` / `repeat.1` / `shuffle` 三态切换 | 用 `AnimatedContent` 换图标 |
| `QUEUE` | `list.bullet`，`22.dp`，`weight Semibold` | 打开队列页 |
| `LYRICS` | `quote.bubble`，选中换 `quote.bubble.fill` | 歌词页入口 |
| `SLEEP_TIMER` | 未启用 `moon 22.dp`；启用时变胶囊：底 `White alpha 0.2`、圆角 `50`（胶囊）、`padding(h 8.dp, v 4.dp)`、`labelMedium Bold` 白字 | 文案 = 剩余时间或「整轨结束」 |
| `ADD_TO_PLAYLIST` / `DOWNLOAD` / `MORE` | `text.badge.plus` / `arrow.down.circle` / `ellipsis`，`22.dp` Medium | 可选 |

选中态按钮（`PlayerPageActionButton`，`:251-292`）：外圈 `Box 36.dp` + `CircleShape` 实心 `Color.White` + 图标 `graphicsLayer { blendMode = DstOut; compositingStrategy = Offscreen }` —— 白圆上**抠出**字形，不是白字画在白圆上。

---

## 6. 迷你播放条（`MiniPlayer.kt`，400 行）

### 6.1 容器（`:175-197`）

```kotlin
GlassSurface(
    modifier = Modifier.fillMaxWidth().height(MiniPlayerHeight = 44.dp),   // Dimensions.kt:42
    shape = Capsule(),
    morphProgress = compactProgress,
    morphVerticalTravel = NavigationBarHeight(76) - NavigationBarBottomMargin(8) = 68.dp,  // Dimensions.kt:37,39
    style = GlassSurfaceStyle.Navigation,
    cancelPressFeedback = sheetTransitioning,
    pressHighlight = sheet.collapsedPressHighlight,
)
```

### 6.2 紧凑态形变（全部由 `compactProgress` 0..1 驱动）

| 属性 | 公式 | 出处 |
| --- | --- | --- |
| 水平内边距（每侧） | `BottomBarHorizontalPadding(20.dp) + 56.dp * progress` | `:89-106` |
| 子内容宽度 | `parentWidth - 2 * padding` | `:89-106` |
| 下一首按钮宽 | `40.dp * (1 - progress)` | `:108-120` |
| 下一首按钮可见阈值 | `(1 - progress) > 0.001f` | `:172-174` |
| 下一首 alpha / scale | `1 - progress` / `0.82f + 0.18f * (1 - progress)` | `:271-277` |

### 6.3 内部（`:199-400`）

| 部件 | 值 |
| --- | --- |
| 外层 Row | `fillMaxSize` + `padding(horizontal = 4.dp)`（`:199-204`） |
| 左信息区 | `MiniMediaInfo.weight(1f)` + `padding(horizontal = 2.dp)`（`:230`） |
| 右按钮区 | `Row.offset(x = -4.dp)`（`:230`） |
| 封面 | 外层 `padding(4.dp)`，内 `Spacer 28.dp` + `AnimatedContent 28.dp`；圆角 `ContinuousRoundedRectangle(MiniPlayerArtworkCornerRadius = 5.dp)`（`Dimensions.kt:60`） |
| 封面切歌过渡 | `(fadeIn(tween(400)) + scaleIn(initialScale = 0.92f, tween(400))).togetherWith(fadeOut(tween(400)))`（`:326-328`） |
| 封面错误角标 | `Box 28.dp`，底 `0xCC000000`（黑 60%），`SfIcon Warning 22.dp`，`tint = colorScheme.error`（`:354-369`） |
| 文字列 | `spacedBy(-1.dp)`，`padding(start = 4.dp, end = 6.dp)`；标题 `12.sp SemiBold`、歌手 `11.sp`，都 `onSurface`；跑马灯 `edgeWidth = 8.dp`，**仅折叠态启用**（`:379-397`） |
| 播放键 | `IconButton 40.dp`，图标容器 `22.dp`；`pause.fill 18.dp` / `play.fill 16.dp` / 其它 `22.dp`；`play.fill` 额外 `offset(x = 1.dp)`；`weight Semibold`；播放结束态换 `arrow.clockwise`（`:233-265`） |
| 下一首 | `AppleMusicSkipIcon(forward = true, size = 26.dp, weight SemiBold)`（`:289-295`） |

`LocalMiniPlayerAppearance` 是 `staticCompositionLocalOf<Boolean?>`（`:87`），值为 `isDark`，供 `defaultGlassColors(isDark)` 决定迷你条玻璃色调。

---

## 7. 歌词页（`component/LyricScreen.kt` 666 + `component/PlayerLyricsView.kt` 536）

### 7.1 挂载（`AppleMusicPlayer.kt:549-580`）

```kotlin
LyricScreen(
    padding(top = lyricViewportTop = headerTop + headerSize - 2.dp,
            horizontal = lyricTextInset(28) - lyricRendererInset(16) = 12.dp),
    topFadeHeight = lyricTopFade = 100.dp, bottomFadeHeight = lyricBottomFade = 0.dp,
    rendererVerticalPadding = 0.dp,
    synchronizeEntryWithParent = true,
    showSourceBadge = false,
)
```

> 之所以横缩是 `28 - 16 = 12.dp`：上游歌词渲染器内部自带 `16.dp` 内边距（注释原文「Both upstream lyric text renderers add 16.dp internally」）。照抄时若自绘文本，用 `28.dp`。

### 7.2 文字规格（`LyricScreen.kt:137-148, 418-439`）

| 角色 | 常态值 | 可调范围 |
| --- | --- | --- |
| 主行 | `28.sp`，`Bold`（偏好 `NormalLyricTextBold = true`），`TextMotion.Animated` | `18/20/22/24/26/28/30/32 sp`（`PreferenceKeys.kt:232-241`） |
| 对唱/副行 | `18.sp` Bold | 同枚举 |
| 译文 | `18.sp`（偏好可开） | — |
| 音译 | `13.sp` Normal（`PlayerLyricsView` 默认） | — |
| 垂直锚点 `offset` | `48.dp` | — |
| 缓冲 `keepAliveZone` | `LocalConfiguration.screenHeightDp.dp`（整屏高） | — |

### 7.3 滚动与定位（`LyricScreen.kt:269-362`、`PlayerLyricsView.kt:288-353`）

- 跟随循环：`delay(50)` 读 `player.currentPosition`（20Hz，不是逐帧）。
- 仅在 `!isBrowsing && !isScrollInProgress` 且焦点行变化时才出手。
- `shouldSnapLyricScroll(首可见行, 焦点行, 可见行数)`：距离 `>= 可见行数 + 2` 才整体 `scrollToItem`（硬跳）并 `placementGeneration++`；否则 `scrollBy` 把焦点行对齐到 `viewportStart + 48.dp + keepAliveZone`（软推）。
- `LazyColumn.contentPadding = PaddingValues(vertical = offset + keepAliveZone)`（`PlayerLyricsView.kt:301`）。
- 上下各预量一屏：`.layout { measure(maxHeight + keepAliveZone*2); place(-keepAliveZone) }`（`:288-300`），目的是屏幕内跳转时「有旧位置可做位移动画」。
- 每行容器 `springPlacement(stiffness = dynamicStiffness)`，`dynamicStiffness = (120f - distanceWeight * 20f).coerceAtLeast(20f)`，`distanceWeight` = 距离当前活跃行索引区间的行数（`PlayerLyricsView.kt:328-353`）。

### 7.4 行级视觉（`PlayerLyricsView.kt:257-382`）

| 属性 | 值 |
| --- | --- |
| 非当前行模糊 | `distanceWeight * blurDelta(3f)` px，`animateFloatAsState(tween(300))`；手动滚动时归 0 |
| 模糊上限 | 约 `5 行 * 3 = 15px`（`distanceWeight` 受可见行数限制） |
| 主体混合 | `BlendMode.Plus` + `CompositingStrategy.Offscreen`（行文字与遮罩层） |
| 顶/底渐隐 | `Brush.verticalGradient` 以 **`BlendMode.DstIn`** 画整块 `drawRect`（`:257-287`） |
| 控件区渐隐 | `controlsFadeRange` 再叠一条 `Black -> Transparent` 的 `DstIn` 渐变（`:257-287`） |
| 入场 alpha | `graphicsLayer { alpha = fraction² }`，隐藏后 `tween(180)` 淡入到 1（`LyricScreen.kt:404-412, 353`） |
| seek 后 | 先 `tween(120)` 淡出再重排（`:309`） |
| 呼吸点 | 首行 `start > 5000ms` 或行间间隔 `> 5000ms` 时插入 `KaraokeBreathingDots(padding vertical = 12.dp)`（`PlayerLyricsView.kt:221-243`） |
| 列表尾 | `item("BottomSpacing") = height(2000.dp)` 的 Spacer（`:477-481`） |

### 7.5 手势（`LyricScreen.kt:162-227`）

- 外层 `Column.clickable(indication = null) { onToggleControls(true) }`。
- 上半屏滑动透传给列表；下半屏 tap 用 **Initial pass** 拦截并翻转 `controlsVisible`（排除 badge 区域 `12.dp`）。
- `nestedScroll.onPreScroll`：上滑 `delta < -10` 隐藏控件，下滑 `> 10` 显示。
- 控件 `5s` 自动隐藏：条件 `controlsVisible && expanded && active && isPlaying && !blocked`（`:625-630`）。
- 点行：`seekTo(line.start)` + 显示控件；长按：复制「歌词+译文」到剪贴板（`:374-403`）。

### 7.6 备选「液体歌词」（`component/LiquidLyricsViews.kt:107-167, 310-363`）

- 刷新率：`isPlaying ? 33ms : 100ms` 轮询（`:89-94`）。
- 列表：`contentPadding = PaddingValues(vertical = 120.dp, horizontal = 20.dp)`，`spacedBy(20.dp)`。
- 行：非当前 `alpha 0.42`；当前 `scale 1.04`（`animateFloatAsState`）且叠 `lyricGlow()`：`radialGradient(白 alpha 0.10 -> Transparent, 半径 = maxDimension * 0.62f, BlendMode.Plus)`。
- 字号：`26.sp Bold / lineHeight 31.sp`；音译 `14.sp` 白 0.72；译文 `15.sp` 白 0.72；行内 `spacedBy(5.dp)`。
- 逐字高亮：`KaraokeRevealText` 用 `clipRect` 从左按 progress 揭示白色，未揭示底色 `White alpha 0.32`（`:310-333`）—— 这是**逐字**高亮的唯一实现，主歌词页用 `TextMotion.Animated` 做行级/字级过渡。

---

## 7B. 队列页速查（`applemusic/PlayerQueuePage.kt`，1775 行）

队列与歌词共用同一个 header（§2.7）与同一个控件条，只换中间内容（§2.8 交叉淡入）。

| 属性 | 值 | 出处 |
| --- | --- | --- |
| 队列头部封面高度 | `headerSize + 16.dp = 84.dp` | `:133` |
| 历史区与当前列表间距 | `16.dp` | `:132` |
| 列表底部留白 | `56.dp`（`bottomContentPadding`） | `:558` |
| 行高 | `56.dp`，内 `padding(5.dp)` | `:568, :1539` |
| 行容器 | 圆角 `10.dp`，底 `White alpha 0.06` | `:1534-1535` |
| 行封面 | `46.dp`，圆角 `5.dp` | `:1560` |
| 行标题 | `16.sp / lineHeight 20.sp`，选中 `SemiBold` 否则 `Normal`，白 0.92 | `:1565-1568` |
| 行副标题 | `13.sp / lineHeight 17.sp`，白 0.5 | `:1574-1576` |
| 拖拽把手 | `32.dp × 46.dp`，图标 `24.dp`，`tint White 0.3` | `:1584-1591` |
| 区块标题 | `17.sp SemiBold` 白 0.92；副行 `13.sp` 白 0.5 | `:1612-1621` |
| 空态/说明文字 | `15.sp`，白 0.55，`padding(horizontal = 5.dp, vertical = 24.dp)` | `:1270-1273` |
| 右侧滚动条 | 宽 `3.dp`，内缩 `1.dp`，thumb 最小高 `32.dp`，`White alpha 0.5 × opacity` | `:1490-1500` |
| 列表吸附阈值 | `8.dp` | `:569` |
| 顶部/底部渐隐 | `8.dp` / `60.dp`（`toPx` 后画） | `:1651-1652` |

> 队列行标题 16sp 比播放页专辑标题（18sp）小一号，是刻意的层级差；照抄时别统一。

---

## 8. 封面取色流体背景（mesh 管线）

### 8.1 入口（`component/FluidBackground.kt`，189 行）

| 参数 | 默认值 | 出处 |
| --- | --- | --- |
| `MeshFlowSpeedKey` | `0.25f` | `:68-73` |
| `MeshRenderScaleKey` | `0.75f` | 同上 |
| `MeshStaticModeKey` | `false` | 同上 |
| `MeshPlayingKey` | `true` | 同上 |
| `MeshLowFreqVolumeKey` | `0.1f` | 同上 |
| `MeshSubdivisionKey` | `50` | 同上 |

- 取图：`coil3 ImageRequest(data = url).size(256).allowHardware(false)`（`:104-110`）→ 后台线程 `MeshGradientRenderer.prepareAlbum(bitmap, subdivision)`。
- 无封面/失败：`32×32` 纯 `0xFF808080` 位图走同一条管线（`:83-95`）；未就绪时 `drawRect(Color(0xFF606060))`（`:184`）—— 由「0xFF808080 × 0.75 亮度」推得。
- 帧率：`runMeshFrames(intervalNanos = 音频响应时 16_666_667L(60fps) 否则 33_333_333L(30fps), needsAnimation)`（`:144-155`）。
- 音频响应：仅 `backgroundActive && 展开 && 播放 && !staticMode && sensitivity > 0` 时接 `PlaybackSpectrum`，强度 `(sensitivity * 2f).coerceIn(0,1)`（`:133-142`）。
- 绘制层：`graphicsLayer { compositingStrategy = ModulateAlpha; alpha = alpha * playerBackgroundAlpha(sheet.progress) }`（`:161-188`）——背景透明度直接由面板展开进度驱动（见 §9）。

### 8.2 封面 → 纹理（`mesh/AlbumTextureProcessor.kt`，129 行）

严格顺序，单趟 float，**中间不 clamp**（`:16-66`）：

```
1) createScaledBitmap -> 32 × 32（双线性）
2) 对比度 0.4：     c = (c - 128) * 0.4 + 128
3) 饱和度 3.0：     gray = r*0.3 + g*0.59 + b*0.11;  c = gray * (-2.0) + c * 3.0
4) 对比度 1.7：     c = (c - 128) * 1.7 + 128
5) 亮度 0.75：      c *= 0.75
6) stackBlur(radius = 2) 连做 4 次（水平 float 累加 → 垂直 float 累加，+0.5 四舍五入）
```

alpha 原样透传。

### 8.3 网格求解（`mesh/BHPMesh.kt`，316 行）

| 属性 | 值 | 出处 |
| --- | --- | --- |
| 基矩阵 | 双三次 Hermite/B 样条 4×4：`[2,-2,1,1, -3,3,-2,-1, 0,0,1,0, 1,0,0,0]` | `:35-40` |
| 细分 | `resetSubdivision(n) = n.coerceIn(4, 50)` | `:95-97` |
| 网格尺寸 | `gridW = (cpW - 1) * n`，`gridH = (cpH - 1) * n` | `:189-190` |
| 默认顶点数 | `subdivision 50` × 5×5 控制点 → `200 × 200` ≈ 4 万顶点 | 推算 |
| 顶点步长 | float `7`：`x, y, r, g, b, u, v` | `:189-190` |
| 索引 | 每格 2 三角：`(tl,tr,bl)` + `(tr,br,bl)` | `:278-291` |
| 切线缩放 | `uPower = 2/(w-1)`，`vPower = 2/(h-1)` | `:117-127` |
| UV | `sX = patchX/(cpW-1)`，`uvU = sX + v*invTH`，`uvV = 1 - sY - u*invTW` | `:257-258` |

### 8.4 控制点（`mesh/ControlPoint.kt` 183 + `mesh/ControlPointGenerator.kt` 174）

- 内置 `CONTROL_POINT_PRESETS` 共 **6 组**（5×5 / 4×4 / 4×4 / 5×5 / 5×5 / 5×5）。每条 `ControlPointConf(cx, cy, x, y, ur, vr, up, vp)`：`x/y` 是 `-1..1` 的网格坐标扰动，`ur/vr` 切线角（弧度），`up/vp` 切线长（默认 1）。
- 抽样值（可直接当移植素材）：条目 2（4×4）中 `(0,0)` 的 `up = 1`、`vp = 2.075`，`(-1, -0.074)` 的 `vp = 0.094`；条目 3（5×5）中 `(1,1)` `ur = 47°`、`up = 2.358`、`vp = 0.377`，`(2,2)` `ur = -66°`、`vr = -25°`、`up = 1.855`、`vp = 1.164`。
- 随机生成：`generateControlPoints(random, 5, 5, variationFraction = 0.4..0.6, normalOffset = 0.3..0.6, blendFactor = 0.8, smoothIters = 3..5, smoothFactor = 0.2..0.3, smoothModifier = -0.1..-0.05)`。
- 生成步骤：边界不动，内点随机位移 `±variationFraction * dx`（`dx = 2/(w-1)`）；切线角随机 `±60°`、长度 `0.8..1.2`；再沿 `smoothNoise`（`hash(sin(x*12.9898 + y*78.233) * 43758.5453)` 双线性 smoothstep）的梯度方向偏移 `normalOffset`，权重按到边界距离的 smoothstep 衰减（`:147-162`）；最后用 `[[1,2,1],[2,4,2],[1,2,1]]/16` 高斯核对 `x/y/ur/vr/up/vp` 做 2 次平滑，每轮 `factor += 0.1`（`:60-110`）。
- preset 选择：`preset == null` 时，**80% 概率**从 6 组预设随机取，**20% 概率**程序化生成（`MeshGradientRenderer.kt:264-268`）。

### 8.5 渲染（`mesh/MeshGradientRenderer.kt` 302 + `mesh/ShaderSource.kt` 42）

- 每专辑一份 `MeshState(album, alpha)`，`meshPaint.blendMode = SRC`。
- 逐帧淡入：`state.alpha += fadeDelta * targetAlpha`，`fadeDelta = elapsedSeconds.coerceIn(0, 0.1) * 1.5f` → 每 100ms 最多 `+0.15`，约 `0.67s` 走完一段（`:149-159`）。
- 合成 alpha：`(1 - cos(alpha * PI)) / 2`（余弦缓动，`:202`）。
- 切歌：新专辑插到列表头，旧的统一 `targetAlpha = -1f` 淡出；同专辑回归复用原 state 保持层序（`:122-137`）。
- `draw()`（`:169-195`）：`scale = min(renderScale.coerceIn(.1,1), 720/min(w,h), 1440/max(w,h))` → `record(bufferSize) { drawRect(Black); drawVertices }` 再缩放铺满（`GraphicsLayer` 离屏）。
- 时间 uniform：`time = accumulatedPlayingNanos / 1e9 * flowSpeed`，只在「播放且非 static」时累加（`:145`）。
- 顶点 → 屏幕（`:51-64`）：`aspect = w/h`，`scaleX = aspect > 1 ? 1 : 1/aspect`，`scaleY = aspect > 1 ? aspect : 1`；`x = (pos.x*scaleX + 1)*w*0.5`，`y = (1 - pos.y*scaleY)*h*0.5` —— 网格按 **cover** 扩展，不是拉伸。

`ShaderSource.kt`（AGSL / RuntimeShader）`main(float2 uv)`：

```
dither    = gradientNoise(uv*1440)/255 - 0.5/255
centered  = uv - float2(0.2)                  // 旋转中心偏左上，不是 0.5
rotated   = rotate(centered, time * 2.0)      // 弧度/秒，再乘 flowSpeed
finalUV   = rotated / audioResponse.x + float2(0.5)
color     = albumTexture.eval(finalUV * textureSize)   // MIRROR + LINEAR
color     = (rgb - 0.5) * contrast + 0.5
color     = mix(luminance, rgb, saturation)   // 权重 0.2126 / 0.7152 / 0.0722
color    += dither
vignette  = 1 - smoothstep(0.3, 0.8, distance(uv, 0.5))
rgb      *= 0.6 + vignette * 0.4
```

音频响应平滑（`MeshGradientRenderer.kt:229-249`）：`blend = 1 - exp(-dt/0.06)`（低频/中/高），pulse 用 `1 - exp(-dt/0.035)`；

```
band         = low*0.9 + mid*0.1
audioScale   = 1 + (band^2 * 0.04 + pulse * 0.62) * strength
audioContrast= 1 + low * 0.076 * strength
audioSat     = 1 + high * 0.166 * strength
```

### 8.6 备选「Palette 流体圆斑」（`component/AmbientBackground.kt`，318 行；API 31+）

- 取色：`Palette.from(bitmap).maximumColorCount(24).generate()`，位图 `size(200)`、`allowHardware(false)`，IO 线程（`:58-78, :218-222`）。
- `extractVibrantColorsImproved`（`:218-267`）：`c1 = vibrant ?: seed.boostSaturation(1.5)`、`c2 = darkVibrant ?: c1.darken(0.4)`、`c3 = lightVibrant ?: c1.lighten(0.3)`；灰色（HSL `S < 0.15`）→ `boostSaturation(3.0).forceHueIfGray()`（`S < 0.05` 时强设 `H = 240°`、`S = 0.5`）；随后 `c1/c2 *= 1.3`、`c3 = c3.boostSaturation(1.3).lighten(0.1)`、`c4 = c1.shiftHue(40°).lighten(0.1)`。
- 调色工具：`boostSaturation(m)` 先把 `L < 0.2` 抬到 `0.2` 再 `S = (S*m).coerceIn(0.2, 1)`；`darken(f) L *= 1-f`；`lighten(f) L += (1-L)*f`；`shiftHue(a) H = (H+a) mod 360`。
- 分层：底 = 深色 `c2.darken(0.6)` / 浅色 `0xFFF0F0F0`；流体层 `renderEffect = createBlurEffect(100.dp, 100.dp, TileMode.MIRROR)` + `scale 1.3`（API < 31 用 `cloudy(radius = 25)`）；遮罩垂直渐变 `Transparent -> 0.4 处 Black 0.1 -> 1 处 Black 0.7`（`:102-154`）。
- 颜色切换：`animateColorAsState(tween(1200, FastOutSlowInEasing))`（`:81-85`）。
- 四个 blob（`:157-212`，三个无限往返 tween `15000 / 23000 / 18000 ms`，`LinearEasing`，`Reverse`）：

| # | 颜色 | alpha | 半径 | 中心 |
| --- | --- | --- | --- | --- |
| 1 | `colors[0]` | 0.8 | `w*0.7` | `(w*0.2 + w*0.3*t1, h*0.3 - h*0.1*t2)` |
| 2 | `colors[1]` | 0.8 | `w*0.8` | `(w*0.9 - w*0.3*t2, h*0.8 - h*0.2*t1)` |
| 3 | `colors[2]` | 0.6 | `w*0.5*(0.8 + 0.3*t3)` | `(w*0.3, h*0.5 + h*0.2*t2)` |
| 4 | `colors[3]` | 0.6 | `w*0.6` | `(w*0.8, h*0.2 + h*0.4*t3)` |

默认色板：深 `[0xFF2C1E4A, 0xFF52154E, 0xFF111135, 0xFF0F0F1A]`，浅 `[0xFFE0C3FC, 0xFF8EC5FC, 0xFFE0E0E0, 0xFFFFFFFF]`（`:47-53`）。

> 注意：MeiloX 播放页默认用 **mesh 版**（`FluidBackground`）；`AmbientBackground` 是另一套（Palette + 圆斑）。移植时先做圆斑版成本低，做 mesh 版才是原味。

---

## 9. 展开/收起动效（`sheet/PlayerSheetMotion.kt` 235 + `sheet/PlayerTransitionGlass.kt` 61）

### 9.1 常量（`PlayerSheetMotion.kt:20-25`）

```kotlin
PlayerSheetStiffness        = 300f      // spring(dampingRatio = NoBouncy, stiffness = 300)  :27-30
PlayerBackgroundHandoffEnd  = 0.99f
PlayerMiniContentFadeEnd    = 0.8f
PlayerContentAppearStart    = 0.3f
PlayerContentAppearEnd      = 0.9f
```

### 9.2 进度 → 透明度（`:56-64`，`easeInCubic(v) = v³`，`easeOutCubic(v) = 1-(1-v)³`）

| 映射 | 公式 | 效果 |
| --- | --- | --- |
| 背景 `playerBackgroundAlpha(p)` | `easeInCubic(p / 0.99)` | 0→0.99 之间背景逐渐接管 |
| 迷你条内容 `playerMiniContentAlpha(p)` | `1 - easeOutCubic(p / 0.8)` | 0.8 之前淡净 |
| 播放页内容 `playerContentAlpha(p)` | `easeInCubic((p - 0.3) / 0.6)` | 0.3 起淡入，0.9 全显 |
| 按下高亮 `playerPressHighlightAlpha(p)` | `1 - easeOutCubic(p / 0.99)` | 随背景接管消隐 |

### 9.3 几何插值（`:66-131`）

```kotlin
playerContainerRect       = 四边线性 mix
playerContainerCornerRadius = if (p >= 1) 0 else mix(胶囊半径, 目标圆角, p)
playerArtworkRect:
    centerX = mix(sx, tx, easeOutCubic(p))
    centerY = mix(sy, ty, mix(easeInCubic(p), p, 0.4f))   // y 略滞后，产生「先横向归位」的观感
    scale   = mix(1, target.width / source.width, p)
    height  = mix(source.height, target.height, p)
playerTopAnchoredArtworkRect = 封面在容器顶边锚定
playerArtworkClipRect        = 视口随进度连续扩张
playerArtworkOpacity(target, p) = mix(1, target, p)        // 迷你条始终不透明
```

- 拖拽方向判定 `playerDragOpens(velocityY, lastDeltaY, originOpen)`：`velocity < 0` 开、`> 0` 关，速度为 0 时看最后的位移，全零保持原状（`:105-111`）。
- 拖拽位移 `playerDragValue(value, deltaPx, density, collapsed, expanded) = (value - deltaPx/density).coerceIn(collapsed, expanded)`（`:113-114`）。
- 迷你条紧凑进度：`playerVisible` 时 `snapTo(target)`，否则 `animateTo(target, spring(stiffness = Spring.StiffnessMediumLow))`（`:32-44`）——避免展开动画期间迷你条又自己动一次。

### 9.4 过渡玻璃（`PlayerTransitionGlass.kt:29-56`）

```kotlin
p = state.progress
if (playerBackgroundAlpha(p) >= 1f) return            // 背景接管后不再画过渡玻璃
bounds  = playerContainerRect(sourceContainer, hostBounds, p) - hostBounds.topLeft
radius  = playerContainerCornerRadius(sourceContainer.height / 2f, expandedCornerRadius, p)
          .coerceIn(0f, bounds.minDimension / 2f)
renderer.draw(tint = glassColors.container, navigationMaterial = true,
    dropShadowAlpha = 1f - playerBackgroundAlpha(p),
    highlightAlpha  = 0.5f * 0.54f = 0.27f,
    pressHighlight  = 按下高亮 rect)
```

即展开全过程是「共享元素 + 玻璃 morph + 背景 alpha 手递手」三件套：

1. `0 → 0.3`：只有玻璃容器在形变（迷你条胶囊 → 全屏，圆角收敛到 0）；
2. `0.3 → 0.9`：播放页内容 `easeInCubic` 淡入；
3. `0.99`：背景完全接管，过渡玻璃与投影消失。

---

## 10. 播放/暂停与切歌动效（`applemusic/AppleMusicPlaybackMotion.kt` 266）

### 10.1 封面缩放（`:34-49`）

```kotlin
appleMusicPlaybackSpec(isPlaying) =
    播放中: spring(dampingRatio = 0.65f, stiffness = 150f, visibilityThreshold = 0.001f)
    暂停:   tween(480, CubicBezierEasing(0.25f, 1f, 0.5f, 1f))
pausedFraction: 0（播放）↔ 1（暂停），展开时用上面的 spec，未展开用 snap()
scale = 1f - 0.25f * pausedFraction      // 暂停时封面缩到 0.75
```

### 10.2 图标换形（`:87-123`）

| 阶段 | 值 |
| --- | --- |
| 容器 scale | `60ms` 收到 `0.3f`（EaseOutQuad）→ `220ms` 回到 `1f` |
| 新图标 opacity | `60ms`（`delay 20ms`，Linear）升到 `max(0.5, 当前)` → `220ms` 到 `1f` |
| 旧图标 opacity | `80ms` 到 `0` |
| 收尾 | 动画结束把 layers 收敛为新图标 |

### 10.3 切歌三角帧（`:125-226`）

- `AppleMusicSkipDurationMillis = 520ms`，`LinearEasing`；三颗三角形（entering / moving / exiting）。
- 关键帧：`0, 20, 40, 60, 80, 100, 120, 160, 200, 260, 320, 420, 520 ms`；`position` 以「静止三角形间距」为单位（左 `0` / 右 `1`）。
- 例：`0ms` entering `(-0.5, scale 0, alpha 0)`、moving `(0, 1, 1)`、exiting `(1, 1, 1)`；`260ms` entering `(0.069, 1, 1)`、moving `(1.031, 0.95, 1)`（带过冲）；`520ms` entering `0`、moving `1`、exiting `1.36` 且 alpha `0`。

---

## 11. 玻璃材质完整参数（Glasmio，供两颗 44dp 圆按钮 / 迷你条照抄）

### 11.1 尺寸与颜色令牌（`gla/glasmio-core/.../GlassTokens.kt`）

| 令牌 | 值 | 出处 |
| --- | --- | --- |
| `compactCornerRadius` | `16.dp` | `:49` |
| `regularCornerRadius` | `26.dp` | `:50` |
| `sheetCornerRadius` | `38.dp` | `:51` |
| `controlHeight` | `48.dp` | `:52` |
| **`iconButtonSize`** | **`44.dp`** | `:53` |
| `bottomBarHeight` | `64.dp` | `:54` |
| `container`（深） | `0x8A1C1C1E`（`0xFF1C1C1E` @ 0.54） | `:156-157` |
| `container`（浅） | `0xA3F8F8FA`（`0xFFF8F8FA` @ 0.64） | `:158-159` |
| `subtleStroke`（深/浅） | `0x2BFFFFFF` / `0x64FFFFFF` | `:162-166` |
| `secondaryContent`（深） | `0xB2EBEBF5` | `:151-152` |
| `accent`（深/浅） | `0xFFFF4245` / `0xFFFF3B30` | `:145` |

### 11.2 采样与折射（`gla/glasmio-glass/.../GlassSurface.kt:607-671`）

```kotlin
effects = {
    if (!preserveBackdropColors) vibrancy()        // 提升采样饱和度
    blur(blurRadius.toPx())                        // 默认 blurRadius = 2.dp   :574
    if (usesRefraction) lens(
        refractionHeight = 10.dp.toPx(),           // :579
        refractionAmount = 24.dp.toPx(),           // :580
        depthEffect = true,
        chromaticAberration = true,                // 色散，液态玻璃的关键
    )
}
highlight = { Highlight.Default.copy(alpha = (0.54f + 0.38f * press) * highlightAlphaMultiplier,
                                     style = HighlightStyle.Default(angle = 90f)) }
```

- `usesRefraction = liquidGlassEnabled && !reduceTransparency`（`GlassTokens.kt:19-20`）；`usesBackdrop = !reduceTransparency`（`:22-23`）。
- 按下时 blur 从 `8dp → 2dp`（`lerp(8f, 2f, smoothstep(press))`）+ `lens(24*press, 28*press)`（`GlassSurface.kt:521-543`）。

### 11.3 容器底色（`drawNavigationGlassMaterial`，`GlassSurface.kt:418-449`）

| 主题 | 先叠 | 再叠容器色 | 最终有效值 |
| --- | --- | --- | --- |
| 深色 | `0xFF999999 @ 0.17`，`BlendMode.Luminosity` | `container.alpha * 1.25 * 0.6` | `0.54*1.25*0.6 = 0.405` → `0x671C1C1E` |
| 浅色 | `0xFFF8F8F8 @ 0.25`（Luminosity）+ `0xFF444444 @ 0.15`（Plus） | `container.alpha * 1.25 * 0.5` | `0.64*1.25*0.5 = 0.40` → `0x66F8F8FA` |

两种主题最终都落在 alpha ≈ 0.40 —— 这就是「磨砂但不糊」的平衡点。

### 11.4 边缘与投影（`GlassSurface.kt:207-319`）

| 部件 | 值 |
| --- | --- |
| 外描边（crisp outline） | 宽 `0.65.dp`，色 `0xFF6E6E6E`，alpha `0.3`（`GlassBoxShadowAlpha`，`:103`） |
| 侧投影（side capsule） | 水平外扩 `0.7.dp`，色 `0xFF3F3F3F`，alpha `0.3`；高度不放大（保证上下不出阴影线） |
| 外投影 dropShadow | `shadowRadius = 15.dp`、`shadowOffsetY = 8.dp`、`shadowAlpha = 0.02f`（`:596-598`） |
| 顶部高光 | `Highlight.Default`（kyant backdrop 自带顶部渐变），alpha `0.54`，角度 `90°` |
| 按下拖拽形变 | `scale = lerp(1, 1 + 4.dp/height, press)`，位移 `maxOffset * tanh(0.05 * offset / maxOffset)`（`GlassSurface.kt:106-124`） |
| 按下高光 | `alpha = 0.54 + 0.38 * press` |

> Flutter 端若只想要「白 0.14 底 + 1px 白 0.2 边 + BackdropFilter blur」的简版，最接近的上游参数是：`blur 2dp`（按下 `8dp`）、容器 `0x66FFFFFF`~`0x67F8F8FA`、边 `0x64FFFFFF`（浅）/`0x2BFFFFFF`（深）、顶部高光 `0.54`、外描边 `0.65dp 0xFF6E6E6E @ 0.3`。

---

## 12. 浅色/深色 / 液态玻璃开关 / 无障碍 / 手机平板 分支总表

| 维度 | 分支与差异 | 出处 |
| --- | --- | --- |
| 深色 vs 浅色 | 播放页文字恒为白色（封面页 `Color.White`，歌手 `White 0.4`）；容器玻璃 `0x671C1C1E` vs `0x66F8F8FA`；迷你条文字 `onSurface`（深白/浅黑） | `Title.kt:88-106`，`GlassTokens.kt`，`MiniPlayer.kt:379-397` |
| 压暗/可读性 | **MeiloX 播放页没有 scrim 层**：靠 ①纹理处理器亮度 ×0.75 ②shader 暗角 `0.6 + vignette*0.4` ③标题 `Shadow(black 0.3, offset 2/2, blur 12)` 三者兜底 | `AlbumTextureProcessor.kt:16-66`，`ShaderSource.kt`，`Title.kt:63-67` |
| `reduceTransparency` | `usesBackdrop = false` → 玻璃不采样，`onDrawSurface` 直接 `drawRect(containerColor.copy(alpha = 1f))` 实心；折射同时关闭 | `GlassSurface.kt:643-644`，`GlassTokens.kt:19-23` |
| `liquidGlassEnabled = false` | `usesRefraction = false` → 只保留 `vibrancy + blur`，没有 `lens` 折射与色散 | `GlassTokens.kt:19-20` |
| 矮屏（`maxHeight < 600dp`） | `bottomControlsHeightDp = 220.dp`；`showAlbumInfo = false`（信息并进 header） | `AppleMusicPlayer.kt:238, 246, 253` |
| 横屏手机 | 走 `ClassicPlayer` → `PlayerLayoutMode.ImmersiveLandscape`，AppleMusic 布局不出现 | `Player.kt:132-133`，`classic/ClassicPlayer.kt:97` |
| 平板横屏 | `PlayerLayoutMode.Tablet`：双栏，`paneWidth = (maxWidth - 96.dp) / 2`，两栏间距 `32.dp`（左封面 / 右歌词） | `classic/ClassicTabletLayout.kt:101, 220` |
| 平板竖屏 | 仍是 `AppleMusicPlayer`，视口更宽 → 封面被 `bottomLimit` 夹住（不会无限放大） | `Player.kt:132-157`，`AppleMusicArtworkMotion.kt:91-102` |
| 歌词字号无障碍 | 用户可调 `18..32 sp`（7 档），字距 `0..1.4 sp` | `PreferenceKeys.kt:232-241, 55-56` |
| 进度条无障碍 | `semantics { progressBarRangeInfo(fraction, 0f..1f); setProgress; disabled() }` + 键盘 `±0.05` / HOME / END | `AppleMusicProgressSlider.kt:151-176` |
| 触感 | 松手 seek 触发 `HapticFeedbackType.LongPress` | `AppleMusicProgressSlider.kt:191-200` |
| 文本动效 | 歌词 `TextMotion.Animated`；关掉系统动画时 Compose 自动降级 | `LyricScreen.kt:418-439` |

---

## 13. MeiloX 源码 vs Flutter 侧 MeiloSkin 的差异（必须显式决定）

| 项 | MeiloX | `lib/core/meilo_skin.dart` | 结论 |
| --- | --- | --- | --- |
| 封面占宽 | `(W - 52) / W` = `0.856`（360dp 屏） | `coverWidthRatio = 0.845` | 差 1%；建议按 MeiloSkin 走，视觉几乎无差 |
| 封面圆角 | `12.dp` | `radiusCover = 24` | 差一倍：24 更「圆润卡片」，12 才是 Apple Music 味 |
| 标题字号 | `18.sp Bold / lh 21` | `hero(22)` | 22 明显更大，会挤压信息行 |
| 歌手 | `17.sp / lh 21 / White 0.4` | `cardTitle(15)` + `white70` | MeiloX 更亮字号更大 |
| 进度条 | `7.dp`（按下 12），已播纯白 / 未播白 0.5 | `progressHeight = 3` | 3dp 太细，MeiloX 是 7dp |
| 主播放键 | 命中 `64.dp`，图标 `44.dp`，**透明底 + 白色图标**（不是白圆黑图标） | `playButton(72)` 白圆黑图标 | MeiloX 根本没白圆；白圆是本地设计 |
| shuffle/repeat | 不在控制排，在动作条 | 控制排两端 | 本地设计 |
| 磨砂 44dp 圆按钮 | **不存在**（34dp 命中 + 24/22dp 图标） | 要求 44dp 玻璃圆键 | 本地设计 |
| 底部工具条 | 3 颗（`LYRICS / PLAY_MODE / QUEUE`），整行 `alpha 0.5`，命中 48dp，图标 22dp | 4 枚 `_utilItem`（测试钉死） | 数量不同，需在文档层面留档 |
| 顶栏返回 | **没有顶栏**，只有 `58×4` 抓手；返回靠系统 BackHandler | `expand_more_rounded(28)` + 两颗 40dp | 本地设计 |
| 压暗 | 无 scrim | `MeiloSkin.playerScrim` 三层渐变 | 本地设计（更保险） |

---

## 14. Flutter 落地建议（逐项对应）

### 14.1 布局与几何

| MeiloX | Flutter 实现 | 备注 |
| --- | --- | --- |
| `BoxWithConstraints` + `maxHeight < 600.dp` | `LayoutBuilder(constraints.maxHeight < 600)` | 用 `MediaQuery.sizeOf` 也行，但 `LayoutBuilder` 与 Compose 语义一致 |
| 底对齐正方形封面 | `SizedBox.square(dimension: size)` + `Align(alignment: Alignment.bottomCenter)`；或 `CustomMultiChildLayout` | 别用 `AspectRatio`（它会按父宽撑满） |
| `appleMusicAlbumBounds` | 纯函数 `Rect appleMusicAlbumBounds(...)`，与 Kotlin 一比一 | 建议直接抄成 `dart` 顶层函数，方便单测 |
| 封面共享元素插值 | `Tween`/`lerpDouble` + `Transform`（`Matrix4.translation + scale`），或 `Hero`（但 Hero 不支持「底对齐 + clip 视口扩张」） | 手写 lerp 更接近 |
| `shadowElevation` | `BoxShadow(color: Color(0x59000000), blurRadius: 40, offset: Offset(0, 18))` 近似（Compose elevation 是环境光+点光，Flutter 需手调） | MeiloSkin 已有阴影常量就沿用 |

### 14.2 玻璃（三处允许）

| 需求 | Flutter 实现 |
| --- | --- |
| 迷你条 / 44dp 圆按钮毛玻璃 | `ClipRRect(或 ClipOval) + BackdropFilter(filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18))` + 半透明白底 + `Border.all(color: Colors.white.withOpacity(0.2), width: 1)` |
| 折射/色散（lens + chromaticAberration） | 无内置等价物。`BackdropFilter` 只做模糊；真折射需 `FragmentProgram`（GLSL/Impeller）或 `ShaderMask` 伪造边缘位移。**建议先不做**，用「模糊 + 0.65dp 外描边 + 顶部高光渐变」做近似 |
| 顶部高光（Highlight angle 90°） | `DecoratedBox(gradient: LinearGradient(colors: [Colors.white.withOpacity(0.54), Colors.transparent], begin: Alignment.topCenter, end: Alignment.bottomCenter))` 叠在模糊层之上 |
| 按下形变（tanh 位移、scale 1+4dp/h） | `AnimatedScale` + `Transform.translate`，用 `Curves.easeOutQuad` 近似 `tanh` |

### 14.3 文字与遮罩

| 需求 | Flutter 实现 |
| --- | --- |
| 歌词顶/底渐隐（DstIn） | `ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: LinearGradient(...).createShader)` 包住列表 |
| 非当前行模糊 | 每行 `ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: b, sigmaY: b))`，`b = distance * 3`（px，注意 Flutter blur 的 sigma 与 Compose 的 px 半径不同：Compose `blur(3.dp)` ≈ Flutter `sigma ≈ 3 * 0.5`，实机再调） |
| `BlendMode.Plus` 叠加 | `BlendMode.plus`（`ColorFilter`/`BlendMode` 里有 `plus`），或等价 `BlendMode.screen` |
| 逐字高亮（clipRect 揭示） | `ShaderMask` 或 `ClipRect(clipper: custom)` + 双层文本 |
| 跑马灯 | `basicMarquee` 无等价物；`SingleChildScrollView` + `AnimationController` 手写：`velocity = viewportWidth / 13.5` dp/s、首尾 `3s` 停顿、间距 `30 - edgeWidth` |

### 14.4 动效

| MeiloX | Flutter |
| --- | --- |
| `spring(dampingRatio, stiffness)` | `SpringDescription(mass: 1, stiffness: k, damping: c)` + `SpringSimulation`；换算：`c = 2 * dampingRatio * sqrt(k)`（mass = 1） |
| `spring(dampingRatio = 0.65f, stiffness = 150f)` | `SpringSimulation(SpringDescription.withDampingRatio(mass: 1, stiffness: 150, ratio: 0.65), ...)` |
| `tween(480, CubicBezier(0.25, 1, 0.5, 1))` | `CurvedAnimation(curve: Cubic(0.25, 1, 0.5, 1), duration: 480ms)` |
| `snap()` | `SchedulerBinding.instance.addPostFrameCallback` 里直接赋值，或 `AnimationController.value = x` |
| `AnimatedVisibility` + `slideInVertically` | `AnimatedSlide` / `SlideTransition` + `SizeTransition` |
| 面板展开共享元素（§9） | `AnimationController` 统一 `progress`，所有透明度/几何都从同一个 `p` 派生（**不要**用多个独立 `AnimatedOpacity`，否则节奏散） |

### 14.5 流体背景

| 需求 | Flutter 实现 | 必须自绘？ |
| --- | --- | --- |
| 4 个模糊圆斑（§8.6） | `Stack` + 4 个 `AnimatedBuilder` + `Container(decoration: BoxDecoration(shape: circle, gradient: RadialGradient))`，整层 `ImageFiltered(blur sigma ≈ 100)`；颜色切换 `ColorTween(1200ms, Curves.fastOutSlowIn)` | 否 |
| mesh 网格（§8.3-8.5） | `Canvas.drawVertices(Vertices(VertexMode.triangles, positions, textureCoordinates: ..., colors: ...), BlendMode.src, paint..shader = ImageShader)` —— Flutter 原生支持 `drawVertices`，可一比一复刻 BHP 网格 | **是**（`CustomPainter`） |
| AGSL 旋转/对比度/暗角 | Impeller + `FragmentProgram`（`shaders/mesh.frag`）；或退化为「32×32 纹理 + `ImageShader(TileMode.mirror)` + 用 `Matrix4` 每帧旋转 + `ColorFilter.matrix` 做对比度/饱和度 + `RadialGradient` 做暗角」 | 半自绘 |
| 帧率控制（60/30fps） | `Ticker` + 累积时间差，自己限帧（`if (elapsed < 1/30) return`） | 否 |
| 纹理预处理（§8.2） | `ui.instantiateImageCodec` 解成 32×32 后逐像素算（`Uint8List`），再做 4 次水平+垂直 stack blur | 是（Dart 侧） |

### 14.6 移植优先级建议

1. **P0**：静态版式（封面/标题/进度/控制/工具条）+ 圆斑背景 + 迷你条玻璃 —— 一天内可见成品。
2. **P1**：面板展开三件套（`p` 驱动透明度与几何）、进度条按下变粗、播放键图标换形。
3. **P2**：歌词页（含 DstIn 渐隐、行模糊、48dp offset、50ms 轮询）。
4. **P3**：mesh 流体背景（`drawVertices` + 纹理预处理 + 6 组控制点预设）。

---

## 附：本文件引用的源码清单

```
src/app/src/main/java/com/ljyh/mei/ui/component/player/Player.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/MiniPlayer.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/PlayerAction.kt -> ui/model/PlayerAction.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/applemusic/AppleMusicPlayer.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/applemusic/AppleMusicDimensions.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/applemusic/AppleMusicArtworkMotion.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/applemusic/AppleMusicPlaybackMotion.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/applemusic/AppleMusicProgressSlider.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/applemusic/Title.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/applemusic/AppleMusicMarqueeText.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/applemusic/PlayerQueuePage.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/PlayerControls.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/PlayerControlsSection.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/PlayerActionToolbar.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/PlayerProgressSlider.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/FluidBackground.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/AmbientBackground.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/LyricScreen.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/PlayerLyricsView.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/LiquidLyricsViews.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/mesh/{BHPMesh,MeshGradientRenderer,ShaderSource,AlbumTextureProcessor,ControlPoint,ControlPointGenerator}.kt
src/app/src/main/java/com/ljyh/mei/ui/component/player/component/classic/{ClassicPlayer,ClassicPhoneLayout,ClassicTabletLayout,PlayerLayoutMode}.kt
src/app/src/main/java/com/ljyh/mei/ui/component/sheet/{PlayerSheetMotion,PlayerTransitionGlass}.kt
src/app/src/main/java/com/ljyh/mei/constants/Dimensions.kt
src/app/src/main/java/com/ljyh/mei/ui/theme/{Theme,Type}.kt
gla/glasmio-core/src/main/java/io/github/neoruaa/glasmio/core/GlassTokens.kt
gla/glasmio-glass/src/main/java/io/github/neoruaa/glasmio/glass/GlassSurface.kt
```