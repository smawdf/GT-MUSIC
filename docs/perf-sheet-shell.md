# 播放页展开/收起「卡」的根因审计 — 主壳 / 覆盖层 / 底栏 / 首页

审计范围：`lib/main.dart`、`lib/ui/meilo_dock.dart`、`lib/ui/home.dart`、`lib/ui/common.dart`（MiniPlayerCapsule）、以及为了给出合成代价而核到的 `lib/ui/player_sheet.dart` / `lib/core/nav_glass_shell.dart` / `lib/core/liquid_glass.dart` / `lib/ui/mesh_backdrop.dart` / `lib/ui/now_playing.dart`。
方法：纯代码路径审计（无 build / 无 test / 无改码）。

> **状态**：历史审计（当时 `lib/main.dart` 1530 行，底栏还是自绘 `MeiloDock`；现 1918 行、底栏已换成库 `GlassTabBar` 薄壳）。文中行号仅供追溯，不要按号引用当前代码。

## 一句话结论

形变期间**没有**「首页 + 玻璃底栏 + 播放页」四层叠加：底栏簇在层栈非空时整簇被摘掉（`main.dart:893,1039`），所以那 320ms 的实际画面是 **首页 + 形变容器 + 播放页曲面背景** 三层；真正吃帧的是三件事：①首页与形变容器共用一个 picture layer（没有 RepaintBoundary）→ 每帧整屏重绘；②`MeshFlowBackdrop` 的流体 ticker 不看 `playerSheetAnimating` → 形变期间每帧一次整屏 `drawVertices` + 每帧 ~128KB 分配；③`hideUnder` 翻转 `Offstage` 触发首页整棵 relayout，尖峰正好落在动画起止两帧。而「收起末帧」的独立尖峰来自底栏簇（3 个 premium `GlassContainer`）被整簇重挂。

## 逐条清单

