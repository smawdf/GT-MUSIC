# 03b · 音乐库页 / 胶囊 tab / Bento 仪表盘 / 列表行 —— MeiloX 源码规格

> 源码根：`D:/kaifa/apks/meilox_src`（只读）。Kotlin + Jetpack Compose，包根 `com.ljyh.mei`。
> 路径缩写：`app/` = `src/app/src/main/java/com/ljyh/mei/`，`gla/` = `gla/`（Glasmio 玻璃库）。
> 单位：Compose **dp / sp 与 Flutter 逻辑像素 1:1**，不做 density 换算。所有颜色写 0xAARRGGBB。
> 本文档只写「照着能写代码」的数值；每行末尾括号内是出处 `文件:行`。

---

## 0. 先看这个：三个组件是死代码

| 组件 | 定义位置 | 调用点 | 结论 |
| --- | --- | --- | --- |
| `ModernCapsuleTabs` | `app/ui/screen/main/library/component/ModernCapsuleTabs.kt:23` | **0 处** | 旧视觉残留，线上库页用的是 `GlasmioSegmentedControl` |
| `BentoDashboard` | `app/ui/screen/main/library/component/BentoDashboard.kt:46` | **0 处** | 同上，未被任何屏幕引用 |
| `BentoLargeCard` | `app/ui/screen/main/library/component/BentoDashboard.kt:232` | **0 处** | 同上 |

全仓 grep `BentoDashboard(` / `ModernCapsuleTabs(` 只命中定义文件本身。**真正在跑的库页**是：
`LibraryScreen` →（`LibraryStyle.AppleMusic`）`LibraryCategoryList` 分类页 或（`LibraryStyle.Default`/`LibraryCategory` 路由）`LibraryMobileLayout` 内容页。
两个死组件仍然按源码把数值榨出来，第 6、7 节保留，做「可选方案」时可以直接照抄，但**不要以为它们是现状**。
（对照：`GlasmioSegmentedControl` 在 app 内有 **14 处**调用，见 `LibraryMobileLayout.kt:376`、`:462`、`LibraryDownloadsPage.kt:194`、`:203`、`PlaySetting.kt:272/286/294/299`、`SearchResultScreen.kt:187`、`PodcastScreen.kt:136` 等。）

---

## 1. 设计令牌基线（全部数字的唯一来源）

### 1.1 尺寸令牌 `GlassDimensions`
```kotlin
compactCornerRadius = 16.dp
regularCornerRadius = 26.dp     // 分组列表容器、GlasmioCard
sheetCornerRadius   = 38.dp
controlHeight       = 48.dp     // 搜索条、文本按钮默认高
iconButtonSize      = 44.dp     // 所有圆形玻璃按钮
bottomBarHeight     = 64.dp
```
（`gla/glasmio-core/src/main/java/io/github/neoruaa/glasmio/core/GlassTokens.kt:48-55`）

### 1.2 颜色（浅 / 深双套，逐条对齐）
| 令牌 | 浅色 | 深色 | 用在哪 |
| --- | --- | --- | --- |
| `accent` | `0xFFFF3B30` | `0xFFFF4245` | 章节图标 tint、选中态、光标 |
| `content` | `0xFF000000` | `0xFFFFFFFF` | 正文/大标题 |
| `secondaryContent` | `0x94000000`（Black α0.58） | `0xB2EBEBF5`（α0.70） | 副标、metadata、序号 |
| `container` | `0xFFF8F8FA` α0.64 | `0xFF1C1C1E` α0.54 | 玻璃面板底 |
| `prominentContainer` | accent α0.84 | accent α0.76 | 强调胶囊（glasmio 滚动 chips 选中） |
| `subtleStroke` | `0xA3FFFFFF`（White α0.64） | `0x2BFFFFFF`（α0.17） | 玻璃内描边 |
| `groupedBackground` | `0xFFF2F2F7` | `0xFF000000` | **页面底色** |
| `elevatedBackground` | `0xFFFFFFFF` | `0xFF1C1C1E` | **卡片/分组行底色** |
| `separator` | `0xFFE6E6E6` | `0x2BFFFFFF` | 行分隔线（1dp） |
| `tertiaryContent` | `0x4D3C3C43` | `0x4DEBEBF5` | 占位符、chevron |
| `destructive` | `0xFFFF383C` | `0xFFFF4245` | 删除 |
（`gla/glasmio-core/.../GlassTokens.kt:143-173`，默认值同样是 `:116-131`）

**分段控件轨道色**（专有，不属于上表）：
```
深色 → Color.White α0.12 = 0x1FFFFFFF
浅色 → 0x1F767680
```
（`GlassTokens.kt:57-58`，即 iOS 的 `tertiarySystemFill` 系列）

### 1.3 iOS 字号表（Large 档，字号/行高 + 字距）
| 角色 | fontSize / lineHeight | letterSpacing | 映射到的 Material 角色 |
| --- | --- | --- | --- |
| LargeTitle | 34 / 41 | +0.40 | headlineLarge、displayLarge |
| Title1 | 28 / 34 | +0.38 | headlineMedium |
| Title2 | 22 / 28 | −0.26 | headlineSmall、**displaySmall** |
| Title3 | 20 / 25 | −0.45 | titleLarge |
| Headline | 17 / 22 | −0.43 | titleMedium |
| Body | 17 / 22 | −0.43 | bodyLarge、labelLarge |
| Callout | 16 / 21 | −0.31 | bodyLarge |
| Subheadline | 15 / 20 | −0.23 | bodyMedium、titleSmall |
| Footnote | 13 / 18 | −0.08 | bodySmall |
| Caption1 | 12 / 16 | 0 | labelMedium = `IosTypography.caption` |
| Caption2 | 11 / 13 | +0.06 | labelSmall |
（数值表 `gla/glasmio-core/.../GlasmioTypography.kt:211-224` Large 行 = `:215`；
角色映射 `:89-115`；`IosTypography.caption` = labelMedium → 12/16，见 `GlassTokens.kt:110-113`）

