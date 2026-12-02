# MeiloX / Glasmio 底部玻璃导航栏 · 源码级规格

> 目标：把 MeiloX（NEORUAA/MeiloX，玻璃层库 Glasmio）的**底部悬浮胶囊导航 + 搜索圆钮 + 选中指示器透镜**按源码逐值榨成可照抄的规格，用于 GT Listen（Flutter）复刻。
> 约定：Compose 的 `dp` / `sp` 与 Flutter 逻辑像素 **1:1 等价**，不做 density 换算；所有数值带出处（文件:行），短名见 §0.2。

---

## 0. 读法与路径表

### 0.1 三条硬结论

1. **导航栏不是「一条底栏」，而是「一行三件」**：可变宽胶囊（`weight(1f)`）+ 固定 8dp 间隙 + 固定 60dp 搜索圆钮；整行左右内距 20dp，底边距 = 系统手势条 inset + 8dp + 用户可调 0~64dp 额外留白。三者靠 `BottomNavigationContact` 在**间距 ≤ 4dp** 时合并成同一块玻璃。
2. **选中态是一块独立采样的「玻璃透镜」**，不是高亮矩形：它有自己的一次 backdrop 录制（避免透镜把自身反馈进模糊）、自己的折射/色散/高光/内外阴影；且**静止时折射强度为 0**——不动时它只是一块 10% 不透明度的白/黑胶囊。
3. **高度只有两个真实状态**：展开 60dp（内框 52dp 的 tab 行）、紧凑 44dp（正方形→圆，只剩选中图标，点它展开）。两态之间由**单一个 0→1 进度**驱动，进度弹簧是 `Spring.StiffnessMediumLow`，没有第二条时间线。

### 0.2 路径表（下文用短名引用）

| 短名 | 绝对路径 |
| --- | --- |
| `BAR` | `D:/kaifa/apks/meilox_src/gla/glasmio-ui/src/main/java/io/github/neoruaa/glasmio/ui/GlassBottomBar.kt`（1239 行） |
| `GEO` | `.../glasmio-glass/.../glass/NavigationIndicatorGeometry.kt`（59 行） |
| `MAT` | `.../glasmio-glass/.../glass/NavigationGlassMaterial.kt`（62 行） |
| `DROP` | `.../glasmio-glass/.../glass/NavigationDropShadow.kt`（444 行） |
| `INNER` | `.../glasmio-glass/.../glass/NavigationInnerShadows.kt`（367 行） |
| `REFR` | `.../glasmio-glass/.../glass/NavigationContactRefraction.kt`（129 行） |
| `LIFT` | `.../glasmio-glass/.../glass/NavigationShadowLift.kt`（51 行） |
| `CONTACT` | `.../glasmio-glass/.../glass/BottomNavigationContact.kt`（407 行） |
| `SURF` | `.../glasmio-glass/.../glass/GlassSurface.kt`（1003 行） |
| `MORPH` | `.../glasmio-glass/.../glass/GlassMorphRenderer.kt` |
| `BTN` | `D:/kaifa/apks/meilox_src/gla/glasmio-ui/.../ui/GlassButtons.kt`（211 行） |
| `TOK` | `D:/kaifa/apks/meilox_src/gla/glasmio-core/.../core/GlassTokens.kt` |
| `MAIN` | `D:/kaifa/apks/meilox_src/src/app/src/main/java/com/ljyh/mei/MainActivity.kt`（1513 行） |
| `DIM` | `D:/kaifa/apks/meilox_src/src/app/src/main/java/com/ljyh/mei/constants/Dimensions.kt` |
| `PREFS` | `D:/kaifa/apks/meilox_src/src/app/src/main/java/com/ljyh/mei/constants/PreferenceKeys.kt` |
| `DEV` | `D:/kaifa/apks/meilox_src/src/app/src/main/java/com/ljyh/mei/DeviceInfo.kt` |

### 0.3 装配位置（谁在谁里面）

```
MainActivity
└─ AnimatedBottomNavigationRow                      (MAIN:1410-1457)
   └─ BottomNavigationContact                      (间距≤4dp 时与圆钮共享材质)
      ├─ GlasmioNavigationBar  weight(1f).zIndex(1f)   ← 胶囊，宽可变
      ├─ Spacer(width = 8.dp, height = 1.dp)
      └─ Box(size = 60.dp, contentAlignment = CenterEnd)
         └─ AnimatedHomeSearchButton                (MAIN:1459-1482)
```

---

## 1. 尺寸与布局（可直接抄的常量表）

