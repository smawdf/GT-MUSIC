# 04 · MeiloX 主题 / 设置页家族 / iOS 列表控件 规格

来源仓库（只读）：`D:/kaifa/apks/meilox_src/`。行号一律指该仓库内文件，路径前缀约定：

- `app/` = `src/app/src/main/java/com/ljyh/mei/`
- `core/` = `gla/glasmio-core/src/main/java/io/github/neoruaa/glasmio/core/`
- `gui/` = `gla/glasmio-ui/src/main/java/io/github/neoruaa/glasmio/ui/`
- `gscaf/` = `gla/glasmio-scaffold/src/main/java/io/github/neoruaa/glasmio/scaffold/`
- `gicons/` = `gla/glasmio-icons/src/main/java/io/github/neoruaa/glasmio/icons/`
- `zh/` = `src/app/src/main/res/values-zh/`

Compose 的 `dp` 直接等于 Flutter 逻辑像素，`sp` 等于 Flutter `fontSize`；全文不做 density 换算。

---

## 0. 先回答三个会被抄错的点

**0.1 强调色谁生效 → MeiloX 侧，且默认不是 0xFFEFB8C8。**

```kotlin
// app/MainActivity.kt:517-523
val defaultAccent = if (effectiveDark) Color(0xFFFF4245) else Color(DefaultAccentColorArgb.toInt())
val configuredAccent = if (accentColorArgb == DefaultAccentColorArgb) defaultAccent else Color(accentColorArgb.toInt())
val effectiveAccent = if (dynamicTheme) targetThemeColor ?: defaultAccent else configuredAccent
```

- `DefaultAccentColorArgb = 0xFFFF3B30L`（`app/constants/PreferenceKeys.kt:53`）；`AccentColorKey = "accentColor"`，Long 型（:54）。
- 所以默认强调色：**浅色 0xFFFF3B30 / 深色 0xFFFF4245**（`MainActivity.kt:517`）。
- `app/ui/theme/Color.kt:16` 的 `DefaultThemeColor = Color(0xFFEFB8C8)` 全仓库只有这一行声明，**从未被引用**（:17 还留着注释掉的 0xFF4285F4）→ 它是死常量，不要照抄成默认值。
- Glasmio 库自己的默认 accent `0xFFFF3B30 / 0xFFFF4245`（`core/GlassTokens.kt:143-146` `defaultGlassColors`）只在无人注入时兜底；MeiloX 在 `MainActivity.kt:534-537` 用 `defaultGlassColors(isDark, accent = MaterialTheme.colorScheme.primary)` 全量覆盖，实际 accent 由上面那三行决定。

**0.2 用户可调字间距的真实范围是 0.0–1.4 sp，默认 0.7 sp。**

`DefaultInterfaceLetterSpacing = 0.7f`（`PreferenceKeys.kt:55`）、`MaxInterfaceLetterSpacing = 1.4f`（:56）、`InterfaceLetterSpacingKey = "interfaceLetterSpacing"`（:57）。滑杆 `valueRange = 0f..MaxInterfaceLetterSpacing`（`app/ui/screen/setting/AppearanceSettings.kt:188-196`），松手按 0.1 取整落库。
gt_listen 现方案写的 0.9–1.25 是自定区间，与 MeiloX 不一致——若要"一比一"，改 0.0–1.4 / 默认 0.7 / 步进 0.1。

**0.3 设置行高不是 56，是 52 / 68；卡片圆角不是 22，是 26。**

`GlasmioListRow` 行高 `subtitle == null ? 52.dp : 68.dp`（`gui/IosLists.kt:119`）；`GlasmioGroupedList` 与全部 `GlasmioCard` 用 `ContinuousRoundedRectangle(26.dp)`（`gui/IosLists.kt:62`、`gui/GlassControls.kt:509`），即 `GlasmioDimensions.regularCornerRadius = 26.dp`（`core/GlassTokens.kt:48`）。设置页内既没有 56dp 行也没有 22dp 圆角。

---

## 1. 色板

### 1.1 应用基础色（`app/ui/theme/Color.kt`，22 行，全量）

| 名称 | ARGB | 用途 |
| --- | --- | --- |
| Purple80 | 0xFFD0BCFF | Compose 模板残留 |
| PurpleGrey80 | 0xFFCCC2DC | 同上 |
| Pink80 | 0xFFEFB8C8 | 同上 |
| Purple40 | 0xFF6650A4 | 同上 |
| PurpleGrey40 | 0xFF625B71 | 同上 |
| Pink40 | 0xFF7D5260 | 同上 |
| DefaultThemeColor | 0xFFEFB8C8 | (:16) **未被引用**，见 0.1 |

实际用色全部在 `Theme.kt` 的 scheme 与 `GlassTokens.kt` 的 `GlassColors` 里，下面两节才是真正要抄的。

### 1.2 Material scheme（`app/ui/theme/Theme.kt:75-112`）

| 槽位 | 深色 | 浅色 |
| --- | --- | --- |
| primary | accent（动态：封面取色校正后） | accent |
| onPrimary | 动态时 `accentContentColor(accent)`，否则 **Color.White** | 同左 |
| primaryContainer | accent α 0.26 | accent α 0.16 |
| background | **Color.Black** | **Color(0xFFF2F2F7)**（groupedBackground） |
| onBackground | White | Black |
| surface | Black | White |
| onSurface | White | Black |
| surfaceVariant | **0xFF1C1C1E** | **0xFFF2F2F7** |
| onSurfaceVariant | **0xB2EBEBF5** | **0x993C3C43** |
| surfaceDim | Black | 未覆盖（M3 默认） |
| surfaceBright | 0xFF2C2C2E | 未覆盖 |
| surfaceContainerLowest | Black | 未覆盖 |
| surfaceContainerLow | 0xFF1C1C1E | 未覆盖 |
| surfaceContainer | 0xFF1C1C1E | 未覆盖 |
| surfaceContainerHigh | 0xFF2C2C2E | 未覆盖 |
| surfaceContainerHighest | 0xFF3A3A3C | 未覆盖 |
| outline | 0xFF8E8E93 | 未覆盖 |
| outlineVariant | **0x2BFFFFFF** | **0xFFE6E6E6** |
| error | 0xFFFF4245 | 0xFFFF383C |

配套行为：`LocalContentColor = onBackground`、`LocalTextStyle = typography.bodyLarge`（:137-138）；accent 用 `animateColorAsState(seedColor, tween(600))` 过渡（:67-69），动态模式下再过 `ColorExtractionUtils.themeAccentColor`（:71-73）。

### 1.3 GlassColors（真正画在玻璃/卡片/文字上的值）

缺省 light（无人注入时，`core/GlassTokens.kt:116-131`）与运行时（`defaultGlassColors`，:143-173）对照——**运行时值才是有效值**：