字重规则（同一份源码 `GlasmioTypography.kt:182-188`）：Regular=400；LargeTitle/Title1/Title2 的 Emphasized=**700**；其余 Emphasized=**590**；Italic 时 591。
另：`GlasmioPinnedListPage` 的大标题额外强制 `FontWeight.Bold`（`gla/glasmio-scaffold/.../IosPinnedListPage.kt:164`）→ **34/41 + w700**，和项目里 `MeiloSkin.display(34)` 完全同规格。

### 1.4 页面水平边距
`IosPageHorizontalPadding = 16.dp`（`GlassTokens.kt:29`）—— 顶栏按钮与内容左右边缘共用这一条，保证「工具栏圆形按钮左边 = 内容左边」。

---

## 2. 库页结构总览

```kotlin
LibraryScreen                                  // app/ui/screen/main/library/LibraryScreen.kt:65
├─ category == null && style == AppleMusic → LibraryCategoryList()     // :96-99, :202
│    └─ GlasmioPinnedListPage(title="资料库")
│         └─ 每个 LibraryPage 一行 GlasmioListRow(图标 accent, 首行无分隔线)   // :217-228
└─ 否则 → LibraryMobileLayout()                // :118-141
     └─ GlasmioPinnedPage(title, collapseProgress)                       // LibraryMobileLayout.kt:311
          └─ BoxWithConstraints → LazyColumn(16 边距)                     // :334-346
               item 大标题 / item 搜索条 / item 分段控件（非分类页）
               item(s) 内容（Songs | Playlists | Albums+Podcasts | Cloud | History）
```

**LibraryPage 枚举与顺序**（决定分段控件有几格、什么顺序）：
`Songs(音乐) → Playlists(歌单) → Albums(专辑) → Podcasts(播客，需 ContentFeature.Podcasts) → Downloads(下载) → Cloud(云盘) → History(最近播放)`
（`app/ui/navigation/MeloXNavigation.kt:21-33`；`Podcasts` 在 `mergeAlbumPodcasts` 时被过滤掉，见 `LibraryMobileLayout.kt:201`）

**分类页 / 内容页两张皮**：
- 分类页（`LibraryStyle.AppleMusic` 的首屏）：只有 7 行文字 + accent 图标，行高 52dp，无搜索、无分段控件。
- 内容页：大标题 + 搜索 + 分段控件 + 内容，**分段控件位置固定在第 3 个 item**，滚动时不吸顶（跟着 LazyColumn 滚走）。

---

## 3. 顶栏与折叠大标题（GlasmioPinnedPage）

```kotlin
statusBarHeight = WindowInsets.statusBars.top
toolbarHeight   = statusBarHeight + 62.dp          // IosPinnedListPage.kt:212
contentPadding  = PaddingValues(start=16, top=toolbarHeight+10, end=16, bottom=bottomPadding+24)  // :213-218
背景板高度       = toolbarHeight + (usesBackdrop ? 34.dp : 0.dp)                                  // :239
```
- 固定栏是**毛玻璃**：`drawPlainBackdrop + progressiveBackdropBlur(maxRadius = 10.dp, tint = pageBackground, tintIntensity = 0.78f)`（`:249-256`）。
- 收起进度 `collapseProgress`：`firstVisibleItemIndex>0 → 1f`，否则 `offset / 56.dp` 夹到 0..1（`:99-110`，`collapseDistance = 56.dp`）。
- 折叠时中心标题：`alpha = progress`，`scale = 0.92 + 0.08*progress`，`blur(8.dp*(1-progress))`（`IosToolbars.kt:178-184`）。未折叠时完全透明+模糊，展开时清晰——**反过来**用滚动进度驱动。
- 普通样式的标题是 `IosTypography.headline`（17/22）；带副标时降为 `subheadline.copy(SemiBold)` + 副标 `caption` 12/16（`IosToolbars.kt:187-203`）。
- 顶栏行高固定 `54.dp`（`:160`），左右 `16.dp`，两侧动作组与标题间距 `IosTopToolbarActionGap = 8.dp`（`:97`）。
- 库页内容里的**滚动大标题**（不是顶栏那个）：`IosTypography.largeTitle` + `offset(y = -10.dp)` + `padding(vertical = 6.dp)`（`LibraryMobileLayout.kt:347-357`）；`GlasmioPinnedListPage` 版本还带 `alpha=1-progress`、`scale=1-0.04*progress`、`blur(6.dp*progress)`、`transformOrigin=(0, 0.5)`（`IosPinnedListPage.kt:150-158`）。
- 右上动作：`GlasmioIconButton` = **44×44 圆形玻璃**（`GlassButtons.kt:194` + `GlassTokens.kt:53`），导航风格；库页里是「头像」按钮（`GlobalProfileAvatarButton`）。

**Flutter 注意**：`tintIntensity=0.78` 意味着顶栏玻璃不是纯透明，而是 78% 用页面底色再叠加 10dp 渐进模糊；Flutter 侧对应 `BackdropFilter(ImageFilter.blur(sigmaX/Y ≈ 10))` + 一个 78% 不透明的页面底色 `Container`，并且需要一个竖直 alpha 渐变遮罩模拟「渐进」（顶部不透明 → 底边全透），否则会出现硬边。