| 名称 | 值 | 出处 | 说明 |
| --- | --- | --- | --- |
| `NavigationBarSurfaceHeight` | **60.dp** | BAR:113 / DIM:38 | 胶囊玻璃面本体高，也是圆钮静止直径 |
| `ExpandedNavigationItemHeight` | **52.dp** | BAR:116 | = 60 − 8，tab 行高（上下各 4dp 内距） |
| `ExpandedNavigationItemMinWidth` | **75.dp** | BAR:117 | tab 最小宽 |
| 胶囊内水平内距 `paddingPx` | **4.dp** | BAR:276 | 指示器与 tab 内容都在这个内框里 |
| `ExpandedNavigationIconSize` | **28.dp** | BAR:115 | 展开态图标 |
| `CompactBottomControlIconSize` | **22.dp** | BAR:110 | 紧凑态图标 |
| `NavigationItemIconClearance` | **4.dp** | BAR:118 | 参与最大宽反算 |
| 标签字号 / 行高 | **10.sp / 13.sp** | BAR:144-150 | `IosTypography.caption.copy(fontSize=10.sp, lineHeight=13.sp)` |
| 整行水平内距 `BottomBarHorizontalPadding` | **20.dp** | DIM:40 / MAIN:1368 | 行级 padding，不是胶囊内距 |
| 圆钮与胶囊间隙 | **8.dp** | MAIN:1445-1447 | `Spacer(8.dp, 1.dp)` |
| 底边距 `NavigationBarBottomMargin` | **8.dp** | DIM:39 | 叠在系统手势条 inset 之上 |
| 占位总高 `NavigationBarHeight` | **76.dp** | DIM:37 | 只用于 insets/位移预留，不是玻璃高度 |
| 迷你播放条高 `MiniPlayerHeight` | **44.dp** | DIM:42 | 同时是导航栏的**紧凑尺寸** |
| 玻璃圆角 | **= 高/2（30dp）** | BAR:583 `shape = { Capsule() }` | 连续曲率胶囊，非普通圆角矩形 |
| 指示器圆角 | **= 指示器高/2** | BAR:733 `navigationGlassDropShadow({Capsule()})` | 同为 `Capsule()` |
| 圆钮直径 | **60.dp → 44.dp** | MAIN:1464 `size(60.dp − 16.dp*progress)` | 随紧凑进度收缩 |

**水平内距链**（MAIN:1416-1424）：

```kotlin
Modifier.fillMaxWidth()
  .padding(horizontal = bottomNavigationHorizontalMargin)   // = 20.dp
  .padding(bottom = bottomMargin)                           // 见 §1.1
```

### 1.1 底边距的真实公式

```kotlin
navigationBottomMargin = bottomControlInsets.getBottom(density).toDp()          // MAIN:629-633
// bottomControlInsets = 系统手势条 inset ∪ WindowInsets(bottom = 8.dp + extra)  // MAIN:620-623
extra = (pref(BottomFloatingContentExtraSpacingKey) ?: 8).coerceIn(0, 64).dp    // MAIN:314-317, PREFS:120-121
```

- 默认：`系统 inset + 8dp + 8dp`，无手势条设备约 **16dp**；用户可在外观设置把 extra 调到 0~64dp（PREFS:121）。
- Flutter 对应：`MediaQuery.viewPaddingOf(context).bottom + 8 + extra`，**不要**再用 `SafeArea` 二次叠加。

### 1.2 展开态 tab 几何（`navigationTabGeometry`，BAR:124-142）

输入：`contentWidth = 胶囊宽 − 8dp`，`n = tab 数`，`min = 75dp`，`protectedIconRadius = 28/2 + 4 = 18dp`（BAR:282-284）。

```
availableWidth = fullWidth − 8dp
maximumWidth   = 2 * (availableWidth − (n−1)*18dp) / (n+1)   ,clamp 到 [1, availableWidth]
width          = (availableWidth / n).coerceAtLeast(75dp).coerceAtMost(maximumWidth)
step           = (availableWidth − width) / (n−1)            // n>1 才算
center(i)      = width/2 + i*step                            // BAR:120-122
```

推论：4 tab 且不受 75dp 下限干扰时 `width ≈ maximumWidth`，即**每个图标两侧至少留 18dp**，这就是 393dp 屏上 4 项仍不拥挤的原因。

### 1.3 紧凑态几何

```
compactWidth = compactSize = MiniPlayerHeight = 44dp     // BAR:257 + MAIN:1427
compactInnerWidth = 44 − 8 = 36dp                       // BAR:288
指示器 settled：w = 44dp，h = 44dp                       // BAR:293-306
指示器透明交互盒宽 = 48dp（触控保底）                    // BAR:680
```

---

## 2. 两态与动画：单进度驱动

### 2.1 触发条件

```kotlin
var navigationBarVisible by remember { mutableStateOf(true) }               // MAIN:465 默认展开
val navigationBarExpanded = keepBottomBarExpanded || navigationBarVisible   // MAIN:466
val shouldCompactNavigationBar = !navigationBarExpanded                     // MAIN:695
val compactNavigationProgress = animateFloatAsState(
    targetValue = if (shouldCompactNavigationBar) 1f else 0f,
    animationSpec = spring(stiffness = Spring.StiffnessMediumLow),          // MAIN:722-726
)
```

- 默认展开；列表**向下滚动** → 收成 44dp 圆；
- 外观设置「保持底栏展开」（`appearance.keepBottomBarExpanded`，PREFS:118）可禁用收缩（MAIN:313,468-470）；
- 同一条进度同时驱动：胶囊宽/高、tab 内容透明度与缩放、指示器尺寸与透明度、图标尺寸、圆钮直径与图标、以及导航与播放条的合体位移。