| 字段 | 深色 | 浅色 | 用在哪层 |
| --- | --- | --- | --- |
| content | 0xFFFFFFFF | 0xFF000000 | 行标题、大标题、图标默认 tint |
| secondaryContent | 0xB2EBEBF5（EBEBF5 α 0.698） | Black α 0.58 = 0x94000000 | 行副标、分组标题、页脚说明 |
| tertiaryContent | 0x4DEBEBF5（α 0.302） | 0x4D3C3C43 | 右侧 chevron、占位符 |
| container | 0x8A1C1C1E（1C1C1E α 0.54） | 0xA3F8F8FA（F8F8FA α 0.64） | 玻璃卡常规底色 |
| prominentContainer | accent α 0.76 | accent α 0.84 | 选中胶囊、脏标记 |
| subtleStroke | 0x2BFFFFFF | White α 0.64 | 玻璃描边 |
| groupedBackground | 0xFF000000 | 0xFFF2F2F7 | 页面底 |
| elevatedBackground | 0xFF1C1C1E | 0xFFFFFFFF | **设置卡/分组列表底** |
| separator | 0x2BFFFFFF | 0xFFE6E6E6 | 发丝线 |
| destructive | 0xFFFF4245 | 0xFFFF383C | 退出登录、删除 |
| accent | 0xFFFF4245 | 0xFFFF3B30 | 图标 tint、PopUpButton 文本、Switch 开启色 |

分区底/分段控件底：`segmentedControlBackground` 深色 `White α 0.12`、浅色 `0x1F767680`（`core/GlassTokens.kt:57-58`）。

### 1.4 透明度的合成规则（这层不能只看 alpha）

- 设置卡底：`elevatedBackground × LocalGroupedListBackgroundAlpha`，该 local 缺省 **1f**（`core/GlassTokens.kt:136`，`gui/IosLists.kt:59-61`）→ 设置页卡片在手机上其实是**完全不透明**的，玻璃只出现在顶栏/底栏/弹窗。
- sheet 内的分组列表把 alpha 降到 `SheetGroupedListBackgroundAlpha = 0.55f`（:139），再用 `compositeOver(elevatedBackground)` 预混。
- 混合模式：全仓库 `BlendMode` 只出现在 shader 玻璃里；UI 层都是默认 **SrcOver**（`Modifier.background` / `drawRect`），不要引 Plus/Multiply。
- 顶栏毛玻璃 tint：`pageBackground α 0.78` + `maxRadius = 10.dp` 的渐进模糊（`gscaf/IosPinnedListPage.kt:250-254`），视觉上等价 Flutter 的 `BackdropFilter(blur 10) + ColoredBox(tint 78%)`。

---

## 2. 字体

### 2.1 应用字号表（`app/ui/theme/Type.kt:16-33`，`appTypography(letterSpacing)`）

字体族：`AppFontFamily = FontFamily(Font(R.font.sf_pro, FontWeight.Normal))`（:12）——仓库内自带 SF Pro。base `TextStyle` 统一挂 `letterSpacing`（用户可调）与字体族（:16）。

| 语义 | fontSize | lineHeight | fontWeight | 用在哪 |
| --- | --- | --- | --- | --- |
| headlineLarge | 34 sp | 41 sp | Bold(700) | 页面大标题（largeTitle） |
| headlineMedium | 28 sp | 34 sp | Bold | 未在设置页出现 |
| headlineSmall | 22 sp | 28 sp | Bold | title2 |
| titleLarge | 20 sp | 25 sp | SemiBold(600) | 区块标题 |
| titleMedium | 17 sp | 22 sp | SemiBold | headline（顶栏单行标题） |
| titleSmall | 15 sp | 20 sp | SemiBold | 次级标题 |
| bodyLarge | 17 sp | 22 sp | Normal(400) | **设置行标题、PopUpButton 文本、菜单项** |
| bodyMedium | 15 sp | 20 sp | Normal | subheadline（**设置行副标**） |
| bodySmall | 13 sp | 18 sp | Normal | footnote（页面脚注说明） |
| labelLarge | 17 sp | 22 sp | SemiBold | 按钮 |
| labelMedium | 12 sp | 16 sp | Medium(500) | caption（顶栏副标） |
| labelSmall | 10 sp | 12 sp | Medium | caption2 |
| displayLarge/Medium/Small | base 无覆盖 | 继承 | 继承 | 未使用 |

### 2.2 iOS 语义映射 + 字距（`core/GlassTokens.kt:61-114`、`core/GlasmioTypography.kt:33-43`）

| IosTypography | 取哪个 | tracking(sp) |
| --- | --- | --- |
| largeTitle | headlineLarge 34/41 | **+0.40** |
| title1 | TextStyles.title1 28/34 | +0.38 |
| title2 | headlineSmall 22/28 | −0.26 |
| title3 | TextStyles.title3 20/25 | −0.45 |
| headline | titleMedium 17/22 | −0.43 |
| body | bodyLarge 17/22 | −0.43 |
| callout | TextStyles.callout 16/21 | −0.31 |
| subheadline | bodyMedium 15/20 | −0.23 |
| footnote | TextStyles.footnote 13/18 | −0.08 |
| caption1 | TextStyles.caption1 12/16 | 0 |
| caption2 | TextStyles.caption2 11/13 | +0.06 |
| caption | labelMedium 12/16 | 同 caption1 |

注意：行标题/副标用的 `body`、`subheadline` 的 tracking 是**负值**（−0.43 / −0.23），这是 iOS 观感的关键；Flutter 侧对应 `TextStyle(letterSpacing: -0.43)`。

用户字距与上表叠加方式：`appTypography(letterSpacing)` 先给 base 赋值，具体语义样式未各自覆盖 letterSpacing 时继承该值——所以调字距会影响**全部**文字（含标题），但 `GlasmioTypography` 里显式写 tracking 的样式会盖掉它。落地时建议：字母间距只作用 body/subheadline/footnote 这类正文语义。

### 2.3 字重档（`core/GlasmioTypography.kt:182-188`）

非强调 = 400；斜体 = 591；largeTitle/title1/title2 的强调 = **700**；其余强调 = **590**；headline 恒强调。
行高样式：`LineHeightStyle(Alignment.Proportional, Trim.None, Mode.Fixed)`——即行高固定、不做首末行 trim。

### 2.4 动态字体 13 档（`core/GlasmioTypography.kt:212-223`）

列序固定：LargeTitle, Title1, Title2, Title3, Headline, Body, Callout, Subheadline, Footnote, Caption1, Caption2（size/leading）。默认 = **Large**：

