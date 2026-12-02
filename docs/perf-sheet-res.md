# 播放页展开/收起「还是卡」审计（第三轮 · 残留项）

范围：`lib/main.dart`（Shell / 换场 / 层栈）、`lib/ui/player_sheet.dart`（形变容器）、`lib/ui/now_playing.dart`、`lib/ui/now_playing_backdrop.dart`、`lib/ui/play.dart`（听书分支背景）、`lib/ui/mesh_backdrop.dart`、`lib/ui/common.dart`（CoverArt）、`lib/ui/deferred_rebuild.dart`，以及 Flutter SDK 里决定「谁该重画」的实现（`rendering/object.dart`、`widgets/routes.dart`、`animation/animation_controller.dart`、`physics/spring_simulation.dart`、`physics/tolerance.dart`、`widgets/image_filter.dart`）。

方法：纯代码路径审计（无 build / 无 test / 无设备采样），行号以当时代码为准（`main.dart` 当时 1530 行、现 1918 行，勿按号引用）。数值结论由弹簧参数解析/数值求得，文中已标注哪些是算出来的、哪些是读出来的。

## 一句话结论

前两轮报告（`docs/perf-sheet-play.md`、`docs/perf-sheet-shell.md`）的改法**一条都没有落进代码**（本次核对：`lib/ui/player_sheet.dart` 与 `lib/ui/now_playing.dart` 的 `RepaintBoundary` 命中数都是 0，`lib/main.dart` 全文件也是 0），所以那些成本原样还在。而这一轮又查到一条更靠前的成因：**展开弹簧落在 `_playEnter.value ≈ 0.9999`，永远不等于 1**，于是 `player_sheet.dart:252` 的「到 1 就只留页面」和 `playerHidesUnderlying` 的「到 1 才把底层首页摘掉」**从未生效**——播放页打开着的时候，首页一直参与绘制、形变容器的阴影与裁剪层一直挂在树上；再叠加「Shell 的 Stack 一个重绘边界都没有」，AppState 每 200ms 一次的进度通知就把**整个壳**（首页 + 容器 + 播放页）重录一遍。形变的实际时长也不是 320ms，而是 **约 0.71s**。

---

## 一、逐条代价表

