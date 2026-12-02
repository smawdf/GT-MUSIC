# 玻璃 UI 拆解与两页改造方案（对标 MeiloX / iOS 27）

> **现状提示（2026-10-27）**：这份是早期的分析与改造计划，已被后续「照 MeiloX 源码逐项移植」
> 取代 —— 落地结果看 [meilox-skin.md](meilox-skin.md)、逐屏的 Kotlin 出处看 [meilox-src/](meilox-src/)、
> 最终玻璃配方看 [ui-design.md](ui-design.md#玻璃配方)。文中「三颗平灰圆盘」「底栏退回 matte」
> 等判断当时成立，现在已按源码改掉（星标/更多是白 α0.10 实心圆、底栏走折射玻璃）。
> 保留此文的理由：它记录了判据本身的推导过程（背后必须有低频结构、必须分层采样）。

写这份东西的原因只有一个：`LiquidGlassSettings` 的参数你已经调到"库默认值 + 全部归零"
了（`lib/core/liquid_glass.dart` 有完整的三轮实测记录），仍然觉得不像。问题不在参数，
在**玻璃背后是什么**、以及**一页的结构**。本文分三段：先把 MeiloX 那套拆成可抄的数值，
再把你现在的两页体检到像素级，最后给两页的改造清单（每条都带具体 dp / 字号 / 表达式）。

---

## 一、玻璃像不像，90% 由背景决定

玻璃只是"采样它背后的像素，然后折射 + 模糊 + 提饱和"。三条判据，缺一条就塑料：

1. **背后必须有低频结构**（色块、封面余色、渐变方向），不能是单一底色。
   方差趋零时，任何 blur / refraction 都采不到东西，出来就是一块平板。
2. **必须分层采样**。玻璃不能采样它自己。MeiloX 的做法是
   `GlassBackdropHost(sampledContent, overlayContent)`（`ui/glass/GlassBackdrop.kt`，
   底层是 `com.kyant.backdrop` 的 `layerBackdrop`）：被采样的那层内容和玻璃层是两个
   GraphicsLayer，玻璃只读被采样层。Flutter 里等价物是"把页面内容包进
   `RepaintBoundary`，玻璃件用 `BackdropFilter` 叠在上面"，或者干脆用
   `liquid_glass_widgets` 的 backdrop group。
3. **形状是连续圆角（squircle），不是圆角矩形**。`GlassShapeClip.kt` 的注释写得很清楚：
   G2 连续圆角最多沿边延伸 1.529 个半径，所以它用 2 个半径切出 7 块互不重叠的矩形来
   裁剪，既保留轮廓又不开 saveLayer。直角圆角在同样参数下永远显得"硬"。

### 1.1 可抄的尺度与语义色（`ui/glass/GlassTokens.kt`）

| 组 | 值 |
| --- | --- |
| `GlassDimensions.compactCornerRadius` | 16 dp |
| `GlassDimensions.regularCornerRadius` | 26 dp |
| `GlassDimensions.sheetCornerRadius` | 38 dp |
| `GlassDimensions.controlHeight` | 48 dp |
| `GlassDimensions.iconButtonSize` | 44 dp |
| `GlassDimensions.bottomBarHeight` | 64 dp |
| `IosPageHorizontalPadding` | 16 dp |
| 语义色（浅色） | accent `#FF3B30` / content `#000` / secondaryContent `black@62%` / container `#FFF` / subtleStroke `white@55%` / groupedBackground `#F2F2F7` / separator `#E6E6E6` / tertiaryContent `#4D3C3C43` |
| 分段控件底 | 暗色 `white@12%`，亮色 `#1F767680` |

注意它只有 **13 个语义槽**，却覆盖了整个 App：`container / prominentContainer /
groupedBackground / elevatedBackground / separator / subtleStroke` 六个"面"槽 +
`content / secondaryContent / tertiaryContent` 三个"字"槽 + accent / destructive。
GT 现在的 `AppColors` 是 5 个（brand / paper / paperDark / ink 三档），缺的正是
"面"的三档与描边、分隔线，于是每个玻璃件都在就地写 `Colors.white54`。

### 1.2 播放页的排版参数（`AppleMusicDimensions.kt`，直接照抄）

| 名字 | 值 | 对应到 GT |
| --- | --- | --- |
| `artworkInset` | 26 dp | 封面左右各留 26（≈屏宽 −52） |
| `albumInfoInset` | 28 dp | 书名/副行左右 28 |
| `albumInfoBottomGap` | 24 dp | 封面与书名之间 24 |
| `progressInset` | 26 dp | 进度条左右 26 |
| `headerTopInset` | 42 dp | 状态栏下方的动作区起点 |
| `headerSize` | 68 dp | 顶部 header 槽高 |
| `headerCorner` | 10 dp | header 内缩略图圆角 |
| `lyricTextInset` | 28 dp | 歌词左右 28 |
| `lyricTopFade` | 100 dp | 歌词区顶部渐隐高度 |

顶部工具条的折叠是**插值**，不是硬切：`Ios27Components.kt:342` 里
`scale = 0.92f + 0.08f * progress`，大标题随滚动从小 8% 归位，配 `IosTopToolbarActionGap
= 8.dp` 的动作间隔。

### 1.3 动态背景：颜色是"算出来"的

两条实现，按 API 级别分工：

- `AmbientBackground.kt`（Android S+）：Coil 解码封面 → `androidx.palette` 取 4 色
  （暗色兜底 `#2C1E4A / #52154E / #111135 / #0F0F1A`）→ 画布铺色 + `RenderEffect` 模糊
  （`com.skydoves.cloudy.cloudy`）+ `animateColorAsState` 换书淡入。
- `FluidBackground.kt` + `mesh/MeshGradientRenderer.kt`（真正的旗舰效果）：封面 bitmap
  在 worker 线程预处理成 `MeshAlbum(bitmap, positions, textureCoordinates, indices, shader)`，
  主线程用 AGSL `RuntimeShader` 渲染网格渐变；换书时两个 album 各自 render 到自己的
  layer，用 `alpha` 交叉淡入；`resize()` 里按 aspect 重算 `scaledPositions`
  （`scaleX = aspect > 1 ? 1 : 1/aspect`）。运动由音频驱动：`PlaybackSpectrum` /
  `PlaybackBeatMeter` 喂 `MeshFlowSpeedKey`、`MeshLowFreqVolumeKey`、`MeshPlayingKey`、
  `MeshSubdivisionKey`、`MeshRenderScaleKey`、`MeshStaticModeKey`（省电开关）。

**要点：mesh 的输入是封面本身，所以每本书的背景天然不同色**；而"提饱和"是显式的
（玻璃设置里 `saturation = 1.5`）。

---

## 二、GT Listen 两页体检（逐行证据）

### 2.1 播放页：颜色先被自己掐死了

`lib/ui/play.dart:1567-1596`（`_CoverBackdrop`）先对封面做三件事：

1. `ColorFilter.matrix`：去饱和 30% + 亮度打 0.62 折（白 255 → 158）；
2. `sigma 44` 高斯模糊（`CoverArt` 源图只有 220 px，放大 1.25 倍再糊）；
3. `play.dart:60-63` 再压黑幕 `[0.525 + 0.115k, 0.600 + 0.110k, 0.769 + 0.090k]`。

浅色封面（k→1）合成后：顶部 ≈ 0.28 × (1 − 0.64) ≈ **10%**，底部 ≈ **3%**。
两层压暗叠加的结果是色度几乎归零——你看到的"中性黑"不是设计选择，是 0.62 折再叠
52–86% 黑幕的算术结果。而 MeiloX 在同一位置是"提饱和 + 局部 scrim"。

其余三处：

| 症状 | 证据 | 后果 |
| --- | --- | --- |
| 控制键是 Material 圆角字形 | `play.dart:1357` `Icons.pause_rounded`、`:1399` `Icons.fast_rewind_rounded`，尺寸 42 / 68 | 字形光学尺寸与线性图标不匹配，放大后笔画比例失真 |
| 三颗动作键是平灰圆盘 | 截图实测 + `play.dart` 的 1.0x / ♡ / ⋯ 容器 | 一页里出现"玻璃 / 纸面 / 平灰盘 / Material 字形"四套材质 |
| 封面取屏宽 70% | `play.dart:902` `min(c.maxWidth * 0.70, c.maxHeight)`，radius 22，阴影 `blur 48 / (0, 22)` | MeiloX 是屏宽 −52dp、radius 26、阴影更低（`blur 40 / (0,18)`） |

### 2.2 发现页：玻璃背后是纯色

- 你自己在 `lib/core/liquid_glass.dart:91-96` 写过结论："逐像素扫描过整条栏：栏内
  没有任何内容……真正的修复是**让内容能滑到栏下面去**"。现在 `calculateBottomInset`
  （`lib/ui/common.dart:758-770`）= 实测栏高 + 14 dp 呼吸缝，末尾不遮挡了，但**滚动到
  底之后**玻璃背后仍然只剩 `paper` 底色。
- 页标题是常量态：`discover.dart:1214-1228` `fontSize: AppType.page` (27) +
  `w800` + `letterSpacing: -0.6`，不参与滚动、不做折叠插值。
- 卡片是纯白不透明（`_DiscoverPlaceholder` 与各 `_SingleCard`），在粉色底上读作"贴纸"，
  没有 `subtleStroke` / `separator` 支撑层级。

---

## 三、改造清单

### 3.1 播放页（`lib/ui/play.dart`）

**A. 背景改成三段式（先做这个，效果最大）**

1. 用已有的 `CoverSampler`（`lib/palette.dart`，`side = 64`）拿 base / deep / accent 三色；
2. 丢掉 `sigma 44` 与 `ColorFilter` 的 0.62 折，改成 **3 层径向渐变**（`ui.Gradient.radial`）：
   - 层 1：`palette.base`，圆心 `(-0.18, -0.34)`，半径 `1.20 × 屏宽`，不透明度 0.95
   - 层 2：`palette.accent`，圆心 `(0.62, 0.08)`，半径 `0.90 × 屏宽`，不透明度 0.55
   - 层 3：`palette.deep`，圆心 `(0.10, 0.75)`，半径 `1.10 × 屏宽`，不透明度 0.85
3. 黑幕只留在控制区：`transparent → 0.00 @ 0.55 → 0.42 @ 1.0`（现在是全场 52–86%）；
4. 大面积低对比渐变必出 banding，叠一层 4% 噪点（`CustomPainter` 打散点，或一张
   `64×64` 的 noise png 平铺 + `BlendMode.overlay`）。

**B. 结构（从上到下，数值按 360 dp 宽标定）**

| 区 | 规格 |
| --- | --- |
| 顶部留白 | 42 |
| header 槽 | 高 68，左"收起"、右"更多"，命中区 44 |
| 封面 | 宽 = 屏宽 − 52，radius 26，阴影 `blur 40 / (0, 18) / 0.35` |
| 书名 | 24 / w700 / −0.4，单行 |
| 副行 | 14 / 不透明度 0.62，播讲人 · 第 N 回 |
| 进度条 | 高 6 / radius 3，未播放 `white@12%`，已播放 `white@90%`，thumb 隐藏 |
| 时间 | 12 / 不透明度 0.62，左右对齐两端 |
| 播控行 | 44（上一回）/ 60（播放键）/ 44（下一回），间距 spaceEvenly，命中 48 |
| 动作行 | 4 个 48 命中：选集 / 换源 / 定时 / 音质，图标 22 |
| 歌词位 | 顶部渐隐 100，左右 28 |

**C. 图标**：`packages/lucide_icons` 现在只有 45 个（有 `play`、`chevronLeft`，没有
`pause`/`skipBack`），建议新建 `lib/ui/glyphs.dart`，用 `CustomPainter` 画四条 path
（play / pause / prev / next），描边统一 1.6，光学尺寸对齐 24。Material 的 `*_rounded`
在 68 px 下笔画比例会被拉扁，这是"图标廉价感"的直接来源。

**D. 玻璃留在哪**：只在底部动作条或歌词浮层，且必须压在封面余色上——`_controls` 那种
纯黑区域上放玻璃等于放一块灰盘。

### 3.2 发现页（`lib/ui/discover.dart`）

1. **大标题折叠**：`SliverPersistentHeader` 实现 `IosTopToolbar` —— 滚动 0→40 dp 内
   `scale = 0.92 + 0.08 × progress`，27 → 22，最终收进 68 dp 的 header 槽；
2. **区块节奏**（现在是 hero + 若干横滑，节奏平均）：主推 hero（已有 `_HeroStage`）→
   横滑卡统一 **148 宽 / radius 16 / 间距 12** → Bento 2×2 网格（不同高度卡，参考
   `BentoDashboard.kt`）→ 榜单行（行高 64、内距 16）；
3. **卡片改半透明 + 描边**：`Color(0xF2FFFFFF)` + `Border.all(Color(0x14000000))`，
   radius 26（= `regularCornerRadius`），阴影 alpha 0.3；
4. **底栏采样**：列表末尾保留 `calculateBottomInset` 不变，但给滚动区尾部加一块
   "余色带"（封面主色的低透明度渐变，高 200），滚到底时玻璃仍有东西可采；或者按
   `liquid_glass.dart` 的备选方案——底栏退回 matte（不做玻璃），只在迷你播放条上做玻璃。

### 3.3 Token 收口（改完两页再做）

`lib/core/app_type.dart` 六档字号（27/24/20/16/14/12）与 `lib/core/app_colors.dart`
三档墨色是**对的**，别动。需要补的是"面"的三档 + 描边 + 分隔线，然后禁止页面里直接写
`Colors.white54` / `Colors.white70`（现在 `play.dart` 内至少 6 处）。

---

## 四、学习路径（按这个顺序读 MeiloX）

| 顺序 | 文件 | 看懂什么 |
| --- | --- | --- |
| 1 | `ui/glass/GlassTokens.kt` | 13 个语义色槽 + 6 个尺度常量怎么定 |
| 2 | `ui/glass/GlassBackdrop.kt` + `GlassSurface.kt` | 分层采样的入口，玻璃件为什么必须知道"背后是谁" |
| 3 | `ui/glass/GlassShapeClip.kt` | 连续圆角（squircle）的裁剪，7 块矩形避免 saveLayer |
| 4 | `ui/glass/GlassBottomBar.kt` + `NavigationContactRefraction.kt` | 底栏与"接触面折射"的叠加顺序 |
| 5 | `ui/glass/SfSymbol.kt` + `SfSymbolCatalog.kt` | 图标为什么统一（自绘 path + 统一光学尺寸） |
| 6 | `ui/component/player/component/applemusic/AppleMusicPlayer.kt` + `AppleMusicDimensions.kt` | 播放页排版与手势（`AnimatedContent` 展开、`withFrameNanos` 帧循环） |
| 7 | `ui/component/player/component/FluidBackground.kt` + `mesh/MeshGradientRenderer.kt` + `AmbientBackground.kt` | 动态背景的两档实现 |
| 8 | `ui/screen/main/library/component/BentoDashboard.kt`、`ModernCapsuleTabs.kt` | 首页版式与胶囊分页 |

## 五、Flutter 侧对应关系

| MeiloX | Flutter / GT 现有 |
| --- | --- |
| `com.kyant.backdrop` + `LayerBackdrop` | `liquid_glass_widgets` 的 backdrop group，或 `RepaintBoundary` + `BackdropFilter` |
| `ContinuousRoundedRectangle` | `RoundedSuperellipseBorder`（新 API）或自定义 `Path` |
| AGSL `RuntimeShader` mesh | `FragmentProgram`（先做 Canvas 三层 radial 即可） |
| `androidx.palette` | 已有 `lib/palette.dart` `CoverSampler` |
| `PlaybackSpectrum` | just_audio 无 PCM 流，需平台通道取 FFT，成本高，先不做 |
| `SfSymbolCatalog` | 新建 `lib/ui/glyphs.dart`（`CustomPainter`） |

## 六、落地顺序与验收

1. **播放页背景 + 结构**（`play.dart`）：改完出一张 1080×2560 实机截图对比；
2. **发现页折叠标题 + 区块节奏**（`discover.dart`）；
3. **token 收口**（`app_colors.dart` 补三档 + 全页替换字面量）。

每步跑 `flutter analyze` + `flutter test`，并保留改前改后截图到 `shots/iterations/`。