| file:line | 每帧代价类型 | 为什么掉帧（机制） | 可削减方案 | 预期收益 / 风险 |
| --- | --- | --- | --- | --- |
| `lib/main.dart:899-922` | relayout（整页） | `Offstage.offstage` 的 setter 是 `markNeedsLayoutForSizedByParentChange()`，且 `sizedByParent => offstage`（`rendering/proxy_box.dart:3847-3854`、`:3895`）。`hideUnder` 由 `playerHidesUnderlying` 给出（`player_sheet.dart:77-84`）：展开时一直是 false，直到 `progress>=1` 才翻 true；收起时 `progress` 一掉到 1 以下立刻又翻回 false。于是**动画结束那一帧和动画开始那一帧**各强制一次首页整棵 relayout（`home.dart:623-1350` 的 CustomScrollView + 4 个 SliverList + 卡片/反射渐变全部重排） | 形变期间不要翻 Offstage：把 `:920` 的判据从 `hideUnder` 改成「`_playEnter` 已落到 1 且顶层层为 nowPlaying」的**稳定态**值（用 `_onPlayEnterStatus` 已缓存的那次 setState 驱动），或者干脆在收起路径上不翻（收起时首页本来就该露出来） | 收益：消掉两次 5-15ms 的 relayout 毛刺（正是"起手/收尾一卡"）；风险：`progress∈[0.99,1)` 时首页仍绘制，但此时背景接管已完成（`playerBackgroundAlpha` 在 0.99 到 1），肉眼无差 |
| `lib/main.dart:918-935`（首页子树）· 成本落点 `lib/ui/home.dart:1658,1741,1778-1810` | 全屏重合成 / 整屏重绘 | 首页子树外面没有 `RepaintBoundary`（对比 `play.dart:1034` 给播放页内容加了）。形变容器每帧改 `Positioned.fromRect` / `DecoratedBox` / `ClipRRect`（`player_sheet.dart:275-300`）→ 脏点冒泡到最近的重绘边界（就是根），于是**首页整棵 viewport 跟着每帧重画**：约 20 张封面 `drawImage`、`_reflection` 镜像渐变（`home.dart:1741`）、卡片 LinearGradient | 在 `:918` 的 `Offstage` 里面或外面套一层 `RepaintBoundary`（一行），首页变成独立 layer，形变期间只做 GPU 合成 | 收益：形变期间 CPU 侧 paint 从「整屏两页」降到「只有 sheet」，最大的一项；风险：多一层 layer（显存 + 一次合成面积），首页滚动时多一次 layer 提交，可忽略 |
| `lib/ui/mesh_backdrop.dart:142-155, :192-212, :273-330` | 多个 fragment shader / 每帧分配 / 整屏 drawVertices | `_syncTicker` 的判据只有 `widget.playing && !Motion.reduced(context)`（`:145`），**不看 `playerSheetAnimating`**；`_onTick` 每 tick 写 `_time` → `_MeshPainter` 的 `super(repaint: time)` 逐帧重画：每帧新建 `Float32List(count*2)`（subdivision 32 ≈ 32768 float ≈ 128KB，`:273`）+ 逐顶点 sin/cos + 每帧新建 `ui.Vertices` + `canvas.drawVertices(..., FilterQuality.medium, ImageShader)`（`:290`）+ dither 平铺 + vignette 径向渐变。形变 320ms 里流体照转，和 sheet 的缩放/clip 抢同一核 | 在 `_syncTicker` 加 `&& !playerSheetAnimating.value`，并在 `initState` 里 `playerSheetAnimating.addListener(_syncTicker)`（`lib/core/anim_scope.dart:17` 那个全局 ValueNotifier） | 收益：形变窗口内省掉整屏 drawVertices + 三趟全屏绘制 + 每帧 128KB 分配（GC 压力）；风险：形变结束需重启 ticker，`_lastElapsed = Duration.zero` 的既有逻辑已处理突跳 |
| `lib/ui/mesh_backdrop.dart:203-210` | 全屏 saveLayer（离屏合成） | `TweenAnimationBuilder(begin: 0, end: 1, 700ms)` 包 `Opacity`：`OpacityLayer` 只有在 `realizedAlpha < 255` 时才建引擎离屏层（`rendering/layer.dart:2186`），所以这 700ms 里整屏内容每帧先离屏再合成。挂载时刻正好是 `player_sheet.dart:312` 的 `content <= 0.001` 边界，即 `p≈0.2` 那一刻 | 形变期间让淡入从 1 起（`begin: playerSheetAnimating.value ? 1.0 : 0.0`），或把 700ms 压到 200ms | 收益：省掉覆盖整个形变窗口的一层全屏离屏合成；风险：封面出现略生硬（此时正在缩放，观感损失很小） |
| `lib/ui/player_sheet.dart:275-289` | 大半径 blur（boxShadow blurRadius 32，每帧重画） | 阴影挂在 `DecoratedBox` 上，`rect`/`radius` 每帧变 → 每帧重画一次 32px 高斯 rrect 阴影（Skia 侧是绘制期模糊，不是可复用的 container layer）。`alpha` 虽按 `0.28*(1-handedOff)` 递减，但 blur 半径不变，形状仍随 rect 变而重画 | 形变期间 `boxShadow: const []`（或固定 rect 的静态阴影），让背景 `ColoredBox` 的 alpha 过渡承担层次感 | 收益：每帧省一次 32px 模糊的 rrect 绘制（约 1-3ms）；风险：展开中段卡片无投影，观感略平（可只在 `p<0.5` 省） |
| `lib/ui/player_sheet.dart:290-330` | 全屏重绘（内容未被裁剪） | `ClipRRect` 只让 GPU 丢弃，CPU 侧 `OverflowBox + SizedBox(target 全屏)` 仍按整屏 layout 并跑完 paint；而容器子树没有 `RepaintBoundary`，内容每帧都重画一遍 | 给 `OverflowBox` 的 `SizedBox`（`:300-306`）套 `RepaintBoundary`：内容在形变期间不变，只需换裁剪/变换 | 收益：中（内容重绘从每帧降到一次）；风险：缓存一张整屏纹理（<8MB），低端机显存略增 |
| `lib/main.dart:893,1039` · 材质 `navGlass`（`meilo_dock.dart:100-107` 传入）、`common.dart:900` | 重建尖峰（3 个 premium GlassContainer 首帧） | `showBottomBars = !isCovered && !keyboardOpen`（`:893`），层栈一非空整簇 `Positioned` 就从树上摘掉（`:1039`）。收起结束时整簇新建：底栏条 + 搜索圆（`meilo_dock.dart:277` 两处 `_shell`）+ 迷你条（`common.dart:900`）共 3 个 `GlassQuality.premium` 容器（`nav_glass_shell.dart:42`，多趟 shader + 背景采样）；同时 `_DockTabs` 的 `TweenAnimationBuilder` 从 0 起跑、`MarqueeText` 重新 `repeat()`（`marquee_text.dart:133-134`）、`EqualizerBars` 重新起 880ms ticker；`MeasureSize.onChange`（`:1051`）→ `markBottomClusterHeight`（`state.dart:490-494`）首帧 0→h 必然越过 0.5dp 阈值 → `notifyListeners` → `ListenableBuilder` 再重建一次 | 让整簇常驻树上、只关绘制与命中：`Visibility(visible: showBottomBars, maintainState: true, maintainAnimation: false)`（或等价的手动 `Offstage` 只包底栏簇），让 State/ticker/玻璃实例活下来 | 收益：消掉收起末帧最明显的那一卡（3 个 premium 容器首帧 ≈ 16-30ms）；风险：需确认 Offstage 时 `GlassContainer` 不再采样背景（它只在 paint 里工作，Offstage 不 paint，成立）；底栏簇常驻会增加首帧挂载成本（只付一次） |
| `lib/main.dart:1121-1136` | relayout（三个非常驻覆盖层） | `_overlaySlot` 用 `Offstage(offstage: !isTop)`：`offstage` 一翻就 `markNeedsLayoutForSizedByParentChange`（`proxy_box.dart:3847-3854`）。而 allBooks / playlist / search 三个 slot 是**常驻构造**的（`:938-990`），每次开关播放页都翻一次 nowPlaying 的 isTop，连带这三棵子树各重排一次 | 三个 slot 改成惰性构造（`if (_layers.contains(_Layer.xxx))`），首次打开才付布局费 | 收益：中（每次开关省 3 棵子树重排）；风险：惰性挂载会丢滚动位置，需要 `PageStorageKey` 兜住 |
| `lib/ui/now_playing.dart:115-130` | rebuild（整页 setState） | 播放页自己订阅 `AppState` 与 `queue`（`:115-116`），`_refresh() => setState(() {})`（`:128`）。`markProgress` 每次 position tick 都无条件 `notifyListeners()`（`player.dart:270` + `state.dart:384-390`，没有值未变就跳过的去重），positionStream 默认约 5 次/秒 → 形变窗口内播放页整页 rebuild。**`DeferredRebuild`（`main.dart:1002`）只冻结外层 `builder`，挡不住页内 State 自己订阅的 setState —— 这一条与"播放页重建已被冻结"的既有认知不符** | `_refresh()` 开头加 `if (playerSheetAnimating.value) return;`，并在 `playerSheetAnimating` 落到 false 时补一次 setState（照抄 `deferred_rebuild.dart:70-83` 的 `_pending` 合帧逻辑） | 收益：形变窗口内把播放页 rebuild 从 ~5 次/秒降到 0；风险：极小（当前 320ms 内约 1-2 次，主要是与 relayout 叠加时放大） |
| `lib/ui/now_playing_backdrop.dart:80-100` | fragment shader（封面滤镜 pass） | `ImageFiltered` 的 RenderObject `alwaysNeedsCompositing => child != null && enabled`、`isRepaintBoundary` 同值（`widgets/image_filter.dart:98-101`）→ 恒定 spawn `ImageFilterLayer`。`busy` 时虽然传 σ0，但走的仍是滤镜路径（σ0 退化成恒等，不是"不打滤镜层"） | `busy` 时直接不套 `ImageFiltered`（`busy ? child : ImageFiltered(...)`），不要传 σ0 | 收益：小（220dp，不是全屏）；风险：无 |
| `lib/main.dart:889`（以及 `:474`） | 字段写（可忽略） | 每次 build 写全局 `kGlassHiTrans`（`liquid_glass.dart` 的可变开关） | 不必改；只是记录它不是热点 | 收益：0；风险：0 |