| 档 | LargeTitle | Title1 | Title2 | Title3 | Headline | Body | Callout | Subheadline | Footnote | Caption1 | Caption2 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| xSmall(:212) | 31/38 | 25/31 | 19/23 | 17/22 | 14/19 | 14/19 | 13/18 | 12/16 | 12/16 | 11/13 | 11/13 |
| Small(:213) | 32/38 | 26/31 | 20/23 | 18/22 | 15/19 | 15/19 | 14/18 | 13/16 | 12/16 | 11/13 | 11/13 |
| Medium(:214) | 33/40 | 27/33 | 21/28 | 19/24 | 16/21 | 16/21 | 15/20 | 14/19 | 12/16 | 11/13 | 11/13 |
| **Large(:215)** | **34/41** | **28/34** | **22/28** | **20/25** | **17/22** | **17/22** | **16/21** | **15/20** | **13/18** | **12/16** | **11/13** |
| xLarge(:216) | 36/43 | 30/36 | 24/30 | 22/28 | 19/24 | 19/24 | 18/23 | 17/22 | 15/20 | 14/19 | 13/18 |
| xxLarge(:217) | 38/46 | 32/39 | 26/32 | 24/30 | 21/26 | 21/26 | 20/24 | 19/24 | 17/22 | 16/21 | 15/20 |
| xxxLarge(:218) | 40/48 | 34/41 | 28/34 | 26/32 | 23/29 | 23/29 | 22/28 | 21/28 | 19/24 | 18/23 | 17/22 |
| AX1(:219) | 44/52 | 38/46 | 34/41 | 31/38 | 28/34 | 28/34 | 26/32 | 25/31 | 23/29 | 22/28 | 20/25 |
| AX2(:220) | 48/57 | 43/51 | 43/51 | 37/44 | 33/40 | 33/40 | 32/39 | 30/37 | 27/33 | 26/32 | 24/30 |
| AX3(:221) | 52/61 | 48/57 | 44/52 | 43/51 | 40/48 | 40/48 | 38/46 | 36/43 | 33/40 | 32/39 | 29/35 |
| AX4(:222) | 56/66 | 53/62 | 50/59 | 43/51 | 47/56 | 47/56 | 44/52 | 42/50 | 38/46 | 37/44 | 34/41 |
| AX5(:223) | 60/70 | 58/68 | 56/66 | 55/65 | 53/62 | 53/62 | 51/60 | 49/58 | 44/52 | 43/51 | 40/48 |

`android:` 侧只在 `LocalDensity.fontScale` 变化时生效；Flutter 用 `MediaQuery.textScaler` 时建议只放行 xSmall–xxxLarge 六档（AX1–AX5 会让 68dp 行撑破）。

### 2.5 设置页各处的字号归属（抄的时候别错）

- 页面大标题：`IosTypography.largeTitle` **+ FontWeight.Bold**（`gscaf/IosPinnedListPage.kt:161-166`）→ 34/41、tracking +0.40、700。
- 分组标题（"主题"、"界面"）：`IosTypography.subheadline`（15/20）在 `SettingScreen` 里（`app/ui/screen/setting/SettingScreen.kt:103-111`）；`GlasmioSectionTitle` 里则是 `IosTypography.body.copy(fontWeight = FontWeight(590))`（`gui/IosLists.kt:193`）——两套并存，设置首页走前者，组内小节走后者。
- 行标题 17/22（body），行副标 15/20（subheadline），行尾数值 15/20 + onSurfaceVariant（`AppearanceSettings.kt:337-370` 的字间距行）。
- 组尾说明文字：13/18（bodySmall）+ onSurfaceVariant + padding 14.dp（`GeneralSettings.kt:89-94`）。

---

## 3. 圆角 / 间距 / 尺寸

### 3.1 两套 shape，别混

- `AppShapes`（`Theme.kt:46-52`，喂给 `GlasmioTheme`）：extraSmall 2 / small 4 / medium 8 / large 16 / extraLarge 32，全部 `ContinuousRoundedRectangle`（Apple 连续曲率，不是普通圆角）。
- `GlasmioShapes` 缺省（`core/GlasmioTheme.kt:28-32`）：8 / 16 / 26 / 38 / 44 —— 被 `AppShapes` 覆盖，**实际生效的是上一行那套**。
- 设置页/分组列表/卡片**不看 shape 令牌**，写死 `ContinuousRoundedRectangle(26.dp)`（`gui/IosLists.kt:62`、`gui/GlassControls.kt:509`）。弹窗 sheet 38dp、图标按钮 44dp 各自独立。

### 3.2 布局令牌（`app/constants/Dimensions.kt`，68 行）

| 名称 | 值 | 行 |
| --- | --- | --- |
| NavigationBarHeight | 76 dp | :38 |
| NavigationBarSurfaceHeight | 60 dp | :39 |
| NavigationBarBottomMargin | 8 dp | :40 |
| BottomBarHorizontalPadding | 20 dp | :41 |
| DetailPageHorizontalPadding | 24 dp | :42 |
| MiniPlayerHeight | 44 dp | :43 |
| QueuePeekHeight | 64 dp | :44 |
| AppBarHeight | 64 dp | :45 |
| ListItemHeight | 64 dp | :47 |
| SuggestionItemHeight | 56 dp | :48 |
| SearchFilterHeight | 48 dp | :49 |
| ListThumbnailSize | 48 dp | :50 |
| GridThumbnailHeight | 128 dp | :51 |
| SmallGridThumbnailHeight | 92 dp | :52 |
| PlayerHorizontalPadding | 24 dp | :53 |
| Album/Artist/Playlist/TrackThumbnailSize | 56 dp | :55-58 |
| CommonImageRadius | 8 dp | :59 |
| ThumbnailCornerRadius / MiniPlayerArtworkCornerRadius | 6 / 5 dp | :60-61 |
| NavigationBarAnimationSpec | `spring(stiffness = Spring.StiffnessMediumLow)` | :62 |
| HomeSectionSpacing / TitlePadding | 24 / 12 dp | :18-19 |
| HomeSongCoverSize / radius / ActionSize | 48 / 6 / 40 dp | :20-22 |
| HomeSongRowSpacing / NextPagePeek / RowHorizontalPadding / CardSpacing | 8 / 36 / 16 / 12 dp | :23-26 |
| RecommendCardWidth/Height/Reflection/CornerRadius | 240 / 300 / 60 / 12 dp | :11-16 |
| RecommendCardSpacing / PlaylistCardSpacing / PlaylistCardSize | 24 / 20 / 150 dp | :28-31 |

### 3.3 玻璃令牌（`core/GlassTokens.kt:29-55`）

`IosPageHorizontalPadding = 16.dp`（:29）；
`compactCornerRadius = 16.dp`、`regularCornerRadius = 26.dp`、`sheetCornerRadius = 38.dp`、`controlHeight = 48.dp`、`iconButtonSize = 44.dp`、`bottomBarHeight = 64.dp`（:47-55）。
间距：`GlasmioSpacing(compact = 8.dp, regular = 16.dp, section = 32.dp)`（`core/GlasmioTheme.kt:38-42`）。

### 3.4 设置页专属尺寸（不在令牌里，散落在组件内）

| 量 | 值 | 出处 |
| --- | --- | --- |
| 行高（无副标 / 有副标） | 52 dp / 68 dp | `gui/IosLists.kt:119` |
| 行左右内边距 | 16 dp | `gui/IosLists.kt:121` |
| 行图标 size | **23 dp** | `gui/IosLists.kt:129` |
| 图标→标题间距 | 12 dp | `gui/IosLists.kt:130-131` |
| 右侧 detail↔disclosure 间距 | 16 dp | `gui/IosLists.kt:160` |
| disclosure 槽 | 8 × 22 dp，chevron 17 dp | `gui/IosLists.kt:169-176` |
| 分组标题高 / 水平内距 / 底部内距 | 39 / 16 / 9 dp | `gui/IosLists.kt:187-191` |
| 分组尾注内距 | start,end 16；top 8；bottom 6 dp | `gui/IosLists.kt:202-206` |
| 值胶囊 | 高 34 dp，Capsule，水平 11 dp | `gui/IosLists.kt:213-224` |
| 设置卡（自绘行）内边距 | 14 dp | `AppearanceSettings.kt:337-405`、`PlaySetting.kt:346-438` |
| 卡内图标→文字间距 | 13 dp | `AppearanceSettings.kt:451` |
| 分组之间 | `Column(spacedBy 8.dp)`（标题↔列表） | `SettingScreen.kt:113-122` |
| 列表项之间 | 0（同一张连续卡，靠 1dp 发丝线分隔） | `gui/IosLists.kt:88` + `GlassControls.kt:499-506` |
| 页面纵向项间距 | `Arrangement.spacedBy(10.dp)` | `gscaf/IosPinnedListPage.kt:88` |

