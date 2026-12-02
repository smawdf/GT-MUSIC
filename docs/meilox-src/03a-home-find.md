# MeiloX 源码规格 · 03a 首页 / 发现页 / 顶部搜索框

对象：NEORUAA/MeiloX 1.55.1 Android 源码（Kotlin + Jetpack Compose + Glasmio）。
源码根：`D:/kaifa/apks/meilox_src/`
本文只榨「看得见的东西」：尺寸、字号、颜色、圆角、间距、动效、分支差异。逻辑分支只写会影响渲染的部分。
单位：Compose 的 `dp`/`sp` 与 Flutter 的逻辑像素、`fontSize` 一一对应，不做 density 换算。
每行结论后跟出处 `文件:行`；路径缩写：`src/app/.../` = `src/app/src/main/java/com/ljyh/mei/`，`gla/.../` = Glasmio 库同名子树。

---

## 0. 先摆三个和「记忆中 Apple Music 风」不一致的事实

调 Flutter 之前必须先认清这三点，否则照印象写出来的东西一定和实机不符：

1. **首页没有「更多 ›」入口，也没有搜索框。** 板块标题就是一个 `Text`，`Title()` 里只有文字（`src/app/.../screen/main/home/HomeScreen.kt:606-616`）。搜索是底栏的独立动作（`MainActivity.kt:1226-1229`），不在首页顶部。顶栏唯一动作是右上角头像（`HomeScreen.kt:217`）。
2. **首页第一块不是满宽 16:9 Hero，而是一条 240×300 竖版横滑卡（带底部反射）。** 真正的「满宽大卡」在**发现页**：`aspectRatio(1.12f)`（宽:高 = 1:0.893，比 16:9 更方）。出处 `HomeScreen.kt:336-353`、`FindMusicScreen.kt:203-220`。
3. **问候语是板块标题，不是大标题下面的副标。** `BlockWithTitle(title = getGreeting())`（`HomeScreen.kt:346-347`）。大标题「首页」下面**没有副标**：`subtitle` 参数全程 null。

问候语分档（`src/app/.../utils/DateUtils.kt:43-52`）：

| 时刻 | 文案 |
| --- | --- |
| < 06:00 | 夜深了 |
| 06:00–12:00 | 早上好 |
| 12:00–14:00 | 中午好 |
| 14:00–18:00 | 下午好 |
| ≥ 18:00 | 晚上好 |

---

## 1. 页面骨架：GlasmioPinnedPage

首页与发现页共用「固定顶栏 + 大标题随滚动收缩」，实现在 `gla/.../scaffold/IosPinnedListPage.kt`。

### 1.1 几何

| 量 | 值 | 出处 |
| --- | --- | --- |
| 内容左右 padding | 16 dp | `IosPageHorizontalPadding = 16.dp`，`gla/.../core/GlassTokens.kt:29` |
| 顶栏高度 | statusBar + **62 dp** | `IosPinnedListPage.kt:212` |
| 顶栏玻璃层高度 | 顶栏高度 + **34 dp**（仅 `usesBackdrop`） | `IosPinnedListPage.kt:239` |
| 内容 top padding | 顶栏高度 + **10 dp** | `IosPinnedListPage.kt:213-218` |
| 内容 bottom padding | 传入 bottomPadding + **24 dp** | 同上 |
| 大标题 item padding | 横 **4 dp** / 纵 **6 dp** | `IosPinnedListPage.kt:159` |
| 大标题额外位移 | `offset y = -10.dp` | `IosPinnedListPage.kt:158` |

首页又改了两处（`HomeScreen.kt:236-241`）：`top = pinnedPadding.top - 4.dp`（把大标题摆回原位，不留空档）、`bottom = pinnedPadding.bottom + 24.dp`、`verticalArrangement = spacedBy(24.dp)`。

### 1.2 大标题字号（IosTypography，Large 档）

`IosTypography.largeTitle` = `MaterialTheme.headlineLarge`，被 `resizeMaterialTypography` 覆写为 Large Title：**34 sp / 行高 41 sp / letterSpacing +0.40 sp / weight 700**（`GlasmioTypography.kt:215` 的 34 to 41、`:33` 的 tracking、`:185-187` 的 700）。首页再显式给 `fontWeight = FontWeight.Bold`（`HomeScreen.kt:247`），颜色 `LocalGlassColors.current.content`。

同表其余常用档（Large）：

| 语义档 | size | line | tracking | 用在哪 |
| --- | --- | --- | --- | --- |
| Large Title | 34 | 41 | +0.40 | 首页/发现页大标题 |
| Title 2 | 22 | 28 | −0.26 | 发现页「热门推荐」「浏览类别」、主推卡主标 |
| Title 3 | 20 | 25 | −0.45 | — |
| Headline | 17 | 22 | −0.43 | 顶栏收起后的小标题、搜索类别卡文字 |
| Body | 17 | 22 | −0.43 | 搜索输入文字 |
| Callout | 16 | 21 | −0.31 | — |
| Subheadline | 15 | 20 | −0.23 | 发现页 chips、网格卡标题、搜索卡标题 |
| Footnote | 13 | 18 | −0.08 | — |
| Caption 1 | 12 | 16 | 0 | 播放量徽标 |
| Caption 2 | 11 | 13 | +0.06 | — |

整表出处 `GlasmioTypography.kt:211-224`，Large 是第 215 行。

### 1.3 大标题收缩动效