## 按性价比排序的前 3 个改法

1. **给首页子树加 `RepaintBoundary`（`lib/main.dart:918-935`）** — 一行，风险最低，直接止住「形变期间每帧整屏重绘首页」这个最大头（首页只剩合成，不做 paint）。这一条也顺手把 `home.dart:1741` 的反射渐变和 20 张封面的重复绘制关掉。
2. **让 `MeshFlowBackdrop` 在形变期间停 ticker（`lib/ui/mesh_backdrop.dart:145` + 监听 `playerSheetAnimating`）** — 约 4 行，砍掉形变窗口里最贵的整屏 `drawVertices` + 三趟全屏绘制 + 每帧 128KB 分配，同时消掉 GC 抖动。
3. **形变期间不翻 `Offstage`（`lib/main.dart:899-920`）** — 把 `hideUnder` 从"每帧读 progress"改成"落到两端的稳定态"，消除起点/终点各一次首页整棵 relayout。它和 1、2 是三处独立的尖峰源，改完这三个，展开/收起基本就只剩 sheet 自己的容器链成本（第 5、6 条）。

紧随其后：第 4 条（mesh 的 700ms `Opacity`）和第 7 条（底栏簇常驻），后者是"收起末帧"单独一卡的主因。

## 已排除（核对过代码，不成立）

