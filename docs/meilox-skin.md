# MeiloX 风格皮肤（1.0.1 之后）

界面语言整体搬到 MeiloX（`NEORUAA/MeiloX` 1.55.1，Apple Music 风 + 液态玻璃）。
参照截图在 `shots/meilox_01.png`、`shots/meilox_player.png`、`shots/meilox_discover.png`；
本版实拍在 `shots/mx_home.png`、`shots/mx_discover.png`、`shots/mx_shelf.png`、
`shots/mx_settings.png`、`shots/mx_play.png`。

这一版不是「照截图调参」，是**照 Kotlin 源码逐项移植**：每个数值都能追到
`文件:行号`，出处表在 [meilox-src/](meilox-src/)（底栏玻璃 / 播放页 / 首页发现 / 书库 / 主题设置，五份共
≈3000 行）。

## 为什么是换皮，不是换基座

用户最初问过「直接拿 MeiloX 改」。结论是不改：

- MeiloX 是 **GPLv3** 的 Kotlin + Jetpack Compose 工程（约 86k 行），还依赖一个 pin 到
  具体 commit 的 `NEORUAA/Glasmio`；构建要 **JDK 21 + Android SDK 37**，本机只有 JDK 26
  与 SDK 36。
- 更要紧的是 MeiloX 里没有 GT Listen 的核心资产：五个目录源的解析与签名
  （`lib/source.dart`）、链路权重与冷却、多集专辑模型、整本下载、超级岛。换基座等于
  把这些重写一遍，而 GPLv3 会传染到整个 App。

所以搬的是「观感」：数值、版式、动效节奏。业务逻辑一行没动。

## 四层结构

| 层 | 文件 | 职责 |
| --- | --- | --- |
| 数值 | `lib/core/meilo_skin.dart` | 唯一数值来源：颜色（深浅各一套，含 `fill` / `stroke` / `placeholder` / `sheetGradient` / `toastFill` 这批语义口）、圆角、间距、字号、底栏/迷你条/播放页的几何、动效时长。页面里**不许再写字面量**，也**不许自造颜色** —— 2026-10-29 起 `SurfaceTone` 与 `SurfaceChip` 也从这里取，旧的暖纸 `#FCFAF7` / 暖玫红 `#E05672` 已退役。 |
| 字体 | `lib/core/meilo_type.dart` | SF Pro 四档字重（`assets/fonts/SFPro-*.ttf`，各 ≈1MB）+ MeiloX 的 12 档字阶 + 字间距（绝对值 sp）。 |
| 强调色 | `lib/core/meilo_accent.dart` | HCT 校正到 ≥4.5:1、按亮度翻黑/白字、容器色 α0.26/0.16、封面取色两级派生。 |
| 开关 | `lib/core/skin_controller.dart` | `SkinController`（ChangeNotifier + SharedPreferences）+ `SkinScope`（InheritedNotifier）。 |

持久化键 `skin.dynamic_theme` / `skin.accent` / `skin.letter_spacing` / `skin.fixed_dock` /
`skin.glass`，与不随皮肤变化的 `app.theme_mode`（`ThemeController`）分开存：
主题模式是「白天/晚上」，皮肤开关是「长什么样」。

`MaterialApp` 的 `theme` / `darkTheme` 由 `_appTheme(brightness, tracking)` 生成：
`fontFamily: 'SF Pro'` + `textTheme: MeiloType.textTheme(tracking)`，所以拖字间距滑杆会整树重建。

## 版式规格

### 首页（`lib/ui/home.dart`）

静态大标题（34/41 w700，不折叠），**盒顶 = 安全区 + 74dp**（实机量得字形顶落 204px，
与原版 204px 对齐；34sp 字形在 41dp 行框里上偏 4dp）；标题盒底 57dp 是问候（22），
再 10dp 进首排卡（实机卡顶 468px vs 原版 469px）。首排是横滑卡：宽 158dp、高 200dp、圆角 12，**封面满铺 + 底部 120dp
Transparent→Black α0.38 的 scrim**，左下「回数」胶囊（白 α0.16 / r8 / 11sp），
标题白 15/20 w600 压在 scrim 上。横滑间距 12dp、首尾内距 16dp（`ListView.separated`）。

### 发现页（`lib/ui/discover.dart`）

页头同首页口径（74dp 盒顶），标题盒底 34dp 进首个板块；**chips 排在最前**，行首是
一颗常亮的「全部」（墨色底 + 纸色字，不可点：这里的胶囊是入口不是筛选态，MeiloX 那颗
是"已选中的筛选项"，少了它行首会空出一段没有锚点的留白）；满宽主推卡 ratio 1.12 /
圆角 22 / 压暗 α0.72；题材 chips 高 34（15/20，内距 15/7）间距 8；热播榜恒 2 列，封面 1:1 圆角 16 + 0.5dp `#8E8E93` α0.35 描边，
标题 15/20 w500、副标 13/18。板块节奏 24，板块标题 20 Bold（横 16 / 纵 12）。