收缩距离 **56 dp**，进度 `p = clamp(firstVisibleItemScrollOffset / 56dp, 0, 1)`；`firstVisibleItemIndex > 0` 时 `p = 1`（`IosPinnedListPage.kt:99-110`；发现页用 `rememberGlasmioGridCollapseProgress`，`:55-70`）。

大标题随 p：`alpha = 1 - p`、`scale = 1 - 0.04p`（`transformOrigin = (0f, 0.5f)`，左中锚点）、`blur = 6dp * p`、`offset y = -10.dp`（常量）。
顶栏小标题随 p：`alpha = p`、`scale = 0.92 + 0.08p`、`blur = 8dp * (1 - p)`；无副标用 `Headline 17/22`，有副标用 `Subheadline 15/20 + SemiBold` 加 `Caption 12/16 + secondaryContent`；顶栏行高 **54 dp**、左右 16 dp（`IosToolbars.kt:160`）。
顶栏玻璃：`progressiveBackdropBlur(maxRadius = 10.dp, tint = pageBackground, tintIntensity = 0.78f)`（`IosPinnedListPage.kt:250-255`）；关毛玻璃时退化成 `background(pageBackground.copy(alpha = 1f))`（`:258`）。

### 1.4 页面底色（和「iOS 分组背景」直觉不同）

两页都显式传 `backgroundColor = if (isDark) groupedBackground else Color.White`：

| 主题 | 页面底色 | 出处 |
| --- | --- | --- |
| 浅色 | `#FFFFFF`（纯白，**不是** F2F2F7） | `HomeScreen.kt:216`、`FindMusicScreen.kt:92` |
| 深色 | `#000000`（纯黑，`groupedBackground = Color.Black`） | `GlassTokens.kt:167` |

### 1.5 底部安全区（决定末行会不会被迷你条压住）

`playerAwareWindowInsetsForRoute`（`MainActivity.kt:1484-1505`）：

```
bottom = (允许底栏 || 播放器未收起) ? NavigationBarBottomMargin(8) : systemNavBar
if (允许底栏 && (底栏展开 || 设置页)) bottom += NavigationBarHeight(76) - NavigationBarBottomMargin(8)   // = 68
if (播放器未收起 || 设置页) bottom += MiniPlayerHeight(44)
```

常量：`NavigationBarHeight = 76.dp`、`NavigationBarBottomMargin = 8.dp`、`MiniPlayerHeight = 44.dp`、`NavigationBarSurfaceHeight = 60.dp`（`Dimensions.kt:37-42`，后者在 `gla/.../ui/GlassBottomBar.kt:113`）。
「首页 + 底栏展开 + 有播放器」列表底部留白 = 8 + 68 + 44 = **120 dp**，再叠骨架的 +24 与首页自己的 +24。

### 1.6 顶栏右侧动作：头像

`GlobalProfileAvatarButton`（`GlobalProfileAvatarButton.kt:24-56`）：玻璃圆钮 `GlasmioIconButton`，尺寸 `GlassDimensions.iconButtonSize = 44.dp`、形状 `CircleShape`（`GlassButtons.kt:194-199`、`GlassTokens.kt:53`）；未登录 `person.crop.circle` **27 dp**，已登录头像 **36 dp** 圆形裁切 `ContentScale.Crop`。

---

## 2. 首页（HomeScreen）

### 2.1 结构

```
GlasmioPinnedPage(title = "首页", actions = { 头像 })
└─ PullToRefreshBox(isRefreshing, onRefresh)
   └─ Box(Modifier.pullToRefreshRebound(refreshState, isRefreshing))
      └─ when (state)
         ├─ Success → LazyColumn(spacing 24dp)：大标题 item + 每块一个 item
         ├─ Error   → 空实现（真的什么都没画）
         └─ Loading → HomeShimmer
```

出处 `HomeScreen.kt:212-281`。**错误态是空实现**（`:266-268` 只有注释），只在 `refreshErrors` 上弹 `Toast(load_failed)`（`:142-146`）。

### 2.2 板块顺序

先按 `homeBlockData` 过滤「有内容」的块，再按 `positionComparator` 稳定排序（`HomeScreen.kt:228-230`）。优先级（`utils/utils.kt:11-18`）：

| 优先级 | positionCode | 视觉形态 |
| --- | --- | --- |
| 1 | PAGE_RECOMMEND_DAILY_RECOMMEND | 240×300 竖卡横排（标题=问候语） |
| 2 | PAGE_RECOMMEND_RADAR | 歌单方卡横排（雷达歌单） |
| 3 | PAGE_RECOMMEND_SPECIAL_CLOUD_VILLAGE_PLAYLIST | 歌单方卡横排 |
| 4 | PAGE_RECOMMEND_RANK | 歌单方卡横排 |
| 5 | PAGE_RECOMMEND_PRIVATE_RCMD_SONG | Pager 三列歌曲 |
| ∞ | 其它（RED_SIMILAR_SONG / MY_SHEET / 场景与情绪歌单…） | 按形态落到上面两类 |

块类型集合：`HomePlaylistBlockCodes`（9 个）、`HomeSongBlockCodes`（2 个）（`HomeRecommendationActions.kt:11-26`）。

### 2.3 板块标题 Title

`HomeScreen.kt:606-616`：`fontSize = 20.sp`、`FontWeight.Bold`、`maxLines = 1`、颜色 `onBackground`、padding 横 **16 dp** 纵 **12 dp**（`HomeSectionTitlePadding = 12.dp`，`Dimensions.kt:19`）。
**行高未覆写**：只给了 fontSize，lineHeight 继承主题 Body 的 22 sp（`GlasmioTypography.kt:108,215`）→ 落地按 **20/22**，不要自己发明 26。
没有「更多」按钮、没有箭头、没有点击。