### 2.2 进度 → 视觉映射（逐条公式）

| 量 | 公式 | 出处 |
| --- | --- | --- |
| 玻璃面宽 | `lerp(fullWidth, 44dp, p)` | BAR:155-159, 263-275 |
| 玻璃面高 | `lerp(60dp, 44dp, p)` | BAR:263-275 |
| 进入紧凑模式 | `p >= 0.74` | BAR:207-209, 151 |
| 已落位 | `p >= 0.98` | BAR:258-260, 152 |
| 紧凑指示器可见度 | `p<=0.74 ? 1 : 1 − FastOutSlowInEasing((p−0.74)/0.24)` | BAR:161-166 |
| 紧凑图标迟到进度 | `p<=0.74 ? 0 : FastOutSlowInEasing((p−0.74)/0.26)` | BAR:168-173 |
| tab 内容透明度 | `(1 − p*1.35).coerceIn(0,1)` → p≈0.74 时已归零 | BAR:421-423 |
| tab 内容缩放 | `(1 − p).coerceAtLeast(0.82)` | BAR:455-459 |
| 选中项透镜源缩放 | `lerp(1, 1.2, press) * (1−p).atLeast(0.82)` | BAR:460-465 |
| 选中项迟到缩放终值 | `(22/28)/0.82 ≈ 0.9582` | BAR:466-478 |
| 外玻璃展开可见度 | `(1 − p*1.5).coerceIn(0,1)` | BAR:647-649 |
| 胶囊纵向挤压 | `scaleY = 1 + 0.045*sin(π*p)`（p=0.5 时 +4.5%） | BAR:409-420 |
| 胶囊水平偏移 | `translationX = 4dp*sign(fraction)*EaseOut(|fraction|)`，`fraction = offsetAnimation/fullWidth` | BAR:409-420 |

两个关键点：**①** 0.74 是「模式开关」不是动画端点——视觉早已在变，只是这一刻起语义从「tab 行」变成「一个圆」；**②** 内容透明度斜率是 1.35，比容器先消失，所以看不到图标被压扁的中间态。

### 2.3 每次切换 tab 的回正弹簧

```kotlin
// BAR:334-348
animateToValue(target)                                  // 指示器到目标 tab（DampedDragAnimation 内部）
offsetAnimation.animateTo(0f, spring(1f, 300f, 0.5f))   // dampingRatio=1, stiffness=300, visibilityThreshold=0.5
```

Flutter 等价：`SpringDescription.withDampingRatio(mass: 1, stiffness: 300, ratio: 1)` → 临界阻尼无过冲，约 180~220ms 收敛。

---

## 3. 选中指示器（透镜胶囊）

### 3.1 尺寸

```
落位：w = compactWidth, h = compactSize                (44×44)      // BAR:293-306
过渡：w = lerp(expandedTabWidth, compactInnerWidth=36dp, p)
      h = lerp(52dp, compactSize−8dp=36dp, p)
圆角：h/2（Capsule）
```

### 3.2 位移

```
落位(p>=0.98)：translationX = (currentWidth − compactWidth)/2          // RTL 取负   BAR:650-704
过渡：left = lerp(tabCenter − w/2, compactWidth/2 − w/2, p)
          .coerceIn(paddingPx, currentWidth − paddingPx − w)          // 4dp 内距夹紧
          + 4dp*sign(fraction)*EaseOut(|fraction|)                    // 拖拽柔性偏移
          + navigationPanelCenterOffset(...)                          // GEO:50-51
```

### 3.3 按下形变

| 量 | 值/公式 | 出处 |
| --- | --- | --- |
| 拖拽组件按下缩放 | `pressedScale = 78f/56f ≈ 1.3929` | BAR:324-333 |
| 面板按下缩放 | `1 + 16dp*press/panelWidth` | BAR:479-487 + GEO:35-36 |
| 面板中心补偿 | `(center − panelCenter)*(scale−1)` | GEO:50-51 |
| tab 按压偏移 | `(center−panelCenter)*(tabScale/panelScale − 1)` | GEO:54-55 |
| 指示器速度形变 | `w /= 1 − clamp(v*0.75, −0.18, 0.18)`；`h *= 1 − clamp(v*0.25, −0.14, 0.14)` | GEO:19-33 |
| 分段式速度形变 | `w = (w + 16dp*((sx−1)/(39/28−1))) / 同一速度分母` | GEO:12-16, 19-33 |
| 拖动换算 | `updateValue(target + dx/tabStep)`，dx 同时累加进 offsetAnimation | BAR:349-356 |
| 松手 | `p>=0.74` → `onExpand()` 回 selectedIndex；否则 `round()` 后 `onSelected` | BAR:334-348 |

形变方向：**横甩拉长、纵向压扁**，系数 0.75 / 0.25，双向 clamp（横向 ±18%、纵向 ±14%）。