### 书库（`lib/ui/shelf.dart`、`lib/ui/all_books.dart`）

页面自绘不透明底（`MeiloSkin.page`），顶栏内容 62dp、折叠后 56dp，折叠标题 17/22 w600
（`alpha` / `scale .92+.08p`）。列表行 66dp（封面 54 圆角 9、间距 12，发丝线从
`16+54+12=82` 起画）；收藏栅格 1:1 圆角 10、缝 12、列宽下限 180。分段控件走
`SurfaceSegmented`：高 32、指示胶囊高 28、内距 2（`GlassControls.kt` 的 32dp 轨道）。

### 播放页（`lib/ui/play.dart`）

三条独立内缩（`AppleMusicDimensions.kt:7-9`）：封面 26、进度条 26、标题/控制排/底部图标 28。
封面**宽度驱动**：`side = min(视口宽 − 52, 可用高度)`，圆角 12，阴影 blur 32 / offset (0,8)；
实测 360×640 下 275dp（550px），与原版 264dp 同级。
标题 18/21 Bold **单行截断** + Shadow(黑 α0.3, 2/2, 12)，歌手 17/21 白 α0.4 单行；
右上两颗 44dp **白 α0.10 实心圆**（不是玻璃：`shots/_mx_star_zoom.png` 实拍确认无模糊无折射），
图标 24 / 22 白 α0.8。
进度条容器 20dp、常态 7dp、按下 12dp（spring 0.6/200），已播纯白、未播白 α0.5；时间 12sp 与 11sp Bold。
控制排 Row 84、三颗 flex 10 各命中 64、图标 44，**主播放键是透明底白字形**（不是白圆），
按下叠白 α0.1 水洗（进 40ms / 出 300ms）；暂停时封面缩到 0.75。
底部**一排 5 枚**（简介 / 定时 / 音量 / 播放模式 / 队列），28dp 字形、整行 α0.5、命中 48、距底 28。
顶栏是居中拖拽把手（36×4 白 α0.3，距顶 8），左上留 48dp 不可见返回热区，右端倍速胶囊 32dp 高白 α0.12。
背景 = 封面取色纹理（饱和 ×3.0、亮度 ×0.75）+ 径向暗角 + 逐段折半的 scrim。

### 播放页展开 / 收起（`lib/ui/player_sheet.dart`）

迷你播放条胶囊就是锚点：点进去时记下胶囊的全局矩形（`main.dart` 的 `_captureSheetOrigin`），
`PlayerSheetTransition` 按 `PlayerSheetMotion.kt` 的三条曲线把整页从那个矩形推到全屏。

- 弹簧 stiffness 300 / damping 2√300（ζ=1，不回弹），量化成 `kPlayerSheetDamping = 34.64101615137755`。
- 背景接管 `playerBackgroundAlpha(p) = easeInCubic(p / 0.99)`：全屏先铺一层播放页底色，
  p→0.99 变不透明，再往上完全交给播放页自己的封面取色背景。
- 这块「播放页底色」分浅/深两档（`playerBackdropColor(palette, dark:)`）：深色饱和 0.30 / 亮度 0.10，
  浅色 0.20 / 0.58。**浅色下必须走亮档** —— 恒用暗色那一档时，展开/收起的中段整屏会先铺一块近黑
  （实测中位亮度 33，而浅色播放页本身是 ~130），主观上就是「点开/收起黑屏一下」。
  听书模式的播放页是恒暗的彩色场，所以那一支永远取暗档。
- 内容 `playerContentAlpha(p) = easeOutCubic((p − 0.2) / 0.6)`：p<0.2 是空壳，0.8 之后全显示。
  窗口和曲线都比源码（0.3→0.9、easeInCubic）提前、前重后轻：源码那段靠**封面快照飞行**撑住前 60% 的画面，
  我们不做跨组件快照，形变期间唯一可见的就是容器本身，页面再淡就等于整块空地。easeIn 下 p=0.6 时内容只有 0.125，
  遮罩 0.875 ≈ 铺一块纯色，主观上就是「展开先空白一下」。
- **形变期间不许 offstage 底下那页**（`playerHidesUnderlying`，`main.dart` 的 `hideUnder`）：容器是从迷你条原位
  长出来的，底下的首页必须全程可见，背景由 sheet 自己的 backdrop 层在 p→0.99 时接走，走到 1 才让 `Offstage` 盖掉。
  早先是一进层栈就 offstage，中途屏幕上只剩第一层那块平色底 —— 浅色是一片 `#F2F2F7`、深色是一片黑，
  这就是用户两次报的「点开播放条先黑屏/空白」，跟 backdrop 颜色和内容曲线都无关。