---

## 4. 搜索条（GlasmioSearchBar）

| 属性 | 值 | 出处 |
| --- | --- | --- |
| 高度 | `controlHeight = 48.dp` | `GlassSearchBar.kt:72`、`GlassTokens.kt:52` |
| 形状 | `Capsule()`（全圆角） | `:107`、`:115` |
| 静止底色 | `segmentedControlBackground`（深 `0x1FFFFFFF` / 浅 `0x1F767680`） | `:107` |
| 激活态 | 叠加 `GlassSurface(style=Navigation)`，alpha=`transitionProgress` | `:109-118` |
| 内边距 | start 11dp / end 10dp | `:122` |
| 放大镜 | size 22dp，装在 26dp 宽槽，`tint = content`，Medium 字重 | `:125-132` |
| 图标→文字间隙 | 4dp | `:133` |
| 文字 | `IosTypography.body` = **17/22**，Medium，placeholder `tertiaryContent` | `:146-161` |
| 光标 | `colors.accent` | `:150` |
| 关闭按钮 | 48×48 玻璃圆钮，图标 `xmark` 20dp，出现时前面 12dp 间隙，`expandHorizontally(expandFrom=End)` | `:186-202`、`:188` |
| 过渡 | `tween(300, FastOutSlowInEasing)`（`GlassSearchTransitionMillis = 300`） | `:52`、`:82` |

搜索条是库页 LazyColumn 的第 2 个 item，宽度撑满、底部留 `pageSpacing`（Cloud/History 页 12dp，其它 0dp —— `LibraryMobileLayout.kt:265`、`:371`）。

---

## 5. 胶囊 tab（GlasmioSegmentedControl）—— 库页真正的分段控件

```kotlin
GlasmioSegmentedControl(items, selected, onSelected, positionAnimation)   // GlassControls.kt:533
```

### 5.1 几何（全部硬值）
| 属性 | 值 | 出处 |
| --- | --- | --- |
| 整体高 | `32.dp` | `GlassControls.kt:561` |
| 圆角 | `Capsule()` | `:703` |
| 轨道底色 | `segmentedControlBackground`；`reduceTransparency` 时 `compositeOver(elevatedBackground)` | `:553-555` |
| 内边距 | 2dp（`trackPaddingPx`，且 Row 也有 `.padding(2.dp)`） | `:569`、`:718` |
| 每格宽 | `(maxWidth - 4.dp) / items.size` | `:564-567` |
| 指示胶囊高 | `SegmentedIndicatorHeight = 28.dp` | `NavigationIndicatorGeometry.kt:12` |
| 指示胶囊位置 | `x = 2dp + value*tabWidth`，`y = 2dp` | `:756-757` |
| 按下放大 | `SegmentedIndicatorPressedScale = 39f/28f ≈ 1.393` | `NavigationIndicatorGeometry.kt:16` |
| 按下水平扩张 | `SegmentedIndicatorHorizontalExpansion = 16.dp` | `:15` |
| 指示胶囊驻留填充 | 浅：`Color.White`；深：`0xFF636366`，alpha = `1 - pressProgress` | `GlassControls.kt:680` |
| 按下高光 | `Color.White α0.10 * pressProgress` | `:681` |
| 折射 | `lens(5.dp*press, 7.dp*press, chromaticAberration=true)` | `:663-666`、`NavigationIndicatorGeometry.kt:13-14` |
| 阴影（按下） | `Shadow(alpha = 0.72*press)`；`InnerShadow(radius=6.dp*press, alpha=0.72*press)` | `:670-676` |

**为什么指示胶囊是「等格宽」**：`tabWidthPx = contentWidthPx / items.size`（`:567`）——所有格子等分，文字居中；**不是** iOS 17 那种按文案自适应宽度的胶囊。播放设置里 4 格时每格就很窄，所以标签用 caption 12/16。

### 5.2 文字
`style = IosTypography.caption` → **12 / 16**，`letterSpacing 0`；
选中 `FontWeight.SemiBold`，未选中 `FontWeight.Medium`；颜色恒为 `colors.content`（深色下白字浮在 0xFF636366 胶囊上，浅色下黑字浮在白胶囊上）。
（`GlassControls.kt:571-583`、`:816-822`）

### 5.3 动画（弹簧，不是贝塞尔）
```
value   : spring(dampingRatio = 1.0, stiffness = 1000, visibilityThreshold = 0.001)   // DampedDragAnimation.kt:41-42
velocity: spring(0.5, 300, threshold*10)                                              // :43-44
press   : spring(1.0, 1000, 0.001)                                                     // :45-46
scaleX  : spring(0.6, 250, 0.001)                                                      // :47-48
scaleY  : spring(0.7, 250, 0.001)                                                      // :49-50
```
交互三态：① 点击格子 → `animateToValue`（先 press 再走 value 弹簧，`:142-154`）；② 横向拖拽 → `value += dx / tabWidth`，松手后 `round` 到最近格并回调 `onSelected`（`:598-613`）；③ 取消 → 弹回原格（`:604-607`）。

### 5.4 降级分支
- `reduceTransparency = true`（无障碍「降低透明度」）：不做折射/模糊，直接在 `drawBehind` 画一个 28dp 高的圆角实心条，圆角 = `pillHeight/2 = 14`（`:706-715`）。
- `liquidGlassEnabled = false` 但未降透明度：仍有 backdrop 采样与标签重绘，只是无 lens（`usesRefraction = liquidGlassEnabled && !reduceTransparency`，`GlassTokens.kt:19-21`）。