### 3.4 透镜光学（只在按下/展开时通电）

```kotlin
opticalIntensity = press * expandedIndicatorVisibility          // BAR:754-777
refractionHeight = 10.dp * opticalIntensity                     // GEO:9
refractionAmount = 14.dp * opticalIntensity                     // GEO:10
contactDirection = dir * s²(3−2s), s = clamp(1 − |dragValue − endIndex|*2, 0, 1)   // BAR:770-777
highlight alpha  = (0.54 + 0.38*press) * press * expandedVisibility, angle = 90°   // BAR:778-790
innerShadow = radius 10.dp*strength, alpha 0.86*strength, strength = press*expandedVisibility
```

- `expandedIndicatorVisibility = (1 − p*1.5).coerceIn(0,1)`（BAR:647-649）→ **紧凑态下透镜光学全归零**。
- `contactDirection == 0` 退化为普通 `lens(h, amount, chromaticAberration = true)`（REFR:18-43）；非 0 时只对**朝向邻居那一侧**开折射，另一侧与纵向折射照旧（REFR:45-128 的 `facing` 因子）。
- 色散采样 7 次：红/橙/黄/绿/青/蓝/紫，沿 `dispersedCoord = d*grad*((cx*cy)/(hx*hy))`，步长 0、±1/3、±2/3、1；alpha 一律 `/7`，RGB 按 `/3.5`、`/3.0` 混（REFR:45-128）。

### 3.5 指示器本体颜色（按进度，不按材质）

```kotlin
// BAR:787-809 onDrawSurface
drawRect(color = if (isDark) White(α.10) else Black(α.10),
         alpha = (usesRefraction ? 1f − press : 1f) * (1f − p))
drawRect(Black(α.03) * press * expandedIndicatorVisibility)    // 按下加深
```

即：**静止 = 10% 白/黑；按下渐变为容器色**（紧凑时 `lerp` 到 `containerColor`）。这就是截图上那块「淡淡一片」的来源。

---

## 4. 玻璃分层（三层 backdrop，顺序不能换）

| 层 | 作用 | 关键实现 | 出处 |
| --- | --- | --- | --- |
| L1 外玻璃 | 胶囊本体看到的模糊世界 | `navigationGlassBackground(shape=Capsule(), navigationMaterial=usesBackdrop, innerShadows, pressProgressState)` | BAR:581-591 |
| L2 隐藏透镜源 | 供指示器采样的「干净」副本 | `layerBackdrop(tabsBackdrop) + drawWithContent{ if (graphicsLayer === tabsBackdrop.graphicsLayer) drawContent() }`——**只录不画** | BAR:593-599 |
| L3 指示器 | 选中胶囊（自己折射 L1+L2） | `navigationGlassDropShadow(Capsule(), cacheBlurResult=true)` → `navigationGlassBoxShadow(Capsule(), 0.3*α)` → `drawBackdrop(indicatorBackdrop, effects = navigationContactLens(...))` | BAR:733-800 |

Backdrop 合成（BAR:224-233）：

```kotlin
tabsBackdrop      = rememberLayerBackdrop()
sourceBackdrop    = bottomContact ? rememberCombinedBackdrop(backdrop, materialBackdrop, neighborBackdrop) : backdrop
indicatorBackdrop = rememberCombinedBackdrop(sourceBackdrop, tabsBackdrop)
// 注释原文：只吃独立录制，避免选中透镜自我反馈
```

### 4.1 外玻璃绘制栈（SURF:557-671，自下而上）

```
1. navigationGlassDropShadow(shape, r = material?.shadowRadius ?: 15dp, offsetY = 8dp,
                             alpha = material?.let{ if(isDark) dark else light } ?: 0.02f)
2. navigationGlassBoxShadow(shape, alpha = 0.3f * shadowAlpha)                        // 清晰描边阴影
3. drawBackdrop(
     backdrop = (sampleBackdrop && usesBackdrop) ? backdrop : emptyBackdrop(),
     effects = {
       if (!preserveBackdropColors) vibrancy()      // 提升采样色的饱和/对比
       blur(2.dp)                                   // 默认 blurRadius = 2.dp
       if (usesRefraction && rh>0 && ra>0) lens(10dp, 24dp, depthEffect=true, chromaticAberration=true)
       if (navigationMaterial && !isDark) liftNavigationShadows()   // 仅浅色
     },
     highlight = Highlight.Default.copy(alpha = (0.54 + 0.38*press)*mult, angle = 90°),
     shadow = null, innerShadow = null,
     onDrawSurface = {
       if (reduceTransparency) drawRect(containerColor.copy(alpha = 1f))     // ★ 降级：全实心
       else { drawNavigationGlassMaterial(...); surfaceOverlay(); innerShadows.draw() }
     }
   )
```

两个反直觉点：

- **外玻璃折射是 10dp/24dp，指示器是 10dp/14dp**（SURF:615-621 vs GEO:9-10）——外玻璃是曲率半径 30dp 的整条胶囊，边缘折射更强。
- 外玻璃**不传材质枚举**（BAR:581-591 无 `material`），走 `drawNavigationGlassMaterial` 的默认分支；材质枚举只在显式传 `material` 时生效（§4.3）。