### 2.4 常规横滑行容器

`BlockWithTitle`（`HomeScreen.kt:579-604`）：`Column { Title(); LazyRow(...) }`；`contentPadding = horizontal 16.dp`；`spacedBy(12.dp)`（`HomeCardSpacing = 12.dp`）；`verticalAlignment = Top`；吸附 `rememberSnapFlingBehavior(listState, SnapPosition.Start)`；传了 `rowHeight` 时整行定高（每日推荐 = 300 dp）。
**没有边缘渐隐**：横滑行没挂 `fadingEdge`，两侧只靠 16 dp padding 呼吸（渐隐工具本身见 §5.1）。

### 2.5 卡片 A：歌单方卡（首页版 PlaylistCard）

`ui/component/home/PlaylistCard.kt`。宽度按视口算（`Dimensions.kt:33-35`）：

```
cardSize = (viewportWidth - 16 - 36) / 2 - 12      // HomeRowHorizontalPadding、HomeSongNextPagePeek、HomeCardSpacing
```

360 dp 宽 → (360−52)/2−12 = **142 dp**；393 dp → 158.5 dp；`coerceAtLeast(1.dp)` 兜底。

| 部位 | 规格 |
| --- | --- |
| 整卡 | `width = cardSize`、`clip(ContinuousRoundedRectangle(8.dp))`、点击用 `clickable(indication = null, interactionSource = null)` → **无水波纹、无缩放** |
| 封面 | `size(cardSize)` 正方，圆角 **8 dp**，外描边 **0.5 dp** `#8E8E93` α0.35（`homeArtworkBorder`，`PlaylistCard.kt:162-166`） |
| 封面占位 | `surfaceVariant` 底 + 居中 `MusicNote` **32 dp**、`onSurfaceVariant` α0.5 |
| 封面上副标 | 左下 padding **6 dp**，`11.sp` Medium 纯白，阴影 `Shadow(black α0.7, offset 2,2, blur 4)` |
| 封面与标题 | **8 dp** |
| 标题 | `13.sp` / 行高 `18.sp` / Medium / `onSurface`，2 行（雷达与金曲类 1 行）省略 |
| 副标题 | 同 13/18 Medium、`onSurfaceVariant`、1 行 |
| 播放量行 | `Headset` **12 dp** + **2 dp** + `11.sp` Bold `onSurfaceVariant`，1 行 |

圆角统一用 `ContinuousRoundedRectangle`（连续曲率）；Flutter 侧对应 `RoundedSuperellipseBorder` 或近似 `RoundedRectangleBorder`。

### 2.6 卡片 B：每日推荐卡 RecommendCard（带反射）

`ui/component/home/RecommendCard.kt`；常量 `RecommendCardWidth = 240.dp`、`RecommendCardHeight = 300.dp`、`RecommendCardCornerRadius = 12.dp`、`RecommendCardReflectionHeight = 60.dp`（`Dimensions.kt:11-16`），平板同值（`:14-15`）。

层叠顺序（下→上）：

1. 卡体 240×300，圆角 **12 dp**，底色 `Color.DarkGray` 兜底，`clickable(enabled = !isLoading)`。
2. 封面 240×240（高 = 300 − 60），`ContentScale.Crop`，占位同 §2.5。
3. 反射层 240×120 贴底：封面底边镜像（`nativeCanvas.scale(1f, -1f, …)`）+ `ColorMatrix.setSaturation(1.5f)`，整层再铺 `Black α0.30`。
4. 反射蒙版：`verticalGradient(Transparent → Black)`，覆盖 0→60 dp（`DstIn` 裁切）；同区间 `progressiveBackdropBlur(maxRadius = 24.dp, startIntensity = 0f, endIntensity = 1f)`（`RecommendCard.kt:225-243`）。
5. 压暗 scrim：贴底 120 dp 层，`verticalGradient(Transparent → Black α0.38)`，起点 `(240−60)dp − layerTop = 0`，即整层从透明渐变到 α0.38（`:120-134`）。
6. 文字块贴底，padding `start 16 / end 16（有 loading 或 play 图标时 56）/ bottom 14`：
   - 描述行：可选图标 **16 dp** 圆角 **4 dp** `tint(White α0.8)` + **4 dp** + `14.sp / 18.sp` 白 α0.8，1 行；
   - 主标题 `14.sp / 20.sp / SemiBold` 纯白，**1 行**省略。
7. 右下角：loading 时 `CircularProgressIndicator` **28 dp**、`strokeWidth 2.dp`、白色、padding 16；`showPlay` 时同位置 `PlaylistPlay` **28 dp** 白色。

一句话：文字压在 120 dp 的「反射 + 压暗」带上；卡整体不缩放、不位移。

### 2.7 卡片 C：三列歌曲 Pager（私人推荐 / 相似歌曲）

`TripleLaneSlider`（`HomeScreen.kt:624-687`）：

| 量 | 值 |
| --- | --- |
| 页宽 | `(availableSpace + 16 − 16 − 36)` → **下一页露出 36 dp**（`:618-622`） |
| contentPadding | 横向 16 dp |
| pageSpacing | **16 dp** |
| 预取 | `beyondViewportPageCount = 1` |
| 列数 | 手机 1 / 平板 2 / `screenWidthDp >= 900` 为 3（`:636-640`） |
| 列间距 | **12 dp** |