### 5.5 切页联动
`tabPosition = Animatable(pages.indexOf(selectedPage).toFloat(), 0.001f)`，由库页持有并作为 `positionAnimation` 传入（`LibraryMobileLayout.kt:203-205`）。这样**分段控件先动、列表后换**，两处视觉不会各跳一次。

---

## 6. 【死代码对照】ModernCapsuleTabs

```
容器: LazyRow, contentPadding horizontal = 8.dp, Arrangement.SpaceEvenly, 垂直居中   (ModernCapsuleTabs.kt:28-33)
单格: Surface(shape = CircleShape, height = 40.dp, onClick)                        (:46-52)
内边距: horizontal 20.dp                                                            (:54)
选中: container = colorScheme.primary, content = onPrimary, 字重 Bold                (:39-43)
未选: container = Color.Transparent, content = onSurface, 字重 Normal                (:39-43)
文字: MaterialTheme.typography.labelLarge（此处被 Glasmio 重映射为 Body 17/22）
```
注意它的 `SpaceEvenly` + 未选中全透明 —— 视觉上是「一行大字，选中项变成实心胶囊」，而不是 iOS 轨道样式。移植到 Flutter 时如果要做这个变体：`height 40`、`borderRadius 20`、`padding h20`、字号 17/22。

---

## 7. 【死代码对照】Bento 仪表盘

### 7.1 栅格划分（一行两列，左大右小）
```
Row(height = 190.dp, padding horizontal = 24.dp, gap = 16.dp)          // BentoDashboard.kt:53-61
├─ 左：Card(weight = 1.5f, fillMaxHeight)                             // :64-65  → 宽占 3/5
└─ 右：Column(weight = 1f, gap = 12.dp)                                // :143-147 → 宽占 2/5
     ├─ 上：本地音乐 Card(weight = 1f)                                 // :150-151
     └─ 下：Row(weight = 1f, gap = 12.dp)                              // :159-161
          ├─ 云盘 Card(weight = 1f, hideLabel = true)                  // :163-170
          └─ 下载 Card(weight = 1f, hideLabel = true)                  // :171-178
```
数值：外距 24、列间 16、右列行间 12、右下两个小卡间 12；整块高 **190dp**。
子卡高度实际 = `(190 - 12)/2 = 89`。

### 7.2 大卡（最近播放）
```
形状      ContinuousRoundedRectangle(28.dp)                            // :68
底色      surfaceVariant α0.5                                          // :70-74
封面      fillMaxSize + ContentScale.Crop + alpha 0.8                   // :79-86
渐变      竖直, colors = [Transparent, Black α0.8], startY = 100f       // :92-99
左下内容  padding 20.dp: 图标 History 28dp(白) → gap 8 → 「最近播放」titleMedium/White α0.8
          → 「继续聆听」headlineSmall/White/Bold                        // :104-127
右上装饰  PlayCircle 40dp, White α0.6, padding 16.dp                     // :130-138
```
`headlineSmall` 在该工程被重映射为 **Title2 = 22/28**（`GlasmioTypography.kt:104`），`titleMedium` → Headline 17/22。

### 7.3 小卡
```
形状      ContinuousRoundedRectangle(20.dp)                            // :198
图标      hideLabel ? 32.dp : 28.dp                                     // :212
标签      labelMedium（→ Caption1 12/16），padding top 4.dp              // :216-222
内容居中: Column(horizontalAlignment=Center, verticalArrangement=Center)
配色      本地=secondaryContainer α0.8 / 云盘=tertiaryContainer α0.8 / 下载=primaryContainer α0.8  // :154,167,175
图标&文字 tint = onSecondaryContainer（三张卡都用它，源码里就是错的，别照抄）  // :213,220
```

---

## 8. 库页内容区排版骨架（现役）

```kotlin
LazyColumn(
  contentPadding = PaddingValues(start=16, top=(statusBar+62)+10, end=16, bottom=insets.bar+24),  // LibraryMobileLayout.kt:339-344
  verticalArrangement = if (usesGroupedLazyRows) spacedBy(0) else spacedBy(12.dp),                // :345
  state = listState                                                                               // 折叠进度用同一个 state
)
```
- `usesGroupedLazyRows` = 仅 `Cloud` / `History`（它们逐行自绘分组形状）；其余页面 item 间距 **12dp**。
- 专辑列数：`albumColumns = (maxWidth / 180.dp).toInt().coerceAtLeast(2)`（`LibraryMobileLayout.kt:335`）——**列数由栅格宽度反推，下限 2**，没有上限。
- 专辑/播客行：`Row(gap = 16.dp)` + 每个 `Modifier.weight(1f)` + 不足列时补 `Spacer(weight(1f))`（`:532-543`）。所以卡宽 = `(可用宽 - 16*(n-1)) / n`。

---

## 9. 列表行规格（4 套，全部要落地）

### 9.1 专辑/播客栅格卡（LibraryGridItem）—— 竖卡
| 属性 | 值 | 出处 |
| --- | --- | --- |
| 封面 | `aspectRatio(1f)`，圆角 `ContinuousRoundedRectangle(10.dp)`，elevation 0 | `LibraryGridItem.kt:35-37` |
| 封面→标题 | 12.dp | `:47` |
| 标题 | `IosTypography.body` = 17/22，`content`，单行省略 | `:49-55` |
| 副标 | `IosTypography.caption` = 12/16，`secondaryContent`，单行省略 | `:56-62` |
| 副标行高 | 12/16，无额外 gap（紧贴标题） | `:56` |