### 4.2 容器色叠层与 alpha 衰减（SURF:418-449）

```kotlin
drawNavigationGlassMaterial(containerColor, isDark, containerAlphaMultiplier = 1.25f, material, materialTint) {
  if (material != null) material.fills(isDark).forEach { draw(it) }            // §4.3
  else if (isDark) drawRect(#999999 α.17, BlendMode.Luminosity)
  else { drawRect(#F8F8F8 α.25, Luminosity); drawRect(#444444 α.15, Plus); }   // SURF:409-415
  materialTint?.let { drawRect(it.copy(alpha = it.alpha * 1.25f)) }
  drawRect(containerColor.copy(alpha = containerColor.alpha * 1.25f * (isDark ? 0.6f : 0.5f)));
}
```

浅色容器 `#F8F8FA α0.64`（TOK:143-172）→ 实际落地 `0.64*1.25*0.5 = 0.40`；深色 `#1C1C1E α0.54` → `0.54*1.25*0.6 = 0.405`。**两套主题最终不透明度几乎相等**，这是刻意的。

### 4.3 材质枚举（`NavigationGlassMaterial`，MAT:20-32）

| 枚举 | frostRadius | shadowRadius | lightShadowα | darkShadowα | nativeIntensity |
| --- | --- | --- | --- | --- | --- |
| `RegularSmall` | 6.dp | 15.dp | 0.02 | 0.04 | 0.25 |
| `RegularMedium` | 16.dp | 48.dp | 0.25 | 0.45 | 0.25 |
| `RegularLarge` | 16.dp | 48.dp | 0.25 | 0.45 | 0.25 |
| `Clear` | 6.dp | 15.dp | 0.02 | 0.02 | 0.40 |

`shadowOffsetY` 一律 **8.dp**（MAT:32）。填充层（自下而上，MAT:41-62）：

| 分档 | 层（自下而上） |
| --- | --- |
| Small·Light | `#000000 α0.25 SrcOver` → `#FFFFFF α0.25 SrcOver` → `#444444 α0.60 Plus` → `#F8F8F8 α0.20 Luminosity` |
| Small·Dark | `#999999 α0.17 Luminosity`（单层） |
| Medium/Large·Light | `#FFFFFF α0.70 Lighten` → `#BFBFBF α0.10 Darken` |
| Medium/Large·Dark | `#1A1A1A α0.70 Luminosity` → `#1A1A1A α0.90 Luminosity` → `#1A1A1A α1.0 Lighten` |
| Clear | `#101010 α1.0 Plus` → `#FFFFFF α0.04 Luminosity` |

类注释记录 Apple iOS 27 GLASS 原生参数：refraction 0.7 / depth 30 / lightAngle 0 / dispersion 0.2 / splay 0.2；本库把共享 Navigation 透镜校准为「10/24 dp」，Regular light intensity 0.25、Clear 0.4（MAT:12-19）。

### 4.4 外阴影（`DROP`）

- 语义：Figma「exterior only」`0 / 8 / 15 / 0，黑 2%`（DROP:38）→ offsetY 8dp、blur 15dp、alpha 0.02。
- 换算：Figma blur 15 ≡ 高斯 σ 7.5；Android 反解 `radius = (σ*renderScale − 0.5)/0.57735`，`padding = ceil(3σ)`（DROP:154-163）。
- 做法：先画形状 mask → 平移 `(−padding, +offsetY)` → 按 `1/renderScale` 缩放绘制；绘制前 `canvas.clipOutPath(outlinePath)` **挖掉本体**，所以阴影只出现在外部，且挖口在原生分辨率下做（DROP:208-224）。
- `drawTransformed` 版本共享外层 `graphicsLayer` 的 alpha/scale/translation/rotation/pivot（按下时阴影跟着缩），但**不共享裁剪**（DROP:86-141）。

### 4.5 内阴影（`INNER`）

| 量 | 值 | 出处 |
| --- | --- | --- |
| narrow mask σ | `5f * density`（≡ Figma blur 10） | INNER:148-159 |
| wide mask σ | `15f * density`（≡ blur 30） | INNER:148-159 |
| 孔洞扩张 spread | `40f * density`（Figma spread −40） | INNER:157 |
| padding | `ceil(40*density + 3*wideSigma)` | INNER:157 |
| 三层叠加偏移 | wide burn → upper `Plus`(−40dp) → lower `Plus`(+40dp) | INNER:112-126 |
| Plus 颜色 | `rgb(40,40,40)`（浅）/ `rgb(26,26,26)`（深），`SRC_IN` | INNER:43-57 |
| burn 颜色 | `#E6E6E6`（230/255）`SRC_IN` + LinearBurn | INNER:305-320 |
| API<36 回退 | `COLOR_BURN` + 黑 `SrcOver` α = 25（= 255−230） | INNER:65-69 |
| renderScale | **0.5**（导航栏传入） | BAR:221-222 |
| 绘制裁剪 | `clipPath(outline)` 内（只落本体内部） | INNER:101-127 |