- **「首页 + 玻璃底栏 + 播放页 + 形变容器」四层叠加的每帧全屏重合成**：不成立。`showBottomBars = !isCovered && !keyboardOpen`（`main.dart:893`），层栈非空时整簇 `Positioned` 被 `:1039` 的 `if (showBottomBars)` 摘掉 → 形变期间底栏与迷你条（含各自的 `BackdropFilter`/玻璃采样）**不在树上，不绘制**。真实叠加是三层。底栏的代价体现在"卸载/重挂尖峰"（第 7 条），不在形变中途。
- **底栏每帧因 `_dockMorph` / 滚动而重建**：不成立。`AnimatedBuilder(animation: morph)`（`meilo_dock.dart:121-169`）只跟底栏自己的 morph（滚动/收起），与 `_playEnter` 无关；且形变期间底栏不在树上。
- **`MarqueeText` / `EqualizerBars` 在形变期间持续 tick**：不成立（同一原因：迷你条与底栏被摘掉）。虽然 `MiniPlayerCapsule` 调用 `MarqueeText` 时没传 `enabled`（默认 true，`marquee_text.dart:65,133`），但它活不到形变期间。
- **首页图片解码 / `CachedNetworkImage` 每帧重解析**：不成立。`_TabTree(active: !isCovered)`（`main.dart:925`）在形变期间 `active=false`，`_TabTreeState._onStateChange` 只置 `_needsRebuildWhenActive`（`main.dart:1341+`）→ 首页在形变期间**不 rebuild**，图片不会重新 resolve/解码；它只是被"重绘"（第 2 条）。
- **`_playEnter` 逐帧 setState 导致 Shell 全树重建**：不成立。`_playEnter` 的值不进 setState，状态监听只在两端重建（`main.dart:412-414,427` 的注释与 `_onPlayEnterStatus`）；逐帧重建的只有 `PlayerSheetTransition` 内部的 `AnimatedBuilder`（`player_sheet.dart:247-250`，child 是捕获的静态子树）。
- **`DeferredRebuild` 自己放大重建**：不成立，它按 `_pending` 合帧（`deferred_rebuild.dart:70-83`）。
- **`LiquidAtmosphere` 极光三球**：不成立，`common.dart:45-170` 已无调用点（只剩 `main.dart:863` 附近的历史注释）。
- **`kGlassHiTrans` 每帧写 / `_skinOf(context)` / `MeasureSize` 每帧回调**：不成立。前两者是字段读取与赋值；`MeasureSize` 只在尺寸变化时 `addPostFrameCallback`，且 `markBottomClusterHeight` 有 0.5dp 阈值（`state.dart:490-494`）。
- **`_overlaySlot` 的四个层每层都参与绘制**：不成立。`Offstage(offstage: !isTop)` 不 paint（`main.dart:1121-1136`）；它们的成本只在 isTop 翻转那一次 relayout（第 8 条）。

## 说明与局限