### 9.2 歌曲/歌单媒体行（LibraryMediaRow，库页内联实现）
| 属性 | 值 | 出处 |
| --- | --- | --- |
| 行内边距 | `padding(vertical = 6.dp)`，水平由父级 16dp 给 | `LibraryMobileLayout.kt:705` |
| 封面 | **54×54**，圆角 `ContinuousRoundedRectangle(9.dp)`，Crop | `:711` |
| 封面→文字 | 12.dp | `:714` |
| 标题 | `IosTypography.body` 17/22，`content`，1 行 | `:716-722` |
| 副标 | `IosTypography.caption` 12/16，`secondaryContent`，1 行 | `:723-729` |
| 右侧「更多」 | 命中区 **44×44**，圆角 `ContinuousRoundedRectangle(22.dp)`，图标 `ellipsis` **18dp**，无涟漪（interactionSource=null, indication=null） | `:666-680` |
| 无 trailing 时 | `chevron.forward` **12dp**，tint = `separator` | `:735` |
| 行高 | 6+54+6 = **66dp** | 推导 |

### 9.3 iOS 分组行（GlasmioListRow）—— 设置/分类/云盘/历史共用
| 属性 | 值 | 出处 |
| --- | --- | --- |
| 行高 | 无副标 **52dp**；有副标 **68dp** | `IosLists.kt:119` |
| 左右内边距 | 16.dp | `:121` |
| leading 槽 | 内容 + 8dp 间隙 | `:124-127` |
| systemName 图标 | **23dp**，tint = `accent`，其后 12dp | `:128-131` |
| 标题 | `IosTypography.body` 17/22，1 行省略 | `:141-149` |
| 副标 | `IosTypography.subheadline` 15/20，`secondaryContent` | `:150-158` |
| 右侧 detail | `body` 17/22，`secondaryContent`；与 trailing 间距 16dp | `:160-166` |
| 披露箭头 | 槽 8×22 居中放 `chevron.forward` **17dp**，tint `tertiaryContent`（仅当可点且无 trailing） | `:173-177` |
| 顶部分隔线 | **1dp**，只在内容区画（从 leading 之后开始，不是全宽）——`drawBehind drawLine(separator, 0,0 → width,0, 1.dp)` 画在**内容 Row** 上 | `:133-137` |
| 禁用 | 整行 alpha 0.4 | `:125`、`:137` |

### 9.4 云盘 / 历史行（走分组惰性行 `groupedLazyItems`）
| 属性 | 值 | 出处 |
| --- | --- | --- |
| 封面 | 44×44，圆角 `ContinuousRoundedRectangle(10.dp)` | `LibraryMobileLayout.kt:831`、`:906` |
| 其余 | 同 GlasmioListRow（52dp 行高、16 内距、1dp 分隔线 `showTopSeparator = index > 0`） | `:823-834` |
| 行间 | `spacedBy(0)`，靠分隔线分隔 | `:345` |
| detail 列 | 历史用相对时间串（`DateUtils.getRelativeTimeSpanString`） | `:900` |

### 9.5 通用音乐行（TrackItem，搜索结果/详情用，供参考）
```
行内边距: horizontal 16, vertical 8                          (TrackItem.kt:71)
播放中底色: surfaceVariant α0.3                                (:68)
封面: 手机 48dp / 平板 40dp，圆角 ContinuousRoundedRectangle(CommonImageRadius=8.dp)  (:103-104)
封面→文字: 16dp                                                (:108)
标题: titleMedium(→Headline 17/22)，播放中 Bold+primary，否则 Medium+onSurface，手机 16sp / 平板 15sp  (:111-120)
副标: bodySmall(→Footnote 13/18)，onSurfaceVariant             (:122-128)
更多按钮: 44×44 命中区，图标 18dp                                (:157-176)
平板额外三列: 序号宽 36dp、专辑列 weight 3f、时长列宽 60dp 右对齐  (:83-153)
```

### 9.6 本地库三件套
```
专辑横滑卡: 封面 120×120 圆角 10dp；卡→标题 6dp；标题 labelMedium（12/16）宽 120；副标 labelSmall（11/13）宽 120
            行间距 LazyRow gap 12，contentPadding horizontal 16      (LocalAlbumRow.kt:35-37,49,62-66)
艺人横滑卡: 头像 72dp CircleShape；卡→文字 6dp；标题 labelMedium；副标 labelSmall（11/13）
            LazyRow gap 12，contentPadding horizontal 16              (LocalArtistRow.kt:36-37,59,73-76)
文件夹行:   外距 horizontal 16 / vertical 4；圆角 10dp；底色 surfaceVariant α0.5；
            内边距 12；封面拼图 44dp；gap 12；标题 bodyMedium(15/20)；路径 bodySmall(13/18)；
            右侧「N 首」labelSmall(11/13)                              (LocalFolderList.kt:55-77)
章节头:     horizontal 16, top 20 / bottom 8；标题 titleMedium+Bold；副标 labelSmall  (LocalFolderList.kt:30-42)
```
（`CommonImageRadius = 8.dp`、`AlbumThumbnailSize/ArtistThumbnailSize/PlaylistThumbnailSize/TrackThumbnailSize = 56.dp` 见 `app/constants/Dimensions.kt:54-58`；本地页实际用 44/48/54/56/72/120，说明这些常量不是唯一来源，**以组件内字面量为准**。）

---

## 10. 库页顶部分类与「新建」入口