---

## 4. 页面骨架（设置页家族共用）

### 4.1 GlasmioPinnedPage 数值链（`gscaf/IosPinnedListPage.kt:190-286`）

```
statusBarHeight  = WindowInsets.statusBars
toolbarHeight    = statusBarHeight + 62.dp          (:212)
contentPadding   = start/end 16.dp, top = toolbarHeight + 10.dp, bottom = navBar + 24.dp  (:213-218)
页面底色         = backgroundColor ?: colors.groupedBackground  (:210)
顶栏模糊层高度   = toolbarHeight + (usesBackdrop ? 34.dp : 0.dp)  (:237-239)
顶栏模糊层 alpha = topBarBlurProgress = collapseProgress  (:241-243)
```

关掉玻璃（`usesBackdrop == false`）时，模糊层退回 `background(pageBackground, alpha = 1f)`（:258）——即**纯色实心顶栏**，没有任何模糊。

### 4.2 大标题收缩（`gscaf/IosPinnedListPage.kt:99-110, 145-176`）

`collapseProgress = clamp(firstVisibleItemScrollOffset / 56.dp, 0, 1)`，首个可见项 index > 0 时恒 1。

| progress | alpha | scale | transformOrigin | blur | offsetY | 内边距 |
| --- | --- | --- | --- | --- | --- | --- |
| 0 | 1 | 1.00 | (0, 0.5) | 0 | −10 dp | horizontal 4 / vertical 6 |
| 0.5 | 0.5 | 0.98 | 同上 | 3 dp | −10 dp | 同上 |
| 1 | 0 | 0.96 | 同上 | 6 dp | −10 dp | 同上 |

标题列内：主标题 34/41 Bold + `content`；副标 `subheadline` + `secondaryContent` + `padding(top = 3.dp)`（:161-174）。

### 4.3 顶栏（`gui/IosToolbars.kt:101-215`）

- 通用行高 **54 dp**，水平内距 16 dp（:160）；左导航槽与右动作槽各自成组，间距 `IosTopToolbarActionGap = 8.dp`（:97）。
- 居中标题：`padding(start = max(leadingW, trailingW) + gap, end = 同) `（:158-177）。
- 单行标题 `IosTypography.headline`（17/22）；**带副标时标题降为 `subheadline + SemiBold`（15/20）**，副标 `IosTypography.caption`（12/16）+ `secondaryContent`；均 `maxLines 1` + Ellipsis（:187-203）。
- 收缩动画（progress 0→1）：`alpha = progress`、`scale = 0.92 + 0.08 × progress`、`blur(8.dp × (1 − progress))`（:178-184）。**方向与大标题相反**：大标题随上滑消失，顶栏标题随上滑出现。
- LargeTitle 变体：Column(h16/v10) → Row 高 54 → Column `offset(y = -10.dp)` 放 34/41 标题（:120-135）。

### 4.4 返回按钮（`gscaf/IosPinnedListPage.kt:268-277`）

`GlasmioIconButton(onClick)` + `SfIcon(SfSymbol.ChevronBack, mirrored = true)`；按钮本体 44 dp（`core/GlassTokens.kt:52` iconButtonSize），图标 24 dp（`gicons/SfSymbol.kt:88` 默认值）。截图里那颗圆形玻璃底 = 44dp 圆 + 玻璃材质。

---

## 5. 设置行 / 卡片规格

### 5.1 容器 GlasmioGroupedList（`gui/IosLists.kt:51-96`）

```
Column
  .clip(ContinuousRoundedRectangle(26.dp))
  .background(elevatedBackground × LocalGroupedListBackgroundAlpha)
  .drawWithContent { drawContent();
     drawRect(background, topLeft = (16.dp, 0), size = (width - 32.dp, 1.dp)) }   // 盖掉首行分隔线
  .padding(horizontal = 0.dp)
  ← LocalMergedGlassCards = true, LocalGroupedListIconColor = accent, LocalContentColor = content
```

遮盖矩形 x 从 16 dp 起、宽 width − 32 dp，高 1 dp（:71-81）——这就是"首行没有顶线"的来源，Flutter 侧等价于给第一行加 `Divider(height:1)` 且首行不画。

### 5.2 行 GlasmioListRow（`gui/IosLists.kt:100-181`）

| 部位 | 规格 |
| --- | --- |
| 高度 | 52（无副标）/ 68（有副标） |
| 水平内边距 | 16 |
| 前导 | `leading` 槽 或 `SfIcon(systemName, size = 23.dp, tint = accent)`；图标后 Spacer 12 |
| 主标题 | `body` 17/22，单行 Ellipsis，`content` |
| 副标 | `subheadline` 15/20，单行 Ellipsis，`secondaryContent` |
| 右侧 | Row(spacedBy 16)：`detail`(body, secondaryContent) → `trailing` 槽 → disclosure(Box 8×22，chevron 17，tertiaryContent) |
| 分隔线 | 画在文本列 `drawBehind` 的 **顶部 1 dp**，颜色 `separator`；因为从文本列起画，左端自然内缩「23 图标 + 12 间距」 |
| 禁用 | 整行 alpha 0.4 |
| 点击反馈 | 无涟漪（`interactionSource = null, indication = null`，:172-177） |

### 5.3 卡片 GlasmioCard（`gui/GlassControls.kt:487-530`）

- `merged == true`（在分组列表里）：只画顶部 1 dp 线，`x = 16.dp → width − 16.dp`（:499-506），**无背景、无圆角、无内边距**。
- `merged == false`（单独卡片）：`clip(ContinuousRoundedRectangle(26.dp))` + `background(elevatedBackground)`（:508-511）。
- `onClick` 时用无涟漪 clickable；同时注入 `LocalContentColor / LocalGlassContentColor = content`。
- 结论：设置页的"一张白卡"= 分组列表容器出圆角+底色，卡出分隔线，行自己出 14dp 内边距。

### 5.4 四种行组件（设置页实际在用的）