### 4.6 浅色「抬影」（`LIFT`，51 行）

浅色玻璃下方若有黑图标，采样出的暗部会把玻璃染脏。做法：runtime shader 转 linear sRGB，`luminance = dot(linear, (0.2126,0.7152,0.0722))`；`>= 0.18` 原样返回，否则 `lift = 0.08*(1 − smoothstep(0, 0.18, luminance))`（纯黑约抬到 sRGB 0.31）（LIFT:25-50）。**只在 `navigationMaterial && !isDark && !preserveBackdropColors` 时挂链尾**（SURF:623）。

### 4.7 接触合体（`CONTACT`）

- `LocalBottomControlContact` 是 `staticCompositionLocalOf<BottomControlContact?>`（CONTACT:53）；
- 阈值 **4.dp**：`BottomControlContact(width, height, 4.dp.roundToPx())`（CONTACT:67-69）；
- 距胶囊 ≤ 4dp 时，圆钮与胶囊放弃各自材质、改用共享 `materialBackdrop` + `neighborBackdrop`，视觉上连成一块玻璃；
- 注释原文：「A disconnected button still owns its visible 2dp background. Only replay its foreground once the shared hidden material owns that background.」（CONTACT:79-81）——断开状态各自保留 **2dp** 背景；
- 内阴影与透镜源内阴影都 `renderScale = 0.5f`（CONTACT:97-98）。

---

## 5. Tab 项内容

### 5.1 结构与尺寸（BAR:1075-1137）

```kotlin
SfIcon(
  size   = 28.dp,                                   // 展开；紧凑 22dp
  tint   = selected ? selectedIconTint ?: colors.accent : colors.content,
  weight = selected ? SemiBold : Medium,
  padding top = 3.dp * labelVisibility,
)
Text(
  style    = NavigationLabelStyle,                  // 10sp / 13sp
  color    = colors.content,                        // 未选中是 content，不是 secondary
  weight   = selected ? Bold : SemiBold,
  maxLines = 1, ellipsis,
  padding top = 1.dp, bottom = 4.dp,
  modifier = Modifier.collapseVertically(labelVisibility),
)
```

### 5.2 标签「压扁」而非淡出（BAR:1139-1147）

```kotlin
fun Modifier.collapseVertically(fraction: Float) = layout { m, c ->
  val p = m.measure(c)
  layout(p.width, (p.height * fraction).coerceIn(0f, 1f)) { p.place(0, 0) }   // 高度直接乘 fraction
}
```

紧凑进度里标签高度线性压到 0，因此**不会出现半透明文字**，只有「还在 / 已被压没」两种观感。

### 5.3 选中项的移动副本（BAR:1149-1239）

```kotlin
selectedTabWidth = lerp(expandedTabWidth, (compactWidth − 2*inset)/n, p).coerceAtLeast(28.dp)
targetCenter     = lerp(expandedCenter, compactContentWidth/2, p)
translationX     = targetCenter − currentContentWidth/2 + navigationPanelCenterOffset(targetCenter, currentContentWidth/2, tabScale)
scale            = LocalLiquidTabScale * selectedContentLateScale() * tabScale
selectedIconTint = contentColor          // ★ 选中图标在玻璃上是 content 色，不是 accent
rasterizeBeforeScale = true              // 先栅格化再缩放，避免边缘在 0.82~1 之间发抖
```

> 关键：**未选中与选中同为 `content` 色（黑/白）**，选中感完全靠「图标变粗 + 背景透镜 + 标签加粗」。强调色只用于非导航交互元素，以及 `navigationLensSourceColorFilter` 的半透明场景（BAR:175-180）。

### 5.4 命中区（比视觉宽，BAR:969-1073）

```
visualStart = round(i*step)
slotStart   = i==0 ? 0 : itemWidth/2 + (i−0.5)*step
slotEnd     = i==last ? maxWidth : itemWidth/2 + (i+0.5)*step
hitStart    = max(slotStart, visualStart)
hitEnd      = min(slotEnd, visualStart + itemWidth)
```

即命中区 =「相邻 tab 中心线之间」∩「自身可见矩形」——中间项恰好等分槽，首末项可向两端延伸（BAR:969-1073）。

---

## 6. 搜索圆钮（FAB）

```kotlin
GlasmioIconButton(
  onClick  = onSearchClick,
  style    = GlassSurfaceStyle.Navigation,                    // 玻璃外观 + CircleShape
  modifier = Modifier.size(NavigationBarSurfaceHeight − 16.dp * progress),   // 60dp → 44dp
  morphProgress     = compactProgress,                        // 与导航同一条进度
  morphCaptureWidth = NavigationBarSurfaceHeight,             // 60dp，morph 采样带宽
) { SfIcon(SfSymbol.Search, tint = colors.content, size = 26.dp + (22.dp − 26.dp)*progress, weight = SemiBold) }
```
（MAIN:1459-1482）