| file:line | 每帧代价类型 | 为什么会掉帧（机制） | 可削减方案（具体到行/参数） | 预期收益 / 风险 |
| --- | --- | --- | --- | --- |
| `lib/main.dart:352-356`（`_playEnter`）+ `lib/ui/player_sheet.dart:252` + `:77-84`（`playerHidesUnderlying`） | 前提性缺陷：让「到 1」的两条短路永不触发 | 展开/收起都用 `SpringSimulation`（`main.dart:578-585`、`:631-643`），而 `AnimationController._tick` 只做 `clampDouble`、**不吸附**（SDK `animation/animation_controller.dart:934-948`）；`SpringSimulation` 的 `snapToEnd` 默认 false（SDK `physics/spring_simulation.dart:219-228`）。`isDone` 要求位移与速度**同时**小于 `Tolerance` 的 1e-3（`spring_simulation.dart:259-262`、`physics/tolerance.dart:14-20`）。按 `kPlayerSheetDamping = 34.641 = 2√300`、`mass 1`、`stiffness 300`（`player_sheet.dart:39-50`）→ ζ=1、ω=√300≈17.32；数值解：**0.71s 才静止**，且末值停在 1−6e-5 量级。结果：`player_sheet.dart:252` 的 `if (p >= 1) return page!` 不成立（wrapper 的 Stack/阴影/ClipRRect/OverflowBox 常驻），`playerHidesUnderlying(:77-84)` 的 `progress >= 1` 也不成立（`hideUnder` 恒 false → 首页永不被 Offstage，`TickerMode` 也不关）。这也是「明明早到位了还在掉帧」的由来：p 在 0.2s 时已经 0.86、0.3s 时 0.971，剩下 0.4s 只走 0.03。 | 三选一，都只动 1-3 行：`main.dart:578-585` / `:631-643` 的 `SpringSimulation(...)` 加 `snapToEnd: true`（SDK 已支持）；或在 `_onPlayEnterStatus`（`main.dart:417-424`）的 completed 分支里 `_playEnter.value = 1`；或 `_syncSheetAnimating`（`:412-415`）在 `busy` 由真转假且 status==completed 时补写 1。想同时缩短窗口就再传 `tolerance: const Tolerance(distance: 0.004, velocity: 0.05)`（0.71s → 0.46s，肉眼无差）。 | 收益最大且确定：打开态首页彻底退出绘制、wrapper 拆除、`Transfer` 层少一层。风险：`hideUnder` 从此会真翻，会**新引入**一次首页整棵 relayout——必须同时做第 6 条（延后到 post-frame），否则落地多一卡。另注：`main.dart:354` 的 `duration: Motion.page` 在这条路径上是死参数，改它不会变快，别被骗。 |
| `lib/main.dart:895-899`（Shell 的 `Stack` 无边界）+ `lib/ui/now_playing.dart:115-116, 128-130` | 全屏重录：常态 5 次/秒 + 形变期每帧 | Shell 的 `Stack` 到路由根之间**没有任何 RepaintBoundary**（`lib` 全仓命中 16 处，全在 `common.dart` / `mesh_backdrop.dart` / `play.dart`，`main.dart` 为 0）；路由根自带的那一层在 SDK `widgets/routes.dart:1228`（`_page ??= RepaintBoundary(...)`）。而 `NowPlaying` 自己订阅 `AppState` 并 `setState`（`now_playing.dart:115-116, 128-130`），来源是 `player.dart:270-292` 的 positionStream → `state.dart:384-390` 的 `markProgress`（**无条件** `notifyListeners`，无去重），默认约 5 次/秒。脏点从页面一路上冒到路由根，`RenderStack.paint` 于是重画全部非边界子（SDK `rendering/object.dart:249-292`）：首页 viewport、容器的 32px 阴影 rrect、ClipRRect、整页——**播放页打开着、什么都没动的时候，每秒也有 5 次整壳重录**。`DeferredRebuild`（`main.dart:996-998`）只挡住外层 builder，挡不住页面自己的订阅。 | 两刀：①`main.dart:895` 的 Stack 里给首页（`:905-935` 的 `Offstage` 内层）与 `PlayerSheetTransition`（`:977-995` 的 `_overlaySlot` 之内）各包一层 `RepaintBoundary`；②`now_playing.dart:128-130` 换成 `deferred_rebuild.dart:70-82` 那套 pending 门：`if (playerSheetAnimating.value) { _pending = true; return; }`，并在 `playerSheetAnimating` 落回 false 时补一次 `setState`。 | 收益：把常态 5Hz 的整壳重录收到播放页自身，形变期把「整壳两页」收到「sheet 一块」。风险：多两张全屏 layer（360×640@3x ×4B ×2 ≈ 5.5MB 峰值），低端机显存偏紧；pending 门有现成先例，风险低。 |
| `lib/ui/player_sheet.dart:306-308`（`SizedBox(target)` 及其子树） | 每帧重录整页 + 无边界 | 页面在 `OverflowBox`（`:300-305`）里被按整屏 layout，`ClipRRect` 的 rect/radius 每帧插值（`:254-258`、`:290-291`）→ 裁剪与内容每帧重录；`now_playing.dart` 全文件 `grep RepaintBoundary` = **0**（本次核对），所以标题、进度、歌词、封面、动作条每帧都进 display list。注意 layout 是**不**重做的（min/max 恒为 `target`），贵的是录制+栅格。 | 在 `:306-308` 的 `SizedBox` 外面包一层 `RepaintBoundary`（内容形变期不变，只需换裁剪）。 | 收益：形变每帧从「整页录制+栅格」降到「只换裁剪 + 复用一层」。风险：多一张 `target` 尺寸离屏（≈2.7MB），`p>=1` 拆包后回收。 |
| `lib/ui/player_sheet.dart:280-289` | 大半径 blur（`blurRadius: 32`）每帧重栅格 | `BoxShadow` 挂在随 rect 每帧放大的 `DecoratedBox` 上，模糊半径固定 32、形状随 rect/radius 变 → 每帧重画一次整屏级 rrect 阴影；而 alpha 乘子是 `0.28*(1-handedOff)`，`handedOff = easeInCubic(p/0.99)`（`:66-67`）在 p=0.3 时已 0.03、p=0.5 时几乎为 0——**后半程给看不见的阴影付全价**。 | `:282-288` 改成 `boxShadow: handedOff < 0.35 ? [BoxShadow(blurRadius: 32 * (1 - handedOff), ...)] : const []`。 | 收益：形变前 1/3 每帧省一次大半径模糊（1-3ms）。风险：中段卡片无投影，观感略平（可只在 `p < 0.5` 保留）。 |
| `lib/ui/player_sheet.dart:311-314`（`content <= 0.001` 早退） | 挂载尖峰（首次 relayout + 首帧 paint + 封面解码） | `content = playerContentAlpha(p)`（`:101-104`）在 p≤0.2 时为 0 → 走 `SizedBox.shrink()`。弹簧 p=0.2 出现在 **t≈0.048s（第 3-4 帧）**，即整页在形变中途才第一次 layout+paint；同时 `CoverArt` 的 `memCacheWidth` 按页面尺寸算（`common.dart:485-508`，≈1080），而迷你条那一份是 `size: 28`（`common.dart:758-762`，≈84）——两个 ImageCache key，这一次要真解码。收起落地 `_dropLayer`（`main.dart:650-659`）把容器与页面一起摘掉、State 全丢，下次展开再来一遍。 | 让播放页常驻：`main.dart:977` 的 `if (_has(_Layer.nowPlaying))` 改成常驻子树（`_overlaySlot` 的 `Offstage`/`TickerMode` 已经按 `isTop` 管绘制），关闭态沿用第 2 条的 pending 门冻结刷新。若只想小改：把早退阈值从 `content <= 0.001` 降到 `p <= 0`，让页面在形变**起始帧**就完成 layout。 | 收益：消掉形变中段最尖的一帧，并让封面/歌词/滚动位置跨次开关复用。风险：常驻后关闭态必须冻结刷新，否则后台每 200ms 重建（改动面比前三条大）。 |
| `lib/main.dart:650-659`（`_dropLayer`）+ `:417-424`（`_onPlayEnterStatus`）+ `:1039-1068`（底栏簇） | 落地帧尖峰：一次 setState 里四件事 | 收起落地时 `_closeLayer` 的 `whenCompleteOrCancel` → `_dropLayer` 的 setState（层出栈、`showBottomBars` 由 false 翻 true）与 `_onPlayEnterStatus(dismissed)` 的 setState 同批；同一帧内：3 个 `GlassQuality.premium` 玻璃容器重挂（底栏条 + 搜索圆 + 迷你条）、`DeferredRebuild._onDeferChanged` 补建（`deferred_rebuild.dart:78-82`）、`_overlaySlot` 的 `Offstage(!isTop)` 翻边（`markNeedsLayoutForSizedByParentChange`）、首页 `TickerMode` 复启。 | `:417-424` 的 `setState` 挪进 `addPostFrameCallback`；`deferred_rebuild.dart:78-82` 的补建延后一帧；底栏簇改 `Visibility(maintainState: true)` 常驻，别重挂玻璃实例。 | 收益：削掉收起末帧最明显的一卡（premium 容器首帧 ≈16-30ms）。风险：一帧延迟，此时画面已被播放页盖住/正在淡出，不可见。 |
| `lib/ui/mesh_backdrop.dart:142-152`（听书分支） | 全屏 fragment shader（每帧 `drawVertices`） | `_syncTicker` 的 `want` 只有 `widget.playing && !Motion.reduced(context)`，**不看 `playerSheetAnimating`**；`_onTick`（`:154-163`）每帧推 `_time`，`_MeshPainter`（`:227` 起）以 `super(repaint: time)` 逐帧重画整屏网格。它自带 RepaintBoundary（`:210`），不牵连外层录制，但 GPU 每帧仍铺一张全屏 shader。 | `:145` 的条件加 `&& !playerSheetAnimating.value`，并给 `playerSheetAnimating` 挂监听触发 `_syncTicker`（改完记得在 `pill`/展开结束时能重启）。 | 收益：听书分支形变窗口内省掉最贵的整屏 pass。风险：形变中流体静止——此时它被裁在小圆角里，基本看不见。 |
| `lib/ui/mesh_backdrop.dart:194-224` | 全屏离屏合成（`Opacity` → saveLayer） | `TweenAnimationBuilder(700ms)` 包 `Opacity`：alpha<255 时整块离屏；它挂载的时刻正好是 p≈0.2（`player_sheet.dart:311`），覆盖了形变大半窗口。 | `begin: playerSheetAnimating.value ? 1 : 0`，或把时长收到 `Motion.base`（200ms）。 | 收益：省一层覆盖半程的全屏离屏。风险：封面出现略生硬（正在缩放，几乎不可见）。 |
| `lib/ui/now_playing_backdrop.dart:86-101` | 过滤节点（σ=0 仍在链路） | `busy` 时把 sigma 置 0，但 `ImageFiltered` 节点仍在：`_ImageFilterRenderObject.alwaysNeedsCompositing/isRepaintBoundary` 都返回 `child != null && enabled`（SDK `widgets/image_filter.dart:98-101`）→ 恒等滤镜也要过一次离屏。**同时正因为它本身是重绘边界，σ45 模糊并不会每帧重算**——这一点常被误判成主因。 | 按 SDK 自己在 `:21 / :49-51` 的建议用 `enabled: !busy`（比传 σ0 更省），即 `ImageFiltered(enabled: !busy, imageFilter: ..., child: ...)`。 | 收益：小（全屏离屏目标少一次）。风险：无。 |
| `lib/ui/now_playing_backdrop.dart:86-92` | 原图解码 / 显存 | 这里的 `CachedNetworkImage` **没有 `memCacheWidth`**，按源站原图解码，是第三个 ImageCache key、第三份位图（迷你条 84、页面 1080）。形变期不会重新解码，但首次解析与常驻显存是真金白银，且与页面档抢缓存。 | 加 `memCacheWidth: (MediaQuery.sizeOf(context).width * dpr).round()`，与 `CoverArt` 的页面档对齐，最好共用同一 key。 | 收益：峰值显存 -1 张原图。风险：边缘锐度略降（上面罩着 σ45，不可见）。 |
| `lib/ui/now_playing_backdrop.dart:97-99` + `lib/core/anim_scope.dart` | 落地帧 σ45 回灌 | `playerSheetAnimating` 在 `isAnimating` 期间为真、把 σ45 关掉；弹簧一停（≈0.71s）builder 重建、σ45 一次性加回 → 落地帧要在全屏图上新建一次高斯模糊。 | 落地帧已经很挤（第 6 条）：把 σ 用 150-200ms 从 0 加到 45（`TweenAnimationBuilder<double>` + `ImageFilter.blur(sigma: v)`）。 | 收益：把一次全屏模糊的尖峰摊到 10 帧。风险：几乎无。 |
| `lib/ui/now_playing.dart:116`（queue 也订阅） | rebuild（整页） | `_s.queue.addListener(_refresh)`：切歌/拖播序都整页 `setState`，叠加第 2 条的「无边界」→ 整壳重录一次。 | 并入第 2 条那把 pending 门即可，不必单独处理。 | 收益：并入第 2 条。风险：无。 |