| 组件 | 结构 | 出处 |
| --- | --- | --- |
| `AppearanceToggle` | GlasmioCard → Row(padding 14) → SfIcon(24 默认) + Column(weight 1, padding horizontal 13){标题 17/22；副标 bodySmall 13/18 + onSurfaceVariant} + GlasmioSwitch；禁用整行 alpha **0.38** | `AppearanceSettings.kt:408-434` |
| `AppearanceChoice` | GlasmioCard → Row(heightIn min **52**, padding horizontal 14) → SfIcon + Text(weight 1, padding horizontal 13, **vertical 14**) + GlasmioPopUpButton | `AppearanceSettings.kt:437-463` |
| `AppearanceFloatChoice` | 同 Choice，标签按 `(v × 100)` 取整加 % | `AppearanceSettings.kt:466-474` |
| `PlaySetting.ToggleRow` | GlasmioCard → Row(padding 14) → SfIcon(24) + Column(weight 1, padding horizontal **14**){标题 + bodySmall 副标} + GlasmioSwitch；禁用 alpha 0.38 | `PlaySetting.kt:346-374` |
| `PlaySetting.ValueRow` | GlasmioCard → Column(padding horizontal 14, vertical = 描述为空 ? 0 : 14) → Row(heightIn min = 描述为空 ? 52 : 0) | `PlaySetting.kt:376-418` |
| `PlaySetting.SliderRow` | GlasmioCard → Column(padding 14) → Text(title) + GlasmioSlider(fillMaxWidth) | `PlaySetting.kt:420-438` |
| `LyricsToggleRow` | GlasmioCard → Row(padding horizontal 14, vertical **12**) → Text(weight 1) + GlasmioSwitch（无图标） | `LyricsSettings.kt:226-241` |

注意图标 23 dp 与 24 dp 的差：`GlasmioListRow` 显式传 23，其它自绘行用 `SfIcon` 默认 24（`gicons/GlasmioIcons.kt:148`）。视觉上差 1 dp，但分隔线内缩量按 23+12=35 dp 算。

---

## 6. iOS 控件规格

### 6.1 GlasmioSwitch（`gui/GlassControls.kt:97-255`）

| 量 | 值 | 行 |
| --- | --- | --- |
| 轨道 | **64 × 28 dp** | :224 |
| 滑块 | **40 × 24 dp** | :252 |
| 滑块行程 | 20 dp | :119 |
| 内边距 | 2 dp | :247 |
| 轨道色（关） | 浅 `0xFF787878 α 0.20`、深 `0xFF787880 α 0.36` | :110-114 |
| 轨道色（开） | `colorLerp(track, accent, pressValue)` | :241 |
| 滑块材质 | blur 8 dp、lens(5.dp, 10.dp, chromaticAberration)、shadow 4 dp 黑 α0.05、innerShadow 4 dp、按下白 α(1−press) | :1-96 区块 |
| 按压缩放 | 1.5f | :97 区块 |
| 降级 | `reduceTransparency` → 轨道 `compositeOver(elevatedBackground)` | :110-118 |
| 禁用 | alpha 0.45 | — |

注意：`gla/docs/design-reference.md:8` 写的是"38 × 24 dp knob"，与源码 40 × 24 不符 → **以源码为准**，文档落后一格。

### 6.2 GlasmioSlider（`gui/GlassControls.kt:262-484`）

容器高 **40 dp**，且整体 `offset(y = +6.dp)`（:311-312）——这就是为什么滑杆看起来比行中线低 6 dp，落地必须照抄，否则行高会显得挤。
轨道高 **6 dp** Capsule；已完成段 `accent`，未完成段同 Switch 的轨道色；滑块 **40 × 24 dp**，blur 8 dp、lens(10.dp, 14.dp)、shadow 6 dp 黑 α0.15、innerShadow 4 dp；无弹性位移（纯跟手），按压缩放 1.5f。

### 6.3 GlasmioSegmentedControl（`gui/GlassControls.kt:533-792`）

容器高 **32 dp**（:561），Capsule + `segmentedControlBackground`，内 padding 2 dp，指示器 pill 高 **28 dp**（:708-713）；文本 `IosTypography.caption`（12/16），选中 SemiBold / 未选 Medium；指示器 lens(8.dp, 16.dp) + vibrancy + blur 2 dp。

### 6.4 GlasmioPopUpButton（`gui/IosMenus.kt:783-847`）

| 量 | 值 |
| --- | --- |
| 锚点行高 | 44 dp（:802） |
| 文本↔符号间距 | 3 dp（:811） |
| 文本 | `IosTypography.body` 17/22，颜色 `accent`；禁用 `secondaryContent` |
| 符号 | `chevron.up.chevron.down`，size 18 dp / fontSize 18 sp，约束槽 **14 × 18 dp**，`fontFeatureSettings = "'ss15' 1"`（:820-830） |
| 菜单项 | 高 44 dp；有副标 +12、标题含换行 +20（:919-920） |
| 菜单项内距 | 左 gutter 20 dp 放 20 dp checkmark，间距 12 dp，水平 padding 16 dp |
| 按压高亮 | Capsule 黑 α `0.15 × progress`（:876-879）；禁用 alpha 0.45 |

### 6.5 IosColorPicker（`gui/IosColorPicker.kt`，自定强调色用）

sheet 内 padding start/end 16、bottom 32（:95）；顶部行高 44 dp，右侧 44 dp 关闭按钮（:97-100）；色板区高 **296 dp**、圆角 10 dp（:116）；预览块 **75 dp** 圆角 10 dp（:168）；预设色点 **30 dp** 圆，选中内描 2 dp 白环 22 dp（:262-267）；透明度滑杆高 34 dp（:207）；HSL/滑块面板高 **224 dp**（:274、:281），行首标签 `IosTypography.headline` + 宽 24 dp。

### 6.6 其它需要在设置页落地的

- `GlasmioReorderableGroup`（内容页标签排序，`ContentsSetting.kt:187`）：拖拽手柄 + 上移/下移无障碍动作，行内 `SfIcon` + `IosTypography.body` 名称 + `padding(start = 12.dp)`。
- `GlasmioSectionTitle`（`gui/IosLists.kt:185-196`）：高 39 dp、水平 16、底 9，文字 `body + weight 590`、`secondaryContent`。
- `GlasmioGroupedTableFooter`（:200-207）：13/18、tracking −0.08、`secondaryContent`、start/end 16、top 8、bottom 6。

---

## 7. 设置项全表（文案 / 控件 / 默认 / 持久化 key）

key 全部来自 `app/constants/PreferenceKeys.kt`，行号标注在该表；文案来自 `zh/strings.xml` 与 `zh/appearance_options.xml`。

### 7.1 设置首页分组（`SettingScreen.kt:77-83`）

| 顺序 | 分组 | 条目 |
| --- | --- | --- |
| 1 | 账号 `settings_account` | 导出 MUSIC_U Cookie、退出登录 |
| 2 | 应用 `settings_application` | 通用 gearshape、**外观 paintbrush**、内容 rectangle.grid.1x2、播放 waveform、歌词 quote.bubble、下载 arrow.down.circle、存储 internaldrive.fill |
| 3 | 扩展 `settings_extensions` | — |
| 4 | 信息 `settings_information` | — |

组标题：`IosTypography.subheadline` + `onSurfaceVariant` + `padding(top 12, start 16)`（:103-111）；每组 = Column(spacedBy 8) → 标题 → GlasmioGroupedList（:113-122）。

### 7.2 外观页（`AppearanceSettings.kt`，474 行，9 组）

页面壳：`GlasmioPinnedListPage(title = "外观")`，大标题 34/41 Bold。