`SongRow`（`:689-756`）：圆角 **6 dp** 裁切、横向 **12 dp**；封面 **48 dp** 正方、圆角 **6 dp** + 同款 0.5 dp 描边（播放中 `PlayingImageView` 动效）；标题 `16.sp` Normal `onSurface` 1 行；艺人 `13.sp` `onSurfaceVariant` 1 行；播放钮 **40 dp** 触控（覆写 `LocalViewConfiguration.minimumTouchTargetSize` 与 `LocalMinimumInteractiveComponentSize`），图标 **16 dp**、播放中 **18 dp**、非播放态 `offset x = 1.dp` 光学居中、tint `#8E8E93`；行间分隔 `0.5.dp` `separator` 左侧让出 `48 + 12 = 60 dp`，行距 **8 dp**（`HomeSongRowSpacing`）。

### 2.8 下拉刷新

`PullToRefreshBox` + `Modifier.pullToRefreshRebound(state, isRefreshing)`（`HomeScreen.kt:219-224`）。回弹用临界阻尼弹簧 `spring(dampingRatio = 1f, stiffness = 4π²/0.4² ≈ 246.7, visibilityThreshold = 0.1f)`，等价「0.4 s 回弹」，只动 `translationY` 并 `clipToBounds()`（`scaffold/PullToRefreshRebound.kt:25-29,77-83`）。

### 2.9 加载骨架 HomeShimmer

`HomeShimmer.kt:40-163`，外层 `ShimmerHost`（`ui/component/shimmer/ShimmerHost.kt:22-43`）+ 自顶向下 `DstIn` 垂直遮罩（越往下越淡）。

| 元素 | 规格 |
| --- | --- |
| 骨架块颜色 | `onSurface α0.12`（`HomeShimmer.kt:37`） |
| 分区 | 间距 24 dp；1 排 3 张推荐卡骨架 + 3 组歌单架（每组 4 张） |
| 推荐卡骨架 | **240×300**，圆角 **12 dp** |
| 歌单卡骨架 | 与真实卡同宽；封面正方 + 8 dp + 两条文字条（宽 **0.8** / **0.5**、高 **14 dp**、间距 **6 dp**、左右 padding **2 dp**） |
| 标题骨架 | **80×20**，padding 横 16 纵 12 |
| 闪动 | `.shimmer()` **未传 theme** → 库默认；仓库里另写的 `ShimmerTheme`（800 ms / LinearEasing / delay 250 ms / 白 α0.25→0.50→0.25）**全仓无人引用**（`ShimmerHost.kt:45-58`，grep `ShimmerTheme` 仅 2 命中且都在本文件） |

---

## 3. 发现页（FindMusicScreen）

### 3.1 骨架

`GlasmioPinnedPage(title = "发现", collapseProgress, backgroundColor, actions = { 头像 })`（`FindMusicScreen.kt:87-97`），内容为 `LazyVerticalGrid`：

| 量 | 值 | 出处 |
| --- | --- | --- |
| 列数 | 固定 **2** | `FindMusicScreen.kt:164` |
| 网格水平间距 | **0 dp**（缝靠每项不对称 padding 造出 12 dp） | `:166` |
| 网格垂直间距 | **16 dp** | `:167` |
| 内容 top padding | 顶栏给的 contentPadding.top（statusBar+62+10） | `:165` |
| 内容 bottom padding | 播放器感知 inset（§1.5） | `:162-165` |
| 大标题 item | 复制一份大标题（largeTitle、`offset y = -10.dp`、padding 横 16 纵 6） | `:170-178` |
| 切分类 | `listState.scrollToItem(0)` | `:85` |

### 3.2 分类 chips（横滑）

`CategorySelector`（`FindMusicScreen.kt:123-149`）：

| 量 | 值 |
| --- | --- |
| 容器 | `LazyRow`，contentPadding 横 **16 dp**，间距 **8 dp** |
| 单 chip | `ContinuousRoundedRectangle(50)`（全圆角），padding 横 **15 dp** 纵 **7 dp** → 高 = 20 + 14 = **34 dp** |
| 文字 | Subheadline **15/20**；选中 SemiBold / 未选 Normal |
| 选中态 | 底 `MaterialTheme.colorScheme.primary`，文字 `#FFFFFF` |
| 未选中态 | 底 `groupedBackground`（浅 #F2F2F7 / 深 #000000），文字 `content` |
| 点击 | 默认水波纹（被圆角裁切）；无缩放、无下划线指示 |

分类清单（`FindMusicVIewModel.kt:21`，首项 `全部` 默认选中）：全部/华语/欧美/日语/韩语/粤语/小语种/流行/摇滚/民谣/电子/舞曲/说唱/轻音乐/爵士/乡村/R&B·Soul/古典/民族/英伦/金属/朋克/蓝调/雷鬼/世界音乐/拉丁/另类·独立/New Age/古风/后摇/Bossa Nova/清晨/夜晚/学习/工作/午休/下午茶/地铁/驾车/运动/旅行/散步/酒吧/怀旧/清新/浪漫/性感/伤感/治愈/放松/孤独/感动/兴奋/快乐/安静/思念/影视原声/ACG/儿童/校园/游戏/70后/80后/90后/网络歌曲/KTV/经典/翻唱/吉他/钢琴/器乐/榜单/00后。

### 3.3 满宽主推卡 FeaturedPlaylistCard

`FindMusicScreen.kt:202-220`，页面第一条 playlist：