---

## 二、按性价比排序的前 3 个改法

1. **让弹簧真正落到 1**（`lib/main.dart:578-585` 与 `:631-643` 的 `SpringSimulation` 加 `snapToEnd: true`，或 `_onPlayEnterStatus` completed 时补 `_playEnter.value = 1`）。这是唯一一条能把「打开状态下首页还在画 + 阴影/裁剪常驻」同时关掉的改动，2 行，不碰任何播放语义。落地时**必须**配第 6 条的 post-frame，否则 `hideUnder` 首次生效会新加一次落地 relayout。
2. **两处 RepaintBoundary + 一把 pending 门**（`lib/main.dart:895` 的 Stack：首页 `:905-935` 内层、`PlayerSheetTransition` `:977-995` 各包一层；`lib/ui/now_playing.dart:128-130` 照 `deferred_rebuild.dart:70-82` 加门）。这条同时治「形变期每帧」和「平时每 200ms」两种整壳重录。
3. **把 sheet 自身的每帧成本摁下去**（`lib/ui/player_sheet.dart`：`:306-308` 的 `SizedBox` 外包 `RepaintBoundary`；`:282-288` 的 `boxShadow` 按 `handedOff < 0.35` 摘掉、并把 `blurRadius` 乘 `(1-handedOff)`）。单文件两处，砍掉整页重录与 32px 模糊。