| 组 | 项 | 副标 | 控件 | 默认 | key | 出处 |
| --- | --- | --- | --- | --- | --- | --- |
| 主题 `appearance_theme` | 歌曲动态主题色 | 根据当前歌曲封面动态更换强调色 | Switch | **false** | `dynamicTheme` | :102、:163 |
| | 强调色 | 动态主题开启时整行禁用，值显示灰字"默认 ⌄" | PopUpButton：默认 / 自定（选"自定"弹 IosColorPicker；另有 `appearance_accent_dynamic`="封面"标签用于动态态） | 默认 = 0xFFFF3B30 | `accentColor` (Long) | :107、:164-180、:320-334 |
| | 多彩页面背景 | 适用于歌单、专辑、播客和歌手页面。 | Switch | **true** | `appearance.colorfulDetailBackgrounds` | :103-104、:181-187 |
| | 界面字间距 | —（行尾显示 `%1$.1f sp`） | 自绘卡：标题 + 数值 + Slider 0f..1.4f | **0.7** | `interfaceLetterSpacing` | :337-370、:188 |
| 界面 `appearance_interface` | 固定底部标签栏 | 滚动页面时，底部标签栏保持展开。 | Switch | **false** | `appearance.keepBottomBarExpanded` | :193-199 |
| | 底部悬浮内容额外抬高 | 将底部导航、搜索栏和迷你播放器向上移动。 | 自绘卡：标题 + `%1$d dp` + Slider 0f..64f | **8**（上限 64） | `appearance.bottomFloatingContentExtraSpacing` | :114-115、:373-405 |
| | 液态玻璃 | 使用光线折射和流动玻璃效果，关闭后显示普通毛玻璃。 | Switch（降低透明度开启时禁用） | **true** | `appearance.liquidGlassEnabled` | :201-208 |
| | 降低透明度 | 使用不透明背景，让控件和文字更清晰。 | Switch | **false** | `appearance.reduceTransparency` | :209-215 |
| | 预见式返回动画 | 返回手势时预览上一页，关闭后仅在手势完成时返回。 | Switch | **true** | `appearance.predictiveBackAnimationEnabled` | :216-222 |
| 媒体库 `app_tab_library` | 媒体库样式 | — | PopUpButton：AppleMusic / Default | **Default** | `libraryStyle` | :226-243 |
| | 默认页 | — | PopUpButton（"" + LibraryPage 名） | **""** | `libraryDefaultPage` | 同上 |
| 歌单 `appearance_playlist` | 歌单封面样式 | — | PopUpButton：歌单封面 / 第一首歌曲封面 / 组合图片 | **Cover** | `playlistCoverStyle` | :246-261 |
| | 显示歌单表头 | 在大屏设备上显示歌曲表格表头。 | Switch | **false** | `playlistTrackTableHeader` | 同上 |
| 播放器 `appearance_player` | 播放器样式 | — | PopUpButton：Apple Music / 经典 | **AppleMusic** | `playerStyle` | :263-295 |
| | 播放页保持屏幕常亮 | 打开播放器页面时，防止屏幕自动熄灭。 | Switch | **false** | `player.keepScreenOn` | 同上 |
| | 加载原图封面 | 可用时请求完整分辨率封面。 | Switch | **false** | `originalCover` | 同上 |
| | 歌曲封面形状 | — | PopUpButton：圆形 / 方形（仅经典播放器可用） | **Square** | `coverStyle` | 同上 |
| | 进度条样式 | — | PopUpButton：动态波浪 / 直线 | **LINEAR** | `progressBarStyle` | 同上 |
| | 平板切换动画 | — | PopUpButton：水平滑动/渐变/缩放/3D 翻转 | **FLIP_3D** | `tabletAnimationStyle` | :286-292 |
| 流动背景 `appearance_fluid_background` | 流动速度 | — | PopUpButton [0.05, 0.1, 0.15, 0.25, 0.5] | **0.25** | `meshFlowSpeed` | :297-305 |
| | 渲染精度 | — | PopUpButton [0.25, 0.5, 0.75, 1] | **0.75** | `meshRenderScale` | 同上 |
| | 节拍灵敏度 | — | PopUpButton [0, 0.1, …, 0.5] | **0.1** | `meshLowFreqVolume` | 同上 |
| | 网格细分 | — | PopUpButton (1..8)×10 | **50** | `meshSubdivision` | 同上 |
| | 静态模式 | 过渡完成后停止动画以节省电量。 | Switch | **false** | `meshStaticMode` | 同上 |
| | 背景动画 | 暂停或恢复流动背景渲染。 | Switch | **true** | `meshPlaying` | 同上 |
| 歌词字体 `appearance_lyrics` | 主歌词加粗 | — | Switch | **true** | `lyricTextBold` | :307-313 |
| | 主歌词大小 | — | PopUpButton 18/20/22/24/26/28/30/32 sp | **28** | `lyricTextSize` | 同上 |
| | 翻译歌词加粗 | — | Switch | **true** | `accompanimentLyricTextBold` | 同上 |
| | 翻译歌词大小 | — | PopUpButton 同上档位 | **18** | `accompanimentLyricTextSize` | 同上 |
| 诊断 `appearance_diagnostics` | 播放器诊断 | 显示额外的播放器调试信息。 | Switch | **false** | `player.debug` | :315-318 |

截图差异说明：`shots/meilox_appearance.png` 里"歌曲动态主题"副标是「根据当前歌曲封面为界面着色。」，源码字符串是「根据当前歌曲封面动态更换强调色」（`zh/appearance_options.xml`）。截图来自较旧构建，**以源码字符串为准**。

### 7.3 通用页（`GeneralSettings.kt`，231 行）

| 组 | 项 | 副标 | 控件 | 默认 | key |
| --- | --- | --- | --- | --- | --- |
| 外观 `general_appearance` | 主题 | 组尾说明：跟随系统会根据设备外观自动切换浅色和深色主题。 | PopUpButton：跟随系统/浅色/深色，图标随值 circle.lefthalf.filled / sun.max.fill / moon.fill | **System** | `application.appearance`（`AppearanceSettings` 之外的 `AppAppearance` 枚举，:225-231） |
| 剪贴板 `general_clipboard` | 识别网易云链接 | 启动后读取一次剪贴板，发现网易云歌曲或一起听邀请时会先询问是否打开。 | Switch | **false** | `application.recognizeClipboardLinks` |
| 账号 `settings_account` | 导出 MUSIC_U Cookie | 副标存在，尾部 chevron 15 dp tint separator，无 cookie 时整行 alpha 0.38 | 卡片（图标 21 dp） | — | — |
| | 退出登录 | — | GlasmioListRow | — | — |

`GeneralToggle`（:177-194）与 `AppearanceToggle` 同构；`GeneralChoice`（:197-222）与 `AppearanceChoice` 同构（min 52、horizontal 14、文本 padding h13/v14）。

### 7.4 播放页（`PlaySetting.kt`，369 行）