- **分类入口**：`LibraryCategoryList` 只有一个 `GlasmioPinnedListPage`，参数是
  `horizontalContentPadding = 6.dp`、`largeTitleHorizontalPadding = 14.dp`、`verticalArrangement = spacedBy(0.dp)`、
  `backgroundColor = isDark ? groupedBackground : Color.White`（`LibraryScreen.kt:207-216`）。
  → **浅色下分类页用的是纯白 `0xFFFFFFFF`，不是 `0xFFF2F2F7`**；深色用 `#000000`。这份偏白是有意的（分类页是纯文字列表，白底更「设置」）。
- 每行 = `GlasmioListRow(title=分类名, leading=SfIcon(page.symbol, tint=accent), showTopSeparator = index > 0)`（`:217-228`）。
- 未登录时的 `EmptyLoginState`（`:154-198`）：`GlasmioGroupedList` 里一行「下载」；下面 `fillParentMaxSize` 居中的 `GlasmioCard`，
  内边距 `horizontal 28 / vertical 24`，图标 `person.crop.circle` **42dp**，标题 `padding top 12`，整卡外距 24dp。
- **「新建」入口**：本源码库**没有**「新建歌单」按钮。歌单创建走底栏 FAB / 账号页（不在库页）。库页只有：
  收藏/自建筛选（`LibraryPlaylistFilter.All|Created|Subscribed` 三段，同一个 GlasmioSegmentedControl，`LibraryMobileLayout.kt:462-472`）、
  听歌排行入口行（`account_listening_rank`，`:474-484`）、扫描本地库行（`LibraryDownloadsPage.kt:210-223`）。
  → Flutter 侧若要「新建歌单」，属新增功能，不是复刻。

---

## 11. 歌单详情页（PlaylistScreen → CommonSongListScreen + PlaylistHeader）

### 11.1 页面骨架
```
GlasmioPinnedListPage(
  title = 歌单名（搜索激活或搜索进度>0.05 时置空）, subtitle = 创建者, showsLargeTitle = false,
  backgroundColor = 封面提取色, backgroundBrush = 竖直渐变,
  horizontalContentPadding = 24.dp（有封面背景时）/ 16.dp,
  verticalArrangement = spacedBy(0.dp),
  bottomPadding = selectionMode ? 84.dp : 常规
)                                                       // CommonSongListScreen.kt:198-210
  item "playlist-hero" → PlaylistHeader(detailAction = true)   // :323-352
  playlistTrackItems → DetailTrackRow 列表                    // :353-370
```
`DetailPageHorizontalPadding = 24.dp`（`app/constants/Dimensions.kt:41`）——**详情页边距比库页宽 8dp**。

### 11.2 头图（PlaylistCover）
| 属性 | 值 | 出处 |
| --- | --- | --- |
| 宽度 | `fillMaxWidth(0.68f)`，`widthIn(max = 300.dp)` | `PlaylistHeader.kt:308-309` |
| 比例 | `aspectRatio(1f)` 正方形 | `:310` |
| 圆角 | `ContinuousRoundedRectangle(14.dp)` | `:305` |
| 阴影 | `dropShadow(radius = 18.dp, color = Black α0.16, offset = 0,0)` | `:311-318` |
| 头图→标题 | 22.dp | `:114` |
| 标题 | `IosTypography.title2` = **22/28**，居中，最多 2 行，左右 20dp | `:107-116` |
| 创建者 | 复用 title2 的字号/行高（15/20）+ Regular，紧跟标题 7dp | `:117-130` |
| metadata | `subheadline`(15/20) + Medium，`secondaryContent`，距上 7dp | `:132-139` |
| 按钮行 | 距上 18dp，元素间 14dp | `:141-145` |
| 区块外边距 | `padding(horizontal = 4dp, vertical = 16dp)`（detailAction 时水平 0） | `:98` |

### 11.3 头图上的三个按钮（详情态 `detailAction = true`）
```
① FlatDetailIconButton: 44×44，Capsule，底色 content α0.12，图标 23dp Medium；禁用 alpha 0.38
   并强制 graphicsLayer(blendMode = Luminosity, compositingStrategy = Offscreen)      // PlaylistHeader.kt:268-296
② 播放键: 148×44，Capsule，底色 = colors.content（纯黑/纯白），内部 Row 用
   blendMode = DstOut + Offscreen 把「▶ 播放」文字「挖空」成底色，
   图标 play.fill 16dp 白 / 文字 headline(17/22) 白 / 间隙 6dp；禁用 alpha 0.38    // :153-185
③ 收藏键: 同 ①，图标 plus / checkmark 23dp                                   // :186-192
```
**DstOut 挖空必须自绘**：Flutter 侧用 `Stack(BlendMode.dstOut)` 不生效（Flutter 无逐层 blend 的 DstOut 合成语义），
正确做法是 `ClipPath`/自定义 `CustomPainter`：先画实心胶囊，再用 `saveLayer + BlendMode.clear` 擦掉文字区域，或直接把文字画成页面底色（视觉等价，推荐后者）。