紧随其后：第 6 条（落地帧四件事错峰，治「收起末帧一卡」）、第 7 条（听书 mesh ticker 加形变门）、第 5 条（播放页常驻，治「每次开关都重新布局+解码」）。

---

## 三、已排除（核过代码，不成立）

- **σ45 模糊每帧重算**：不成立。形变期 `playerSheetAnimating` 为真、σ 被置 0（`now_playing_backdrop.dart:97-99`）；而 `ImageFiltered` 的 RenderObject 本身就是重绘边界（`widgets/image_filter.dart:98-101`），所以即便不置 0 也不会每帧重跑模糊。它真正的代价是「恒等滤镜的离屏目标」与「落地帧回灌一次」（第 9、11 条）。
- **形变窗口是 320ms**：不成立。`Motion.page` 只在 `AnimationController` 的 `duration` 里（`main.dart:354`），而这条路径走 `animateWith(SpringSimulation)`，容器停下由 `isDone` 决定；按 ζ=1、ω=√300、默认 tolerance 数值解为 **≈0.71s**（60fps 下约 42 帧）。`docs/perf-sheet-play.md` 里「320ms 内」的表述据此作废。
- **「首页在形变期被 Offstage 拿掉」**：不成立，而且**从未发生过**。`playerHidesUnderlying` 要求 `progress >= 1`（`player_sheet.dart:77-84`），而 controller 停在 0.9999x（第 1 条）。所以前一份报告里「端点各一次 `markNeedsLayoutForSizedByParentChange` 尖峰」的推断在这份代码上落空——真实情况相反：首页根本没被摘掉，全程在画。修第 1 条后那条推断才会成立，届时才需要它的 post-frame 方案。
- **形变期间底栏 / 迷你条在参与绘制**：不成立。`showBottomBars = !isCovered && !keyboardOpen`（`main.dart:883`），层栈一非空整簇 `Positioned` 就 `:1039` 摘掉；它们的代价全在落地帧重挂（第 6 条）。
- **首页有常驻重复动画撑住每帧**：不成立。`lib` 内 `.repeat()` 只有 3 处：`common.dart:155`（`LiquidAtmosphere`，全仓无使用点）、`common.dart:1104`（`EqualizerBars`，唯一使用点 `ui/sheet.dart:868` 选集抽屉）、`marquee_text.dart:134`（`MarqueeText`，只在迷你条）。形变期三处都不在树上。
- **封面每帧重新解码**：不成立。`CoverArt` 的 `memCacheWidth` 固定（`common.dart:485-508`），provider 以 url 为键、State 复用；代价只在 paint 与显存。真正缺 `memCacheWidth` 的是背景那一路（第 10 条）。
- **`_playEnter` 每帧 setState 让整壳重建**：不成立。`main.dart:396-424` 只在 status 两端 setState，值本身不进 setState；逐帧重建的只有 `PlayerSheetTransition` 内的 `AnimatedBuilder`（`player_sheet.dart:247-250`，child 是捕获的静态子树）。
- **`OverflowBox` 让页面每帧 relayout**：不成立（min/max 恒为 `target`）。但页面**第一次**挂载的 layout 落在形变中段（第 5 条），那是另一回事。
- **`_overlaySlot` 的四个层都在画**：不成立，`Offstage(offstage: !isTop)` 不绘制（`main.dart:1121-1136`）；它们的成本只在 `isTop` 翻转那一次。