- 迷你条 `playerMiniContentAlpha(p) = 1 − easeOutCubic(p / 0.8)`；按下高光 `1 − easeOutCubic(p / 0.99)`。
- 容器圆角从胶囊的半高插到 0，再按 `shortestSide / 2` 夹紧；收起是同一条弹簧反向，
  **起点取当前动画值**（写死 0 会一帧就结束，这是第一版的实际 bug）。

两处有意偏离：不搬封面快照（跨组件矩形约定太脆），内容 Opacity 只在动画期间存在
（这页顶着 44 sigma 的封面模糊，常驻 Opacity 会逼整页离屏合成）。逐帧实测见
`shots/sheet_open_close2.png`（展开 8 格 + 收起 8 格）。
### 底栏（`lib/ui/meilo_dock.dart`：库 `GlassTabBar.minimizable` 的薄壳）

悬浮胶囊：**面高 60 / 圆角 26 / 左右 20 / 距底 16 / 图标 28 / 标签 10sp**。
形态、指示器、透镜、弹簧与两态折叠全交给库组件，我们只传 `selectedIndex` / `minimized` /
`barHeight` / `indicatorColor: dockIndicatorColor(dark)` / 配色（选中吃强调色、未选中 `ink α0.72`）/
`pressScale: 1.02` 和一份 `navGlass` settings；`lib/main.dart` 的 `_MeiloDock` 只留字形表与 accent 传参。
指示块恒为中性 10%（浅黑 α0.10 / 深白 α0.10，`GlassBottomBar.kt:789-793`），不吃歌曲色。
字形按实机混排：首页 house **描边**、发现 safari **实心**、媒体库 方框叠音符 **实心**、
设置 gearshape **描边**（选中只换色不换字形）。
材质走 `navGlass()` + `GlassQuality.premium`（配方见 [ui-design.md](ui-design.md)）。
右侧同排一枚 **60dp** 圆形搜索键（同材质、圆角 = 高度一半、26dp 放大镜），作为 `trailingButton` 交给组件。
「固定底部标签栏」打开后：左右 0、距底 0（`barBorderRadius` 只能四角同值，贴底两角由父级裁掉）。
页面往下翻时整簇从 **112 矮到 44**：底栏本身 60→44，四格收成一颗 44 圆（只剩选中图标），迷你条滑到同一行
成为中间胶囊，右侧搜索圆钮不动 —— 三者同中心线；点圆或往回滚即展开（触发量是累积位移 20dp，不是单帧 delta）。
两态阈值与行高在 `lib/ui/meilo_dock.dart`，滚动触发与几何常量在 `lib/core/dock_compact.dart`，
配方与踩坑见 [ui-design.md](ui-design.md#dock-two-states)。

### 迷你播放条（`lib/ui/common.dart` 的 `MiniPlayerCapsule`）

高 **44**（不是 56）、真胶囊、封面 28 圆角 5、标题 13 w600 / 副标 11（`fg α0.72`），
右侧两颗**裸图标**（播放 22 / 下一首 26，白 α0.85）—— 原版就没有磨砂圆钮。
材质与底栏**同一份 `navGlass` settings**（同一个壳 `navGlassShell`，容器色 / 内阴影 / 边高光 / 投影全是
`LiquidGlassSettings` 字段），不再单独调参。**条上不画进度线**：进度只由播放页交代。

### 外观页（`lib/ui/appearance.dart`、`lib/ui/settings.dart`）

iOS 分组卡（圆角 26、行内距 16、图标方片 34（字形 19）+ 间距 12、行高 52/68、分隔线缩进 62 —— 与行文字同一条左缘），
控件是页面内自绘的 `IosListRow` / `IosSwitch` / `IosSlider` / `IosSegmented` / `IosPopUpButton`。
设置页目录层的大标题同样是 **74dp 盒顶**（与首页/发现/书库同一条基线，切 Tab 时标题
不会上下跳；子页有自己的返回顶栏，仍用窄内距）。
字间距是**绝对值 sp**（0–1.4，步进 0.2，默认 0.7，显示 `0.7 sp`），旧版本按倍率存的
1.0/1.25 会在 `SkinController.load()` 里折算成 0.7/0.875。
强调色 21 色板（Wrap 折行）+ 跟随封面；「液态玻璃」总开关关掉，底栏折射同时收掉、退化成实心雾面（省 shader）。

### 全局配色主题（`lib/core/theme_preset.dart` + `MeiloSkin.surfacesOf`）

「外观 → 主题」给整套**全局**纸面换色系：页底 / 卡片 / 升高卡 / 占位 / 发丝线都从主题
种子色的色相派生（彩度压到纸面能承受的范围），正文仍是墨黑 / 纯白，所以任何主题下对比度都安全。
「墨白」= 原 MeiloX 中性值逐字节不变；其余主题只是给纸面上一层同色相。

**主题风格**：纯色 / 渐变。纯色 = 平色纸面；渐变 = 同色相纵向渐变（`MeiloSkin.pageDecoration`）。
背景层落在 `MaterialApp.builder`，主壳与路由页共读这一层，路由 Scaffold 底色设透明 ——
所以弹层 / 对话框也吃同一张底。

**播放页单独一档**（设置 → 外观 → 播放页 → 播放页背景）：封面取色（默认，保留
`MeshFlowBackdrop` / `_CoverBackdrop` 取色链路）/ 封面渐变（取封面两族色相做的顶亮底黑渐变，
换歌跟着换色）/ 纯色 / 渐变。它与全局主题互不影响：
全局换主题不改播放页，播放页换背景也不改全局。

## 玻璃纪律

全站只剩**两处**玻璃：迷你播放条、悬浮胶囊底栏（含搜索圆钮）。
播放页那两颗 44dp 圆键在移植时按源码改成了**白 α0.10 实心圆**，不再算玻璃。
内容区（榜单卡、空态卡、分段控件、抽屉、Toast）一律不透明或纯色。

## 与参照图的已知差异

| 项 | MeiloX | 这里 | 原因 |
| --- | --- | --- | --- |
| 底栏选中态 | 指示器胶囊，无文字强调 | 指示器胶囊（黑/白 α0.10）+ 选中图标吃强调色 | 块子是中性色，选中只靠强调色与那块胶囊区分 |
| 顶部返回 | 上滑手势收页 | 同上 + 左上 48dp 隐形热区 | 触屏车机都能退回 |
| 首页右上 | 账号头像圆钮 | 无 | 没有账号体系，不放假门 |
| 歌词 | 逐行滚动 + 逐字高亮 | 完全一致：点封面切歌词页，整行 LRC 与逐字 yrc 两档都走 | 网易 `/api/song/lyric/v1` 直接给 yrc，不用解密；覆盖率实测 16/32，没有 yrc 的歌回落整行 |
| 播放页展开 | 锚点 sheet（`PlayerSheetMotion.kt`） | 完全一致：胶囊矩形 → 全屏锚点弹簧，背景接管 / 内容淡入 / 圆角插值都照源码 | `lib/ui/player_sheet.dart` |
| 底栏玻璃叠层 | 折射 + 2–4 层 Luminosity/Plus/Darken/Lighten + 内阴影 + ShadowLift | 全部由 `LiquidGlassSettings` 字段表达，基线是库的 iOS 27 预设，再把四件光学成分打开：雾面 `frost` 14 / `frostOpacity` 0.60·0.72、折射带 `thickness` 44 + `refractiveIndex` 1.40 + `spherical`、边高光 `lightIntensity` 0.22·0.20 / `fresnelStrength` 0.22·0.18 / `rimLight` 1.6·1.7 / `edgeAbsorption` 0.06、色散 0.02 与投影（浅色双层 `BoxShadow`、深色 `shadowElevation` 8），容器色 0x87F7F4F1 / 0x1FFFFFFF。2026-11-02 之前手绘的三层高级混合、2026-11-05 之前只开雾面的 A 档都已退役 | 源码的 ColorBurn 内阴影没有等价物，`rimShade` 是库的近似；Darken/Lighten 那两层并进 `rimShade` / `bodyShade`，没逐层复刻 |
| 播放页背景 | mesh 流体 shader | 色浆网格流体已落地（`lib/ui/mesh_backdrop.dart`：32×32 色浆 + BHP 网格 + 逐顶点 uv 旋转 + 1/255 dither + 五档暗角） | 只剩音频频谱响应没搬（播放链路没有 FFT 输出），详见 [ui-design.md](ui-design.md) 的流体背景一节 |
| 书库图标 | 唱片库 | 文件夹 | 仓库内置的 lucide 子集里没有 library |
| 字体 | SF Pro（含中文？不含） | SF Pro 拉丁 + 系统中文回退 | `uC.ttf` 只有 9,905 个拉丁字形，无 CJK |

## 验收

```bash
D:/develop/flutter/bin/flutter.bat analyze          # No issues found!
D:/develop/flutter/bin/flutter.bat test            # 163 个文件 / 1516 个用例
SKIP_INSTALL=1 bash tools/build_apk.sh             # 产物落 dist/
```

真机核对走雷电 gt2（adb `127.0.0.1:5557`，`wm size 1440x2560` / density 640）：
`adb install -r dist/gt_music-latest.apk` → 截图见 `shots/mx_*.png`。
