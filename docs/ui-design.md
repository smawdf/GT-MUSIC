# UI 设计

## 最重要的一条：液态玻璃只出现在两个地方

**迷你播放条 + 悬浮胶囊底栏（含右侧搜索圆钮）。** 其余所有容器（榜单卡、空态卡、
分段控件、药丸、抽屉按钮、Toast、搜索框）一律是**不透明纸面或纯色**：一层实色 + 一根发丝边 + 极轻投影。

播放页曾经也放过两颗 44dp 磨砂圆键，移植 MeiloX 时按源码撤掉了：那里要的是**白 α0.10 的实心圆**
（`shots/_mx_star_zoom.png` 实拍确认，无模糊、无折射），不是玻璃。这个 App 的玻璃只剩导航这一族，
理由也变简单了 —— 导航永远浮在滚动的正文之上，它的材质必须是玻璃；其余地方没有这个前提。

理由不是审美偏好，见 `lib/ui/surface.dart` 的头注释：

> 玻璃把背后画面当底纹，正文压上去的对比度取决于**用户滚到哪一行**，
> 那是没法用测试锁住的东西；纸面的对比度是常量。

所以 `test/contrast_test.dart` 与 `test/episode_sheet_test.dart` 的对比度断言
（正文与底色的对比度 >= 4.5:1）是能成立的 —— 它们只对纸面成立。

### 顶栏是例外：渐进不透明，**不叠 BackdropFilter**

滚动页的 62dp 顶栏（`IosTopBar`、`shelf._TopBar`、`appearance._topBar`）在 progress 0→1 时只做一件事：
把页面底色从透明推到**完全不透明**（`_maxTint = 1.0`）。早先版本照 MeiloX 源码同时叠一层 10dp 模糊 + 0.78 半透明，
结果正文滚到顶栏下面时被「糊成一片灰雾」——不是标题本身模糊，是顶栏把下面那行字揉碎了（`shots/tc_11_discover1.png`
是那版现场）。顶栏读的是「当前页叫什么」，它不该让人看见底下还有什么，所以干脆走到实心，一个字都别透。

大标题与居中标题也不用 `ImageFiltered` 做淡出模糊：opacity + 位移 + 轻微缩放已经够读，加模糊会让相邻两行
在交叉的几十毫秒里全是毛边。

### 形变途中换成 flat 材质：`premium` 只属于静止态

底栏与迷你条在「合并 / 展开」那 320ms 里尺寸每帧都在变。`GlassContainer` 的
premium 路径是「抓一张背景纹理 → 按当前尺寸重采样 → 跑折射/模糊/描边」，
玻璃面每帧换尺寸就得整块重来，这才是这条路径吃帧的原因。

（历史：2026-10 之前材质是自绘的三层高级混合 —— `GlassFillLayer` 的 luminosity、
内阴影的 multiply/screen、边高光的 plus。那三层更要命：高级混合必须先抓
「画布上已经画了什么」的底图，尺寸一变就每帧重抓 + 重开 `saveLayer`。三层已随
组件化一起删除，`lib/core/glass_fills.dart` / `nav_inner_shadow.dart` /
`nav_edge_highlight.dart` 三个文件不复存在 —— 别再按那套找代码。）

720×1280 雷电（Skia，adreno）实测，同一段 320ms 形变、每次 6 轮：

| 材质 | 形变期单帧 raster | 结论 |
| --- | --- | --- |
| 自绘三层高级混合（已删除） | 35–43ms 连续 8–10 帧、over 8–10 | 20fps 以下，肉眼「一顿一顿地长出来」 |
| `GlassQuality.standard` 降档 | 27–36ms | **没用**：Skia 下两档都退化成 `BackdropFilterLayer` |
| 三层换成一块 `ColoredBox`（实验） | 1.0ms、over 0 | 确认元凶就是高级混合层 |
| `FlatNavSurface`（现在） | 4–19ms（少数 20–29ms） | 满帧；末帧一次性 ~60ms 见下 |

对照实验同时排除了其它候选：把整块形变子树换成纯色盒（几何照旧插值）p50 0.76–1.3ms；
只摘掉迷你胶囊仍 27–36ms；冻结字形尺寸 27ms；`_DockTabs` 直接 `SizedBox.shrink()` 仍 26–35ms。
build 全程 p50 0.5–0.8ms —— **这笔账全在 raster，不在 rebuild**，别往「抽 const / 缩 setState」上投人力。

规则落在 `lib/core/nav_glass_shell.dart`：

- 2026-11-17：**迷你条在形变期不再切 flat**。`FlatNavSurface` 是一块 srcOver 渐变，和真玻璃互换的那一帧
  两侧像素对不上，看起来就是一帧白（用户拿参考机截图比对时点出来的）。现在形变期只把 `quality` 降到
  `standard`（仍是玻璃，Impeller 下是不抓纹理的 fragment shader），起落两端回 `premium`。
- `navGlassFlat(progress)`：`progress` 严格在 (0.001, 0.999) 之间时返回 `true`。
  这个区间里 `navGlassShell(flat: true)` 直接返回 `SizedBox → RepaintBoundary → Stack[FlatNavSurface, child]`，
  **完全不挂 `GlassContainer`，也不挂 15dp 投影**（投影同样是每帧离屏层，实测多付 10–15ms）。
- `FlatNavSurface`：**两层 srcOver**（底色 + 渐变必须分两层画）—— 第一层是厚底子，
  浅 `0xD9F8F8FA` / 深 `0xCC1C1C1E`（比静止态的容器色再厚一点：这一档**没有 blur 兜底**，
  只能靠 α 自己挡住背后的字。最初照容器色取 0.25 时，页面上的「每日推荐 · 网易云」整行透进
  胶囊，实拍 `shots/mp_a1_mid.png` 就是那版丑的）；第二层才是上亮下暗的 `LinearGradient` + 1px 白描边。
  **别把 color 和 gradient 塞进同一个 `BoxDecoration`**：`gradient != null` 时 Flutter 整条忽略
  `color`，底子会凭空消失，形变期的胶囊只剩一层薄纱 —— m03599 用户报的「回缩 / 并成一行时先闪
  一帧白色透明」就是它（底下页面直接从胶囊里透出来）。`test/glass_consistency_test.dart` 有一例
  在纯红底上量像素钉住这件事。
- 两端仍回 `premium`（`navGlassQuality`），描边、凹面、透镜折带（`lensModel: spherical`）只有这一档有；
  320ms 的运动过程里没人分辨材质细节，停下来那一刻才有人盯着看。

`test/nav_glass_quality_test.dart` 锁住两条边界：`navGlassQuality` 与 `navGlassFlat` 都在
0 / 1 / 0.9995 / 0.0004 判「到位」——弹簧 `snapToEnd` 之前末值就是 0.9999xx，不吸附就永远回不去。

**已知残留**：每次形变最后一帧会有一次 ~51–75ms 的尖峰，那是 `premium` `GlassContainer`
首次重新挂载的一次性成本（实验：永不挂 premium 则尖峰消失，max 14–40ms）。两条路可选，
选了前者：形变期全程 premium = 9–13 帧 40ms+，等于把卡顿摊在整个动作上；而后者只在落地顿一下。
## 玻璃能被「看见」的物理前提

玻璃背后必须有**有对比度的内容**。均匀纯色经模糊/折射后仍是同一个纯色，
玻璃就退化成一块死板色块。所以页面底色是**一块平色**（`MeiloSkin.page`，浅 `0xFFF2F2F7` /
深纯黑），不再铺流光极光 —— 那种整屏渐变在 MeiloX 里根本没有，而且它到屏幕底部已经衰减
成均匀底色，底栏玻璃无论怎么调参都救不回来。玻璃透出的必须是**内容**：封面、卡片边、正文。

底色只有两档：分组页（书库 / 搜索 / 设置）用 `MeiloSkin.page`（浅 `#F2F2F7` / 深纯黑），
首页与发现页用 `MeiloSkin.plainPage`（浅纯白 / 深纯黑）—— 上游 `HomeScreen.kt:216` 与
`FindMusicScreen.kt:92` 就是显式白，别把 grouped 灰套到这两页上。

另一条相关的：真正让底栏「透」的不是材质，是**背后真的有东西**。逐像素扫描过整条栏，
如果栏内 180px 高的带子里空无一物，无论什么材质都只能渲染成一块「有色平板」。
所以 `lib/ui/common.dart` 的 `calculateBottomInset` 让列表末尾留出避让高度，
内容是能滑到栏下面去的。

## 玻璃配方

`lib/core/liquid_glass.dart` **只放 token 与配方常量**，不含任何自绘玻璃组件 ——
玻璃一律直接用 `liquid_glass_widgets` 库的组件：
`GlassCard` / `GlassIconButton` / `GlassChip` / `GlassSheet` /
`GlassGroupedSection` / `GlassListTile` / `GlassSegmentedControl` / `GlassSearchBar` /
`GlassToast` / `GlassSwitch` / `GlassDivider`。

底栏与搜索圆钮是**库 `GlassTabBar.minimizable` 的薄壳**（`lib/ui/meilo_dock.dart`）：几何、
选中指示器、切 Tab 动效、两态（普通 ↔ 紧凑）形变全交给组件，我们只传材质 settings 与配色。
没有走组件默认的两件事：① 指示器默认是它自带的折射透镜，越界后浅色下药丸左端会糊成深灰
（`shots/z_navC_no.png`），所以显式传中性块 `indicatorColor: dockIndicatorColor(dark)`
（浅黑 α0.10 / 深白 α0.10）；② 外距与行高由 Shell 给（`horizontalPadding/verticalPadding: 0`）。
2026-11-05 之前这里是自绘玻璃面 + 实心指示块 + 手写 tween，动效与库差三层（弹簧/初速继承、
指示器 thickness 撑开、果冻剪切），用户要库那套，于是整条换掉；`dock_lens.dart` 早退休。

材质只走一条路：`GlassContainer` + `LiquidGlassSettings`。常量是 `kNavGlassLight` /
`kNavGlassDark`（`lib/core/liquid_glass.dart:262-341`，底栏与迷你条共用）。**壳自己不画
任何一层** —— `lib/core/nav_glass_shell.dart` 的非 flat 分支只有一颗 `GlassContainer`，
底栏那颗则在 `GlassTabBar` 内部。

配方基线是库自带的 iOS 27 预设
（`liquid_glass_widgets-1.16.1/lib/src/engine/liquid_glass_settings.dart:243-291`，
对着原生 `glassEffect(.regular)` 逐项量出来的），2026-11-05 起再把「四件光学成分」全开：

| 成分 | 字段（浅 / 深） | 为什么 |
| --- | --- | --- |
| ① 雾面 | `frost 14`、`frostOpacity 0.60 / 0.72`、`frostClamp 0.4 / −0.45`、`frostWeight 2.0 / 0.5`、`blur 0.6`、`blurWeight 0.8 / 2.5` | 1.16 起玻璃体身归 frost 一组；预设的 0.73/0.85 会把折射副本罩白，压到 0.60/0.72 棱带才透得出来 |
| ② 边缘折射带 | `thickness 44`、`refractiveIndex 1.40`、`lensModel spherical` | 棱带宽度看 thickness、弯折强度看 n；spherical 是真 Snell，边缘偏差比 paraxial 薄棱镜近似更陡 |
| ③ 边高光 / 菲涅尔 | `lightIntensity 0.22 / 0.20`、`fresnelStrength 0.22 / 0.18`、`rimLight 1.6 / 1.7`、`edgeAbsorption 0.06` | 预设把这三项全置 0，玻璃没有边界感 |
| ④ 色散 + 投影 | `chromaticAberration 0.02`；浅色双层 `BoxShadow`（0x14/18/(0,8) + 0x0A/4/(0,2)），深色 `shadowElevation 8` | 极轻彩边 + 一层柔影把栏从页面上托起来 |
| 容器色 | 浅 `0x87F7F4F1`、深 `0x1FFFFFFF` | 浅色沿用预设同 α（0x87）换品牌暖白；深色保留 12% 白薄膜 —— 换成品黑会反转 adaptive 的亮度模型 |
| 体身模式 | `bodyMode` 用库默认 `adaptive` | `clear` 是自采样那套的配套值；adaptive 才有 ambientDarken 压底，面内不发灰 |

`useOwnLayer: true` 是必须的：分组模式下 `GlassContainer` 会忽略传进来的 settings。
指示块是中性 10% 块，四格图标文字吃 accent（见下面那张值表）。

| 值 | 出处 / 为什么 |
| --- | --- |
| `dockHeight` 60、`radiusDock` 9999（胶囊哨兵 = 正圆）、`dockFab` 60、`dockSide` 20、`dockBottom` 16 | `lib/core/meilo_skin.dart`，页面里不写字面量 |
| 指示块填充 浅黑 α0.10 / 深白 α0.10 | `dockIndicatorColor(dark)`（`lib/core/dock_tint.dart`，源自 `GlassBottomBar.kt:789-793`），中性、不带任何歌曲色 |
| 图标 28（紧凑单圆 22）、label 10sp（行高 1.3） | `MeiloSkin.dockIcon` / `dockLabel`；紧凑值即 `kDockCompactIcon` |
| 格内水平内距 4、图标与文字间距 4、胶囊与圆钮的缝 8 | `meilo_dock.dart` 的 `tabPadding` / `iconLabelSpacing` / `MeiloSkin.gapTight` |
| 选中图标与文字 = 封面 accent，未选中 = 正文色 α0.72 | 与 MeiloX `GlassBottomBar.kt:1089`、`:1127` 同构 |
| 按住 = 组件 `pressScale: 1.02` + 玻璃增密（见下节） | 库 `tab_bar_bottom_internal.dart` 的按压形变 |

指示块滑动、换色、切 Tab 的弹簧全在组件里（`VelocitySpringBuilder`，snappy 350ms / bounce 0.15），
我们不再自己排时间线 —— 那正是换组件的原因。

材质：`settings: refract ? navGlass(context, dark: dark) : navGlass(...).copyWith(thickness: 0,
refractiveIndex: 1.0, chromaticAberration: 0)`。关掉这个子项时不换实心色，只把厚度与色散
收平——仍是玻璃面，只是不做透镜与色散（设置页「折射与色散」那行，写入 `skin.glass`）。
总闸 `kGlassHiTrans` 关掉才退实心（见下面两条分支）。

历史上这里曾经是纯自绘（`ClipRRect` + `BackdropFilter` + 半透明白 + 一条顶部白色
渐变假冒高光）—— 那不是液态玻璃，只是一块模糊过的色板：shader 才有的边缘色散、
逐像素位移、随背景亮暗变化的描边，一条都没有。现已改回库的 refractive 路径。

底栏、搜索圆钮、**迷你播放条**三处都走同一个入口 `navGlass(context, dark:)`，两条分支：

1. 「液态玻璃」总闸关（`kGlassHiTrans == false`）或系统「降低透明度」（`MediaQuery.highContrast`）
   → `solidGlass(context, dark:)`，返回 `_kSolidLight` / `_kSolidDark` 实心雾面。源码
   `GlassSurface.kt:642-644` 在降低透明度时也是纯实心、无内外阴影，所以这条分支不保留任何玻璃字段；
2. 其余 → `kNavGlassLight` / `kNavGlassDark`（四件全开档，字段见上表）。
   **必须配 `GlassQuality.premium`**：standard 只近似 blur 与一点高光，frost 云、`rimShade` 描边、
   `bodyShade` 凹面、折射带全没有（库的 `canUsePremiumShader` 还要求
   `ui.ImageFilter.isShaderFilterSupported`，即 Impeller；Skia 上 premium 会被静默降档）。

> ⚠️ `kGlassHiTrans` 是**运行期**变量（`lib/main.dart:524`/`:1084` 用 `_state.hiTransGlass` 覆写），
> 开关在 设置 → 外观与界面 → **「液态玻璃」**（写入 `AppState.hiTransGlass` + `set.hiTrans`，
> 它下面还有一层「折射与色散」只在总闸打开时可点，对应 `skin.glass` → `MeiloDock(refract:)`）。
> 排查「玻璃像是没生效」之前，先确认 App 里总闸是开的 —— 关着时 `navGlass` 走实心分支，现象跟
> 「组件坏了」一模一样（2026-11-02 就为此误判过一轮）。

库的 `thickness` 是斜面深度、不是位移量：spherical 档按真实 Snell 算边缘偏折，所以 44 / 1.40 这组
给的是「宽一点的棱带 + 更陡的折角」，而不是把取样点硬推开多少像素；`blur` 只有 0.6，雾面几乎全由
frost 云承担，背板轮廓才不会被高斯糊成一整块色。投影两档写法不同是有意的：浅色用 `shadow` 直传
双层 `BoxShadow`（库的 `shadowElevation` 只是强度标量，给不出 offset/blur 分离）；深色只要一层
贴地柔影，`shadowElevation: 8` 就够。

### 容器色、雾面、内阴影、边高光：全在 `LiquidGlassSettings` 里

源码在折射结果之上还要压容器色 + 内阴影 + 边高光（`GlassSurface.kt:409-448`、
`NavigationGlassMaterial.kt:41-62`）。1.16 起这些**不是代码**，只是 `kNavGlassLight` /
`kNavGlassDark` 里的几个数（见上表）：

- 体身白度 → `glassColor` 的 α + `frost` 云（`frostOpacity / frostClamp / frostWeight`）。1.16 把
  玻璃体身从 tint 挪到了 frost 一组，底色 α 只负责色调与托底；`bodyMode` 用库默认 `adaptive`。
- 内阴影 → `rimShade: 1`（浅色；深色另加 `rimShadeEnds: 0` 让暗环压满整圈）。
- 边高光 / 菲涅尔 → `rimLight: 1.6 / 1.7`、`lightIntensity: 0.22 / 0.20`、`fresnelStrength: 0.22 / 0.18`；
  体色压暗 → `bodyShade: 0.28`（深色）；倒角吸光 → `edgeAbsorption: 0.06`。

来历（两个坑，别再走一遍）：

1. **以为「调 α 就能调白」**。轻量档（Skia 且没传 `backgroundKey`）里体色是亮度保持的
   `applyGlassColorLW`，抬 α 只改色调不改白度，面内看起来仍是「贴了一块平色」；白度得靠 frost 云。
   真机上 frost 与折射带都在时，α 只是薄膜，别指望它压住背后正文。
2. **这里曾经手绘过三层高级混合**（luminosity 叠色 / multiply+screen 内阴影 / plus 边高光），
   文件 `lib/core/glass_fills.dart`、`nav_inner_shadow.dart`、`nav_edge_highlight.dart` **已删除**。
   原因有二：一是每帧重抓底图（形变期 35–43ms/帧，就是用户报的「合并和展开卡顿」）；
   二是这三层本来是在补「组件没出像素」的窟窿 —— 2026-11-02 查明那个窟窿其实是
   `kGlassHiTrans=false` 走实心分支（见上面的 ⚠️），根本不需要自绘。

按下态分两层：几何归组件的 `pressScale: 1.02`（库 `tab_bar_bottom_internal.dart` 的按压形变），
光学增幅归 `lib/core/liquid_glass.dart` 的 `navGlassPress(base, press)` —— 按住那一格时按 0→1，
只抬这一块玻璃自己的参数，**不新增任何一层**：

1. **玻璃增密** —— `glassColor.a` 抬 `kNavGlassPressOpacity`（浅 10% → 22% / 深 12% → 24%）。
   这是最稳的一条：轻量档（Skia 且没传 `backgroundKey`）里体色走 `pmA = max(glassAlpha, simulatedFrost)`，
   抬 α 直接改像素；Impeller 上它同样有效，所以排第一。
2. **Impeller 再抬** —— `thickness +6` / `refractiveIndex +0.05` / `lightIntensity +0.35` /
   `rimLight +0.45` / `rimShade +0.10` / `bodyShade +0.12`（只有 premium shader 读这几项，
   轻量档不读等于白抬，所以别只抬它们）。