| 组 | 项 | 控件 | 默认 | 行 |
| --- | --- | --- | --- | --- |
| 行为 `playback_behavior` | 10 段均衡器（→ EqualizerSettings，尾部 chevron.forward 16 dp tint separator） | 卡片 | — | — |
| | 循环播放 | Switch | **true** | :157 |
| | 允许与其他应用同时播放 | Switch | **false** | :158 |
| | 云端随机（副标：优先使用云端随机，失败时自动使用本地随机；关闭后仅使用本地随机。） | Switch | **true** | :162 |
| | 无音频源时播放下一首 | Switch | **false** | :166 |
| | 播放超过 3 秒时上一首按钮从头播放 | Switch | **true** | :167 |
| | 恢复上次播放进度（带副标） | Switch | **true** | :168 |
| | 恢复上次播放状态（带副标） | Switch | **true** | :173 |
| | 音乐质量（标签 = "说明 · 短名"） | PopUpButton | **EXHIGH** | :178 |
| | 音频输出 | PopUpButton | — | :194 |
| 通知栏控制 `notification_controls` | 左侧按钮 / 右侧按钮 | PopUpButton | **PlayMode** / **Like** | :212、:223 |
| 自动混音 `automix` | 自动混音 | Switch | **false** | :263 |
| （自动混音开启后） | AutoMix 模式 | Segmented：Smart / Fixed | — | — |
| | 时长 | Slider 3f..20f | — | :277 |
| | 淡入淡出曲线 | Segmented：EqualPower / Smooth / Linear | — | — |
| | 过渡小节 | Segmented [4, 8, 16] | — | — |
| | 尾巴裁剪 | Segmented [0, 2, 4, 8] | — | — |
| | 节拍匹配 | Switch | — | :304 |
| | 最大变速 | Slider 1f..8f | — | :305 |

### 7.5 歌词页（`LyricsSettings.kt`，241 行）

| 组 | 项 | 控件 | 默认 | 行 |
| --- | --- | --- | --- | --- |
| 视觉样式 `lyrics_visual_style` | 呈现方案（Apple / EVA / TextPV / Skyline） | 卡片 Row(min 52, 文本 vertical 12) + PopUpButton | **AppleMusic** | — |
| 内容 `lyrics_content` | 翻译歌词 | Switch | **true** | :110 |
| | 罗马音 | Switch | **true** | :111 |
| 动画 `lyrics_animation` | 焦点行发光 | Switch | **true** | :116 |
| | 焦点行升起 | Switch | **true** | :117 |
| | 长音强调 | Switch | **true** | :118 |
| | 自动跟随歌词 | Switch | **true** | :119 |
| 外接设备 `external_devices_settings` | 外部设备蓝牙歌词 | Switch | **false** | :124 |
| 系统歌词 `system_lyrics_settings` | 启用歌词共享 | Switch | **true** | :129 |
| | Flyme 状态栏歌词（非 Flyme 弹 GlasmioAlertDialog 二次确认） | Switch | **false** | — |
| 悬浮歌词 `floating_lyrics_settings` | 显示翻译 / 显示下一句 | Switch | **true** / **true** | :141-142 |
| | 字体缩放 | Slider 0.75f..1.35f，显示百分比 | **1.0** | :183 |

### 7.6 内容页（`ContentsSetting.kt`，211 行）

| 组 | 项 | 控件 | 默认 | 行 |
| --- | --- | --- | --- | --- |
| 内容模块 `content_modules` | 播客 / 下载 / 云盘 / 最近播放 | Switch（图标 dot.radiowaves.left.and.right / arrow.down.circle / icloud / clock） | 全 **true** | :55-58、:129 |
| 标签栏 `content_tab_bar` | 搜索、媒体库 | Switch | **true** | :136-152 |
| | 四个模块标签 | Switch（模块关闭时禁用） | **false** | :169 |
| | 提示：选择需要作为顶层液态玻璃标签显示的可选模块…… | 文字块 padding 14 | — | :173 |
| 标签顺序 | 拖拽排序 | GlasmioReorderableGroup | — | :186-187 |

---

## 8. 封面取色 → 主题色（`DynamicThemeHandler` + `ColorExtractionUtils`）

### 8.1 取色链路（`app/ui/component/utils/DynamicThemeHandler.kt:23-84`）

1. `rememberDominantColorState(rememberNetworkLoader())`（:30-31）；`dynamicTheme = rememberPreference(DynamicThemeKey, false)`（:34）。
2. 监听 `currentMediaMetadata` 的 `coverUrl`；先查 Room `colorDao().getColor(coverUrl)`：命中 → `updateFrom(Url)` 且 `isColorLoaded = true`（不重复写库）；未命中 → `loader.load(url)` + `updateFrom`，然后异步 `insertColor(CacheColor(url, color))`（:36-79）。
3. `seedColor = if (dynamicTheme) dominantColorState.color else MaterialTheme.colorScheme.primary`（:81-82）→ 交给 `MusicTheme` 的 `animateColorAsState(tween 600))` 平滑。
4. `MainActivity.kt:459` 额外做 `color.takeUnless { it == Color.Black }`——纯黑封面不让整页变纯黑。

### 8.2 校正算法（`app/utils/color/ColorExtractionUtils.kt`）

`themeAccentColor(seed, isDark)` = `contrastingAccentColor(seed, bg = isDark ? Black : White, bgEnd = isDark ? 0xFF3A3A3C : 0xFFF2F2F7, preserveSeed = true)`（:24-29）。

```
seedHct = Hct.fromInt(seed)
chroma  = seedHct.chroma < 4.0 ? 0 : (preserveSeed ? seedHct.chroma : min(chroma * 1.2, 72.0))
minContrast(c) = min(contrast(c, L(bg)), contrast(c, L(bgEnd)))，contrast = (max+0.05)/(min+0.05)
if preserveSeed && minContrast(seed) >= 4.5 -> 原色
useLightAccent = contrast(White) > contrast(Black)
preferredTone = preserveSeed ? seedHct.tone : (useLightAccent ? 65.0 : 40.0)
candidate = Hct(hue, chroma, preferredTone)；minContrast >= 4.5 -> 用它
否则 12 次二分 tone 找 >= 4.5 的最优色；仍无解 -> White / Black
```

`accentContentColor(accent) = accent.luminance() < 0.179128784747792 ? White : Black`（:31-32）。

### 8.3 封面亮度判定（`app/utils/color/CoverBrightness.kt`）

`DARK_LUMINANCE_THRESHOLD = 0.179128784747792`（:9，注释说明这是黑白 WCAG 对比度相等的亮度点）；采样：取 1:1 中心裁切，每边最多 `MAX_SAMPLES_PER_SIDE = 64` 点，按 alpha 加权求线性亮度 `0.2126R + 0.7152G + 0.0722B`（sRGB→线性：`v <= 0.04045 ? v/12.92 : ((v+0.055)/1.055)^2.4`，:12-16、:26-49）。

### 8.4 详情页大面积背景（歌单/专辑头图）

- `detailBackgroundColor(seed, isDark)`：HSL 起手，饱和度 = `hsl[1] < 0.01 ? 0 : min(hsl[1], isDark ? 0.60 : 0.90)`；目标 tone 深 22 / 浅 85，`targetLuminance = ((tone+16)/116)^3`，在 HSL 里 **16 次二分** 逼近；若 Hct chroma 超上限（深 28 / 浅 30）再做 **10 次二分** 降饱和（:79-128）。
- `detailBackgroundEndColor`：线性 sRGB 三通道 × 0.95（:131-140）。
- 4 色氛围盘：灰阶（sat < 0.15）先 `boostSaturation(2.5f)`；c2 = 深色 `darken(0.4)` / 浅色 `lighten(0.3)`；c3 = `shiftHue(45)`；c4 = `shiftHue(-30).lighten(0.1)`（:172-192）。
- Palette 兜底色：`0xFF1A237E`（:163）。