### 11.4 封面取色与渐变蒙层（关键，别漏）
```kotlin
detailBackgroundColor(seed, isDark):
  HSL 保留色相；饱和度上限 = isDark ? 0.60 : 0.90（原饱和 <0.01 时取 0）
  tone = isDark ? 22.0 : 85.0            // CIELAB L*
  二分 16 次求解 HSL 明度，使 luminance ≈ ((tone+16)/116)^3
  chroma 上限 = isDark ? 28.0 : 30.0（HCT chroma，超了再二分 10 次降饱和）
  // ColorExtractionUtils.kt:79-128
detailBackgroundEndColor(bg): 线性 sRGB 各通道 ×0.95，alpha 不变       // :131-140
```
```kotlin
brush = Brush.verticalGradient([pageBackground, pageBackgroundEnd])    // PlaylistBackground.kt:101-103
动画: 两个 Animatable 从 groupedBackground 起步，tween(600) 各自跑到目标色  // :88-93
护栏: |luminance(end) - luminance(start)| <= luminance(start)*0.1 → end = start（近黑时一步 8bit 就超 10%，必须夹住）  // :96-100
```
- 关闭多彩背景（`LocalColorfulPageBackgrounds = false`）时：`color = endColor = groupedBackground`，即平面底色（`:48-56`）。
- 页面把 `SheetGroupedListBackgroundAlpha = 0.55f` 注入 `LocalGroupedListBackgroundAlpha`（`CommonSongListScreen.kt:168-170`、`GlassTokens.kt:139`）——**详情页所有分组行的底是 55% 半透明**，让封面渐变透上来；其它页面是 100%。
- 顶栏毛玻璃采样的是「渐变 brush 画出来的矩形」而不是真实内容（`rememberCanvasBackdrop { drawRect(brush) }`，`CommonSongListScreen.kt:164-167`），避免头图滚走时玻璃闪烁。
- `PlaylistBackground`（旧路径）另有一套：封面 `blur(50.dp)` + `alpha 0.6` + 竖直渐变 `[surface α0.3, surface α0.95, surface]`（`PlaylistBackground.kt:110-134`）——**两套都在，实际走的是前者**。

### 11.5 曲目行（DetailTrackRow）
| 属性 | 值 | 出处 |
| --- | --- | --- |
| 最小行高 | 有封面 **64dp** / 无封面（纯序号）**52dp**；+ `padding(vertical = 8.dp)` | `DetailTrackRow.kt:91,96` |
| 封面 | **48×48**，圆角 `ContinuousRoundedRectangle(8.dp)` | `:58`、`:113-115` |
| 序号列 | 宽 = `max(测量"999"@17sp 宽, 18.dp)`，数字 17/22，`secondaryContent`，居中 | `:61,77-78,144-152,235-243` |
| 播放中指示 | 5 根音量柱，区 18×12，柱宽 2 / 间隙 2；暂停时 5 个 2×2 圆点、间隙 2 | `:125-141` |
| 列间隙 | 12dp（序号/封面 → 文字） | `:107,156` |
| 标题 | 17 / 22，Regular，`content`；有封面 1 行、无封面 2 行 | `:161-171` |
| 副标 | 13 / 18（`bodyMedium` 覆写），`secondaryContent`，仅当有封面 | `:172-180` |
| 更多 | 44dp 圆（`CircleShape`），图标 **16dp**，槽宽 44，`offset(x = (44-16)/2 = 14)` | `:59-60,185-198` |
| 分隔线 | `HorizontalDivider(thickness = 0.5.dp, color = content α0.16)`，左缩进 = `(有封面?48:序号列宽) + 12 + (选择模式?36:0)` | `:216-232` |
| 收藏星 | `FavoriteTrackStar` 尺寸 12dp，`offset(x = -(24+12)/2 = -18)` 贴左边缘悬空 | `:62,79-87` |
| 混色 | 所有文字/图标套 `graphicsLayer(blendMode = Luminosity, compositingStrategy = Offscreen)`，让文字保持封面底色的色相 | `:247-250` |
| 空列表 | 垂直 `padding 52dp` 居中：图标 38dp `tertiaryContent` → gap 10 → `subheadline` 文案 → gap 6 → `caption` 说明 | `LibraryMobileLayout.kt:938-959` |

“Luminosity 混色”在 Flutter 里对应 `ColorFilter`/`BlendMode.luminosity` 的 `Paint` 混色（`Canvas.saveLayer` + `Paint()..blendMode = BlendMode.luminosity`），或用 `ShaderMask(blendMode: BlendMode.luminosity)`。这是详情页「文字跟着封面染同色」的根因，不做的话白底封面会显得脏。

---

## 12. 浅色 / 深色 / 无障碍 / 平板 —— 差异清单

| 维度 | 差异 | 出处 |
| --- | --- | --- |
| 分段控件指示胶囊 | 浅 `#FFFFFF` / 深 `#636366`；轨道 浅 `0x1F767680` / 深 `0x1FFFFFFF` | `GlassControls.kt:680`、`GlassTokens.kt:57` |
| 分组行底 | 浅 `#FFFFFF` / 深 `#1C1C1E`，再乘 `LocalGroupedListBackgroundAlpha`（详情页 0.55） | `GlassTokens.kt:168`、`GlassTokens.kt:139` |
| 分类页底色 | 浅 `#FFFFFF`（不是 groupedBackground）/ 深 `#000000` | `LibraryScreen.kt:213` |
| 详情页底色 | 由封面 HSL→Lab 提取（深 tone22 / 浅 tone85） | `ColorExtractionUtils.kt:87` |
| 降低透明度 | 顶栏与指示胶囊改纯色不采样；指示胶囊 28dp 实心圆角条 | `IosPinnedListPage.kt:243-260`、`GlassControls.kt:706-715` |
| 关闭液态玻璃 | 仍有 backdrop，只是无 lens 折射 | `GlassTokens.kt:19-23` |
| 封面开关 | `PlaylistCoverStyle = Cover / FirstSongImage / Combination`（组合封面需 ≥5 张，否则回落单图） | `PlaylistHeader.kt:321-351` |
| 平板 | 库页专辑列数自动 ≥2（`maxWidth/180`）；曲目行才切平板布局（序号 36dp + 专辑列 weight3 + 时长 60dp），**库页不分平板/手机两套** | `LibraryMobileLayout.kt:335`、`TrackItem.kt:83-153` |
| 动态字体 | 12 档（xSmall→AX5）× 11 角色全表；`dynamicTypeSize = null` 时跟系统 fontScale | `GlasmioTypography.kt:211-224` |
| 语言 | 所有文案走 `R.string.*`，分段控件标签 = `LibraryPage.titleRes` | `MeloXNavigation.kt:26-32` |