| 部位 | 规格 |
| --- | --- |
| 容器 | `fillMaxWidth().aspectRatio(1.12f)`（1:0.893），圆角 **22 dp**，外层水平留白 **16 dp**（`:184`） |
| 压暗 | `verticalGradient(Transparent → Black α0.72)`，`startY = 280f`（**像素**；约卡内 280 px 起压暗） |
| 左上角标 | `music.note` 图标，离角 **18 dp**，尺寸 **38 dp**，纯白 Bold |
| 左下文字块 | padding **18 dp**：小标 Caption **12/16** 白 α0.82（= copywriter，空则退回「发现」）→ 主标 Title2 **22/28** 纯白 2 行省略 → `▶  播放量` Subheadline **15/20** 白 α0.82，上距 **6 dp** |
| 播放量格式 | `≥1e8 → "%.1f亿"；≥1e4 → "%.1f万"；否则原样`（`:245-249`） |
| 点击 | 默认水波纹、圆角内裁切；无缩放 |

### 3.4 网格卡（发现页版 PlaylistCard）

`FindMusicScreen.kt:222-243`：

| 部位 | 规格 |
| --- | --- |
| 整卡 | `fillMaxWidth().clickable`；左右 padding 由调用处给：偶数项 start **16** / end **6**，奇数项 start **6** / end **16** → 中间缝 **12 dp**（`:193-196`） |
| 封面 | `aspectRatio(1f)`，圆角 **16 dp**，Crop |
| 播放量徽标 | 右上离角 **6 dp**；底 `Black α0.42`、圆角 50、padding 横 **7** 纵 **3**；`play.fill` **11 dp** + **3 dp** + Caption1 **12/16** SemiBold 纯白 |
| 封面与标题 | **7 dp** |
| 标题 | Subheadline **15/20**，`content` 色，2 行省略 |

### 3.5 加载 / 错误态

Loading：页面正中 `CircularProgressIndicator`（`FindMusicScreen.kt:100`），无骨架。Error：居中 `Column(padding 24.dp)`，Headline **17/22** 写「加载失败」，下一行 Subheadline **15/20** `secondaryContent` 写错误信息（`:111-118`）。

---

## 4. 顶部搜索框（两套，别混）

### 4.1 底栏上浮的胶囊搜索条 GlasmioSearchToolbar

点底栏搜索按钮后浮起（`MainActivity.kt:1172-1187`），实现 `gla/.../ui/IosToolbars.kt:303-373`：

| 量 | 值 |
| --- | --- |
| 外层行高 | **64 dp**（56 dp 控件居中；宿主另给 `offset y = 4.dp`，`MainActivity.kt:1185-1186`） |
| 输入胶囊 | `height(56.dp)`、`Capsule()` 全圆角、玻璃 `GlassSurfaceStyle.Navigation`、横向 padding **12 dp** |
| 搜索图标 | `magnifyingglass` **21 dp**、`secondaryContent`，与输入区隔 **8 dp** |
| 输入文字 | Body **17/22** `content` 色；光标 `accent` 色 |
| 占位文案 | 同 Body 档、`tertiaryContent` 色；文案 = `search_bar_search` → 中文 **「搜索」**（`res/values-zh/strings.xml:130`；英文 `Search`，`values/strings.xml:131`） |
| 清除钮 | 有输入才出现；触控 **32 dp**，图标 `xmark.circle` **18 dp**、`secondaryContent` |
| 取消钮 | 独立玻璃圆钮 **56 dp**，图标 `xmark` **20 dp**、`content` 色；与胶囊隔 **8 dp** |
| 聚焦态 | 无描边/发光变化；进入即 `requestFocus()`（`IosToolbars.kt:370-372`）；键盘 ImeAction.Search |
| 进出场 | 宿主 `AnimatedVisibility(fadeIn(), fadeOut())`（`MainActivity.kt:1163-1168`）→ **纯淡入淡出** |

### 4.2 页面内可展开搜索框 SearchBar

`ui/component/Search.kt`，用于搜索结果页（`SearchResultScreen.kt:110-134`）：

| 量 | 值 | 出处 |
| --- | --- | --- |
| 输入框高度 | **48 dp** | `Search.kt:326` |
| 圆角 | 高度/2 = **24 dp**；激活时 `24 * (1 − p)` 收到 0（转全屏形状） | `:327`、`:129-131` |
| 上下留白 | **8 dp** | `:330` |
| 左右留白 | **12 dp** | `:331` |
| 图标内缩 | **4 dp**（补 Material 12 与 iOS 16 的差） | `:334` |
| 展开动效 | `tween(300 ms, FastOutSlowInEasing)` | `:113-120,337` |
| 展开后 | 宽高铺满约束，padding 全 lerp 到 0，底部出现 `HorizontalDivider` + 建议列表（`alpha = p`） | `:143-213` |
| 形状 | `GlassSurface(shape = animatedShape)`（玻璃） | `:181-189` |
| 聚焦态 | 只切文字色（unfocused/focused），**无描边发光** | `:243-249` |
| 无障碍 | `contentDescription = 搜索`，激活时 `stateDescription = 有建议` | `:241-284` |

### 4.3 搜索落地页 SearchLandingScreen

`GlasmioPinnedListPage(title = "搜索", horizontalContentPadding = 0.dp, largeTitleHorizontalPadding = 16.dp, verticalArrangement = spacedBy(16.dp), bottomPadding = 0.dp, bottomPaddingValues = 播放器感知)`（`SearchLandingScreen.kt:145-152`）。左右 padding 归零 → **每个区块自己加横向 16 dp**。