| 项 | 值 | 出处 |
| --- | --- | --- |
| 静止直径 | 60.dp（= 胶囊高，所以视觉同排齐平） | MAIN:1445-1451 |
| 紧凑直径 | 44.dp（= MiniPlayerHeight） | MAIN:1464 |
| 图标尺寸 | 26.dp → 22.dp，`SemiBold` | MAIN:1466-1470 |
| 形状 | `CircleShape` | BTN:199 |
| 库默认圆钮直径 | 44.dp（`iconButtonSize`） | TOK:48-55 / BTN:194 |
| 与胶囊间隙 | 8.dp | MAIN:1445-1447 |
| 容器盒 | `Box(size = 60dp, contentAlignment = CenterEnd)` | MAIN:1449-1451 |
| 点击行为 | `focusSearchOnEntry = true`；不在搜索页则 `navigate(Screen.Search.route)` | MAIN:1226-1231 |
| 合成 | 与胶囊间距 ≤ 4dp 时共享同一块玻璃材质 | CONTACT:56-193 |

> 位置要点：**圆钮不是浮在胶囊上方的 FAB，而是与胶囊同一行、右对齐**。占位宽度按「20dp + weight(1f) + 8dp + 60dp + 20dp」算，内容区 inset 按 60dp 高（而非 76dp）预留。

---

## 7. 三种外观开关下的降级（`GlassAppearance`）

```kotlin
data class GlassAppearance(liquidGlassEnabled = true, reduceTransparency = false) {
  val usesRefraction get() = liquidGlassEnabled && !reduceTransparency
  val usesBackdrop   get() = !reduceTransparency
}
```
（TOK:14-24；key 见 PREFS:122-123，默认 true/false，设置项在 AppearanceSettings:116-117,205-213）

| 状态 | 采样模糊 | 折射/色散 | 材质填充层 | 内阴影 | 高光 | 观感 |
| --- | --- | --- | --- | --- | --- | --- |
| 液态玻璃开、降低透明度关 | ✔ `blur(2dp)` + `vibrancy` | ✔ 外玻璃 10/24dp，指示器按下 10/14dp | ✔ `drawNavigationGlassMaterial` | ✔ | ✔ 0.54~0.92 | 完整液态玻璃（截图形状） |
| 液态玻璃关、降低透明度关 | ✔ 仍模糊采样 | ✘ 无 lens/色散 | ✔ 同左 | ✔ | ✔ | 磨砂玻璃：有模糊、无折射 |
| 降低透明度开 | ✘ `emptyBackdrop()` | ✘ | ✘ | ✘ | ✔ 仍画 | **完全实心容器色**：`drawRect(containerColor α=1)`（SURF:643-644） |

代码落点：

- `sampleBackdrop && appearance.usesBackdrop` 决定是否走 backdrop（SURF:608,612,649）；
- `rememberNavigationInnerShadows(appearance.usesBackdrop, renderScale = 0.5f)` 决定内阴影存在与否（BAR:221-222）；
- 液态玻璃关掉后**指示器本体色**也变：`usesRefraction = false` → alpha 取 1f，按下不再透出容器色（BAR:787-809）。

---

## 8. 无障碍与边界条件

| 项 | 处理 | 出处 |
| --- | --- | --- |
| 触控目标横向自动扩张 | **显式关闭**：`ViewConfiguration.minimumTouchTargetSize = DpSize(0.dp, 原高)`，注释「横向自动扩张会破坏邻居图标间距」 | BAR:236-244 |
| 紧凑态语义 | 外层 `clearAndSetSemantics {}`，只有指示器保留 `role = Tab` + `contentDescription` + `selected` | BAR:922-930 |
| 展开态语义 | 每 tab `clickable(role = Tab, enabled = !compactMode)` | BAR:969-1000 |
| 字体放大 | 标签 `maxLines = 1` + ellipsis；高度由 `collapseVertically` 控制，不随字号撑高胶囊 | BAR:1075-1137 |
| 减少动画 | 源码无 reduceMotion 分支（唯一降级是缩短进度）；Flutter 侧建议按 `MediaQuery.disableAnimationsOf` 切 0ms | — |
| RTL | `isLtr` 参与：指示器位移取负、`transformOrigin.x = 0/1`、拖拽方向乘 ±1 | BAR:234,409-420,650-704 |
| 平板 | **导航栏无平板分支**（`isTablet = smallestWidth >= 600`，DEV:30，仅用于播放器/列表）；宽屏自适应只来自 §1.2 的 `maximumWidth` | DEV:30 / MAIN:1410-1457 |
| IME | 搜索页把底栏上移，位移 = `searchToolbarBottomPadding − navigationBottomMargin`（≥0） | MAIN:711-720 |
| 播放器展开 | 整行下滑 `(bottomMargin + 76dp) * sheetProgress`；同时 `compactInset = (60−44)/2 * progress = 8dp*progress` 把导航压到播放条高度 | MAIN:1418-1426 |
| insets 预留 | bottom = `navigationBottomMargin` (+ `76 − 8`) (+ `44`)，随导航/播放条可见性叠加 | MAIN:1484-1505 |