---

## 13. Flutter 落地建议（逐条给类）

1. **页面骨架**：`CustomScrollView` + `SliverToBoxAdapter`（大标题/搜索/胶囊 tab）。
   固定顶栏用 `SliverPersistentHeader(pinned: true)`，`minExtent = 62 + paddingTop`，`maxExtent` 相同（MeiloX 顶栏高度不随折叠变化，只是内容 alpha/scale/blur 变）。折叠进度自己算：
   `progress = (offset / 56.0).clamp(0,1)`（不用 SliverAppBar 的固有行为，它做不到 blur+scale 组合）。
2. **胶囊 tab**：`Container(height: 32, decoration: ShapeDecoration(color: track, shape: StadiumBorder()))` + 内部 `Row` 等分 + `AnimatedAlign/Transform.translate` 推 28dp 高的 `StadiumBorder` 指示器。
   切换动画用 `SpringSimulation(SpringDescription(mass: 1, stiffness: 1000, damping: 1.0 * 2 * sqrt(1000)))` —— Compose 的 `spring(dampingRatio, stiffness)` 与 `SpringDescription` 的换算：`damping = dampingRatio * 2 * sqrt(stiffness * mass)`，即 value 弹簧 = `stiffness 1000, damping 63.2`；按下缩放 = `stiffness 250, damping = 0.6*2*sqrt(250)=18.97`（X）/ `0.7*…=22.1`（Y）。
   手势：`GestureDetector(onHorizontalDragUpdate: dx / tabWidth)`，`onHorizontalDragEnd` 四舍五入切页。
3. **按压折射**：Flutter 无 lens，用 `BackdropFilter` + `ClipOval`/圆角 + 内部 `ImageFilter.matrix` 做近似，或用 `liquid_glass_widgets` 现成组件（项目已依赖）。指示器按下 39/28 缩放 + 16dp 水平扩张可以直接 `AnimatedScale` + width 插值。
4. **毛玻璃顶栏**：`ClipRect + BackdropFilter(ImageFilter.blur(sigmaX: 10, sigmaY: 10))` + 78% 不透明的页面底色 `Container` + `ShaderMask` 竖直渐变做「渐进模糊」（顶部 alpha 1 → 底部 alpha 0）。
5. **行**：统一 `SizedBox(height: 52/68)` + `Padding(horizontal: 16)`；分隔线用 `CustomPaint` 只画内容区（不要 `Divider()` 全宽），1dp；`InkWell` 要关掉 splash（`splashFactory: NoSplash.splashFactory`）改用 `AnimatedOpacity(0.4)` 表示禁用。
6. **封面圆角**：MeiloX 用到 8 / 9 / 10 / 14 / 26 / 28 六档。项目已有 `MeiloSkin.radiusCard(18)` 等，**映射建议**：8→icon 内角，10→栅格封面，14→头图，26→分组容器，28→bento 大卡。缺的那档（9dp）用 10dp 即可，肉眼无差。
7. **头图渐变**：`Container(decoration: BoxDecoration(gradient: LinearGradient(begin: topCenter, end: bottomCenter, colors: [start, end])))`；取色用 `palette_generator`（项目未依赖，改用 `compute` + 自实现 HSL→Lab 二分，或干脆用封面主色 + `HSLColor` 限饱和）。**别新增依赖**——现有 `cached_network_image` 不带取色，建议只对「深色用 tone 22、浅色 tone 85」做 `HSLColor.fromColor(seed).withSaturation(min(s, .6)).withLightness(.22/.85)` 近似，视觉足够。
8. **Luminosity 混色文字**：`ShaderMask(blendMode: BlendMode.luminosity)` 或 `Stack` + `ColorFiltered`；只在详情页头图区用，库页不要用（大面积 offscreen 会掉帧）。
9. **DstOut 挖空播放键**：改用「实心胶囊 + 文字画成页面底色」，或 `CustomPainter` 里 `canvas.saveLayer` + `BlendMode.clear` 擦除。
10. **栅格列数**：`LayoutBuilder → n = max(2, (maxWidth / 180).floor())`，用 `SliverGrid` 会失去「不足一行补 Spacer」的行语义，建议 `SliverList` + `Row` 手排（和源码一致，且能保证卡片等宽）。
11. **禁止照抄**：`BentoDashboard` 的小卡 tint 用错（`onSecondaryContainer` 给三张不同容器色的卡）；`ModernCapsuleTabs` 无调用点；`PlaylistBackground` 旧路径未被使用。这三处要么修要么不用。
12. **玻璃铁律对照**：本页只有两处允许玻璃 —— 顶部固定栏（导航玻璃）与搜索条激活态。**列表行、栅格、头图一律不透明**，这与项目 `docs/ui-design.md` 的「大面积内容区必须不透明」一致；MeiloX 源码里行底就是 `elevatedBackground` 纯色（详情页 55% alpha 是因为底下整页是封面渐变，不是玻璃）。