| 区块 | 规格 | 出处 |
| --- | --- | --- |
| 搜索历史 | 标题 Title2 **22/28 Bold** + 右侧玻璃小按钮「清空」；列表 `GlasmioGroupedList`（圆角 **26 dp**，底 `elevatedBackground`）+ `GlasmioListRow`（行高 **52 dp**，横向 padding **16 dp**，`clock` 图标 **23 dp** + **12 dp** 间隔，分隔线 1 dp `separator`）；每行尾部删除钮触控 **44 dp**、`offset x = 8.dp`、图标 `xmark` **14 dp**；默认只显示 **5** 条，多于 5 条追加「显示全部」 | `:267-307`、`ui/IosLists.kt:49-131` |
| 「热门推荐」标题 | Title2 **22/28 Bold**，横向 16 dp | `:170-178` |
| 热门推荐横滑 | `LazyRow` contentPadding 16 dp、间距 **14 dp**；卡宽 **172 dp**：封面 `aspectRatio(1f)` 圆角 **14 dp** → 名称 Subheadline **15/20 Medium** 上距 **8 dp**、2 行 → 副标 Caption1 **12/16** `secondaryContent` 1 行 | `:212-223,309-347` |
| 「浏览类别」标题 | 同上，`padding(horizontal 16, vertical 8)` | `:225-233` |
| 类别小卡 | 两列：`Row(padding 16, spacedBy 12)` + `weight(1f)` 平分；单卡 `aspectRatio(1.55f)`、圆角 **14 dp**、`linearGradient(start → end)`；右上图标 **60 dp**、离角 **8 dp**、`rotate(-8f)`、白 α0.22、Bold；左下标题 Headline **17/22 Bold** 纯白、离角 **12 dp**、1 行 | `:234-262,349-381` |
| 末行单数 | 补 `Spacer(Modifier.weight(1f))` | `:260` |

类别卡渐变（20 组，`SearchLandingScreen.kt:108-129`，start → end）：

| 文案 | start | end |
| --- | --- | --- |
| 排行榜 | #5B5CE2 | #9A6BFF |
| 播客 | #DB4B83 | #FF8B6A |
| 华语 | #158CBA | #45D6C6 |
| 欧美 | #1776D2 | #55B4FF |
| 日语 | #E4568E | #FFA4C5 |
| 韩语 | #7E55D9 | #C185FF |
| 粤语 | #008B8B | #43D6B2 |
| 流行 | #FF7B39 | #FFC34D |
| 摇滚 | #B92B27 | #EB5757 |
| 民谣 | #458C4B | #9CCB5B |
| 电子 | #3155C6 | #4AC4FF |
| 说唱 | #46318A | #8F68DC |
| R&B/Soul | #984EAB | #D98EDC |
| 古典 | #8B633B | #D5A86A |
| ACG | #E34B74 | #FFA14A |
| 影视原声 | #40506C | #7D9BC7 |
| 学习 | #2B7A78 | #6BCB9E |
| 工作 | #52616B | #8EA7B5 |
| 放松 | #348F50 | #56B4D3 |
| 夜晚 | #24243E | #5D5D9B |

图标是 SfSymbol（MusicNoteList / RadioWaves / MusicNote / Safari / Sparkles / Waveform / StarFilled / Microphone / Clock），Flutter 侧用 lucide_icons 近似即可，形状不必逐一对齐。

### 4.4 搜索结果页里搜索框的位置

`SearchResultScreen.kt:110-134`：`GlasmioPinnedListPage(verticalArrangement = spacedBy(0.dp))` 的**第一个 item** 才是 `GlasmioSearchBar`（§4.2 那套的封装），`padding(top = 10.dp)`；第二个 item 是类型筛选行，同样 `top = 10.dp`。搜索框随内容滚动，**不是固定顶栏**。

---

## 5. 三个工具件

### 5.1 Modifier.fadingEdge（边缘渐隐）

`ui/component/utils/FadingEdge.kt:11-81`：先 `graphicsLayer(alpha = 0.99f)` 强制离屏层（否则 `DstIn` 遮不住子内容），四边各画一个线性渐变 `Brush`，`blendMode = BlendMode.DstIn`；颜色只有 Transparent 与 Black（`DstIn` 只吃 alpha）；便捷重载 `fadingEdge(horizontal = X)` / `fadingEdge(vertical = X)`。
首页与发现页**都没用它**。若给横滑行加，建议宽度 **16 dp**（= 行 padding），线性（源码无缓动）。

### 5.2 imageWithDynamicFilter(isDark)（封面提亮）

`utils/imageWithDynamicFilter.kt:11-31`：

| 主题 | scale | offset | saturation |
| --- | --- | --- | --- |
| 深色 | 1.3 | +80 | 1.5 |
| 浅色 | 1.5 | +100 | 1.7 |

顺序：`setToScale(scale, scale, scale, 1f)` → RGB 加 offset → `setToSaturation(saturation)`。用途是把偏暗的方封面在大色块上提亮提饱和，避免玻璃取样发灰。

### 5.3 calculateScaleToFit()

`utils/calculateScaleToFit.kt:8-12` 是**空壳**：`imageSize` 硬编码 `1f`，只返回 `1.dp.toPx()`，源码注释自己写着要替换成真实计算。不要照抄。

---

## 6. 颜色表（Glasmio GlassColors）

`defaultGlassColors(isDark, accent)`（`gla/.../core/GlassTokens.kt:143-173`），accent 默认 深 #FF4245 / 浅 #FF3B30：