---

## 9. Flutter 落地建议（逐条映射）

| 需求 | Flutter 实现 | 必须自绘？ |
| --- | --- | --- |
| 60dp 胶囊、30dp 连续曲率圆角 | `ClipRRect(borderRadius: BorderRadius.circular(30))`；要真 superellipse / G2 连续曲率需 `CustomPainter` + `Path` 近似（Flutter 无内置 squircle） | 曲率 → 自绘 |
| 毛玻璃 | `ClipRRect` → `BackdropFilter(filter: ImageFilter.blur(sigmaX: 2, sigmaY: 2))` → 半透明 `Container`；Compose `blur(2.dp)` 与 `ImageFilter.blur(sigma)` 同量级，直接取 2 | 否 |
| 容器色叠层 | `color.withValues(alpha: color.a * 1.25 * (dark ? 0.6 : 0.5))`；浅色再叠 `#F8F8F8 α.25` 与 `#444444 α.15`（Luminosity/Plus 用 `BlendMode` 近似即可，`ColorFiltered` 成本高） | 混合模式 → 可降级 |
| 外阴影 | 两层 `BoxShadow`：`black α0.02, offset (0,8), blurRadius 15`（注意 Flutter blurRadius ≈ 2σ，Compose 15dp 的 σ=7.5 → `blurRadius: 15` 观感接近，需手调）+ 描边层 `black α0.006` | 否 |
| 内阴影 | 无原生等价 → `CustomPainter` 用 `MaskFilter.blur(BlurStyle.normal, σ)` 画内描边并 `clipPath`；或直接放弃（损失小） | 内阴影 → 自绘 |
| 顶部高光 / 折射 | 最省：胶囊上半部一层 `LinearGradient(white α0.14 → α0)`；真折射用 `FragmentProgram`（`.frag` + `shader.setFloat`）复刻 `sdRoundedRect` + 7 次色散采样（REFR:45-128） | 折射 → 自绘 / shader |
| 指示器移动 | `AnimationController` + `SpringSimulation(SpringDescription.withDampingRatio(mass: 1, stiffness: 300, ratio: 1))`；速度形变取 `controller.velocity` 代入 §3.3 | 否 |
| 指示器拖拽 | `GestureDetector.onHorizontalDragUpdate`：`value += dx/step`，dx 累加进偏移并 `EaseOut` 限幅；松手按 §3.3 判「展开」还是「换 tab」 | 否 |
| 按下缩放 | `Transform.scale(1 + 16*press/width)`，由 `onTapDown/Up/Cancel` 驱动 0→1 | 否 |
| tab 图标/标签 | `Icon(size: 28)` + `Text(fontSize: 10, height: 1.3)`；标签压扁用 `SizedBox(height: 13 * labelVisibility)` + `ClipRect` | 否 |
| 4 tab 等分、最小宽 75dp | 照抄 §1.2 公式算 `width/step/center`，`LayoutBuilder` 取可用宽 | 否 |
| 玻璃只许三处 | 底栏胶囊、迷你播放条、播放页 44dp 圆钮；内容区禁用 `BackdropFilter`（项目铁律，见 `docs/ui-design.md`）；44dp 与 BTN:194 默认 `iconButtonSize = 44dp` 一致 | — |

### 9.1 移植时最容易踩的三个坑

1. **把指示器做成 `AnimatedContainer` 高亮块**：会丢掉「静止 10% 白 + 按下才出折射/高光」的层次，永远像 Material 选中底。正确做法是「半透明胶囊 + 独立 `BackdropFilter` + 按下叠高光」。
2. **用 `SafeArea` 再叠一次底距**：底距已含系统 inset（§1.1），Flutter 侧用 `SafeArea(bottom: false)` + 手动加 `viewPadding.bottom`。
3. **把搜索圆钮当 FAB 浮在胶囊上方**：源码是**同一行**（§6），上移会与整屏宽的迷你播放条抢同一条带；实机截图也是同排齐平。

### 9.2 数值速查（一屏抄完）

```
玻璃面高 60dp / tab 行 52dp / 内距 4dp / tab 最小宽 75dp / 图标保护半径 18dp
展开图标 28dp，紧凑图标 22dp；标签 10sp 行高 13sp
整行水平内距 20dp；圆钮 60dp；间隙 8dp；底距 = inset + 8 + extra(0~64，默认 8)
紧凑尺寸 44dp；模式阈值 p=0.74；落位阈值 p=0.98；内容缩放地板 0.82
指示器圆角 h/2；静止色 白/黑 α0.10；按下高光 (0.54+0.38p)*p；内阴影 10dp*strength，α0.86
外玻璃折射 10dp/24dp；指示器折射 10dp/14dp（× press）；色散 7 采样
外阴影 offsetY 8dp / blur 15dp / α0.02；描边阴影 α0.3；内阴影 σ 5 与 15，spread 40dp
回正弹簧 dampingRatio 1 / stiffness 300；速度形变 横向 ±18%、纵向 ±14%
```