数值刻意轻：底栏是常年挂着的控件，按一下整条跳到另一档会像加载态。`refract` 关掉
（`refract && kGlassHiTrans` 为 false）时 `navGlassPress` 原样返回配方，不硬造高光。

**为什么不加层**（2026-11-02 实测，别再回头）：嵌套一枚「只折射不着色」的 `GlassContainer` 是
`liquid_glass_widgets` 容器文件头点名的玻璃套玻璃反模式（父层把 child 画在 backdrop pass 之外
→ 二次采样）；更要紧的是只要落到轻量档（Skia，或 premium 被 `GlassAdaptiveScope` 封顶的机型），全仓又没有任何
玻璃传过 `backgroundKey`，轻量档 shader 的 sampler 0 拿到的是 1×1 透明 dummy、`testLuma < 0.02`
直接走 PATH B —— 只有 frost + rim + fresnel，**没有折射项**，那层透镜只能画出 8–12% 的乳白雾
（`pmA2 = max(glassAlpha, 0.08 + 0.04·light)`），读起来还是「贴了一块平色」。

**否掉的三种写法**（都别回头）：① 只有通用 `pressHighlight` 的黑 5.5% —— 压在常年带模糊与
折射的玻璃上等于没有（2026-11-02「底栏长按没效果」实测按住时唯一变化就是那层 5.5%）；
② 平色叠色（黑 9% / 白 12%）+ 内容 `AnimatedScale` 放大 1.06 —— 那是 Material 按钮的语言，
用户当场判「这不属于液态玻璃的交互」；③ 只抬 `rimLight / rimShade / bodyShade / lightIntensity`
—— 用户在真机上回「一点反应都没有」，因为 Skia 的轻量档根本不读那几项（见上面第 1 条）。

按下**不多挂任何层**：静止态就是一颗 `GlassTabBar`（内部一颗玻璃）+ 右侧一枚搜索圆，按住时只抬这一块玻璃自己的参数。

**选中块是中性块，不是组件默认的折射透镜。** `indicatorColor: dockIndicatorColor(dark)`
（浅黑 α0.10 / 深白 α0.10，`lib/core/dock_tint.dart`）。先试过组件自带的透镜指示器
（`indicatorColor: null` 配 `indicatorSettings(thickness: 10, refractiveIndex: 1.175, 白 α0.34)`）：
浅色下药丸左端被糊成一坨深灰（采样 174 vs 药丸 241，`shots/z_navC_no.png`），而 MeiloX 参照图里
那块透镜是**比药丸更亮**的方向，正好反着。深色只要薄薄一层，浅色得压到 0.6 才看得出选中。

源码那边的透镜是 `drawBackdrop(indicatorBackdrop)`（`GlassBottomBar.kt:883-940`），底色取自
`rememberCombinedBackdrop` —— 一块隐藏的玻璃行被采成「再叠一层玻璃」的图，所以参照图里发白发糊。
Flutter 没有 `layerBackdrop`，只能给平色；这一条是引擎能力差，不是参数没调对。

未选中内容**不压暗**：源码 `tint = if (selected) colors.accent else colors.content`
（`GlassBottomBar.kt:1107`，`content = if (isDark) White else Black`），代码里落成
`ink.withValues(alpha: 0.72)`（比纯正文字淡一档，深色下仍读得清）。区分选中只剩强调色 + 那块中性块；
标签字重固定 w600 —— 组件的选中态只换颜色。

图标 28（`MeiloSkin.dockIcon`）、标签 10sp（`dockLabel`）；收起成单圆时图标 22（`kDockCompactIcon`）。
台宽推导现在全交给组件 —— 之前手算过一版，首尾格透镜会探出玻璃边，那套夹紧逻辑（`dockLensLeft`）
随自绘版删除了。

迷你条与底栏此时**共用同一份 settings**（`navGlass`），child 只是一个 `Row`；谁也不再单独调参。
分开调参的时代（底栏 24% 白雾 / 迷你条 11%）早已结束：那两版都是「模糊过的色板」，
shader 才有的边缘色散与逐像素位移一条都没有。旧的 `capsuleGlass` / `dockGlass` / `tabGlass`
三套配方也已随组件化删除，只剩 `navGlass`（折射）+ `solidGlass`（实心降级）两个出口。
历史调试记录见 [history/glass_dock_fix.md](history/glass_dock_fix.md)。

排版也重排过：标题 12/w600/lh15、副标题 11/lh13 + `fg α0.72`（原来是 12/15 与 11/11 ——
两行字行高相等，挤成一块）；封面左内距 4 → 8、封面后间距 4 → 10，封面才有呼吸的位置。

**条上不画进度线。** 药丸底缘那条 1.5dp 细线（`ValueKey('mini-progress')`）已删掉：
进度只由播放页交代，底栏位置留给「现在在播什么」这一件事。判定锁在
`test/mini_player_music_test.dart`（该 key 断言 findsNothing，三种模式都跑）。

**第二行怎么取词**（`MiniLyricLine`，2026-11-23）：

- 一首歌挂载时取一次，但**取不到不再干等**：第一次空手就松掉时长再问一次 ——
  集表时长与真实音轨差十几秒的现场版很常见，而兜底链按「歌名 + 歌手 + 时长」
  ±3/5 秒匹配，时长一偏，正主那份词会被当成别人家的版本剔掉。松完仍空手时，
  只有「没连上」才按 3s / 10s / 30s 再补，「确实没收录」不反复问。
- 时长从集表值换成真实值**不算换歌**：已经取到的词不清掉（清空后那次重取
  万一失败，整首就停在歌手行，YG 2026-11-23 报的「开始唱了但没词」）。
- 真开播（进度从 0 走起来）且手里还没词时再补一次、重试额度重置 —— 播放条
  常常在「还没点播放」时就挂上了，那一次取词撞的是冷网络。

**第二行是歌词时的滚动规则**（`MiniLyricLine` → `MarqueeText`，2026-11-22）：

- 量字宽用**当前字号缩放**（`MediaQuery.textScalerOf`）。裸 `TextPainter` 默认
  `TextScaler.noScaling`，系统字号一放大画出来的字就比量出来的宽 —— 行程按小字算，
  滚到「算出来的尾巴」时真实文字还有一两个压在视口外，而且 `once` 跑完就停在那儿，
  看着就是右侧被遮挡、永远显示不全（YG 2026-11-22 实拍）。
- `once: true` 的滚动段压进 **1.6s**（`velocity = max(travel / 1.6, 60)`）：一句歌词
  只挂三到五秒，长句按 60dp/s 要跑四秒以上，句子早换了，尾巴永远看不见。短句仍是
  60dp/s，节奏没变。
- 起点 400ms、收尾 600ms、`spacing: 0`（不带走完一圈的呼吸空隙），右端 8dp 渐隐仍旧。
  契约在 `test/marquee_text_test.dart`：1.3 字号停稳后尾巴距右缘 8dp；27 字长句
  2.1s 内必须停在尾巴上。

**一整条，不拆块。** 条体只用**一层**玻璃、一个圆角轮廓：封面 + 两行字 + 两颗键（各 40dp
命中区、无底、无玻璃）全在同一条胶囊里（默认 44、进底栏 56），右端收在
两颗键之后 8dp。**水平留白一律由父级给**（普通态是页面 Padding 的 `MeiloSkin.dockSide`、紧凑态是
`dockCompactMiniBounds`），胶囊自己不吃内边距 —— 两处都加就会比底栏整簇窄一圈（实机量到右端差 25dp）。曾经试过拆成「左信息块 + 右按键块、中间留 8dp 真空隙」的两块药丸，看起来
像两个互不相干的部件，背后的内容也断在缝里 —— 播放条是一个控件，不是一个工具条。

库里的现成货都不合适（`liquid_glass_widgets` 1.16）：`GlassToolbar` 是**满宽矩形**工具条
（`LiquidRoundedRectangle(borderRadius: 0)` + 顶边 0.5dp 分隔线 + 默认白 8% 底），要贴屏边，
放不进这里 16dp 的悬浮边距；`GlassButtonGroup` 能把任意 child 排进一条共享胶囊，但它把每个 child
都当按钮（默认 12dp 内距 + 按下压暗，`.icons` 只吃纯图标），封面和两行字塞进去会被排成
两个按钮；所以这条仍手绘 `GlassContainer`，配方与底栏同源。
判定锁在 `test/mini_player_test.dart`：条宽 = 父级给的可用宽度（自己 0 内边距）、高 = `miniHeight`、
标题/副标题/两颗键的矩形都落在条内，且键在文字右侧。

底栏右侧那枚搜索钮是**动作**，不是第五个 Tab：现在由 `lib/ui/meilo_dock.dart` 作为 `GlassTabBar` 的
`trailingButton` 交出去（`size: MeiloSkin.dockFab` = 60，圆角 = 高度的一半，26dp 放大镜），排在胶囊外、贴着右边距 ——
跟参照图一致，同时让迷你播放条保持整屏宽不被切断。早先它排进底栏里、size 取 Tab 药丸的
0.8 倍，视觉重量跟「当前选中」等大，第一眼会被读成四段式导航；抽出来之后歧义消失。

迷你播放条也是玻璃，它背后滚过的正文会透上来：采样之后仍是同一个字形轮廓，读着像叠字。
解法是在玻璃**下面**垫一层 `BackdropFilter`（blur 6）—— 颜色还在（玻璃仍然透），但读不出
字。没有走「纸面渐变遮罩」那条路，那会把玻璃压成奶白平板，这个 App 的概念就没了。

## 纸面系统（`lib/ui/surface.dart`）与 iOS 分组卡（`lib/ui/ios/kit.dart`）

两套容器并存，边界按「这一页是不是列表/表单」划：

- 纸面系统 `SurfaceTone` 持有四件东西：`fill` / `border` / `shadow` / `muted`。
  发现页、书库、播放页这类还留在纸面上的页面（`SurfaceCard` / `SurfaceChip` /
  `SurfaceSegmented` / `SurfaceToast` / `FlatListRow`）都从同一个 tone 派生，改一处全站一致。
  **它自己不再存色值**：`paper` / `ink` 两个是 `get`，内部走 `_tone(dark)` 从
  `MeiloSkin.card / hairline / faint` 取（旧暖纸 `#FCFAF7`、墨蓝 `#1F2329` 已废）。
  理由见下一节：纸面与 iOS 卡必须是同一套色，否则同一屏里两种白。
- 搜索 / 全部书目 / 歌单 / 音源链路 / 自建库这些「列表与表单」页面，
  容器用 `lib/ui/ios/kit.dart` 的 `IosGroupedCard` + `IosListRow`。
- **设置栈（设置 / 外观 / 账号 / 缓存 / 数据）例外：用 `IosPlainList`，不铺卡面。**
  这五页背后是主题纸面（封面取色时是双色渐变），卡面会把整页背景盖死 —— 用户换了
  主题只看到一页白/黑方块。列表形态下背景一直露着，分组靠分组小标题与组间留白。

`SurfaceSearchField` 已删除：它唯一的两个调用方（搜索页、自建库）分别换成了
`IosSearchField` 与行内 `TextField`，留着就是一段没人引用的死代码。

### 设置栈的对齐：一张方片定一条左缘（2026-10-29）

设置页看着「乱」，根不在卡片宽度（两张卡都精确对齐在 17dp / 卡宽 26 圆角），而在**行首**：

| | 改前 | 改后 |
| --- | --- | --- |
| 内容模式卡行首 | 裸 `Icon` 23dp，没有底盘 | `IosIconTile` 34dp 方片 |
| 目录卡行首 | `_GroupRow` 自建 34dp 方片 | 同一个 `IosIconTile` |
| 行文字左缘 | 两处差 11dp（实测 138 vs 162px @2x） | 全部 = 16 + 34 + 12 = **62dp** |
| 行间发丝线 | 左右缩进 12dp，从方片底下穿过去；且 `Column` 居中导致线宽塌成 0（**一根都画不出来**） | 缩进 `IosKit.dividerTextInset` 62dp，线宽 = 卡宽 − 124；`Column` 改 `crossAxisAlignment: stretch` |
| 说明块缩进 | 30dp（落在方片下方） | 62dp（与文字同缘） |

三条硬约束，改任何一条都会重新错开：

1. **方片尺寸是唯一来源**。`IosIconTile.defaultSize = 34`、`defaultIconSize = 19`、
   `radius = 10`、底色 `color.withValues(alpha: 0.12)`。任何页面想加行首图标就调它，
   不许再写裸 `Icon(size: 23)` —— 差的就是这 11dp。
2. **文字左缘 = `IosKit.rowInset + IosIconTile.defaultSize + IosKit.iconGap`**，
   已固化成 `IosKit.dividerTextInset`。分隔线用它，于是线和字压在同一条竖线上。
3. **`IosGroupedCard` 的 `Column` 必须 `CrossAxisAlignment.stretch`**。分隔线是
   `SizedBox(height: 1)` 套 `ColoredBox`，宽度靠父级拉伸；居中会让它宽度直接为 0，
   卡里每行之间看起来「没有分隔」—— 这个 bug 从分组卡落地起一直在，这次才修掉。

覆盖范围：`lib/ui/settings.dart` 的 `list()` 助手（目录页 + 全部二级页）、
`lib/ui/appearance.dart`（4 段）、`lib/ui/cache_page.dart`（3 段）、
`lib/ui/data_page.dart`（3 段）、`lib/ui/account_page.dart`（2 段）。
行内几何的契约由 `test/settings_align_test.dart` 钉住（方片几何、62/54dp 起排、
线宽 = 列表宽 − 内侧距），「这里不许出现卡」的契约由 `test/settings_list_test.dart`
钉住（设置栈里出现 `IosGroupedCard` 即红）。

### 设置栈改通栏列表（2026-11-20，YG 要求「能看到背景的颜色」）

原来每一段都是 `IosGroupedCard`：26dp 圆角 + 一块 `MeiloSkin.card` 不透明填充。
在中性主题下卡是白的、页是 #F2F2F7，差别本来就不大；但**封面取色会强制走渐变风格**
（`SkinController` 里 `ThemeSource.cover → ThemeStyle.gradient`），那时背景是双色渐变，
卡面一铺就是一整页白块，用户换了主题像背景坏了。

改法是加一个只差皮的表兄弟，而不是把卡改成透明：

| | `IosGroupedCard` | `IosPlainList` |
| --- | --- | --- |
| 底 | `MeiloSkin.card` 不透明填充 | 无（行直接坐在页面背景上） |
| 圆角 | 26dp，`ClipRRect` 裁剪 | 无 |
| 分隔线内距 | `IosKit.dividerInset`（16，给圆角让位） | 0（线从这一列左缘起，才读得出是列表） |
| 行体 | 共用 `IosPlainList` | 共用 |

两条实现约束：

1. **行体只有一份实现**。`IosGroupedCard` 内部就是「`DecoratedBox` + `ClipRRect` 套
   `IosPlainList`」，行距 / 分隔线 / `crossAxisAlignment: stretch` 不再各写一遍 ——
   以前那种「线宽塌成 0」的坑只需要修一次。
2. **原来靠卡面分界的组，改用留白分界**。`gapTight`(8) 在没有卡面的地方读不出分组，
   相邻两段一律 `gapCard`(16)；目录页靠小节标题（`section()`，上 18）断开。

已知代价：行按下时的整行高亮（`MeiloSkin.segmentTrack`）以前被圆角裁掉两角，现在是
一道齐边的矩形。列表形态里这就是标准表现，不加回来。

### 设置栈的内容与功能：六组、每项都真能干活（2026-10-29）

上一节只管「视觉对齐」，但用户看完的判词是「我的意思是内容，和功能也要，不只是页面显示」——
分组和文案本身也要长成一套，缺的开关要补上。落法是**照 MeiloX 的五分类重排，账号置顶**：

| 组 | 摘要（一级页那一行） | 二级页里有什么 |
| --- | --- | --- |
| 账号 | `N 个已登录` / 四平台名 | 网易云 / QQ 音乐 / 酷狗 / 喜马拉雅网页登录、自建库 |
| 播放与歌词 | `1.0x · 续听开 · 跳片 0/2` | 卡 1：断点自动续听、切集淡入、**默认倍速**（0.5/1.0/1.25/1.5/2.0）、**歌词字号**（18–40 sp 滑杆，步进 1）、**歌词对齐**（居中 / 靠左）、**歌词字体**（默认 / 使用系统字体 / 衬线 / 等宽）、**逐字高亮速度**（0.5–2.0x 滑杆，步进 0.1）、播放模式；卡 2：**跳过片头 15 秒**、**跳过片尾 20 秒**、定时关闭 |
| 外观与界面 | `深色模式 · 环境光开` | 主题三态、全局配色主题（8 套纸面 × 纯色/渐变风格）、播放页背景（封面取色/封面渐变/纯色/渐变，独立）、动态主题、强调色 21 色板（Wrap 折行）、字间距、固定底栏、液态玻璃 |
| 下载与缓存 | `预加载 2 首 · 38 MB` | 预加载 0–5 档滑块（挂在行 footer 上，标题与档位单位随内容模式：音乐「几首 / N 首」、听书「几回 / N 回」，行下不再挂说明句）、已缓存集数与占用、清空 |
| 数据与存储 | `历史 16 · 收藏 0` | 统计三行、**备份设置（导出 JSON 进剪贴板）**、**恢复设置（读剪贴板，只覆盖设置项）**、**清空收听历史** |
| 服务与支持 | `1.0.0 (46) · 音源 20 条` | 版本、书库、音源、音源链路、自建库、播放日志、**复制诊断信息**（目录页「诊断」一节只剩播放日志；超级岛那一栏已撤） |

三条约束：

1. **摘要行必须报当前值**，不能只写分类名 —— 用户扫一级页就要知道里面是什么状态。
2. **新开关一律走 `AppState` 的 `markXxx`**，写盘键进 `SettingsBackup.keys` 白名单，
   否则导出的备份会悄悄少一项（`pref.lyricScale` 就是这么加进去的）。
3. **恢复设置之后要就地刷新**：`state.reloadFromPrefs()` + `skin.reload()` +
   `theme.reload()` + `mode.reload()`，四个控制器都是「同一实例重读盘」而不是换实例
   （`SkinScope` 握着对象）。await 之前先把三个 scope 与 `themeController` 抓成局部变量，
   否则 `use_build_context_synchronously` 会红。

行首不分色：字形/底片一律**正文墨色**（浅色黑 / 深色白），危险动作只由右侧红字承担 ——
`清空收听历史`、`已缓存` 这两行的行首曾经是灰色（`MeiloSkin.sub`），和同屏其它行不是一个系统。
（2026-11-01 前这里写的是「方片一律 accent」；设置栈后来改成裸字形 `IosGlyph`，方片退到弹层，
按下节与「更多操作」那节的规矩，全族已经单色。）

功能契约由 `test/settings_features_test.dart` 钉住（字号存得下 / 读得回 / 越界夹住、盘上脏值回落、
清空历史只清列表、数据三卡齐全且空历史时清空置灰），备份白名单由
`test/settings_backup_test.dart` 钉住（`pref.lyricScale` 在导出结果里）。


### 行首字形一律墨色：别用透明度假装层级（2026-11-01）

`IosGlyph` 的默认色原来是 `MeiloSkin.text(isDark)` 再压 `α0.30`（深色 `α0.42`）—— 那是照
SF Symbol 的观感抄的，但 Material 字形笔画更细、盒又只有 22dp，浅色下压到 30% 只剩 #B3B3B3，
实机上整列看过去像「所有这些入口都禁用」。用户的原话是「设置页的灰色图标太灰了看不清」。

现在默认色就是 `MeiloSkin.text(isDark)`：浅色纯黑、深色纯白，和行标题同一个墨色。层级不靠
调灰，靠两件东西 —— **有没有 34dp 底片**（`IosIconTile`，只给弹层）和**字号**（标题 17sp vs
字形 22dp 盒）。这也是上游的做法：SF Symbol 的 `.secondary` 仍是实色，`glassColors.content`
本来就是纯黑/纯白，把透明度当层级是我们自己加的。