| 语义 | 浅色 | 深色 |
| --- | --- | --- |
| content | #000000 | #FFFFFF |
| secondaryContent | #000000 α0.58 | #EBEBF5 α0.70（0xB2EBEBF5） |
| tertiaryContent | #3C3C43 α0.30 | #EBEBF5 α0.30 |
| container | #F8F8FA α0.64 | #1C1C1E α0.54 |
| prominentContainer | accent α0.84 | accent α0.76 |
| subtleStroke | #FFFFFF α0.64 | #FFFFFF α0.17（0x2BFFFFFF） |
| groupedBackground | #F2F2F7 | #000000 |
| elevatedBackground | #FFFFFF | #1C1C1E |
| separator | #E6E6E6 | #FFFFFF α0.17 |
| destructive | #FF383C | #FF4245 |

分段控件底：浅 #767680 α0.12 / 深 #FFFFFF α0.12（`:57-58`）。`GlasmioGroupedList` 底 = `elevatedBackground`，圆角 26 dp；sheet 内 alpha 压到 0.55（`SheetGroupedListBackgroundAlpha`，`GlassTokens.kt:139`）。
`BlendMode` 只在两处可见：反射蒙版与边缘渐隐，都是 `DstIn`（`RecommendCard.kt:227`、`FadingEdge.kt:29/42/55/68`）。

---

## 7. 动效总表

| 场景 | 时长/曲线 | 起止值 | 出处 |
| --- | --- | --- | --- |
| 大标题消失 | 滚动驱动，无独立时长 | alpha 1→0、scale 1→0.96、blur 0→6dp | `IosPinnedListPage.kt:150-159` |
| 顶栏小标题出现 | 同上 | alpha 0→1、scale 0.92→1、blur 8dp→0 | `IosToolbars.kt:178-184` |
| 顶栏玻璃显现 | 同上 | `alpha = topBarBlurProgress`（默认 = collapseProgress） | `IosPinnedListPage.kt:241-243` |
| 下拉回弹 | `spring(dampingRatio 1f, stiffness ≈246.7)` ≈ 0.4 s 临界阻尼 | translationY 跟随 → 回 0 | `PullToRefreshRebound.kt:25-29` |
| 搜索框展开 | `tween(300ms, FastOutSlowIn)` | 圆角 24→0、padding 16/8→0、高度 48→约束高 | `Search.kt:113-179` |
| 搜索条进出 | fadeIn/fadeOut 默认 300 ms | alpha 0→1 | `MainActivity.kt:1163-1168` |
| 骨架闪动 | 库默认（无显式 duration） | 扫光 | `ShimmerHost.kt:32` |
| 玻璃按压形变 | 跟手 | `scale = 1 + 4dp/控件高`、位移 `tanh(0.05·offset)` | `GlassSurface.kt:106-124` |
| 卡片点击缩放 | **不存在** | — | `PlaylistCard.kt:72-76` |

底栏节奏（若要对齐）：`NavigationBarAnimationSpec = spring<Dp>(stiffness = Spring.StiffnessMediumLow)`（`Dimensions.kt:62`）。

---

## 8. 分支矩阵：深浅 / 玻璃开关 / 无障碍 / 平板

| 维度 | 行为 |
| --- | --- |
| 深色 | 页面底 #000000；content #FFFFFF；separator #FFFFFF α0.17；封面提亮 1.3× 饱和 1.5× |
| 浅色 | 页面底 #FFFFFF（两页都强制白，不跟 groupedBackground）；content #000000；separator #E6E6E6；封面提亮 1.5× 饱和 1.7× |
| 液态玻璃开 | 顶栏 `drawPlainBackdrop + 折射`；控件带按压形变与高光 |
| 液态玻璃关 / 降低透明度 | `usesBackdrop = false` → 顶栏退化纯色 `background(pageBackground)`、额外 34 dp 玻璃层不叠加、控件不出折射（`GlassTokens.kt:14-24`、`IosPinnedListPage.kt:225-260`） |
| 无障碍字号 | 12 档 Dynamic Type 表；Large 为默认（34/41），AX5 时大标题 **60/70**、正文 53/62（`GlasmioTypography.kt:211-224`）；大标题不换行不裁切 |
| 平板 | `smallestWidth >= 600` → isTablet（`DeviceInfo.kt:30`）。首页影响推荐卡尺寸（表值与手机同，`Dimensions.kt:14-15`）与歌曲 Pager 列数（2 列）；`screenWidthDp >= 900` 时 3 列（`HomeScreen.kt:636-640`）。发现页**无平板分支**，恒 2 列 |
| 触摸热区 | 小图标扩到 40–44 dp：覆写 `LocalViewConfiguration.minimumTouchTargetSize` 与 `LocalMinimumInteractiveComponentSize`（`HomeScreen.kt:696-702,739-742`、`SearchLandingScreen.kt:290-299`） |

---

## 9. Flutter 落地建议

### 9.1 结构映射