## 四、行号漂移提醒（照旧报告落码前先对一遍）

前两份报告引用的 `main.dart` 行号已随主壳改动位移，现在分别是：`380-386` → `417-424`；`851-855`/`870-885` → `860-870`；`893` → `883`；`899-922` → `889-893`（`hideUnder`）/ `905-935`（首页子树）；`1039` 就近仍在 `1039-1068`。`player_sheet.dart` 的 `306-308 / 280-289 / 290-291` 仍是当前行号，但「内容早退」那条现在在 `:311-314`（旧报告写 `:310`）。`now_playing_backdrop.dart` 的 `80-100` 现在是 `:86-101`。

## 五、怎么验证本报告的判断（不需要我跑，交给能上设备的人）

- 第 1 条最快证伪法：在 `_onPlayEnterStatus`（`main.dart:417-424`）的 completed 分支 `debugPrint(_playEnter.value.toStringAsFixed(6))`。若打印 `0.9999xx` 而不是 `1.000000`，本条成立（此时 `player_sheet.dart:252` 与 `playerHidesUnderlying` 的短路确实进不去）。
- 第 2 条：DevTools Performance 抓「播放中点胶囊展开」，看 UI 线程是否在 16ms 以上、Raster 是否同时超；perfetto 里若每 200ms 出现一次整屏 `drawImage` 批量（首页 ~20 张封面），就是「无边界 + 5Hz 通知」那一条。
- 第 3/4 条：perfetto 里搜 `drawRRect` 的 mask blur / `ClipRRect` 节点，形变 42 帧里应出现 42 次；改完应只剩前 ~8 帧。
- 第 7 条：听书模式展开，看 Raster 是否有稳定的整屏 `drawVertices`（每帧一次）；形变期它本不该出现。

## 六、边界说明

本报告只审计、只写这一个文件；没有跑 `flutter build` / `flutter test` / 装包，没有碰任何他人的代码。表里涉及 `lib/ui/player_sheet.dart`、`lib/ui/now_playing*.dart`、`lib/main.dart` 的改动建议都由对应 owner 决定是否落。