覆盖范围：`IosGlyph` 共 23 处调用（`lib/ui/settings.dart` 13、`appearance.dart` 5、
`data_page.dart` 4、`cache_page.dart` 1），全部走默认值，所以只改 `lib/ui/ios/kit.dart` 一处。
契约由 `test/settings_align_test.dart` 的两条用例钉住：字形色 `== MeiloSkin.text(dark)`、
`alpha == 1.0`（旧断言是 0.30 / 0.42）。真要强调色就显式传 `color:` —— 目前零处。

同一轮把「更多操作」那一族也收了：行首 `IosIconTile` 的 `color` 由 `iosAccent(context)` 改成
`MeiloSkin.text(dark)`，见「『更多操作』表」那节末尾。
## 角色字形（role icon）层：一个语义一档字形（2026-11-01）

三套字形源并存的时候，问题不是「不好看」，而是**同一语义在不同页面长得不一样**：设置里「收藏」是描边星、
播放页快捷面板「收藏」是实心星；「音源」在设置里是 hub、在面板里是波形。所以字形也照色板那套收成单点 ——
`lib/ui/ios/app_icons.dart` 的 `abstract final class AppIcons`。

| 规则 | 内容 |
| --- | --- |
| 字形只从 `AppIcons` 取 | UI 里不再出现裸 `Icons.xxx` / `LucideIcons.xxx`；`test/app_icons_test.dart` 扫 `lib/**.dart` 锁这一条 |
| 角色名，不是字形名 | `AppIcons.favorite` 而不是 `star_outline_rounded`；将来要整族换成 SF 近似表，只改这一个文件 |
| 允许别名，骨架不许重复 | 不同角色可以共用一个字形（`source` 就是 `equalizer`），但 `structural` 那 10 档（导航 4 + 设置 6）必须互不相同 |
| 新增角色要登记 | `catalogue` 是给测试枚举用的（Dart 无反射）；加了角色忘了登记，测试红 |
| 运输键不进来 | 播放/暂停/上下首是 `am_transport.dart` 的自绘字形，笔画按 SF `play.fill` 校过，Material 会瘦一圈 |

落地范围：27 个文件、199 处引用；`lib/` 里裸 `Icons.*` 与 `LucideIcons.*` 归零。分类磁贴三格顺手按上游换语义 ——
欧美用 `explore_rounded` 指南针（≈ Safari）、日语用 `auto_awesome_rounded` 星光（≈ Sparkles）、流行用
`star_rounded` 五角星（≈ StarFilled），实拍 `shots/ic_10_search_tiles.png`。

顺带修掉一个同源缺陷：**搜索页曾经是一块玻璃板**。`lib/ui/search.dart` 的 `Scaffold` 底色是 `Colors.transparent`，
指望外层 `_overlaySlot` 透明到底色；可底色层在主 Tab 树**底下**，于是首页封面、设置页行文字会从搜索页缝里透上来
（`shots/ic_07_search_from_home.png`）。搜索页是整页、不是浮层，改成 `MeiloSkin.page(dark)`，与歌单详情页
（`lib/ui/music_playlist.dart:117`）同一条规则：**整页必须有自己的一层不透明底色**，透明只留给底表与嵌套层。

## 色系单点：两套色板合并（2026-10-29）

改这一节之前，仓库里**同时活着两套色板**，这就是「搜索页跟别的页不像一个 App」的根因：

| 色板 | 出处 | 底色 | 卡/控件底 |
| --- | --- | --- | --- |
| iOS / MeiloX 系 | `lib/core/meilo_skin.dart` | `#F2F2F7` / 深 `#000000` | 白 / `#1C1C1E` |
| 暖纸系 | `lib/core/app_colors.dart` + `SurfaceTone` | `#F7F4F1` | **`#FCFAF7` 暖象牙** |

暖纸那一套最后只剩一个可见控件还在用：`SurfaceChip` 未选中态的填充色，而它恰好就是搜索页
「历史搜索 / 试试这些 / 按题材」三排药丸 —— 于是浅色下 `#FCFAF7` 的淡黄药丸直接睡在
`#F2F2F7` 的冷灰页底上，同一屏两种白，色相还打架。

合并后的三条规则（照着 MeiloX 的 `GlassColors` 做：**页面不许自造色**）：

1. **色值只从 `MeiloSkin` 出。** 它补了一批语义口：`fill(dark)`＝`card`、`stroke(dark)`＝`hairline`、
   `placeholder(dark)`（深 `#2C2C2E` / 浅 `#E5E5EA`）、`sheetGradient(dark)`（深 `#1C1C1E→#0A0A0A` /
   浅 `#FFFFFF→#F2F2F7`）、`toastFill(dark)` / `toastInk(dark)`。`SurfaceTone` 改成从它取，不再自己写死。
2. **强调色只有 `iosAccent(context)` 一个入口**（= `SkinScope.maybeOf(context)?.accentFor(dark)`）：
   默认是**主题墨色**（浅 `#000000` / 深 `#FFFFFF`），用户在「外观」里换强调色时它跟着变。
   强调色只留给**选中态**（开关轨道、选中标签、进度、对勾）与破坏性动作；行首图标与
   普通文案一律 `MeiloSkin.text(dark)`，不取强调色 —— 「新增一个控件就变红」正是这条
   没写清楚造成的。`MeiloSkin.brand` 已删。2026-11-03 前的默认是上游 MeiloX 的系统红
   `#FF3B30` / `#FF4245`，现在红色只剩 `MeiloSkin.destructive` 与外观页的「玫红」候选。
3. **`SurfaceChip` 未选中 = `MeiloSkin.fill`（白 / `#1C1C1E`）+ `stroke` 发丝边**，与 iOS 卡同一件衣服。

实测（gt2 · 720×1280 · 包 `20261029-0738`，全图直方图）：

| | 旧包 | 新包 |
| --- | --- | --- |
| 暖象牙 `#FCFAF7` 占比 | 药丸填充处 100% | **0.000%** |
| 搜索页底 | `#F2F2F7` | `#F2F2F7` |
| 首页 / 发现页底 | 首页 `#FFFFFF`、发现页 `#F2F2F7` | 两页都 `#FFFFFF`（`MeiloSkin.plainPage`，跟上游 HomeScreen.kt:216 / FindMusicScreen.kt:92） |
| 药丸 / 卡底 | `#FCFAF7` | `#FFFFFF`（深 `#1C1C1E`） |
| 搜索框轨道 | `#E3E3E9` | `#E3E3E9`（`0x1F767680` 压在页底上） |
| 强调色 | `#FF3B30` 与 `#E05672` 混用 | 默认墨色（浅 `#000000` / 深 `#FFFFFF`）单一来源 |

### 搜索页「按题材」换成两列渐变色块

药丸排到 12 个题材时是三行小字，扫不出画面感；MeiloX 的搜索落地页用的是
**2 列渐变色块 + 白色粗标题**（`SearchLandingScreen.kt` 的 `SearchCategoryCard`：`aspectRatio 1.55`、
圆角 14、`Brush.linearGradient`、右上角 -8° 旋转的白色 α0.22 大图标）。
`lib/ui/ios/category_grid.dart` 照这个做了 `SliverCategoryGrid`：

- `kEchoCategoryTiles` 给我方 12 个源站顶级栏目各配一组渐变（有声小说 `#5B5CE2→#9A6BFF`、
  广播剧 `#DB4B83→#FF8B6A`、评书 `#8B633B→#D5A86A`、百家讲坛 `#2B7A78→#6BCB9E` …），
  `categoryTileOf` 对未知栏目回落 `#52616B→#8EA7B5`，源站上新栏目也不会出现空白磁贴；
- 12 块**全部 eager 建**（`GridView.count` + `NeverScrollableScrollPhysics` 塞进 `SliverToBoxAdapter`）：
  懒加载的 `SliverGrid` 只建视口内两行，首屏外的题材既不在无障碍树里，也违背「一眼看全」的初衷；
- 「历史搜索」「试试这些」仍是 chip —— 那两组是「点一下就搜」的短词，药丸比方块更省地方。

**边界**：`lib/ui/play.dart` 的错误条琥珀（`AppColors.warn` / `warnInk`）**故意**没并进来 ——
它表示「这条链路出问题了」，跟皮肤的删除红不是一个语义，套用会让用户以为点一下就把书删了。

### 音乐模式搜索页：同一套骨架，多两排「维度」

参考图（iPhone 上的成品音乐 App）给的是「搜索类型 × 音乐平台」二维交叉：一排类型卡 + 六家平台胶囊 +
跨平台不去重的结果表。本页只搬这两维，**不搬那版粉色液态玻璃**：整页仍是 `MeiloSkin.page` 底 +
62dp 折叠顶栏 + 34sp `IosLargeTitle` + 44dp 胶囊搜索框，与听书搜索页同构 ——
`test/music_search_view_test.dart` 直接把骨架锁死，改版式先红。

两排维度都用现成件：`IosSegmented(['歌曲','歌单','专辑','歌手','MV'])`（32dp 轨道，换的是
**取数接口**不是过滤器：歌曲打五家的单曲搜索，专辑打 `type=10` / smartbox / `ft=album` …）+
**两行 `Wrap` 的药丸**（全部 / 网易云 / QQ音乐 / 酷我音乐 / 酷狗音乐 / 咪咕音乐，选中走
`iosAccent(context)` + 白字，与空态「热门搜索」的 chip 同一件衣服）。

药丸为什么是 `Wrap` 不是 44dp 横滑：这是**固定六项**（栏目那种会长的列表才该横滑），390dp 屏上
横滑会把「咪咕音乐」推到屏幕外 —— 而咪咕恰好是"能搜不能播"的那家，藏起来等于把它的规矩也藏了。
两行的高度是页头自然长出来的，不额外占位置。

行尾那枚音质牌是本页唯一的新控件：无损 = 强调色 α0.14 填充 + α0.55 描边 + 10sp w600，
320K / 128K = `MeiloSkin.segmentTrack` 灰底白字。**平台没给码率就不画标签**（网易云的搜索响应
不带码率），猜一个 128K 挂上去比不标更糟。副标固定「歌手 · 平台」（专辑 / 艺术家 行是各自
的「歌手 / 曲目数 / 时长」）、多歌手用「 / 」连 —— 同一首歌在两家各有一行，来源必须一眼可见，
这与听书页用 `Query.bookKey` 去重是两种语义。

咪咕的歌只有「仅检索」一枚灰牌、没有播放箭头：它的播放口要 `sign`，点了只能换源。空格
（歌单 × QQ/咪咕、MV × 酷我/咪咕）给一句说明、**不留「重试」** —— 重试也还是空，摆个按钮骗点击。

没搬的三件：右上波形键（没有语音搜索）、左下四宫格（没有多选工具）、粉色的液态玻璃皮肤
（本页沿用 `MeiloSkin.page` 底，与全站一致）。

## 字号、颜色、字间距：三个 token 单点

```
lib/core/meilo_type.dart    字体 SF Pro 四档字重 + MeiloX 的 12 档字阶（34/28/22/20/17/17/15/15/13/12/10）
lib/core/meilo_skin.dart    颜色 / 圆角 / 间距 / 字号 / 底栏与播放页几何 / 动效时长的唯一数值来源
lib/core/meilo_accent.dart  强调色管线：HCT 校正到 ≥4.5:1、按亮度翻黑字白字、封面两级派生色
```

数值全部来自 MeiloX 的 Kotlin 源码（`ui/theme/Type.kt`、`Theme.kt`、Glasmio 的 `GlassTokens.kt`），
出处表在 [meilox-src/04-theme-settings.md](meilox-src/04-theme-settings.md)。三条纪律：

- `fontSize` 只许取 `MeiloType.*` 或 `MeiloSkin.*`，页面里不写字面量；
- 字间距是**绝对值 sp**（0–1.4，默认 0.7），不是倍率 —— 源码 `interfaceLetterSpacing` 也是绝对值，
  旧版本按倍率存的 1.0 会在 `SkinController.load()` 里折算成 0.7；
- 中文不在 SF Pro 的字形表里（`uC.ttf` 只有 9,905 个拉丁字形），自动回落到系统中文，
  与 MeiloX 在 Android 上的行为一致。