- 本报告全部结论基于当前工作区代码路径（含 Flutter SDK `rendering/proxy_box.dart`、`rendering/layer.dart`、`widgets/image_filter.dart` 的相关实现），未做任何 build/test/设备采样。
- `player_sheet.dart` 的 3 条（第 5、6 条及第 9 条里涉及外层的部分）不属于我的文件，只作为合成代价给出，改动需由对应 owner 决定。
- 若要落实验证：`flutter run --profile` + DevTools Performance，对比开关"展开"时的 UI/Raster 帧时长，重点看 Raster 是否在 16ms 以上（第 2、3 条命中会同时拉高 UI 与 Raster）。

## 落地与实测（2026-10-30，release + LDPlayer 120Hz/Skia）

按上面的清单改完后复测，又有两条被实测推翻/改写，最终方案与上面第 1/3/7 条不完全一致 —— 记录如下，避免以后照着旧结论改回去。

**实测手段**：临时插桩 `SchedulerBinding.instance.addTimingsCallback` 打 `PROBE f <vsyncStartUs> <buildUs> <rasterUs>`，配合 `PROBE evt open` / `PROBE evt drop` 把 logcat 按开合事件切段；解析脚本 `tools/archive/perf/stat_frames.py`，抓帧脚本 `tools/archive/perf/run_probe.sh`。**logcat 的文本时间戳会批量落在同一毫秒，切段必须用 `timestampInMicroseconds(FramePhase.vsyncStart)`。**

**两条被改写的结论**

1. 「底栏簇常驻用 `Visibility(maintainState: true)`」（第 7 条的建议）**只降了 build，没消尖峰**：`Visibility` 隐藏等价于 `Opacity(0)`，完全不画 → `BackdropFilter` 没有任何缓存，重新显示那一帧仍要重新采样整屏背景做高斯模糊，尖峰一模一样。
2. 同理，**主 Tab 树用 `Offstage` / `Opacity(0)` 隐藏也一样**：收起落地帧（`evt drop` 后约 709ms）稳定 55–62ms 的 raster 尖峰，与「当时在下面的是首页还是设置页」无关 —— 它就是「隐藏后第一次绘制」的代价（20 张封面 + 渐变 + 三块玻璃重采样）。

**最终落地的四处**

| 位置 | 改法 | 要点 |
| --- | --- | --- |
| `lib/main.dart` 主 Tab 树 | `IgnorePointer(ignoring: hideUnder) → RepaintBoundary → TickerMode(enabled: !hideUnder)`，**删掉 Opacity 层，永远绘制** | 靠 raster cache 把首页变成一张纹理，落地帧只是贴纹理；遮输入靠 `IgnorePointer`，停动画靠 `TickerMode` |
| `lib/main.dart` 底栏簇 | 由 `if (showBottomBars)` 卸载改为**常驻** + `IgnorePointer(ignoring: !showBottomBars)` | 三块 premium `GlassContainer`、跑马灯、均衡器的 State / ticker / 玻璃实例都活下来 |
| `lib/main.dart` 层序 | 底栏簇必须排在所有 `_overlaySlot` **之前** | 底栏现在一直画着，若排在播放页之后就会盖在播放页上（实拍已复现两次） |
| `lib/ui/player_sheet.dart` 过渡玻璃 | 容器内那层由 `backdrop.withValues(alpha: 0.55 * (1 - handedOff))` 改为**不透明 `ColoredBox(color: backdrop)`** | 底层那页现在一直画着，半透明会让展开中段出现「首页封面 + 播放页封面」双重曝光 |

**结果（`probe_run11.txt`，4 次开合）**

| 段 | 改前 | 改后 |
| --- | --- | --- |
| 收起落地帧 raster max | 61.2ms / 54.7ms（各 1 帧 >16.6ms） | **7.09ms / 8.46ms**（>16.6ms = 0 / 0） |
| 展开 raster | p50 0.94ms，max 12.47ms | p50 1.30–1.39ms，p90 3.8–4.0ms，max 19.68ms（仅首次展开一帧，封面解码）/ 10.96ms |

代价是常驻多画一层，展开 p50 从 ~0.95ms 升到 ~1.3ms，仍远低于 120Hz 的 8.3ms 预算。