| MeiloX | Flutter |
| --- | --- |
| `GlasmioPinnedPage`（固定顶栏 + 列表内大标题 + 跟手收缩） | `CustomScrollView` + `SliverPersistentHeader(pinned: true)`；大标题作为列表第一项（`SliverToBoxAdapter`），用 `ScrollController.offset.clamp(0, 56) / 56` 求 t，再 `Opacity + Transform.scale(alignment: Alignment.centerLeft)` + `ImageFiltered(ui.ImageFilter.blur)`。**必须自绘**：滚动联动的模糊没有现成 widget |
| 顶栏 `progressiveBackdropBlur(10dp, tint 0.78)` | `BackdropFilter(ImageFilter.blur(sigmaX: 10, sigmaY: 10))` + 其上盖 `pageBackground.withValues(alpha: 0.78)`；要「上实下透」得叠 `ShaderMask + LinearGradient`，属自绘 |
| `PullToRefreshBox + pullToRefreshRebound` | Material `RefreshIndicator`，或自写 `NotificationListener<ScrollNotification>` + `SpringSimulation` 驱动 `Transform.translate`；临界阻尼用 `SpringDescription.withDampingRatio(mass: 1, stiffness: 246.7, ratio: 1.0)` |
| `LazyRow + rememberSnapFlingBehavior(SnapPosition.Start)` | `ListView(scrollDirection: Axis.horizontal)` + 自定义按卡吸附的 `ScrollPhysics`（`PageScrollPhysics` 粒度是整页，不够） |
| `HorizontalPager(pageSize = …, pageSpacing 16dp)` | `PageView.builder(controller: PageController(viewportFraction: (W-32-36)/W), padEnds: false)` |
| `ContinuousRoundedRectangle(r)` | `RoundedSuperellipseBorder(borderRadius: …)` 或 `ClipRRect` 近似 |
| 封面 0.5 dp 描边 | `Container(foregroundDecoration: BoxDecoration(border: Border.all(width: 0.5, color: Color(0x598E8E93)), borderRadius: …))` |
| 封面占位 | `Stack`：底色 + `Icon(Icons.music_note, size: 32)`；接 `cached_network_image` 的 `placeholder` / `errorWidget` |
| 每日推荐卡反射 | **必须自绘**：`CustomPainter` 画镜像位图（`canvas.scale(1, -1)`）+ `ColorFilter.matrix` 提饱和 + `ShaderMask` 做 DstIn 渐隐；渐进模糊用多层 `ImageFiltered` 叠 `ClipRect`（每层不同 sigma）逼近 |
| 卡片压暗 scrim | `DecoratedBox(gradient: LinearGradient(colors: [transparent, Color(0x61000000)]))` |
| 搜索框展开 | `AnimatedContainer(300ms, Curves.fastOutSlowIn)` + `AnimatedPadding` + `ClipRRect(animated)`；`Curves.fastOutSlowIn` 就是 FastOutSlowInEasing（0.4,0,0.2,1） |
| 玻璃胶囊搜索条 56 dp | `ClipRRect(28) + BackdropFilter(blur 24) + Container(white α0.14/0.55)`；折射（lens）无现成实现 |
| 骨架闪动 | `AnimatedBuilder + LinearGradient + ShaderMask`；别用无限 `AnimationController` 直接包整棵树 |
| 边缘渐隐 | `ShaderMask(LinearGradient(colors: [transparent, black]).createShader, blendMode: BlendMode.dstIn)` |

### 9.2 必须自绘的清单

1. 每日推荐卡的**反射玻璃**（镜像 + 饱和 + 渐进模糊 + 蒙版）。
2. 顶栏随滚动的**渐进模糊**（上实下透）。
3. 玻璃控件的**液态折射**（lens / 高光 / 按压形变）；先看 `liquid_glass_widgets` 给不给，不给就只做模糊 + 描边 + 高光。
4. 横滑行的**按卡片吸附**（对应自定义 `ScrollPhysics`）。

### 9.3 与当前 `lib/ui/home.dart` 的差值（让 Lead 决定改不改）

现状是「大标题 + 问候副标 + 16:9 Hero + 三排 140 dp 横滑卡」。对着源码，差在这几处，都是数值/结构级：

| 项 | 我们 | MeiloX 源码 | 影响 |
| --- | --- | --- | --- |
| 首屏主卡 | 16:9 满宽，radiusHero 22 | 发现页才是 1.12 满宽；首页首块是 240×300 竖卡横排 | 第一眼差异最大 |
| 板块间距 | gapSection 26 | HomeSectionSpacing 24 | 每屏累计 2 dp × 3~4 排 |
| 板块标题留白 | 标题行自带间距 | 标题 padding 纵 **12 dp**，大标题与首块之间另有 24 dp | 首块位置整体下移 |
| 横滑卡宽 | 140 | 视口算 (W−52)/2−12（360 dp → 142） | 差 2 dp，右缘裁切量不同 |
| 卡片标题 | cardTitle 15 / w600 / 2 行 | 13 / 行高 18 / Medium | 明显偏大偏粗 |
| 卡片副标 | micro 11 | 13/18 Medium（有播放量时 11 Bold + 耳机图标） | 层级关系不同 |
| 封面圆角 | radiusCard 18 | 8（首页方卡）/ 16（发现网格）/ 12（推荐卡）/ 14（搜索卡） | 我们统一 18 偏圆，源码是近方形小圆角 |
| 「更多 ›」 | 有 | **没有** | 多出来的入口会让人以为是 MeiloX 的东西 |
| 问候 | 大标题下的副标 | 「每日推荐」板块的标题 | 版式语义不同 |
| 加载态 | 静态骨架 | 骨架 + 闪动 + 上实下虚遮罩 | 我们静止，属有意取舍 |
| 错误态 | 文案 + 重试按钮 | 空实现（只有 Toast） | 我们更完整，建议保留 |

只想「更像」而不推翻已有工作：把**板块间距 → 24**、**标题 20/22 + 纵向 padding 12**、**卡片标题 → 13/18 Medium**、**首页方卡封面圆角 → 8** 这四项改掉，观感立刻贴近实机；Hero 是否从 16:9 换成 240×300 竖卡，取决于要不要保留「今日主推」这个入口。