---

## 9. 动画与弹簧

| 场景 | 参数 | 出处 |
| --- | --- | --- |
| accent 变色 | `tween(600)` | `Theme.kt:68` |
| 大标题收缩 | 56 dp 归一化的线性 progress（无弹簧） | `gscaf/IosPinnedListPage.kt:99-110` |
| 顶栏标题出现 | 同 progress：alpha / scale 0.92→1.00 / blur 8dp→0 | `gui/IosToolbars.kt:178-184` |
| 底部导航 | `NavigationBarAnimationSpec = spring<Dp>(stiffness = Spring.StiffnessMediumLow)` | `Dimensions.kt:62` |
| Glasmio 通用弹簧 | `spring(dampingRatio = 0.8f, stiffness = Spring.StiffnessLow)` | `core/GlasmioTheme.kt:45-47` |
| 列表左滑展开判定 | 松手 `|offset| >= (actionWidth + 10.dp)/2`，回弹 `spring(stiffness = StiffnessMediumLow)` | `gui/IosLists.kt:230-260` |
| 顶部 AppBar 折叠 | snap = `spring(StiffnessMediumLow)`，fling = `splineBasedDecay` | `gscaf/AppBar.kt:23-24` |

---

## 10. 浅色 / 深色 / 液态玻璃 / 降级 / 平板

| 维度 | 差异 |
| --- | --- |
| 浅色 | 页底 `0xFFF2F2F7`；卡 `0xFFFFFFFF`；副标 Black α0.58；发丝线 `0xFFE6E6E6`；默认 accent `0xFFFF3B30` |
| 深色 | 页底 `0xFF000000`；卡 `0xFF1C1C1E`；副标 `0xB2EBEBF5`；发丝线 `0x2BFFFFFF`；默认 accent `0xFFFF4245` |
| 液态玻璃开（`liquidGlassEnabled = true` 且 `reduceTransparency = false`） | `usesRefraction = true`、`usesBackdrop = true`（`core/GlassTokens.kt:19-23`）：顶栏走 `progressiveBackdropBlur(maxRadius 10dp, tint 页面色, tintIntensity 0.78)`；开关/滑杆滑块启用 lens + 色散 |
| 液态玻璃关 | `usesRefraction = false` 但 `usesBackdrop` 仍为 true → 仍是模糊玻璃，只是没有折射/透镜；**设置页卡片本来就不透明，观感几乎不变** |
| 降低透明度开 | `usesBackdrop = false` → 顶栏退化为实心 `pageBackground`、Switch 轨道 `compositeOver(elevatedBackground)`、滑杆同；`液态玻璃` 项自动禁用 |
| 动态主题开 | accent 改由封面色驱动并过 4.5:1 对比度校正；`onPrimary` 改由亮度决定黑/白（非动态时固定 White）；强调色项禁用 |
| 平板 | 设置页**无平板分支**：`app/ui/screen/setting/` 内无 `maxWidth`/`isWide`/双栏判断（grep 全目录仅命中"平板切换动画"这一偏好项）。同一套单栏布局，靠 `IosPageHorizontalPadding = 16.dp` 撑开 |
| 无障碍 | 禁用态统一 alpha：行 0.38（设置卡）/ 0.4（GlasmioListRow）、Switch 0.45、菜单项 0.45；文字对比度经 4.5:1 校正；重排列表提供上移/下移无障碍动作 |

---

## 11. Flutter 落地建议

| Compose | Flutter | 备注 |
| --- | --- | --- |
| `ContinuousRoundedRectangle(26.dp)` | `RoundedRectangleBorder(borderRadius: BorderRadius.circular(26))` | 连续曲率无原生实现；26dp 时差异极小，若要极致可用 `CustomClipper` 走 superellipse |
| `GlasmioGroupedList` | `ClipRRect(26) + ColoredBox(card)` 包 `Column`，首行顶部不画 `Divider` | 等价语义：**第一行没有顶线** |
| `GlasmioCard(merged)` 的 1dp 线 | `Container(height: 0.5/1, margin: EdgeInsets.symmetric(horizontal: 16), color: hairline)` | 1 物理 dp ≈ 0.33 逻辑像素 @3x；照抄 1 逻辑像素会偏粗，建议 `height: 1 / devicePixelRatio` |
| `GlasmioSwitch` 64×28 | 自绘 `AnimatedContainer` + `Stack`（或用 `Switch` 包 `Transform.scale`） | Material Switch 默认 52×32，形状/比例都不对；推荐自绘 |
| `GlasmioSlider` 40 高 + offset 6 | `SliderTheme`（`trackHeight: 6`、`overlayShape` 去掉、thumb 40×24）+ `Transform.translate(offset: Offset(0, 6))` | 必须加 6dp 位移，否则行高视觉不对 |
| `animateColorAsState(tween(600))` | `TweenAnimationBuilder<Color>` 600ms 或 `AnimatedContainer` | 颜色插值走 `Color.lerp`（sRGB），与 Compose 一致 |
| `progressiveBackdropBlur(10dp, tint 0.78)` | `BackdropFilter(ImageFilter.blur(10,10)) + ColoredBox(tint.withOpacity(0.78), blendMode: BlendMode.srcOver)` | 只在顶栏/底栏/迷你条/44dp 按钮用；内容区保持不透明 |
| Switch/Slider 的 lens + 色散 | 需 `CustomPainter` + `ImageFilter`（`ImageFilter.compose` 组合 blur/矩阵）或 `liquid_glass_widgets` 现成能力 | 真折射必须自绘/用库；降级时退化为普通白滑块 + 阴影 |
| `Hct`（material-kolor） | 无直接等价；用 `Color.luminance` + HSL 近似，或移植 `Hct` 的 tone 映射 | 只要满足"对比度 ≥ 4.5 才用"这一条，观感即可对齐 |
| `Palette.maximumColorCount(128)` | 自写 5-bit 量化直方图取 vibrant | 不要引第三方 palette 包 |
| `heightIn(min = 52.dp)` 行 | `ConstrainedBox(minHeight: 52)` + `Row(crossAxisAlignment: center)` | |
| `Arrangement.spacedBy(10.dp)` | `Column(spacing: 10)` / `ListView(padding) + SeparatorBuilder` | |

必须自绘（无 Flutter 原生等价）：GlasmioSwitch、GlasmioSlider 的滑块材质、GlasmioSegmentedControl 指示器、顶栏渐进模糊分层、菜单 morph 动画。

与 gt_listen 现有 `MeiloSkin` 的数值冲突（移植时需拍板）：

| 项 | gt_listen 现在 | MeiloX 源码 |
| --- | --- | --- |
| 设置行高 | ~56 | 52（无副标）/ **68**（有副标） |
| 分组卡圆角 | `radiusHero = 22` | **26** |
| 字间距范围 | 0.9–1.25 | **0.0–1.4，默认 0.7，步进 0.1** |
| 强调色默认 | `accentDefault = 0xFFE83D56` | **浅 0xFFFF3B30 / 深 0xFFFF4245** |
| 开关尺寸 | 未定 | 64 × 28（滑块 40 × 24） |