早期那套 `app_type.dart`（`page 27 / display 24` 的六档纸面字号）已经删除 ——
全仓最后一处引用随「全站 Apple Music 化」那轮迁移清掉，页面字号只有 `MeiloType` 一处来源。
`app_colors.dart` 只剩三个还活着的语义色：`warn`(#FFB340) / `warnInk`(#FFF0D0) /
`danger`(#E54848)。琥珀是「链路出问题」的告警色，与皮肤的删除红语义不同，别互相替代；
`brand` / `paper` / `paperDark` / `ink` 一族已退役（强调色走 `iosAccent(context)`，
纸面色走 `MeiloSkin`）。

## Apple Music 控件库（`lib/ui/ios/`）

四个文件，只有常量与无状态控件，不认识任何业务：

```
lib/ui/ios/kit.dart          IosGroupedCard / IosListRow / IosSectionHeader / IosFooterText /
                             IosEmpty / IosSwitch / IosSlider / IosSegmented / IosPopUpButton
                             + iosIsDark / iosTracking / iosAccent 三个取数口
lib/ui/ios/nav.dart          IosTopBar / IosTopBarDelegate / IosLargeTitle / IosCollapseTracker
lib/ui/ios/search_field.dart IosSearchField
lib/ui/ios/sheet.dart        IosSheetPlate / IosSheetGrip / iosSheetHeight
```

数值来自 [Misuzu Music](https://github.com/AimesSoft/MisuzuMusic)（MIT，`D:/kaifa/misuzu`
是本地检出）的 `README.md:22`「桌面歌词与仿 Apple Music 设计」与
`docs/requirements.md:36`「Apple Music 风格」。搬过来的只有数字，不搬代码 ——
它的 `track_list_tile.dart` 首行就 `import 'package:macos_ui/macos_ui.dart'`，
`library_search_field.dart` 绑着自家 l10n 与 `frosted_search_dropdown`，
`settings_view.dart`（1578 行）绑着它整套配置系统，整文件搬会带进一个平台依赖。

| 量 | 值 | 出处 |
| --- | ---: | --- |
| 分组卡圆角 / 卡片间距 | 26 / 16 | Misuzu 12–16，这里沿用已验收的 26（单点 `IosKit.cardRadius`） |
| 列表行高 / 带副标 | 52 / 68 | iOS 设置页行高 |
| 行内边距 | h16 v8 | 与 `MeiloSkin.pagePad` 对齐 |
| 分隔线缩进 | 12 | 只在卡内两行之间画，卡与卡之间不画 |
| 大标题 / 折叠距离 | `MeiloType.largeTitle` / 56dp | 顶栏 62dp，滚过 56dp 标题淡出 |
| 开关 / 滑杆 / 分段 | 64×28 / 高 40 拇指 28 / 高 32·内距 2 | iOS 标准控件尺寸 |
| 分段选中块 | `MeiloSkin.segmentThumb(dark)`｜深 `#636366` / 浅白 | 轨道是 12% 白压墨底 ≈ #2A2C2F，用 `elevated`（#2C2C2E）只差 2/255，实机上看着像没选中 |
| 分段圆角 | 轨道 16 = 高/2｜选中块 14 = (高-内距×2)/2 | 与 `SurfaceSegmented` 同一个口径：这一屏的搜索框、药丸、弹窗按钮都是全圆胶囊，分段留定值 9/7 就明显偏方（420dpi 实拍：滑块左上角只推进 7dp 就收住，而 28dp 高的块该推进 14dp） |
| 书名截断 | `IosListRow.titleMaxLines`（全部书目用 2） | 源站标题带一串「| 完结|全站最热」，不截一行能撑到三行高 |

两条踩过的坑，改这些页之前先看一眼：

- `IosTopBar` 的标题节点**永远在树上**（只是 α=0），所以页面传进来的 title 必须在
  `progress == 0` 时为 null，否则 `find.text('搜索')` 会命中两个。
  `lib/ui/all_books.dart` 索性自己写了一份 delegate，就为了「p=0 时不建这个 Text」。
- `IosSectionHeader` 是**表单里的灰色小字**（大写、α0.4）。发现页那种板块粗标题
  用的是 `MeiloType.title3`，两者不是一档，别互串。

## 动效原语：两个，不重叠

```
lib/ui/pressable.dart   Pressable   只报告「按下态」
lib/ui/tap_pop.dart     TapPop      自己持有回弹
```

- `Pressable` 把反馈交给 Flutter 的手势竞技场 —— 用于判定的手势与真正的点击完全相同，
  于是在列表里下拉时不会误亮（拖拽一赢，tap 就被取消）。只画颜色/缩放，
  不改布局尺寸，不会挤压邻近内容。
- `TapPop` 解决 `Pressable` 解决不了的问题：一次快速点击（<100ms）里缩放刚起步就被
  拽回去，看上去像没动。所以按下立刻缩（90ms），松手先冲到 1.06 再落回 1
  （总共 260ms）——「轻点」和「按住」都有明确回应。

两者都不持有全局状态，撤销方式就是把调用方换回裸 `GestureDetector`。

## 动效：一张 token 表 + 一个开关

```
lib/core/motion.dart   时长、曲线、减动态判定，全站唯一来源
```

| token | 值 | 用在哪 |
| --- | ---: | --- |
| `Motion.press` | 90ms | 按下态进场（`Pressable` / `TapPop` / 卡片高亮） |
| `Motion.fast` | 150ms | 松手回落、色块渐变、退场 |
| `Motion.base` | 200ms | 默认时长：胶囊滑动、折叠展开 |
| `Motion.slow` | 260ms | 抽屉、Toast、底栏起伏 |
| `Motion.page` | 320ms | 播放页整页展开这类"换场景"级动效 |

曲线四条：`enter`（`Cubic(0.16,1,0.3,1)`，进场减速）、`exit`（`Curves.easeIn`）、`standard`（`Cubic(0.4,0,0.2,1)`）、`pop`（`Curves.easeOut`，回弹段）。

改造前全站散着 `Duration(milliseconds: 180/200/220/260/420)` 之类字面量，同一种"淡入"在不同页面快慢不一。现在只许取 token —— 想统一调快 20%，改 `motion.dart` 六行即可，不用全库搜数字。

**减动态**是硬要求，不是可选装饰。`Motion.reduced(context)` 读 `MediaQuery.disableAnimations`（系统「移除动画」/ 无障碍设置会打开它），两种用法：

- `Motion.of(context, Motion.base)` → 减动态时返回 `Duration.zero`，动画直接落到终态。
- 动画自己判定 `Motion.reduced(context)` → 跳过，或把曲线换成直线（`TapPop` 就是取值直接到位）。

减动态**不等于没有反馈**：`TapPop` 在减动态下仍然是"按下即缩、松手即回"，只是没有 90ms 过渡与 1.06 过冲 —— 用户关掉的是运动，不是"我点到没有"。

播放页展开（`lib/main.dart` 的 `_playEnter`）用 `Motion.page` + `Motion.enter`：整页从 `scale 0.96`（`Alignment.bottomCenter` 锚点）推到 1，同时背后压一层 55% 黑幕。**不给整页套 `Opacity`** —— 那层 44 sigma 模糊离屏合成，逐帧改透明度会掉帧。减动态时直接到位，不播这一段。

## 封面取色（`lib/palette.dart`）

`CoverSampler` 把封面下采样到 `side = 64`，按三档公式出整套配色：

| 档 | 公式 |
| --- | --- |
| base | `s = clamp(s * 0.42, 0.055, 0.130)`，`v = 0.982` |
| deep | `s = clamp(s * 0.45, 0.090, 0.185)`，`v = 0.955` |
| accent | `s = clamp(s * 2.60, 0.680, 0.800)`，`v = 0.895` |

定标自 GTMusic 实机采样：底 `#FDF0E8`、渐变末 `#F5D9C8`、强调 `#E8395A`。

多色系走贪心：取色相间隔 >= 40 度最多 3 族，第二/三族放宽一档
（base `s * 0.62` clamp 0.105–0.26、deep `s * 0.72` clamp 0.165–0.34）。

## 底栏随歌上色：只染选中的那一格（`lib/core/dock_tint.dart`）

底栏玻璃本身**不动**，指示块也**不带任何歌曲色**。换歌时变的只有「被选中那一格」的图标与文字色，
指示块恒为中性**半透白**（2026-12-03 起：浅 30% / 深 22%）—— 这是 MeiloX 的做法，源码
`gla/glasmio-ui/src/main/java/io/github/neoruaa/glasmio/ui/GlassBottomBar.kt`：

```kotlin
val indicatorBaseColor = if (isLight) Color.Black.copy(alpha = 0.10f)   // :789-793
                         else Color.White.copy(alpha = 0.10f)
tint = if (selected) selectedIconTint ?: colors.accent else colors.content  // :1089
```

选中吃 accent（当前音源的封面主色），未选中一律 content（黑/白文字色）；外层玻璃仍是中性材质，
颜色只从背景模糊里来。实机 `shots/mx_01_launch.png`：播放「玄鸟」时首页那一格的图标与文字是
橄榄绿，其余三项纯黑，玻璃是粉的 —— 因为背景内容粉。

`lib/core/dock_tint.dart` 里只有 `dockIndicatorColor` 还在 `meilo_dock.dart` 用；下表其余四项是自绘版留下的几何与缓动，换组件后 lib 内已无调用点（只有 `test/dock_tint_test.dart` 还在守），留作记录：

| 名字 | 做什么 |
| --- | --- |
| `dockIndicatorColor(dark)` | 选中块填充：`kDockIndicatorLight = 0x4DFFFFFF`（白 30%）/ `kDockIndicatorDark = 0x38FFFFFF`（白 22%） |
| `kDockItemInset` 4 | Tab 与玻璃边缘的内缩（源码 `Row.padding(4.dp)`） |
| `dockItemWidth(barWidth, count)` | 单格宽度 = (栏宽 − 2×内缩) / count |
| `dockIndicatorRect(...)` | 指示块矩形，`index` 允许小数（滑动动画每帧调一次） |
| `kDockTintFade` 600ms | 强调色过渡时长（`Theme.kt` 的 `animateColorAsState(tween(600))`） |

> 早先的两个函数 `dockPillColor` / `dockInkColor`（拿 accent 调饱和度与亮度去染块子和文字）
> **已删除**。它们能生成好看的淡彩，但那不是参照的做法：源码里块子永远中性，颜色只在图标/文字上。
> 踩过的两次：① 第一版把整条玻璃按封面色相染色 → 色相一冲就发灰；② 第二版给指示器染 accent 浅彩
> → 「选中之后太白了」。错的不是深浅，是那里根本不该有颜色。

### 实测（gt2 / 720×1280 / 首页）—— 10% 黑时代的取证快照

> 2026-12-03 起选中块是半透白（浅 30% / 深 22%），下表是**历史**取证，数字不再代表现状，
> 留在这里只为记录「块子中性、颜色只在图标/文字」这条判断是怎么被验证的。

| 主题 | 选中块 | 相邻格 | 说明 |
| --- | --- | --- | --- |
| 浅色 | `(158,149,122)` | `(170,160,145)` | 块子比旁边暗约 7%（10% 黑压在内容上），色相不变 —— 中性透镜 |
| 深色 | 明显更亮一档 | — | 白 α0.10 压深色，正好是「玻璃里挖出一格」 |

指示块在浅色下**看起来是浅的**，是因为它透出的是背后内容而不是自身着色：混一起看像奶白，
拆开量就是 10%。取证 `shots/dx_04_light2.png`（浅）/ `shots/dx_03_dark2.png`（深），
4 格对照图 `shots/dx_deliver.png`。

换歌时的顺序注意：冷启动 `_applyBookColor('')` 先把 `_pal` 置为 fallback（朱红 `0xFFE23A4A`），
播起来采样回来后才换成封面色 —— 不是 bug，是采样要走网络。

### 两个坑

- **`ColorTween(end: null)` 会让 `TweenAnimationBuilder` 在 initState 抛 `Null check operator used on a null value`**（`tween_animation_builder.dart` 里的 `begin ??= end!`）。后果不是「没有动画」，而是整条底栏不挂载 —— 实机表现为首页整屏发白、底栏消失。现在 tint 为 null 时直接走无动画分支。
- **网易云图片 CDN 按 UA 拦人**：`p1/p2.music.126.net` 对 Dart 默认的 `Dart/3.x (dart:io)` 一律 403，带浏览器 UA 才 200。采样失败被 `catch` 吞成 null → 回落 `CoverPalette.fallback`（朱红 `0xFFE23A4A`），于是「换歌不变色」看着像染色没写。`CoverSampler.fromUrl` 现在显式带 `_kCoverUserAgent` + `Referer: https://music.163.com/`。

<a id="dock-two-states"></a>

## 底栏两态：普通「迷你条一行 + 满宽四格」 / 紧凑「圆 + 迷你条 + 搜索圆 同一行」（`lib/core/dock_compact.dart`）

MeiloX 的底栏下翻时不是「隐藏」，也不是「整条缩成一颗圆」，而是**整簇矮一半**：普通态迷你条独占一行、
下面满宽四格；紧凑态四格收成左侧 60 的圆，迷你条滑到同一行中间成为胶囊，右侧搜索圆不动 —— 三者同中心线，
整簇从 118 矮到 60（m20026 真实形态；第一版只做「一颗圆 + 搜索圆」被用户一句「你理解错了吧」否掉，形态见
[milestone b195] MeiloX `MainActivity.kt:1418-1426` 与 `MiniPlayer.kt:172`）。

| 值 | 含义 / 为什么 |
| --- | --- |
| 容器高 `dockMiniHeight + gapTight + dockHeight` = 50 + 8 + 60 = **118** ↔ `kDockCompactDiameter` **50** | Shell 的 `AnimatedBuilder(animation: _dockMorph)` 把 `hostHeight` 从 118 lerp 到 **50**；播放条恒 50 且恒贴容器顶端，合并态行高就是 50、贴顶即与两颗圆同高；导航栏自己按 morph 从 60 收到 50（`MeiloDock` 里的 `dockHeight`），dock 恒贴底 |
| `dockCompactMiniBounds(gap)` = `(left: 50 + gap, right: 50 + gap)` | 紧凑态胶囊的左右内缩，**两侧对称**：都让出「紧凑圆 + 一道缝」= 58（圆外径 = 迷你条高 50）—— 以前右边只让 60（= 当时的圆外径、没缝），实机看是胶囊贴着搜索圆、左边却空 8dp |
| `kDockCompactDiameter` = `MeiloSkin.dockMiniHeight` = 50 | 合并态的圆外径 = 迷你条高（2026-11-23 YG：「合并也变成 50」）。它是常驻挂载、只做透明度交叉的**固定尺寸**件，不存在逐帧压小玻璃那一帧白。搜索宿主宽度同值 |
| 圆角 = **正圆** | 导航栏给库传 `radiusDock`（= `GlassDefaults.capsuleRadius` 哨兵 9999，库在 `>= capsuleRadius` 时把半径原样喂给 shader 的 SDF，果冻撑开那一刻也不会退回圆角盒子）；迷你条在 `_MiniStrip` 里按 `height / 2` 夹圆角。2026-11-23 之前导航栏还是 26dp 的圆角矩形 |
| `kDockCompactFadeStart` 0.74 → `kDockCompactFadeEnd` 0.98 | 淡出比收缩晚起步，收缩前半段标签还在，避免「一边缩一边闪」 |
| `dockIndicatorAlpha(p)` = (1 − 1.5p).clamp(0, 1) | 指示块在 p≈0.667 归零，最先消失 |
| `dockTabAlpha(p)` = (1 − 1.35p).clamp(0, 1) | 四格在 p≈0.74 归零 |
| `dockTabScale(p)` = (1 − p).clamp(0.82, 1) | 未选中图标缩到 0.82 地板 |
| `dockLateIconScale(p)` = lerp(1, (22 / 28) / 0.82, late) | 让 `28 × 0.82 × late(1)` 正好等于 `kDockCompactIcon` 22 —— 选中那枚最终与搜索键同口径 |
| `_kDockMorphSpring` mass 1 / stiffness 350 / damping 30 | 与库组件收窄药丸用的是**同一条** `TabBarSearchableLayout._kSpring`：胶囊左右边界与药丸宽度吃同一套物理，中途继承速度。`kDockCompactDuration` 320ms 只剩「初始 duration」，`animateWith` 时由弹簧接管。以前是 320ms `easeOutCubic`，两条节奏落点相同、中间几十毫秒对不齐 |
| `kDockTopSlop` 2 / `kDockMergeAfter` 24 | 位置阈值（`dockPosIntent` 用）：距顶部 ≤2 算「停在顶部」→ 摊成两行；≥24 才算真翻出去 → 并成一行；中间是不动区，轻碰与几像素抖动不会让底栏来回跳 |
| 迷你条在形变里**不变形** | `MiniPlayerCapsule` 的 `height` / `coverSize` 由 Shell 传入（底栏里 = 50 / 32），形变期间不变；`compactProgress` 已整体删除（m21114），胶囊子树形状恒定 —— 于是父级 `AnimatedBuilder(child:)` 能把它当缓存，不再逐帧重建 `CoverArt` / 排版 / 玻璃层。位置与留白都由父级 `Positioned + dockCompactMiniBounds` 给 |

> 2026-11-18：三处高度统一为 60 —— 播放条、导航栏、合并后的圆。此前播放条是 44，压着 60 的导航栏，合并后也是一高一矮。
> 封面随之放大到 36（36 / 60 ≈ 0.6），形变期间胶囊不再需要下移居中（top 恒 0）。
>
> 2026-11-23（YG：「播放条 56 → 50 看一下；导航栏和播放条的圆角都改为正圆」）：播放条再压一档到 **50**
> （= 60 的 5/6），合并态 `miniTop` 0 → 5 居中在两颗 60 的圆之间（同日随后改成整簇 50，见下条），整簇 **118 → 60**；封面随之
> 缩到 **32**（= 50 × 0.64，与 44 条上 28 的比例同口径），上下各留 9dp。圆角这一项两个控件都改成**正圆**：导航栏把 `radiusDock` 换成库的胶囊哨兵
> （`GlassDefaults.capsuleRadius` 9999，`>=` 时 shader 直接把半径当 SDF 用，果冻撑开也不露直边；
> 写死半高 30 只在静止时是圆），播放条原本就是 `height / 2`，50 下即 25。
>
> 2026-11-23（YG：「调整一下封面的大小和位置，不要超出了」）：50 高的条上，写死 **8dp 内距 + 36 的封面**，
> 四角离左端弧线只剩 **0.24dp** —— 玻璃自己的边缘高光一压，读起来就是封面画到玻璃外面去了。
> 现在封面缩到 **32**（0.64 比例，与 44 / 28 同口径），左内距改由 `miniCoverInset(height, coverSize)`
> 按半圆反解（`lib/core/dock_compact.dart`）：四角落在「半径 r − 4dp」的安全圆内，50 / 32 → **11.4dp**。
> 正文起点 `11.4 + 32 + 10 = 53.4`，和改之前的 54 只差 0.6dp，文字不跳；垂直方向由 Row 居中，
> 上下各 9dp（原先那层 `Padding(vertical: 4)` 已删）。`test/dock_compact_test.dart` 钉公式，
> `test/mini_player_test.dart` 钉实际渲染出来的封面四角。
>
> 2026-11-23（YG：「缩小的时候高度都是一样吗。我感觉不一样啊」→ 同日拍板：「合并也变成 50 吧。
> 就是导航栏缩小成和播放条一样高的」）：合并态从此**整条 50** —— 播放条恒 50、恒贴容器顶端，
> 导航栏自己按 morph 从 60 收到 50（`MeiloDock` 里的 `dockHeight`），两颗紧凑圆外径也 = 50
> （`kDockCompactDiameter` 直接引用 `MeiloSkin.dockMiniHeight`，圆在当帧行高里居中），
> 左右内缩 50 + 8 = 58，整簇 **118 → 50**。
> 中途试过一次反方向（把胶囊长到 60 与圆同高），同日被否 —— 要的是「导航栏缩小」，不是「播放条长高」。
>
> 2026-11-19（YG：「播放条太高了，确定和底部导航的一样高吗」）：等高不是数值问题是轮廓问题 —— 60 高的播放条两端全是胶囊、里面还塞着封面和两行字，跟导航栏并排时读起来像第二根导航栏。播放条压到 `dockMiniHeight` **56**，导航栏与紧凑圆仍 60；合并态靠 `miniTop` 0 → 2 居中在那两颗圆之间，整簇 **124 → 60**。封面保持 36（36 + 上下各 4dp 内距 = 44，在 56 里上下各留 6），比例没动。`test/mini_player_test.dart` 那条断言也随之从「与导航栏同高」改成「矮一档」，并钉住 56 < dockHeight。
>
> 2026-11-17（用户比对参考机截图）：合并全程**不缩小** —— 紧凑圆外径 = 展开态药丸高 60，
> 外层 `SizedBox` 行高固定 60，不再 lerp 60→44。以前的写法是外层按 320ms 收高、组件内部玻璃按 200ms 收高，
> 两条几何不同步，翻转那一帧药丸被外层盒子裁掉一截，背景从缺口透出来 —— 就是一帧白。
>
> 形变曲线也统一了：`_dockTo()` 用 `SpringSimulation(mass 1 / stiffness 350 / damping 30)`，与库内部收窄药丸的弹簧同参，
> 胶囊边界和药丸宽度同一条物理，不再一个走缓出、一个走弹簧。
>
> 最后一层也换了：**紧凑态不再走库的 `minimized` 分支**。库在 `minimized` 由假变真时会把整棵子树换成另一块玻璃
> （`if (isSearchActive)`），新面首绘偶发一帧白。现在 `MeiloDock` 里库组件**始终 `minimized: false`**，紧凑态用我们自己的两颗
> `navGlassShell` 圆（选中 Tab / 搜索，key：`dock-compact-tab` / `dock-compact-search`），外径恒 60、与迷你条同材质，
> 只随 `morph` 做透明度交叉；两端 opacity 0/1，Flutter 在 0 时直接跳过绘制，静止态只有一棵玻璃面在跑。
>
> 交叉是**分段**的：`0 → 0.55` 只让四格退场（`_kDockBarFadeOut`），`0.55 → 1` 才是紧凑圆淡入（`_dockCircleOpacity`）。两层玻璃永不同时在场，
> 视觉上是「四格先收干净、圆再落位」，中间那段胶囊比导航栏矮一档，合并落位时下移 5dp 居中（`miniTop` 0 → 5）。
>
> 2026-11-18：紧凑态左右缝对齐 —— 胶囊与左侧导航圆、右侧搜索圆各留 8dp（`dockCompactMiniBounds` 两边都算 60+gap）。

自绘版当年把 `_DockTabs` 从等分 `Row(Expanded)` 改成 **Stack + 逐格 `Positioned.fromRect`**（现已随组件化删除）：等分排布表达不了
「选中格脱离排布、自由滑到圆心」，所以每格矩形由 `dockTabRect(...)` 给，选中格的 left 由
`dockTabCenter(...)` 直接算（p=0 等于等分中心，p=1 等于 `surfaceWidth / 2`）。

状态只有两个（`_ShellState._dockCompact`），滚动只翻转它、不存像素进度：`_onPageScroll` 只认纵向
`ScrollUpdateNotification`，且**只在状态翻转时**改目标值 —— 滚动每帧都发通知，无条件 rebuild 会让整个
Shell 每帧重建。块子/图标的连续量归库组件，Shell 只给一条 `_dockMorph` 进度。

### 位置决定形态，不看方向（2026-11-17 用户口径）

旧的「delta > 0 收、delta < 0 展开」是按手势方向翻的：往上滑（内容往下回）就把底栏顶成两行，
手势和形变反着来。现在的口径只有**位置**：

- 停在本页顶部（`pixels - minScrollExtent ≤ kDockTopSlop` = 2）→ 展开成两行（迷你条独占一行 + 满宽四格）；
- 离顶部 ≥ `kDockMergeAfter` = 24 → 并成一行（左圆 + 迷你条 + 右搜索圆）；
- 两者之间是**不动区**：手指轻碰、内容几像素抖动都保持现状，不会来回跳。

纯函数是 `dockPosIntent(pixels, min, compact)`。累积器、单帧闸门（`kDockScrollThreshold` / `kDockScrollDistance`）、
`dockScrollShouldSample` 全部删除：位置本身就是绝对值，不需要「攒位移」，也不必区分手指在拖还是惯性在跑 ——
惯性滑到顶照样会摊开，滑到底的过冲只会读到「不在顶部」，不会再被误判成「往回翻」。
紧凑态下四格 `onTap` 全部指向 `onExpand`（点任何位置只是展开，不切页），与 MeiloX 一致；点搜索圆钮仍直进搜索；
切 Tab / 翻页时强制展开（`_onTabSelected` 里 `_dockCompact = false`，morph 回 0）。

> 自测手势的两个坑：① 列表本身不够长（如设置页）不产生滚动通知，底栏不会收 —— 挑首页/发现这种长列表；
> ② 深色不是
> `cmd uimode night yes` 能切的（App 内主题模式存了手动值），得进「设置 → 外观 → 界面主题模式」点一下循环
> （点一次直接轮换 + toast「主题已切换为：深色模式」，没有 sheet）。

实拍四宫格 `shots/ck2_deliver.png`（浅/深 × 普通/紧凑 + 两条紧凑态放大）；
单张 `shots/ck2_10_light_normal.png`、`ck2_11_light_compact.png`、`ck2_40_dark_normal.png`、`ck2_41_dark_compact.png`。

## 玻璃透度与「形变期间别重采样」（m21114）

三条实机反馈（迷你条玻璃太实 / 展开与缩放卡且慢 / 下一首灰）里，前两条是同一件事的两面：
画面里所有贵的东西都得在动画期间让路。

| 量 | 值 | 为什么 |
| --- | --- | --- |
| 迷你条容器色 | ~~单开一档 α0.24/0.26~~ → **与底栏同一档，最终取 0.64 / 0.54** | 单开薄 α 是 m21498 的临时办法（两条一比就不像同一种玻璃，已撤回）；m21114 曾把整档薄到 0.25，浅色上线后读成「透明」，2026-11-02 回填上游档位，仍然共用一个壳 |
| 迷你条兜底 `BackdropFilter` σ | ~~6 → 12~~ → **已删** | 兜底模糊只为了给薄容器补对比。容器回到同档后不再需要，删掉也少一层全屏重采样 |
| 播放页背景模糊 σ | 45（`now_playing_backdrop.dart`）/ 64（`play.dart` 封面） | 两处都压在 `PlayerSheetTransition` 缩放 + 裁剪的子树里，形变期间每帧重采样，最贵 |

### 两条导航玻璃共用一个壳（m21498）

底栏与迷你播放条是同一种材质，但叠层一旦在两处各写一遍就会漂。m21498 用户把两条摆在一起比时，
两处差着四层：容器色单开一档薄 α、迷你条多铺一层 σ12 兜底模糊、又少了边缘高光与 15dp 投影。

现在壳只在一处：`lib/core/nav_glass_shell.dart` 的
`navGlassShell({dark, settings, radius, child, width, height, quality, flat})` —— 非 flat 分支里
**只有一个 `GlassContainer(quality: quality, useOwnLayer: true, settings: settings)`**：投影、容器色、
内阴影、边高光、体色压暗全在 settings 字段里，壳自己不画任何一层。
底栏药丸、搜索圆钮、迷你条**都调它**，参数只剩尺寸与圆角；各自的 child 里不许再手写材质。

`test/glass_consistency_test.dart` 钉住这件事：壳里只有一颗 `GlassContainer`，且
`blur / blurWeight / saturation / frost / frostOpacity / frostClamp / frostWeight / thickness /
refractiveIndex / lensModel / chromaticAberration / lightIntensity / fresnelStrength / edgeAbsorption /
rimShade / rimLight / glassColor / bodyMode / shadow` 逐项断言；flat 时只剩 `FlatNavSurface`、一颗玻璃都不许有；
底栏的 `GlassTabBar.settings` 与迷你条的 `GlassContainer.settings` 必须同一档 —— 谁再往一边手写薄 α，直接红。

### 形变期间的三条减法（同一轮，针对「点展开和缩放都很卡」）

动画里每帧都要做的事情一共只有三件：改几何、重画玻璃、画内容。前两件省不掉，能省的只有
「把本来不必重算的东西也重算一遍」那部分。这一轮去掉的就是三笔重算：

| 减法 | 之前 | 现在 | 为什么省 |
| --- | --- | --- | --- |
| 播放页内容淡入 | `Opacity(opacity: content, child: page)` | 页面照常不透明绘制 + 一层 `ColoredBox(backdrop, α = 1−content)`（`playerContentVeil`） | `Opacity` 每帧给整页（封面 `BackdropFilter`、玻璃卡、长列表）开一次 `saveLayer`；底色遮罩是普通混合，不建层。内容本来就是往 backdrop 色里淡出去，两种做法在纯色底上出同一张画 |
| 内容在 0.3 之前 | 仍建整棵页面，只是 α=0 | `content <= 0.001` 直接 `SizedBox.shrink()` | 展开头 30% 只该有玻璃在动，页面不必跟着画 |
| 底栏两态 | Shell 一条 tween + `MeiloDock` 内部又一条 `TweenAnimationBuilder` | Shell 只产一条 `_dockMorph`；底栏读成 `minimized: p >= 0.5` 并 lerp 行高（60↔44），折叠后的图标/指示器形变归库组件 | 两条插值各跑一遍同一条曲线 = 同一个动作算两次；现在只有一条进度的来源 |
| 播放页重建 | 外层 `ListenableBuilder(listenable: AppState)`，播放时每 200ms 重建整页 | `DeferredRebuild(defer: playerSheetAnimating)`：形变期间只记账，形变结束补一帧 | 展开只有半秒，这半秒里进度条不需要动；否则形变里还要插进两三次整页重绘 |

`test/player_sheet_test.dart` 钉住前两条（`playerContentVeil` 的取值、0.3 前不画页面、0.6 时
没有 `Opacity` 层）；`test/deferred_rebuild_test.dart` 钉住第三条（形变中通知被攒住、结束后补一次、
换 `listenable` 时监听跟着换）；`test/dock_compact_test.dart` 钉住底栏几何。

**形变期间把模糊收成 0**：`lib/core/anim_scope.dart` 只有一个 `ValueNotifier<bool> playerSheetAnimating`，
由 `_ShellState._playEnter` 的 listener 写（只在值翻转时写一次）。`now_playing_backdrop.dart` 与 `play.dart`
把 `ImageFiltered` 包进 `ValueListenableBuilder`，busy 时 sigma 给 0 —— Skia 对 σ0 走恒等，等于整条模糊管线在
展开那 400ms 里不存在；动画一结束 notifier 翻回 false，σ45 立刻回来（实测 `shots/pf_03_player.png` 背景模糊正常）。

**形变期间别重建子树**：早年底栏那条 `TweenAnimationBuilder` 在 builder 里新建 `MiniPlayerCapsule`
（`CoverArt` + 排版 + premium 玻璃层），每秒 60 次；当时把胶囊提到 builder 之外走 `child:` 缓存解决。
2026-11-05 换成库 `GlassTabBar` 后这条 `TweenAnimationBuilder` 已不存在，只剩 Shell → 组件的一条进度。

> 帧率别拿 `screenrecord` 量：雷电模拟器上它把帧间隔压成 16.8ms / 200ms 两档，新旧包测出来一模一样
> （当时的逐帧脚本已随产物清理，结论：screenrecord 不可信）。`dumpsys gfxinfo` 对 Flutter 也恒为 0 帧。

## 流体背景：封面色浆铺在一张会扭的网格上（`lib/ui/mesh_backdrop.dart`）

播放页第一层是它。链路四段：

1. **色浆** —— `loadAlbumTexture(url)`（`lib/mesh/album_texture.dart`）经 `CoverCache` 读盘、解码、盒式降到 32×32，再跑六步调色（对比 0.4 → 饱和 3.0 → 对比 1.7 → 亮度 0.75，全程 float 不中间 clamp）+ 四趟半径 2 盒式模糊。32×32 是源码的 `size`：色浆本来就该糊成一团色块。
2. **网格** —— `BhpMesh.build(BhpMesh.pickPreset(Random(seed ?? url.hashCode)))`（`lib/mesh/bhp_mesh.dart`）：五组手调控制点里挑一组（八成预设、两成程序化），用 `_kH` Hermite 基解 BHP 曲面，`gridW = (cpW−1)·n`；`kMeshSubdivision = 50`（源码 `MeshSubdivisionKey`）于是 200×200 网格 = 40000 顶点。
  2026-11-07 由 32 提到 50：32 段单格 5.6px，色带交界那条波浪会露折线；50 段 3.6px 是软的。代价是每帧重算 uv 从 128KB 涨到 320KB（4096 个 float 变 40000×2），中端机仍在 1ms 内。
3. **时间** —— `Ticker` 只在 `playing && !staticMode && !Motion.reduced(context)` 时跑，dt 钳到 0..0.1s 再乘 `flowSpeed`（默认 `kMeshFlowSpeed = 0.25`）；暂停或**静止模式**就冻在当前角度；`_token` 防换封面竞态。
   `staticMode` 对应源码 `MeshStaticModeKey`，开关在 设置 → 外观与界面 → **动态背景静止模式**（`AppState.meshStatic`，落盘 `set.meshStatic`）。
4. **画** —— `_MeshPainter`：黑底 → `drawVertices` → 五档暗角。

### 旋转发生在纹理坐标上，不在 shader 也不在 canvas

源码 AGSL 是逐像素算 `finalUV = rotate(uv − 0.2, time · 2) + 0.5`。这里把同一个公式算在**每个顶点的 uv** 上：

```dart
final edge = image.width.toDouble();   // 32：纹理坐标必须落进纹素空间
final theta = time.value * 2;
final cosT = math.cos(theta), sinT = math.sin(theta);
for (var i = 0; i < count; i++) {
  final u = mesh.textureCoords[i * 2] - 0.2;
  final v = mesh.textureCoords[i * 2 + 1] - 0.2;
  uvs[i * 2]     = (u * cosT - v * sinT + 0.5) * edge;
  uvs[i * 2 + 1] = (u * sinT + v * cosT + 0.5) * edge;
}
```

三角形内 uv 是线性插值、旋转本身就是线性变换，所以「逐顶点旋转」与「逐像素旋转」数学等价；
双线性交给 `Paint..filterQuality = FilterQuality.medium` + `ImageShader(mirror, mirror, identity)`。
每帧只重算 40000×2 个 float（约 320 KB），几何按画布尺寸缓存一次（`_positionsFor`）。

三条死路都是实测撞出来的，别再走：

| 试法 | 结果 |
| --- | --- |
| `ui.ImageShader(image, mirror, mirror, rotationMatrix.storage)` 每帧换 local matrix | Impeller（Vulkan）在 `drawVertices` 上不认这个矩阵：`paint` 每帧都跑、`time` 也在前进，画面一动不动 |
| `textureCoordinates` 直接给 0..1 | 只采样到左上角极小一块，整屏一片纯色 —— 必须是纹素空间（× 32） |
| `canvas.rotate` 转几何 | 转的是整块四边形，旋转后只盖住约 70% 屏幕，四角露黑三角 |

### 几何与纹理必须分开

`_positionsFor(size)` 用 `mesh.positions`（BHP 变形后的几何），uv 用**未变形**的 `mesh.textureCoords`。
混用会让鼓包把图案一起拧掉 —— 变形是给屏幕看的，不是给色浆看的。

### 与 MeiloX 的差异

- **音频频谱响应 —— 唯一没搬的一项**：源码按低/中/高频抖 scale/contrast/saturation（「低音一沉背景跟着胀」）。`just_audio` 只给得出 `androidAudioSessionId`，拿频谱要么走 Android `Visualizer`（要 `RECORD_AUDIO`，听书 App 不接受这个权限）、要么自己解 PCM 跑 FFT —— 两条都不划算，取常数 1.0。
- **1/255 dither —— 已落地**：`buildDitherNoise()` 预生成一张 64×64 的 `128±1` 灰噪，铺屏时 `TileMode.repeated` 平铺、走 `BlendMode.overlay`。overlay 在 0.5 附近近似恒等，所以它只把亮度抖动 ±1 级：32×32 色浆放大后的色带被打断，4× 放大看也看不出颗粒。放在网格之后、暗角之前（暗角是刻意压暗的，抖动要打断的是色浆）。
- **暗角**：五档纯黑 `0x00/0x10/0x33/0x56/0x66`，stops `0.375/0.53125/0.6875/0.84375/1.0`，半径 0.8，与源码同值。

### 实测

- 播放中相邻帧（间隔 3 s）整屏平均差 **5.8 / 6.25**（0–255），差异 bbox 全屏 → 确实在流动。
- 暂停后两帧差 **0.0**、bbox 为空 → 冻结正确。
- 浅色主题下播放页仍走封面 deep 色，背景偏暗（设计如此，白字才压得住）。

## 封面为什么必须先落盘（`lib/cover_cache.dart`）

`third_party/audio_service` 的 Java 侧只解码 `file://` 与 `content://`
（`AudioService.java:187-259`）。http 的 `artUri` 它不认，HyperOS 于是回落成应用图标，
通知和超级岛上露出一块白方块。

所以 Dart 侧先把封面下成缓存文件（`CoverCache.pathFor(url, budget: 3s)`），
再把路径塞进 `extras['artCacheFile']`。缓存命中走 Map `_hits`，
失败有 1 分钟冷却 `_missCooldown`，避免弱网时每帧重试。

落盘前还会过一道 `_squareify`（`lib/cover_cache.dart:120`）：源图非正方就中心裁成
512×512 再覆盖写回。原因是系统媒体卡按原图比例给图槽，竖版封面（回声的 361×448）
会把图槽压窄、文字列整体左移，看着比音乐 App 挤。解不出图时原样返回，
美化封面不拿丢封面当代价。

## 提示条与定时表

- `lib/ui/toast.dart`：全局 `toastMsg`（`ValueNotifier<String>`）+ 2.1s 自动收起，
  与 web 版 `#toast` 单例同构。必须放在 `Stack` 最上层。
- `lib/ui/sleep_sheet.dart`：点哪一档就是哪一档，滑掉不改设置。自定义输入夹到 5–180 分钟。
- `lib/ui/sheet.dart` 的 `SheetPlate`（现在是 `IosSheetPlate` 的兼容壳）：抽屉底色
  一律全不透明纸面 —— 暗场墨底（播放页）、亮场纸底（设置页），内容区不铺玻璃。
  选集 / 换源 / 定时三张表的 ThemeData 由它导出的 `sheetTheme(dark)` 统一给。

## 页面结构

| 页面 | 文件 | 要点 |
| --- | --- | --- |
| 发现 | `lib/ui/discover.dart` | 编辑式推荐流：沉浸主推 → 题材 / 榜单 / 名家 → 猜你喜欢。页标题固定在滚动区外，取不到数据时是纸面卡 + 填充按钮 + 「先去书库」，骨架不跟着数据一起消失。续播**不在这里**，底部常驻播放条已经是全天候续播入口 |
| 搜索 | `lib/ui/search.dart` | 62dp 折叠顶栏（滚过 56dp 标题淡出、关闭 ✕ 常驻）+ `IosLargeTitle` + `IosSearchField` + 横滑药丸（全部 + 源站当前热词），结果走 `IosSectionHeader` + `IosGroupedCard` + `IosListRow`。未输入时给三段现成入口：历史搜索 / 试试这些（8 个种子词）/ 按题材（`SliverCategoryGrid` 两列渐变色块，12 个顶级栏目，照 MeiloX 的浏览分类），不留白纸 |
| 书库 | `lib/ui/shelf.dart` | 听书模式两个子档：历史 / 我喜欢，冷启动要 `onEnsureBook` 补库。音乐模式不再把歌平铺在外面，只留七行入口（最近播放 / 我喜欢 / 我的歌单 / 我的收藏 / 收藏的专辑 / 收藏的歌手 / 收藏的歌单），点进 `MusicListPage` 二级页 |
| 播放 | `lib/ui/play.dart` | 转盘、底部四枚纯字形按键（无玻璃圆底）、小幅下拉回弹不退出。书名允许两行（源站书名常带演播者前缀），纯数字回目名统一成「第 N 回」，与下方回次胶囊同一套写法。时间行右端可点：在 `-05:00`（剩余）与 `完 23:45` / `明 00:03`（预计播完）之间切换，睡前场景用得上。竖屏时封面贴底对齐（`hug`），高屏机上不再在封面与书名之间留一个大洞；封面越亮，压在其上的三段黑幕越重（`playScrimAlphas`），白底封也能保住白字对比度 |
| 设置 | `lib/ui/settings.dart` | 一级**六组**（`SettingsGroup`：账号 / 播放与歌词 / 外观与界面 / 下载与缓存 / 数据与存储 / 服务与支持）一屏目录，除账号置顶外与 MeiloX 同序；内容模式开关已下线（听书入口在搜索页「听书」胶囊）。开关全收进二级页，二级页全是 `IosGroupedCard` + `IosListRow`（控件在 `lib/ui/ios/kit.dart`）。行首图标是裸字形 `IosGlyph`（26dp 盒 + 22dp 字形，色一律正文墨色 `MeiloSkin.text`，**不取强调色**；`IosIconTile` 34dp 方片只留给弹层），红字只留给右侧动作，行文字与行间发丝线共享 62dp 左缘（见「设置栈的对齐」）。六组都报当前值：`1.0x · 续听开 · 跳片 0/2` / `深色模式 · 环境光开` / `预加载 2 首 · 38 MB` / `历史 16 · 收藏 0` / `1.0.0 (46) · 音源 20 条` |
| 全部书目 | `lib/ui/all_books.dart` | 点「查看全部」的落点：`IosLargeTitle` + 全屏列表（`IosListRow`，封面 54、标题两行截断、副标「演播者 · N 回」，行间内缩发丝线，不套分组卡 —— 分组卡是设置/表单的样子，整屏书目在 AM 里也是素列表）。**不能**落进收藏夹 —— 那是「我的书」 |
| 歌单详情 | `lib/ui/music_playlist.dart` | 封面 148 + 歌单名 + 简介 + 「播放全部」（强调色胶囊）+ 曲目 `IosListRow`。「播放全部」走 `adoptMany` 一次收编整张歌单，不这么做待播里除当前曲全是「未知曲目」 |
| 账号与缓存 | `lib/ui/account_page.dart` / `lib/ui/cache_page.dart` / `lib/ui/source_rules_page.dart` / `lib/ui/subsonic_page.dart` | 四块嵌在设置二级页里的面板，容器一致：`IosGroupedCard` + `IosListRow`，动作放行尾文字（「登录」/「不可用」/「清空」），表单放行内右对齐输入 |

## 音乐库：六行入口 + 二级列表（2026-11-02）

库页原来把「最近播放 / 我喜欢 / 我的歌单 / 我的收藏」四段直接铺成歌行，一进库页就是一片长列表。现在这些收成**七行入口**（原来的四段 + 后加的「收藏的专辑」「收藏的歌手」「收藏的歌单」），点进去才是列表；行本身照 MeiloX 的 `GlasmioListRow`（`gui/IosLists.kt:100-181`，规格见 [meilox-src/04-theme-settings.md](meilox-src/04-theme-settings.md) 5.2）：

| 量 | 值 | 出处 |
| --- | --- | --- |
| 行高 | **52**（无副标那一档；有副标才是 68，这一页不写副标） | `IosLists.kt:119` |
| 左右内距 | **16** | 同 `IosPageHorizontalPadding`（`GlassTokens.kt:29`） |
| 图标 | **23**，`tint = accent` | `IosLists.kt` 显式传 23（其它自绘行 24） |
| 图标→文字 | **12** | 同规格表 Spacer |
| 标题 | `body` **17/22**、单行 Ellipsis | |
| 尾标 | disclosure，chevron **17** | 右侧 `Row(spacedBy 16)` 末格 |
| 分隔线 | 1dp，画在文字列顶部 → 左端自然内缩 23+12=35（页面坐标 16+35=51） | 同规格表 |

所以「文字和图标怎么对齐」的答案就是：**一行字、垂直居中、字左缘 = 图标右缘 + 12**，不写第二行。七行分别是：

| 行 | 落点 | 点下去没内容时 |
| --- | --- | --- |
| 最近播放（`AppIcons.history`） | `MusicListKind.recent` | toast「还没有听过的歌」 |
| 我喜欢（`AppIcons.heartOutline`） | `MusicListKind.liked` | 未登录 toast「在设置 → 账号 登录网易云」 |
| 我的歌单（`AppIcons.playlistPlay`） | `MusicListKind.playlists` | 同上一句；登录了但空 → toast「账号里还没有歌单」 |
| 我的收藏（`AppIcons.favoriteFilled`） | `MusicListKind.favorites` | toast「还没有收藏的歌」 |
| 收藏的专辑（`AppIcons.playlistPlay`） | `MusicListKind.favoriteAlbums` | toast「还没有收藏的专辑」 |
| 收藏的歌手（`AppIcons.musicNote`） | `MusicListKind.favoriteArtists` | toast「还没有收藏的歌手」 |
| 收藏的歌单（`AppIcons.playlistPlay`） | `MusicListKind.favoritePlaylists` | toast「还没有收藏的歌单」 |

四条硬规则：

1. **页面上不写演示文字**：数量、登录引导、空态说明一律不进这一页 —— 数量归二级页、去哪儿登录归设置页，点不动就用 toast 说。也因此不再把整页切成「还没有听过的歌」那种说明页：七个入口永远在。
2. **点不动的行也要像一行**：不再传 `onTap: null` 把整行降级成灰字，而是照常可点、落地给一句 toast；引导是**交互结果**，不是版面装饰。

3. **载荷不进 AppState**：`MusicListRequest` 只把账号两档（`liked` / `lists`）从 `ShelfView` 带进图层，本地两档（最近播放 / 收藏）由二级页自己问 `AppState` —— 收藏与历史本来就在 state 里，没必要复制一份。
4. **点一首要把整份列表入队**：`enqueueSongs(state, list, song)`。歌是单集专辑，只 adopt 那一首的话放完就没有下一首；顺序与用户在列表里看到的顺序一致，指针落在点中的那首。

字形上「我喜欢」用空心心形（`AppIcons.heartOutline`）、「我的收藏」用实心星（`AppIcons.favoriteFilled`）。角色层把 `favorite` / `favoriteFilled` 都映射成星，两行并排会读成同一个入口 —— 所以这两行按语义单挑字形，不走角色层。

二级页顶栏照 `AllBooksView`：62dp 返回栏 + 大标题折叠 + 右上计数（「N 首」/「N 个」）。空态不是白纸，四档各有一句实话（例如收藏档「还没有收藏的歌」）。

## 音乐模式的播放页（`lib/ui/now_playing.dart`）

听书模式的播放页（`lib/ui/play.dart`）一行没动；`AppMode.music` 走的是另一套，
版式照 Apple Music 摆，尺寸全部在 `lib/core/am_layout.dart` 里，页面里不写字面量。

| 量 | 值 | 出处 |
| --- | --- | --- |
| 抓手 | 58×4、白 α0.30（浅底黑 α0.22），命中区 44 | MeiloX `AppleMusicPlayer.kt:407-417`；`AmHandle` |
| 封面左右内缩 / 圆角 | 26 / 12 | MeiloX 的 `artworkInset` / `AppleMusicDimensions.kt:7`；8dp 在深底上像刀切 |
| 封面最大高度 | 视口高 × 0.52 | 保证标题 + 进度条 + 传输键在小屏也排得下 |
| 封面上沿到标题 | 28 | |
| 标题 / 歌手 | 18 w700 / 17 w400 α0.40 | 22/22 时两行一样重，扫过去分不出谁在说话 |
| 标题行两颗钮 | 命中区 34、**无底盘**、图形 24（星）/ 22（更多）、白/黑 α0.8、间距 12 | MeiloX `Title.kt:118-172`（无底色 34dp 命中区、图标 24/22、White α0.8）；早先的 40dp 磨砂圆片 2026-11-06 撤掉 —— 纯色封面上那圈灰比不垫更脏 |
| 进度条静止 / 按下 | **7dp / 12dp**（画布 14，**没有拇指**）；按下 spring(ζ0.6 / stiffness 200)：轨道 7→12、整块 ×1.05；未播 α 0.30→0.40、已播 0.60→0.80、时间字 0.45→0.62 | MeiloX `AppleMusicProgressSlider.kt:99-114, 220-234`：只画两段矩形（未播 White α0.5、已播纯白）再乘 trackOpacity 0.6/0.8；**整条只 clip 一次、半径 = 条高/2** → 常态两端是半圆（视觉上的「椭圆头」），已播段右端是平口，**没有拇指** —— 位置就是已播白段的那条边；命中区 28 只是给手指 |
| 进度条松手 | 松手才 seek：一次 `heavyImpact` 触感 + 1000ms pendingSeek 锁（位置流追到 400ms 内即放行） | 源码 `HapticFeedbackType.LongPress` + pendingSeek 1000ms。按下只变粗不 seek —— 早先 onTapDown 直接跳，手指一碰歌就跑了 |
| 时间行 | 高 22（min）；左「已播」12 w500、右「-剩余」11 w700；文字 α0.45、按下 0.62 | 源码 `heightIn(min = 22.dp)`、左 12sp Medium、右 11sp Bold、opacity 0.45→0.62 |
| 时间行中间的胶囊 | 11sp、内距 8×2、深底白 α0.10 / 浅底黑 α0.06 | 源码那个位置是「高品质」，我们挂音源名（`AmSourceChip`） |
| 运输行高 | 84 | 一行装下三个键，两侧各留 4 份空白、中间三键各 10 份 |
| 字形盒 / 命中区 | play·pause **64**、上一首·下一首 44 / 命中区 64 | 字形的「盒」不是拍脑袋：MeiloX 的暂停条实测 42.5dp、播放三角 37.5×42.5，对应盒 64（`pauseBarHeight 0.665 × 64 = 42.6`）。我们原来用 44 的盒，画出来只有 29 高，同屏一比小一号。切歌三角仍走 44 盒（两侧墨高实测 16，与 MeiloX 完全一致） |
| 底部动作条 | 48 高、整行 α0.5，次序 **歌词 / 播放模式 / 待播清单**；选中态 = **实心字形 + accent、α 回到 1.0**（其余两颗 0.5） | 次序 `PlayerActionToolbar.kt:95-103`（LYRICS / PLAY_MODE / QUEUE）；选中态 2026-11-07 按实拍口径定：`quote.bubble` → `quote.bubble.fill` 那一档就是「实心字形 + 提亮」。源码 `:251-292` 另有「36dp 白圆 + DstOut 抠字」的**开启态**，那是给睡眠定时这类长驻动作的，本页现在没有这类动作，未启用 |
| 歌词态小封面格 | 68（圆角 10）、左右内缩 28.5、距抓手 14、封面与文字间 12 | `AmTitleRow.coverSlot` / `coverGap`（**同一个 `AmTitleRow` 从主态一路长成这样**，不是另一块） |
| 歌词态标题 / 歌手 | 16 w700 / 15 w400 α0.40 | 比主态小一号：这一态的主角是词；字号由 `AmTitleRow` 从 18/17 插值下来 |
| 队列行高 / 行封面 | 56 / 40 | |

### 与 Apple Music 的最后六条差距（2026-11-06，「全做」）

上一轮把进度条粗细改对（4→7，按下 12）之后，逐条比对源码还差六处，全部照源码补齐：

| # | 位置 | 实现 | 源码依据 |
| --- | --- | --- | --- |
| ① | 进度条按下 | spring(ζ0.6 / stiffness 200)：轨道 7→12、**整块**（轨道 + 时间行）scale 1.0→1.05、轨道 α ×1.333（0.6→0.8）、时间文字 α ×1.378（0.45→0.62）。整块只放大不位移，松手不跳 | `AppleMusicProgressSlider.kt:99-114` |
| ② | 松手 | **松手才 seek**（按下与拖动只改预览值）+ 一次 `HapticFeedback.heavyImpact()` + pendingSeek 锁 1000ms（位置流追到 400ms 内即放行） | 源码 `HapticFeedbackType.LongPress` + pendingSeek；Flutter 无 LongPress 档，heavyImpact 最接近 |
| ③ | 时间行 | 高 22（min）、左「已播」12 w500、右「-剩余」11 w700 | `PlayerControlsSection.kt` 时间行 heightIn(min=22) / 12sp Medium / 11sp Bold |
| ④ | 标题行两颗钮 | 撤掉 40dp 磨砂圆底，改**无底盘纯图标**：命中区 34、图形 24（星）/ 22（更多）、白/黑 α0.8、间距 12 | `Title.kt:118-172` |
| ⑤ | 底部动作条次序 | 歌词 / 播放模式 / 待播清单（原为 模式 / 队列 / 歌词） | `PlayerActionToolbar.kt:95-103` 的 LYRICS / PLAY_MODE / QUEUE |
| ⑥ | 换歌封面呼吸 | 400ms → **250ms**（scale 0.92→1 不变） | `AppleMusicArtworkMotion.kt` 的交叉淡入 |

按下态为什么不逐帧 `setState`：整块（轨道粗细、整块缩放、两处文字 α）都读同一根 `_scrubPress`（`AnimationController` + `SpringSimulation`），`AnimatedBuilder` 包住整块，粗细再作为 `press` 参数传给 `_Scrubber` —— 与主时钟同一个思路：一条时间轴喂所有派生量，不会出现「条粗了、字还暗着」。

`_Scrubber` 的 tap / drag 竞技场也按「按下只变粗、松手才 seek」重建：`onTapDown` 只 `onPressStart()`，`onTapUp` 才 `onDone` + `onPressEnd()`；拖动赢了竞技场时 `onTapCancel` 不许收按下态（此刻 `active` 已为 true），等 `onHorizontalDragEnd` 收。早先是 `onTapDown` 直接 `onDone`，手指一碰轨道歌就跳走。


### 进度条的「作用」也照 Apple（2026-11-07）

上一轮把按下反馈补齐之后，逐条对着 `AppleMusicProgressSlider.kt` 又找出五处「形似而神不似」，全部改掉：

| # | 处 | 之前 | 现在 | 依据 |
| --- | --- | --- | --- | --- |
| ① | 拇指 / 端点 | 按下时画一颗 accent 圆点（Material Slider 的形状）；两段各自带圆角 → 已播末端鼓成圆头，而常态两端被画布级 clip 漏掉、变成直角 | **完全没有拇指**；两段放进同一条 `ClipRRect`，圆角半径 = **条高/2**（clip 包在「条」这一层，不是 14dp 画布）→ 常态两端是半圆、已播段右端平口；位置就是那条边 | `.kt:220-234`：`cornerRadius = trackHeight / 2f` 整条 clip 一次 + drawRect 两段，无 thumb |
| ② | 轨道颜色 | 自造 0.22 / 0.86 两档 | 未播 `White α0.5 × trackOpacity` = 0.30 / 0.40；已播 `White × trackOpacity` = 0.60 / 0.80；时间文字 0.45 / 0.62 | `.kt:220-234, 99-114` |
| ③ | 按下响应 | 走 `TapGestureRecognizer.onTapDown`，要等 100ms 超时才亮 | `Listener.onPointerDown` 立刻变粗（源码在 pointerInput 的 Initial pass 就置 `pointerPressed`） | `.kt:125-131` |
| ④ | 键盘 | 无 | ←/→ 每次 ±0.05，HOME/END 到 0/1 | `.kt:151-176` |
| ⑤ | 无障碍 | 只是一个可点的框，读屏拨不动 | `Semantics(slider: true)` + 百分比 value / ±5% 增减动作，hint 报具体时间 | `.kt:302-319` 的 `progressBarRangeInfo` + `setProgress` |

② 的数字为什么不是「白 α0.6」：源码是**两层** —— 段颜色（未播 0.5 / 已播 1.0）再整体乘 `trackOpacity`；按下时两层一起抬（0.6→0.8），所以未播 0.30→0.40、已播 0.60→0.80。早先我们把 0.6 当成白色 α，结果未播段太亮、已播段反而比源码更白，`trackPlayed` 还和 `faint` 抢同一个 helper。

③ 是「手感差一点」的真凶：`TapGestureRecognizer` 的 `onTapDown` 有 100ms 超时，手指按上去的第一瞬间纹丝不动；`Listener` 吃原始指针事件，按下即响应。

⑤ 必须给成套的 value / increasedValue / decreasedValue —— 只给 value + onIncrease，框架直接断言失败（`SemanticsNode.updateWith` 要求两者同时存在或同时为空）。


三态在同一层里原地切换（`NowPlayingPane.main / lyrics / queue`），不压栈。
顶上那根抓手取代了原来的「下箭头 + 正在播放」整行 —— 版式里不再有一行说明文字，
**抓手在主态点一下收页、在非主态点一下先回主态**，歌词态还可以点左上小封面回封面。
这几条都有测试钉着（`test/now_playing_test.dart`「主态点抓手 = 关页」
「点封面进歌词态，抓手回主态而不是关页，且这一态没有传输键」）。

### 音源胶囊 → 「音质与换源」表（lib/ui/tune_sheet.dart，2026-11-02）

时间行中间那枚胶囊是本页唯一的音源控件。点开不是下拉菜单，而是一张 playerSheetHeight 高的 sheet
（SheetPlate + IosSheetGrip，与「更多」弹层同一件衣服），上下两段：

- 换源段：IosSectionHeader('换源') + 一张 IosGroupedCard（平台行 = 30dp 单字母徽标 W/Q/K +
  IosPopUpButton 下拉）+ 44dp 搜索胶囊（右侧 iosAccent 实心「搜索」按钮）+ 三行候选
  （IosListRow，当前那条 AppIcons.check、其余 AppIcons.play，副标「歌手 · 专辑 · 时长」）。
- 音质段（2026-11-05 按 MeiloX 那张「播放音质」表对齐）：IosSectionHeader('播放音质 · 平台名')
  + 一张卡，**七档全摆**（Master / Atmos / Hi-Res / 24Bit / FLAC / 320K / 128K，顺序取
  `MusicQuality.displayOrder` 的招牌序，不是 `rank` 高低序 —— Atmos 在宣传口径里排在
  Hi-Res 前）。每行 = 78dp 码率小牌（AppIcons.equalizer 13dp + `MusicQuality.code`
  caption2 w600，强调色 α0.12 底；定宽是为了七行中文左缘对齐成一条竖线）+ 一句人话
  （`_note`，措辞与那张表逐字对齐、**一律单行**：行标题走 `IosListRow.titleScaleDown`
  缩字而不是折行 —— 「高解析度/高清环绕音质」在 360dp 上差 3dp 就会折，
  七行一折就成了「七段说明」，行高也不再齐）。**`actual ?? wanted` 那档 AppIcons.checkCircle**，
  其余六档一律 chevronRight —— **七档全部可点**，不压暗、不写「这个源最高只到「X」」。
  勾打在**实际在放的那一档**上（actual 由 `player.qualityFor(rid)` 给，和胶囊文字同源；
  actual 还没解析出来才退回设置值）：选了母带但平台只给无损时，表里勾的是无损，不会
  出现「表里勾母带、胶囊写无损」两处打架。这张表问的是「你想要哪一档」，拿不拿得到是链路
  的事：`MusicQuality.ladderFor` 只在该平台自己的档位表里挑 ≤ 所选档的那几级，拿不到就
  自然降级，`_applyQuality` 再把实际拿到的档写进 toast。把「平台上限」抄进 UI，等于每次
  平台换版权库都要跟着改一遍。

底衬深浅取 `MeiloSkin.sheetDark(context)`（跟**应用主题**走），不是播放页那块深色舞台的
`dark`：浅色主题下弹出的墨底表会跟设置页、搜索页的白底完全不是一套。这跟「简介 / 选集 /
定时 / 更多 / 歌曲信息」五张表同一条规矩，`tune_sheet` 曾经漏改过一次。

配色全走皮肤（iosAccent / MeiloSkin.segmentTrack / sheetTheme(dark)），没有为这张表新增 token。
行为（先换 rid 再 retry、音质与搜索两个主语、actual 不等于 wanted 时表底补一行）见
docs/audio-sources.md 的「手动换源」一节。

### 歌名块只有一份：一行插值，不做两块交叉淡入

主态标题行（内距 26、18/17sp、没有封面格）与歌词态小标题行（内距 28.5、
16/15sp、左边 68+12 的封面格）**是同一个 `AmTitleRow`**，几何全部随 p 插值：

| 量 | p=0（主态） | p=1（歌词态） |
| --- | --- | --- |
| 左右内距 | 26 | 28.5 |
| 标题 / 歌手字号 | 18 / 17 | 16 / 15 |
| 左侧封面格 / 与文字间缝 | 0 / 0 | 68 / 12 |
| 块的顶 | `infoTop`（控制区顶） | 44 + 14（抓手 + 14） |

早先这里是两层各自淡入（主态 1−p、歌词态 p），实测过渡第 29..32 帧里屏上
**同时挂着两颗星、两个「…」**，歌名也重影。根因不是淡入曲线：spring 从
p=0.9 爬到 1 要 250ms，任何「后 12% 才换手」的交接窗口在时间上都是 250ms。
把交接起点往后推（0.88 → 0.9x）只会让两份各挂一半的那段时间更长。
唯一可靠的做法是让屏上永远只有一份 —— 两端各自与改之前逐像素一致
（p=0 是 26 / 18 / 无格，p=1 是 28.5 / 16 / 68+12），中间自然就没有交点。

封面格里的图不由这一行画：顶层那张「会飞的封面」按 `amArtworkFrame` 一路
缩进这个格子里（见下节），否则同一张图会在同一个地方画两次、圆角还不跟着变。

### 一个舞台、一个时钟

MeiloX 的播放页不是三张页面换来换去，而是**一个 Stack 里的七层**，全部从同一个
`p`（`AnimationController.animateWith(SpringSimulation)`，damping 1.2 /
stiffness 800，见 `lib/core/am_motion.dart`）派生。我们照这个结构重写过：
原来用 `AnimatedSwitcher` 硬切，封面是「跳」过去的。

| 层 | 画什么 | 怎么跟着 p 走 |
| --- | --- | --- |
| 1 | 歌词 | `amLyricsAlpha`（前 8% 全透明，之后走完）+ `amLyricsTranslationY`（从歌名行下沿顶到歌词视口顶，不是固定位移） |
| 2 | 待播清单 | 与歌词互斥，出 250 / 入 250 延迟 50；`amDetailScale` 从 0.92 放大到 1 |
| 3 | 控制区（进度 / 运输 / 动作条） | `amAlbumInfoAlpha`（1−p）淡出 + 整块下移 `h − controlsTop` |
| 4 | 歌名块（含歌词态小标题行） | 内距 / 字号 / 封面格插值 + 位置从 `infoTop` 升到 44+14（见上一节） |
| 5 | 抓手 | 两态常驻，不动 |
| 6 | 封面 | `amArtworkFrame`：宽高、圆角、投影、播放暂停的缩放**全部一次插完** |
| 7 | 背景 | 封面取色，随换歌重算 |

几何全部由视口推出来，没有一处写死 y（`lib/ui/now_playing.dart` 的
`_buildStage`）：控制区高 313（派生式见下一节），所以 `controlsTop = h − 313`；
文本顶 = 控制区顶（`infoTop`）；封面底再往上一道 30 的缝（`artBottom = infoTop − 30`），
封面边长 = min(视口宽 − 52, `artBottom − artworkTopLimit(40)`)。反过来写会让封面底正好压在歌名上。

两条踩过的坑，写在这里省得再踩：

- `Positioned.fill` 会把非 Positioned 语义的子层 **tight 到整页高**。歌名行曾因此
  在 252 高的盒子里垂直居中，落到页面正中间、压在运输键上。歌名块与抓手只能钉
  `top / left / right`，高度留 loose。
- `CoverArt` 的 `memCacheWidth` 是「解码尺寸」，形变时不能跟着每帧的
  `frame.bounds.width` 走 —— 每帧换一次 `ImageProvider` 的 key，`Image._ImageState`
  就会把已解码帧丢掉重解析，整段动画露 15 帧占位色。所以 `CoverArt` 多了一个
  `decodeSize`：解码按常态边长算，画多大由外层 `Positioned.fromRect` 决定。

配色只走 `AmColors`：标题纯黑/纯白、副标题 α0.60、轨道 α0.22/0.16、已播 α0.86/0.62。
**不取色**：背景是封面自己（见下一节），取色只用来垫底。

### 竖向节奏：从底往上排，对齐的是屏幕像素不是源码数字（2026-10-29）

「播放页内容太靠下」不是某一处 padding 的问题：MeiloX 的整块控制区是**从屏幕底边往上排**的，
每一段都是定值，剩下的高度才归封面。它这么算（`AppleMusicPlayer.kt:246-287` +
`AppleMusicArtworkMotion.kt:63-69` + `component/PlayerControlsSection.kt:50-97`）：

- `bottomControlsHeightDp = 300`（紧凑高 / 横屏 220），缩到像素里再交给 `albumTop = (viewport − controls − 信息行 − albumInfoBottomGap 24).coerceAtLeast(topLimit)`；
- 控制区内部由下往上：navigationBars inset → **16** → 动作条 48 → **24** → 传输键 84 → **24** → 进度段；
- 封面边长 `size = min(视口宽 − 2×artworkInset 26, albumTop − topLimit)`，`topLimit = topSafeArea + 12`。

我们照同一套排，但**没有照抄名义上的 24 / 24**。派生式（全部在 `lib/core/am_layout.dart`，
`mainControlsHeight` 由各段求和得出，不再写死）：

```
bottomPad 16 + 动作条 48 + transportToActions 40 + 传输键 84
  + progressToTransport 19 + 进度块(命中区 28 + 2 + 时间行 22 = 52)
  + infoToProgress 8 + 歌名块 46 + coverGap 30   →  313
```

三处为什么和源码数字不同：

- **infoToProgress 8 / transportToActions 40**（源码名义 24 / 24）：我们的进度块把时间行
  **包在块内**、粗轨垂直居中（+8），照抄 24 会让控制区整体多 16dp、歌名行整体下沉。
  把 16 从「信息行到进度」挪到「传输到动作条」，总高不变、歌名行不动，屏幕上正好对齐。
  **这里对齐的是实拍像素，不是源码里的字。**
- **progressToTransport 19**（源码名义 24）：2026-11-06 按源码把时间行抬到 heightIn(min 22)
  （+5dp），块尾自然长了 5。要让传输键那排还停在实拍对齐的 472.5，这 5dp 只能从它前面的
  24 里让出来 —— 让给下面（transportToActions）会把整排传输键顶下去 5dp。
- **handleTop 7**：源码的 `handleTopInset 18` 从状态栏量，我们画在 SafeArea 之内，扣掉状态栏后是 7。

实测（gt2 / 720×1280 / 逻辑 360×640，行对比度扫描，单位 dp，脚本 `.buildlog/_rows4.py`）：

| 地标 | MeiloX 1.54 | 修复前 | 修复后 | 差 |
| --- | --- | --- | --- | --- |
| 抓手 | 31.0–34.5 | 44.0–47.5 | 31.0–34.5 | 0 |
| 封面顶 | 63.5 | 68.0 | 64.0 | 0.5 |
| 歌名 | 329.5 | 331.0 | 331.0 | 1.5 |
| 进度条 | 392.5 | 409.0 | 393.0 | 0.5 |
| 时间行 | 414.5 | 430.5 | 414.5 | 0 |
| 传输键 | 473.0–514.5 | 495.0–524.5 | 472.5–515.0 | 0.5 |
| 动作条 | 590–610 | 592–608 | 592–608 | 0 |

修复前的病根一句话就是「控制区写死 268」：比 313 少 45，于是整簇下移，歌名低 41、进度条低 57。
对比图 `shots/rh_deliver.png`（左 MeiloX、右我们，虚线是 MeiloX 的实测高度）。

### 分辨率自适应：一套比例吃所有手机（2026-11-06）

换任何手机分辨率，播放页比例不变；平板双栏（左播放 / 右歌词）以后再做，这里只管手机。

唯一入口是 `AmLayout.playPlan(Size size)`（`lib/core/am_layout.dart`，紧跟 `mainControlsHeight`）：
`k=(w/360).clamp(0.90,1.25)`，`hPad=artworkInset*k`、`topLimit=artworkTopLimit*k`、
`coverGap=coverGap*k`、`controlsHeight=mainControlsHeight*k`，`side=w-2*hPad`，
`slack=h-topLimit-coverGap-side`。矮屏**缩控制区、不压封面**：`slack<controlsHeight` 时
`controlsScale=(slack/controlsHeight).clamp(0.80,1.0)`；连 0.80 都放不下才回退压封面
`side=(h-topLimit-coverGap-controlsHeight*0.80).clamp(120.0,side)` 并重算比例。
落点 `controlsTop=h-controlsHeight*controlsScale`、`artBottom=controlsTop-coverGap`，
歌词渐隐带的锚点 `progressTop=controlsTop+(titleBlockHeight+infoToProgress)*controlsScale`。

三档实测（dp；封面是暂停态 0.88，量自实拍对称梯度）：

| 屏（dp） | hPad | side | controlsScale | 封面实拍 |
| --- | --- | --- | --- | --- |
| 360×640 | 26 | 291.5（stage h≈612） | 0.80 | 256.5 |
| 393×852 | 26 | 336.2 | 1.00 | — |
| 400×869 | 28.9 | 342.2 | 1.00 | 303.7 |

坑在缩放只改绘制、不改布局：控制区外层必须 `SizedBox(height: controlsHeight*controlsScale)`，
内层 `OverflowBox(alignment: topCenter, minHeight: maxHeight: controlsHeight)` 再套
`Transform.scale`。少这层 SizedBox，矮屏上 Column 仍按未缩高度要位，360×640 实测溢出
51dp、底部动作条被裁；OverflowBox 只给 maxHeight 不给 minHeight 会抛
`BoxConstraints has non-normalized height constraints`。

等比缩连横向也一起缩：360×640 的进度条原来只剩 257dp，比封面短一截。控制区因此按
`1/controlsScale` 放宽排（`contentWidth = width / controlsScale`），同一个 OverflowBox 同时给
`minWidth = maxWidth = contentWidth`；里面各行的横向留白也按 `1/controlsScale` 折算，缩完即
设计值。三行（进度 / 传输 / 动作条）都落在**封面内距**这一条竖线上：源码

`progressInset = 26.dp` 与 `artworkInset = 26.dp` 同值（AppleMusicDimensions.kt:7-8）。

**「宽」是上下，不是左右**（YG 2026-11-06 纠正）：轨道粗细照 Apple Music
`thickness = 7.dp`（按下弹簧到 12，`AppleMusicProgressSlider.kt:99-114`），画布 14
垂直居中，命中区放大到 28 只为了好拖 —— 早先的 4dp 细得像一条分隔线。横向不再
放宽 10dp，进度条与封面同宽。

锁定：`test/play_page_plan_test.dart`（四档 + 单调性 + progressTop）、
`test/am_layout_test.dart`「进度条粗细是上下维度：常态 7 / 按下 12 / 画布 14 / 命中区 28」、
`test/now_playing_test.dart` 的「封面边长吃 playPlan」三个用例直接量 `CoverArt` 的
RenderBox、`_Scrubber` 的排布宽（= `(屏宽 − 2×plan.hPad)/controlsScale`）与轨道容器高
（= `scrubHeightIdle`）；每条一个 `testWidgets`，别在同一 binding 里来回改 surface）。
截图：`shots/p360_bar.png`、`shots/t5.png`（360×640 歌词态）。

### 「更多操作」表：行序是偏好，不是布局（2026-10-30）

顶行末端那颗「…」原来只弹三行 `ListTile`（音源 / 收藏 / 收起）。现在换成 MeiloX
`MoreActionsSheet` 的形态：抓手 + 「更多操作」标题 + 右上排序菜单 + 一张
`IosGroupedCard`，每行 34dp 图标方片（字形 19、α0.12 底）+ 标题（音源行带副标）
+ 行尾 chevron。行图标与文字一律走正文墨色（`MeiloSkin.text`：浅色黑 / 深色白），
**不蘸强调色** —— 见下面那节。

行集合在 `lib/ui/more_actions.dart` 的 `MoreAction`，共七条：播放队列 / 音源 /
歌曲信息 / 定时关闭 / 复制歌曲信息 / 收藏 / 收起播放页。**MeiloX 有、我们不摆的**：
加到歌单、评论、歌曲百科、悬浮歌词、删除 —— 本 App 没有对应能力，摆上去就是点了
没反应的假按钮。

行序三个档位（与源码 `SortOrder` 同义；`resolveMoreOrder` 是纯函数，单独测）：

| 档位 | 规则（数字是源码档位，只在 `MoreAction` 里写一处） |
| --- | --- |
| 常用优先（默认） | `frequency` 降序：队列 8 / 音源 7 / 信息 6 / 定时 5 / 复制 4 / 收藏 4 / 收起 1 |
| 低风险优先 | `risk` 升序：信息 1 / 队列 2 / 定时 2 / 复制 2 / 音源 3 / 收藏 3 / 收起 4 |
| 自定义顺序 | 先按盘上的 id 列表，没登记的按声明顺序补在后面 |

同分必须保持声明顺序：`List.sort` 不稳定，排序时把原始下标当第二关键字带上，
否则同一份数据两次打开会换位置。

「调整顺序」进编辑态：行尾换成拖柄（`ReorderableDragStartListener`），工具栏变成
「取消 / 调整顺序 / 完成」。点完成才落盘，且**先写顺序再写排序方式** —— 反过来的
话中途被杀进程会留下「排序方式是自定义、顺序还是默认」的空状态。

持久化：`AppState.moreSort` / `AppState.moreOrder`（键 `set.moreSort` /
`set.moreOrder`），两项都进了设置备份白名单，所以「恢复设置」也会把表的样子带回来。

定时关闭行行尾报当前值（「25 分钟」+ chevron）；没在计时就只留 chevron。这里
**不画倒计时**：`sleepMinutes` 是分钟档，表打开这一帧读到的剩余秒数下一帧就旧了，
画成 mm:ss 反而像坏了。

「歌曲信息」不是第三层菜单，而是另一张表（`SongInfoSheet`）：左标签右值，标题 /
歌手 / 回目 / 时长 / 音源 / 资源 ID / 专辑 ID，取不到的写「—」，不编。同一份内容
也是「复制歌曲信息」粘出去的那几行。
### 「更多操作」这一族一律单色：菜单是读的地方，留给强调色的是选中与破坏性（2026-11-01）

这一族包括：「更多操作」表本身、右上排序菜单（常用优先 / 低风险优先 / 自定义顺序 /
调整顺序）、「调整顺序」编辑态的「取消 / 调整顺序 / 完成」、由它打开的「定时关闭」表、
「音源」表的平台徽章，以及「歌曲信息」表。

规矩只有一条：**字形、标题、副标、按钮文字全部取 `MeiloSkin.text(dark)`**（浅色纯黑、
深色纯白），方片底取同一个值 α0.12 / α0.10。之前整张表用 `iosAccent(context)` 刷成红的，
连 34dp 图标方片都是红底红字 —— 七行一样红，反而看不出哪行要紧，也让「收藏 / 收起」这类
行尾动作看起来像危险操作。上游 `GlassColors.content` 也是同一档：菜单里没有强调色。

强调色仍然出现的地方只有两处：**选中态的确认感**（排序档位那一行的对勾、定时关闭表里当前
档的对勾）与**破坏性动作**（清空历史那类行）。对勾现在也归到墨色，因为整族单色之后，唯一
一颗红勾会让整张表看起来像没改完。

`IosIconTile(color:)` 的语义因此变成「墨色深浅」，不是「主题色」；需要真强调色的地方直接
读 `iosAccent(context)`，别再经 `IosIconTile`。

两行会按内容消失：**回目与标题一模一样时**（音乐模式下集名就是歌名）、
**专辑 ID 与资源 ID 尾段相同时**（网易云的 `albumId` 就是歌曲 id）。同一张表里
摆两遍同样的字不叫信息，只让人怀疑哪个是真的 —— 这条在实机上第一眼就看出来了。

### 运输键：自绘 play.fill / pause.fill（`lib/ui/am_transport.dart`）

原来中间那颗是 `Icons.play_arrow_rounded`，两侧是 `Icons.skip_next_rounded` ——
Material 的形状、Material 的间距，和 MeiloX（Apple Music 那套）差得很远，而且
**迷你条那颗键曾经点了没用**：单集专辑的 `total` 恒为 1，`next()` 直接 return（m21114 已修，见本节末）。
现在三个键全部自绘，比例照着源码的采样值还原：

| 量 | 值 | 说明 |
| --- | --- | --- |
| play.fill | 墨宽 0.635 × 墨高 0.720，圆角 0.105，右移 0.045 | 三角形的三个尖角各切一段再二次贝塞尔；右移是光学校正 |
| pause.fill | 两条 0.238 × 0.665，间隔 0.125，圆角 0.048 | |
| 播放 ↔ 暂停 | 300ms | 0–60ms 缩到 0.3（easeOutQuad）、60–280ms 弹回 1；旧字形 0–80ms 淡出，新字形 20ms 后开始淡入、80ms 起爬满 |
| 上/下一首 | 三连击，13 帧采样，520ms | 三个三角形依次从左侧进场、中间停留、右侧出场；上一首整块水平镜像 |
| 按下洗色 | 白色 α0.10，直径 = 命中区 ×0.72 | 按下 40ms 走到满、抬起 300ms 退回 —— 极短一点也看得见压痕 |
| 置灰 | α0.32 + 手势自挡 | 现在只剩听书模式最后一回才置灰；音乐模式恒可点（`canSkipNext` 直接 `true`），理由见下 |

「下一首」到底有没有：**音乐模式恒为「有」**。原来是三档判断（队列 `peekNext(auto: true)` / 音乐到头 / 听书 `epIndex < total`），
可是冷启动恢复出来的播放是 `syncExternal` 补出来的**单曲队列**，音乐模式一命中「到头」就把键画成灰的 ——
用户看到的就是「下一首永远是灰的」。现在两处都改成：音乐恒可点，按下后引擎自己找下家：

1. `PlayerService.next()` 先走 `_followQueue(auto:)`（队列有别的曲目就直接换）；
2. 队列只有一首 → `_promoteMusicSeed()` 用 `state.musicSeed` 补出整列再换；
3. 连 seed 都没有（还没进过首页）→ `_restartCurrent()` 原地重播，至少不是「点了没动静」。

`musicSeed`（`lib/state.dart`，最多 40 首）由四个点歌入口经 `lib/song_queue.dart` 的 `enqueueSongs` 登记，
首页音乐模式还会在拉到数据后补一次（历史在前、再接每日推荐，`lib/ui/home.dart` 的 `_syncMusicSeed`）——
所以冷启动第一次按「下一首」也能往下走。听书模式语义不变：`epIndex < total`。

### 背景：封面模糊，不是调色板

`lib/ui/now_playing_backdrop.dart` —— 封面铺满 + 45 高斯模糊 + 饱和 ×1.35 +
暗色压黑 0.22 / 浅色提白 0.20 + 三道竖向遮罩。公式抄 Misuzu 的
`blurred_artwork_background.dart`，理由写在文件头：取色只能拿到三族主色，
画不出封面上那层渐变；模糊封面连构图一起搬过来，换歌时整片底色跟着换。

浅色那档是实机调出来的：原本压白 0.28、遮罩 ×0.34，实机上白封面的专辑被提成水泥灰，
现在 0.20 / ×0.24，粉彩留得住、黑字对比也够。

### 歌词态复用听书那套，但换了墨色

`lib/ui/lyrics_view.dart` 原本只服务听书播放页的 308×308 方块，全部文字写死
`Colors.white`。浅色主题下白字压浅灰背景 = 没有字（实机看到的第一版就是这个）。
现在多一个 `dark` 参数（默认 true，听书页行为不变），墨色统一从 `_ink` 取：
深底白、浅底黑。

排布照 MeiloX 的歌词舞台：**整屏居中滚动**，当前行 28 sp Bold 纯不透明，
其余行 20 sp w500 α0.44；每行最多跟一行译文（15 sp，当前行 α0.52 / 其余 α0.30），
译文也占高度（`_heightFor` 把它算进去，否则滚动会跳）。离当前行越远的行同时做两件事：
加一层 `ImageFilter.blur`（半径取双向距离表，见 2026-11-06 一节；不再按 σ = 距离 × 2.0 线性算），以及按距离退透明度
（0.44 → 0.34 → 0.24，地板 0.16）。**只加模糊会糊出一块灰砖** —— 实机第一版把 σ 调到 2.6
之后，远处几行叠在一起就是一片脏影；淡下去之后才是「远景虚焦」的样子。
再往外的行已经落进外层 `ShaderMask` 渐隐区，不再多套一层（每层 `ImageFiltered` 都是
一次 saveLayer，形变与滚动期间很贵）。

歌词态没有传输键：这一态整屏都交给词，传输排由主态负责（源码 `controlsShown`
同款），返回靠抓手或小封面。

### 歌词不截断、整行 LRC 也逐字、进态不空白（2026-11-04）

- **不截断**：`_lineBody` 的两条分支和译文那处 `maxLines: 2 + ellipsis` 全去掉，
  `_computeLineHeight` 里的 `TextPainter` 也不再限行。量高与画字必须一起放开：只
  放开文字不限高的话，外层 `SizedBox(height: _heightFor(i)) + ClipRect` 会把折出来
  的第三行起裁掉，用户看到的还是「显示不全」。
- **逐字**：真 yrc（网易云）本来就走 `Text.rich` 逐字。QQ / 酷狗 / lrclib 只有整行
  LRC，`LyricLine.sweepGlyphs(span)` 按语速估算扫光时长（每字 220ms + 200ms 收尾、保底 700ms、
  不超过到下一句的真实间隔）再把字均分，得到一条
  **伪逐字**时间轴，界面上照样一个字一个字扫亮；`hasWords` 仍为 false，数据层不冒充
  真词级时间。`_syncTicker` 的启动条件从「有 glyphs」放宽到「这一行还没唱完」
  （`_endOf`），伪逐字才有时钟可跑。
- **按曲校正**（2026-11-23）：源站那份词整首偏半秒的现场版/翻唱，用全局滑杆调会把别的歌
  一起带偏。播放页 `••• → 歌词显示` 里另有一行「本曲校正」，−0.1s / 归零 / +0.1s，
  按 rid 落盘（`pref.lyricOffsetByRid`），生效量 = 全局 + 本曲（`AppState.effectiveLyricOffsetMs`）。
  归零即删条目，盘上不留 0；夹在 ±3s，与全局滑杆同一套常量。契约在
  `test/lyric_offset_song_test.dart`。
- **一键对齐（打点，2026-11-23）**：滑杆一格 0.1s，整首偏 1.5 秒要点十五下还不一定对。
  `歌词显示` 表里再加一行「一键对齐当前句」：听到这一句开口时点一下，拿歌词页报上来的
  当前句显示时间（`AppState.lyricCursorAt`）与点击那一刻的播放位置（`AppState.position`）
  一减，一次把整条时间轴摆正，写进**本曲**校正（全局那份管整批歌，不动）。幂等：对齐后
  再点一次不会越推越远。误差来自人的反应时间与 200ms 的位置上报，量级约 0.2s，对齐完
  还能用 ±0.1s 推一把。听书 rid 与空 rid 不摆这一行（没有词条，摆了就是假按钮）。
  契约在 `test/lyric_align_tap_test.dart`。
- **制作名单不算歌词**：`作词 : 张三` / `作曲 : 李四` / `Produced by …` 这类行挂在
  `[00:00.000]`，比第一句早十几到几十秒。以前它们照样进时间轴，一开歌词页就成「当前行」：
  扫光在走、列表停在那行，可歌手还没开口 —— 读起来正是「歌词和歌对不上」「没唱就动」
  （YG 2026-11-23）。现在 `LyricParser.isCreditLine` 在三条解析路径（lrc / yrc / krc）
  统一剔除，只认「角色词 + 冒号」或「Xxx by …」两种写法；`你说作词的人很傻` 这种真歌词
  不误杀。整首只剩名单时落到「暂无歌词」空态。

  还有两类同样的东西在 `findLyrics` 出口处掐（`_stripMeta`，缓存里存着改版前的旧数据也照样过一遍）：
  ① **抬头**——文件第一行常是「歌名 - 歌手」，标点/大小写/括号后缀各家不同，所以判据不是字符串
  相等，而是「含歌名，且歌手整串或其中任一位对得上」，且只在开头五行、贴 0 秒时才删；多人写法
  （我们手里 `香港中乐团、叶振棠`、抬头写 `香港中乐团/叶振棠`）靠顿号归一 + 单名比对才认得出，
  漏了这一步，抬头会留在 0 秒那行，一进歌词页还没开唱就先亮着「歌名 - 歌手」；
  ② **译文格里的版权声明**——真机实拍那首歌的抬头行，`translation` 就是
  「TME享有本翻译作品的著作权」，它跟正文一起上屏，看着就是一行歌词。
  契约：`test/lyric_fallback_test.dart`（抬头 + 版权译文都不上屏、副歌里等于歌名的那句不误杀）。
- **进态不空白**：`now_playing` 的歌词层不再 `p <= 0.001 → SizedBox.shrink()`，改为常
  挂载 + `Opacity(amLyricsAlpha(p)…)`（0 时 `RenderOpacity` 直接跳过画笔）。取词于是
  在封面态就已经发起，点「歌词」即刻有内容。同时把 `_Phase.idle` 归到「正在取歌词…」，
  不再落进「暂无歌词」—— 没查完就报「没有」是在撒谎。

### 歌词模糊换双向距离表、扫光按语速估、TTML 逐字补源（2026-11-06）

- **模糊半径换表**：距离不再线性 `σ = 距离 × 2.0`（上限 3 档），改为 AM++ `BidirectionalBlurPolicy`
  那两张表 —— 唱过 `[0,13,17,22]`、未到 `[0,8,13,17,22]`（px，渲染像素），超过表长取 22，
  渲染上限 `lyricRenderBlurMaxPx = 32`。两张表刻意不等距：同样的距离，**未到的行比唱过的更糊**，
  视线才会收在当前句。px 先按 `MediaQuery.devicePixelRatioOf` 折成逻辑像素再喂
  `ImageFilter.blur`，否则 dpr 4 的机器上会糊过头。切行时每行用
  `TweenAnimationBuilder(300ms, easeOut)` 过渡 sigma（原来直接换值，换行会「啪」一下），
  当前行 sigma = 0。
- **扫光时长按本曲语速估**：整行 LRC 的伪逐字既不能把「本行 → 下一句」整段摊给这一行
  （中间插 10s 间奏，25 个字变成 0.4s/字，唱完了还在爬），也不能固定 220ms/字一刀切 ——
  慢歌上后面的字还没唱到就已全亮（YG 2026-11-10：「还没唱就已经高亮」）。改成
  `Lrc.sweepCharMs` 取本曲「到下一句的间隔 ÷ 字数」的中位数（剔除 >8s 的间奏与 <0.9s 的
  极短片段，样本不足 3 句回落 220ms，结果夹在 180–520ms），`LyricsPane` 按这个语速把
  整行铺满、再用真实间隔封顶（绝不越过下一句）。真 yrc 有词时长就不走这条估算。
- **TTML 逐字补源**：新增 `lib/lyric_ttml.dart`（正则手写解析，不加 xml 依赖）与
  `LunabeatFetcher`（`https://2755337087.github.io/ttml-hub`：先拉 `api/v1/songs.json`
  索引按标题/歌手挑歌，再拉 `lyrics/...ttml`，索引进程内缓存 6h）。兜底链因此多一档：
  中文 `酷狗 → lunabeat → lrclib`，拉丁 `lrclib → lunabeat → 酷狗`。`findLyrics` 改成
  **逐字优先**：行级结果先记下但继续问，哪家给到带 `words`/`glyphs` 的 TTML 就立刻采用
  并停；一家都没有才回退到最早那份行级结果。

### 歌词四项手感补强：手动翻词、变速滚动、间奏呼吸点、窄屏模糊（2026-11-06）

来源是两轮歌词开源实现对比（Cider / YesPlayMusic / AMLL / accompanist-lyrics-ui /
KLyrics / musly / RetroMusicPlayer），只取能落到现有 `LyricsPane` 上、且不和已调好的
双向模糊表打架的四条：

- **手动翻词不再被拽回**：`_onScrollNotification` 收 `ScrollStartNotification`（只认
  `dragDetails != null`，自己发起的 `animateTo` 不带这个字段）→ `_followSuspended = true`，
  `_center` 里直接早退；`ScrollEndNotification` 起 `Timer(AmLayout.lyricFollowResume)`，
  2.5s 后恢复并重新居中（accompanist 的 `autoScrollResumeDelay`；AMLL 的 500ms 太急，
  手指还没离开屏幕就被拽回去）。修的是真 bug：长间奏想往上翻着看后面几句，下一行
  时间一到就被 320ms 动画拽回当前句。换歌重置该状态；悬挂期间间奏点也不画（屏幕上
  已经是用户自己滚到的内容）。
- **跨行滚动按距离和行间隔伸缩**：`AmLayout.lyricScrollDuration(distance, interval:)`。
  距离项照 KLyrics 弹性追赶 `300ms + 100ms×√距离`（12 行封顶），间隔项照 AMLL
  `base/spring.ts` 的 interval→stiffness 映射倒成时长（interval 夹 100–800ms，
  `ratio = (1−(i−100)/700)^0.2`，系数 `0.80 + 0.40×(1−ratio^0.2)`：快歌 0.80× 更干脆、
  慢歌 1.20× 更从容），总时长夹 240–900ms。固定 320ms 的问题在于跳 1 行和跳 6 行
  一个速度，跳远了像瞬移。
- **间奏 / 前奏呼吸点**：新增 `lib/ui/interlude_dots.dart`（`InterludeDotsPolicy` +
  `InterludeDots`），规格整段照 AMLL `base/interlude-dots.ts`：3 点、直径 0.3em、
  间距 0.18em（注释写明 gap:直径 = 0.6:1）、呼吸 4000ms、scale 0.4↔1.25、opacity 0.2↔0.9、
  入场 stagger 80ms + 750ms 淡入、退出 750ms + 250ms。三点按 80ms 错峰，是「一排点依次
  点亮」而不是「三个点一起胀缩」。出现条件（`_interludeSpan`）：上一句唱完到下一句开口
  空档 ≥ 10s，或前奏 ≥ 10s；纯 LRC 没有收尾时间，用 `_sungEnd` 按字数估（220ms/字、
  保底 2s）—— 否则慢歌一句唱十秒也会被判成间奏，满屏乱飘点。位置画在当前行正下方 8dp，
  正好是下一句要顶上来的那一格；`IgnorePointer`，不吃点击也不吃长按复制。
- **前奏不再整页糊死**（2026-11-06 修正）：`_index < 0`（还没到第一句）时 `lyrics_view` 改以
  **首行**为锚算 offset（`anchor = _index < 0 ? 0 : _index`），首句 0px、往后 8/13/17/22；
  `AmLayout.lyricBlurPx` 里那条「无当前行 → 整页 22px」的分支已删（上游 AMLL
  `resolveBlurLevel` 同样以首行为锚）。原来前奏一进来整片糊成灰带、一个字都读不出
  （旧样张 `shots/s13.png`，修后 `shots/t5.png`）。
- **窄视口模糊 ×0.8**：`AmLayout.lyricNarrowWidth = 400`、`lyricNarrowBlurScale = 0.8`，
  `lyricBlurPx(offset, narrow: true)` 整表乘 0.8。
  照 AMLL `resolveBlurLevel` 的 `narrowViewport ? level*0.8 : level`：360dp 机上行距
  本来就小，22px 会把邻行糊成一条灰带。`narrow` 由 `_lines` 用 `c.maxWidth < 400` 判定。

不改的三条（评估后否掉）：AMLL 的 `blur = min(5, 1+distance)` —— 上限 5px 比现有 22px
表弱太多，会把已调好的「焦点感」抹平；Cider 的非当前行 `scale(0.85) + blur(1px)` 降级版 ——
与现有 28/20sp 的字号差重复；musly 的 `Scrollable.ensureVisible` —— 它只对齐到视口中心，
不认底部控制区那条渐隐带。

测试：`test/lyric_motion_policy_test.dart`（滚动时长的距离/间隔/夹取、窄屏模糊、恢复常量）、
`test/interlude_dots_test.dart`（政策数值、三点错峰、渲染直径与呼吸、空档出现条件）、
`test/lyric_follow_test.dart`（拖动期间换行不拽回且 2.5s 后回位、程序滚动不被误判成手动）。

### 点一句歌词就跳到那一句（2026-11-02）

`LyricsPane` 收 `onSeek`（`ValueChanged<Duration>?`）：给了就整行可点，点了把进度
挪到这句的行首时间，进度条随之前进/后退；不给（听书页、纯展示）就还是只看不点。

三条分寸：

- **当前正在唱的那一行不跳**，仍走 `onTap`（轻点歌词区＝收起/展开控件）。否则
  手指落在最亮那行会变成「原地重播这一句」，手感像卡住。
- 整行都吃点击（`HitTestBehavior.opaque` 包在行 `SizedBox` 上），不是只点得中字形：
  词有多有少，字形宽窄不一，只有字形可点会让人以为这功能时灵时不灵。
- 跳之前给一次 `HapticFeedback.selectionClick()`，和滚动吸附同一档触感。

上游 MeiloX 的歌词是不点的（词只用来读）；这一条是 GT Listen 自己的取舍 —— 听书页
一句评书两三分钟，靠拖进度条找「刚才那句」比在词上点一下慢得多。
### 渐隐带锚在进度条轨道顶，不是控制区块顶（2026-11-01）

歌词底部那条「往控制区里淡出去」的带子，是上游 `controlsFadeRange` 的实现：
`LyricsPane` 收 `controlsTop` + `controlsFade`（0 = 控制区可见，1 = 收起），端点照
`AppleMusicArtworkMotion.kt:50-60` 算 —— `end = 锚点`、`start = end − 视口高 × 0.15`、
`travel = (视口高 − start) × fade`。

锚点选错一次就把正中那句抹掉：一开始传的是「控制区块上沿」，而块顶上面还有 54dp
的歌名行（`titleBlockHeight 46 + infoToProgress 8`），带子于是把当前句一起卷进去，
实测只剩约 15% 不透明度还带着模糊。上游 `AppleMusicPlayer.kt:564` 传的是
`progressTrackTopInRoot`，现在照此改成 `controlsTop + AmLayout.titleBlockHeight +
AmLayout.infoToProgress`。

还有一条：端点曾经在 `ValueListenableBuilder` 里按帧重算，让带子随控制区收起
一路铺到视口底。（2026-11-04 二次修订把这套 travel 整个删掉了，见下条「落点与渐隐带
固定在轨道顶」。）

### 当前行贴在上部：视口顶 + topFade + 48dp（2026-11-07 改回源码口径）

渐隐带修好锚点之后还剩一半问题：`_center` 一直把当前行滚到 **视口中点**
（`viewportDimension / 2`），而带子末端的计算基准是视口高度——于是 360×640 上
视口中点是 266、带子末是 273，当前行正好掉进「已开始变透明」的那 80dp 里，α 只剩约
9%，等于被抹掉；用户眼里的「当前行」其实是上一句，下一句又被进度条切掉。

落点现在按**源码口径**：`AmLayout.lyricFocusY`（`height` / `topFade` / `controlsTop`）
= `topFade + lyricFocusOffset(48dp)` —— 源码 `LyricScreen.kt:269-362` / `PlayerLyricsView.kt:288-353`
的 `offset = 48.dp`（`scrollBy → viewportStart + 48.dp + keepAliveZone`）。当前行贴着
歌词区上部，下面全是未唱行。两条防御：不低于 `topFade`（否则 48dp 落在顶部渐隐里，
等于把当前行淡掉一半）；不高于 `bandStart − 半行`（矮屏上进度条顶压上来时不让当前行
被底部渐隐带吃掉）。360×640 视口 532、轨道顶 273：带子起 193.2，落点 **148**
（= 100 + 48，整行 122..174 都在实心段）。同一组 `lyricBandStart` 既喂 shader 也喂
落点，避免两套算术漂移。`controlsTop == null`（听书页）时退回视口中点，旧行为不变。

### 落点与渐隐带固定在轨道顶，控件收起也不动（2026-11-04 二改）

YG 圈着歌词区说「针对我圈中的红色地方居中，底部回缩之后也不变」—— 圈的下沿就是
进度条轨道。

于是把上游那套「带子随收起进度 travel 到视口底、落点跟着下漂」整个去掉了：
`AmLayout.lyricBandEnd`（带 `fade` 形参的 travel 公式）删除，`lyricFocusY` 签名里
不再有 `fade`；`LyricsPane` 的 `controlsFade` 入参、`_onControlsFadeTick` 监听、
ShaderMask 外面那层 `ValueListenableBuilder` 一并移除。渐隐带端点恒为 `controlsTop`，
落点恒为 `topFade + 48dp`（矮屏夹在 `controlsTop − 视口高 × 0.15 − 半行` 之前），两者都不随控件显隐变化。

代价是控制区五秒自动收起后，原控件区那块留空、歌词不往下铺 —— 换来「控件一动、词就
跳」的抖动彻底消失。真机实测（1440×2560，视口 532、轨道顶 273）落点固定 148，
收起前后一字不差。`ListView` 的 `_pad` 仍是 `h / 2`，首尾行照样能滚到落点。

### 还没到第一句也先落在可视窗口，不留在整屏正中（2026-11-06）

歌头前奏还没唱到第一句时，`indexAt` 返回 -1，旧实现没有任何定位调用：`ListView`
停在 `offset 0` 的顶部 padding 上，首句正好落在**视口正中**——音乐播放页整页视口
里就是屏幕下半截（360×800 实拍首句在 455，比正常落点低约 130）。等第一句开唱，
`_center(0)` 又把整块歌词猛地往上提，观感是「一进来词在下面，忽然跳上去」。

现在 `_restAtHead()` 用和 `_center` 同一个 `AmLayout.lyricFocusY` 和同一个 `_pad`
先落一次：`target = _pad + _heightFor(0) / 2 - focus`，首句中心就停在同一个落点（topFade + 48dp）；
等它真正成为当前行时只是字号从 20 变 28，落点不变，不再跳。

### 落点问「真实排版」，不问行高累加（2026-11-05）

`_center` 原先把 `_pad + Σ_heightFor(i)` 当目标行的位置。行高缓存只是估算（译文、
字号档、换行都会差几 dp），越往后累得越多 —— 词唱到十几句以后会明显下沉。现在当前行
那一格挂 `GlobalKey`（`_curKey`），直接 `RenderAbstractViewport.of(box)
.getOffsetToReveal(box, 0.0).offset + box.size.height / 2 - focus`；问不到（换行后
`setState` 还没重建、key 仍在旧行上）才退回累加，并在滚完的下一帧用
`_keyedIndex == index` 复核后补一次 `animate:false` 的校正。

同一处还有一个坑：首帧 `pos.viewportDimension` 可能还没稳定（探针实测先给 396、
稳定后 508），`focus` 会算偏 40dp 且之后不再重算。所以 `_lines()` 里记
`_lastViewport`，`c.maxHeight` 一变就在下一帧 `_center(_index, animate:false)`。
自检口径：`test/lyrics_pane_test.dart` 的「视口高度变了会重新居中」。

量真机位置时注意单位：截图是物理像素、`MediaQuery.size` 是逻辑 dp，gt2 上
**1440×2560px = 360×640dp，dpr = 4.0**（`dp = px / 4`）。按宽度 640 反推会得到
0.4444 的错误系数，量出来「差 200dp」全是假象。

### 渐隐带末端留 20% 再淡到视口底（2026-11-05）

控制区渐隐带原先在 `controlsTop` 处直接抹到 alpha 0，再往下整片透明 —— 控制条五秒自动
收起后，屏幕下半屏一个字都没有（YG：「把虚化直接延伸到底部，不然底部像空了一块」）。

`AmLayout.lyricFadeGradient` 现在多一个 `bandTailAlpha`：带子末端不归零，而是停在
`AmLayout.lyricTailAlpha = 0.2` 再线性淡到视口底。stops 从 4 段变 5 段
`[0, topFade/h, bandStart/h, bandEnd/h, 1]`，颜色 `[…solid, solid@0.2, clear]`；
`bandTailAlpha <= 0` 时仍走原来「末端即 clear」的分支。`lyrics_view.dart` 的
`gradient()` 传 `AmLayout.lyricTailAlpha`，落点 `lyricFocusY` 一点没动，所以
「控件一动、词就跳」不会复发。

真机口径（1440×2560px = 360×640dp，dpr 4.0，像素位置直接 px/4 读出）：歌词态
`controlsTop ≈ 236dp`（封面已收小，控制区比完整播放页更高），带子自
`236 − 640×0.15 = 140dp` 起淡，236dp 处降到 0.2 后一路淡到 640dp。证据
`shots/lyrics_tail_b.png`（控件已自动收起）：当前句下方三行分别落在 214 / 231 / 254dp，
254dp 那行正吃在 0.2 的尾段里仍可辨 —— 修前它与下面整片一样是 0。

### 歌词键是进/出的双向门（2026-11-04）

底部动作条第三格原本只能进不能出（`_toPane` 的歌词分支第一句就是
`if (_pane == lyrics) return;`），进了歌词态只能点抓手绕回主态再关。现在照队列那格
写成 toggle：歌词态再点一次回主态，无障碍台词跟着当前态走（`退出歌词` / `歌词`）。

### 队列页：历史在当前曲之上，飞行行靠弹簧吸附收尾（2026-11-01）

`lib/ui/music_queue_page.dart` 的顺序照上游 `PlayerQueuePage.kt:705-720`：整条队列是
「听过 → 在听 → 待播」的时间轴，所以 `_buildHistorySection` 放进 `ReorderableListView`
的 `header:`、排在 `_buildHeader` 之前，页脚不再挂历史。

滚动锚点跟着改：`onHeaderOffsetChanged` 上报的不再是「负的滚动量」，而是
`_historyHeight − offset`（历史区高度由 `MeasureSize` 实测）。父级用它在
`headerTop + offset` 画那枚共享封面 —— 滚动量为 0 时封面正好落在当前曲槽位上。

另修一处同类 bug：`AmMotion.lyricSimulation` 没开 `snapToEnd`，`animateWith` 停下时
value 停在 0.9999x，`_queueHeader.value >= 0.999` 永不成立 —— 飞行标题行不消失、
挡在「已播放 · N 首」上，槽位里也没有封面。与 `_playEnter` 那次同源，凡是用 spring
驱动、又在端点用 `>= 0.999` 做落地判据的地方都要开吸附。


## 发现页（音乐模式）：chips → 满宽主推 → 双列网格

上游 `FindMusicScreen.kt` 的发现页只有三段，顺序固定，谁也不许插队：分类 chips 行、
一张满宽主推卡、其余歌单落成两列网格。我们此前是「每日推荐横滑 + 推荐歌单网格」，
少了两段里最像上游的那一段（主推卡），所以整页看着像书城而不像音乐发现页。

| 部件 | 取值 | 出处 |
| --- | --- | --- |
| 分类 chips | 横 16 起排、间距 8、全圆角、pad 横 15 纵 7（高 34）、Subheadline 15/20 | `FindMusicScreen.kt` §3.2 |
| chip 选中态 | 皮肤 accent 实底 + 白字；未选是 grouped background | 同上 |
| 主推卡 | `aspectRatio 1.12`、圆角 22、横留白 16（与 chips 同一条 pagePad） | `FindMusicScreen.kt:270` |
| 主推卡遮罩 | `Transparent → Black α0.72`，从卡片高度 280/720 处起 | 同上 |
| 主推卡左上 | `music.note` 38dp 白，离角 18dp —— 它只是「这是歌单」的记号，不做按钮 | 同上 |
| 主推卡左下 | 小标 12/16 白 α0.82（copywriter，没有就写「发现」）→ 标题 22/28 白、最多两行 → `▶ 播放量` 15/20 | 同上 |
| 网格卡 | 封面 1:1 圆角 16、播放量徽标贴右上离角 6、封面到标题 7dp、标题 15/20 两行、**没有副标题** | 同上 |
| 徽标底 | Black α0.42 胶囊、pad 横 7 纵 3、`play.fill` 11 + 3 + Caption1 12/16 SemiBold 白 | 同上 |
| 网格缝 | 列缝 12 靠不对称内距（第 0 列 16/6、第 1 列 6/16），行距 16 | 同上 |

播放量文案只有一个出口：`formatPlayCount(int)`（`lib/music_feed.dart` 顶层）。≥1e8 写「x.x亿」、
≥1e4 写「x.x万」、其余原样。主推卡与网格卡共用 `_countLabel`：有播放量报播放量，
拿不到（QQ / 酷狗的口没有这个字段）才退回「N 首」—— 两处各写一套，迟早出现一张卡写
「85 首」另一张写「4.4万」的自相矛盾（本轮就是这样被实拍抓到的）。

分类清单是本地固定表（`_kMusicCats`，18 项，首项「全部」），因为源站的分类名对不上：
QQ 是 categoryId 空间、酷狗要另走 `rank/list` 的 tagid，只有网易云认 `cat` 字符串。
点一个 chip 就 `MusicFeed.load(cat: …)` 重取一批（「全部」传 null 走个性化推荐口），
缓存键里带 cat，切回来不必重拉。

### 状态栏必须是透明的

浅色模式下此前状态栏压着一条 25% 黑纱（实拍采样 191,191,191，`shots/dv_cat_04_light.png`），
白底被切掉顶上一条；深色下这条纱看不出来，所以只在浅色暴露。上游是 `enableEdgeToEdge()`，
内容一直顶到状态栏下面。现在 Shell 根部包一层 `AnnotatedRegion<SystemUiOverlayStyle>`：
`statusBarColor` / `systemNavigationBarColor` 全透明，图标亮度跟着主题走。修复后同一位置采样
255,255,255（`shots/dv_cat_05_light.png`）。播放页自己有 `AnnotatedRegion`，仍然优先。

## 返回键

`lib/ui/back_policy.dart` 的 `resolveBackTarget` 是纯函数，返回
`closeLayer` / `closeSettingsDeep` / `backToDiscover` / `exitApp` 四选一。
次序错一次，用户看到的就是「按返回 App 直接没了」；在 shell 里把每条路径点一遍成本太高，
钉成纯函数就能直接测。