**顺带修掉的一个真 bug**：`player_sheet.dart` 里两个弹簧此前没传 `snapToEnd: true`（`SpringSimulation` 默认 false），末值停在 0.9999x → `p >= 1` 的提前返回与 `playerHidesUnderlying` 的 `progress >= 1` **永远不会生效**，clip/veil 容器与底层首页一直留在树上陪跑，动画结束后还在每帧参与合成。两处都补上 `snapToEnd: true`。

**还没做**：首页「连滑」本身的 raster 代价（基线 max 74.08ms、>16.6ms 占 4.5%）不在本次范围 —— 那是滚动期 20 张封面 + 反射渐变的重复绘制，与播放页开合无关。

## 第三轮：把「首次材质化」挪到静止帧（2026-10-30 晚，run20–run23）

用户第二次反馈「还是卡卡的」，并点名照 MeiloX 抄。MeiloX 的做法（`PlayerSheetRenderer.kt:310-318` / `:573` / `:615`）是用 `layer.record { }` 把内容录进 GraphicsLayer，动画只改该层的 scale/bounds，**不逐帧重排重绘内容**；收起态录迷你层、展开态录整页层。Flutter 没有等价物（`RepaintBoundary` 的 raster cache 对变化的 clip/矩阵不命中，`toImage` 只能异步），所以没有重写，只把等价收益做到位。

**这轮落的改动**

| 位置 | 改法 | 要点 |
| --- | --- | --- |
| `lib/ui/player_sheet.dart` | 删掉 `content <= 0.001 ? SizedBox.shrink()`，页面从 `p>0` 的第一帧就建上 | 整页第一次 paint+raster 要 10–17ms（自带曲面底 + 45σ 模糊封面），以前等到 p≈0.2 淡入那一帧才一次性材质化，正好砸在动画中段 —— 实测 +175…300ms 那两帧微卡就是它 |
| `lib/main.dart` `_pushLayer` | `_playEnter.animateWith(...)` 包进 `addPostFrameCallback`，并先取 `from` / `velocity` | 让上面这笔开销落在**还没动的静止帧**上，用户看不到 |
| `lib/ui/now_playing.dart` | `NowPlayingBackdrop` 外套 `RepaintBoundary` | σ45 模糊恢复时只重录底图，不重录整页 |
| `lib/ui/player_sheet.dart` | 去掉 `if (p >= 1) return page!;` 短路 | p=1 时保持同一棵过渡树，避免最后一帧拆树重录 |

**三次形状对比（同样是 4 次开合，LDPlayer/gt2）**

| 版本 | 展开帧数/时长 | p90 | max | >8.3ms 帧数 |
| --- | --- | --- | --- | --- |
| run21（本轮终版：页面从 p=0 建 + 延后一帧起跑 + 保留 `content>=1 ? page` 形状） | 142/1192ms 首开；后三次 100/827ms | 4.7–6.8 | 19.1（首开）/11.4/20.1/13.9 | 9/3/2/5 |
| run22（遮罩改成恒定 Stack，`content>=1` 时留全透明 `ColoredBox`） | 139/1198ms | 5.2–11.1 | 23.3 | 8/17/13/14 |
| run23（页面固定为 Stack 第 0 个孩子，`content>=0.999` 才移除遮罩格） | 143/1191ms | 6.6–11.3 | 20.7 | 8/22/14/14 |

run22/run23 **反而更差**：本机是 SwiftShader 软件光栅化，一次全屏混合约 10ms，多留一层（哪怕全透明）就把 175–330ms 拖成连续 12ms 尖峰。所以终版保留 run21 的形状 —— 只在 p≈0.82 换一次形状，代价远小于逐帧混合。

**残留与判断**：还有 +175…300ms 的 3–9 帧（10–19ms，首开最重，疑为封面纹理上传 + 容器接近全屏的填充成本）与 +718ms 的一帧（σ0→σ45 恢复，现已只重录底图且在静止帧）。模拟器软件光栅化的每帧工作量比真机 GPU 大 3–5 倍，继续在模拟器上抠 10ms 已无意义。

**测试同步**：`test/player_sheet_test.dart` 的「0.2 之前不画页面」用例改成「页面从 p=0 就建上，只靠不透明底色遮罩盖住」（p=0 断言页面已存在且遮罩 alpha≈1），组名由「内容淡入不建层」改为「内容淡入与遮罩」。