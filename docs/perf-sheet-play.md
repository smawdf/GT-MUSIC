# 播放页展开/收起卡顿审计（只读）

范围：`lib/ui/player_sheet.dart`、`lib/ui/now_playing.dart`、`lib/ui/now_playing_backdrop.dart`、`lib/ui/lyrics_view.dart`、`lib/ui/deferred_rebuild.dart`、`lib/main.dart` 的换场链，以及形变期仍在画的 `lib/ui/play.dart`（听书分支）背景。

> **状态**：历史审计（当时 `lib/main.dart` 1530 行、底栏还是自绘 `MeiloDock`；现 1918 行、底栏已换成库 `GlassTabBar` 薄壳）。文中行号仅供追溯，不要按号引用当前代码。

结论先行：形变 320ms 内**没有任何 RepaintBoundary 夹在「裁剪容器」与「页面内容」之间**（`grep RepaintBoundary` 全仓库只命中 common.dart / play.dart / mesh_backdrop.dart），所以 `Positioned.fromRect` 尺寸每帧变化会把「整页显示列表重新录制」这件事每帧做一遍；叠加两处真实成本（全屏 32px 阴影每帧重栅格、NowPlaying 自己的 200ms setState 绕过 defer），就是掉帧的主因。液体玻璃 shader 与 BackdropFilter 在本页**不存在**，不是元凶。

---

## 一、逐条代价表

| file:line | 每帧代价类型 | 为什么会掉帧（机制） | 可削减方案（具体到行/参数） | 预期收益 / 风险 |
| --- | --- | --- | --- | --- |
| lib/ui/player_sheet.dart:306-308（SizedBox(target) 内外无 RB） | 全页 display list 每帧重录 | AnimatedBuilder（:247-250）每帧新建 `Positioned.fromRect`（:275），容器尺寸变 ⇒ Stack/ClipRRect markNeedsPaint 向下传递，中间没有 RepaintBoundary 阻断，NowPlaying 整棵子树（标题、时间、进度、封面、动作条）每帧重新 record 一次显示列表；页面 layout 其实是跳过的（OverflowBox 的 min/max 恒为 target 尺寸，:300-305），贵的是「录制+栅格」。 | 在 :306-308 的 `SizedBox(width: target.width, height: target.height, child: content)` 外面包一层 `RepaintBoundary`，形变期只改外层 clip。 | 收益最大：320ms 内把「每帧重录整页」变成「每帧只改裁剪 + 复用一张缓存层」。风险：多一张 max 尺寸离屏缓存（360×640@2x≈1.8MB，被 clip 复用，p≥1 子树销毁即回收）。 |
| lib/ui/player_sheet.dart:280-289 | 全屏大半径 boxShadow 每帧重栅格 | `BoxShadow(blurRadius: 32, offset: (0,10))` 挂在随 rect 每帧变大（一直到全屏）的 DecoratedBox 上；圆角 + 高斯 32 意味着每帧重新栅格一张新增面积的模糊底。而 alpha 乘子 `0.28*(1-handedOff)` 在 p=0.5 时只剩 0.03（`playerBackgroundAlpha = easeInCubic(p/0.99)`，:66-67），后半程基本是给看不见的阴影付全价。 | :280-289 改成「p < 0.35 才挂 boxShadow」，并且 `blurRadius: 32 * (1 - handedOff)`；或把阴影做成固定几何的预栅格层，只动 opacity。 | 砍掉形变后半程的整块阴影栅格。风险：极小的观感差（阴影本来就已淡出）。 |
| lib/ui/player_sheet.dart:290-291 | 圆角裁剪层每帧重建（saveLayer/stencil） | `ClipRRect(borderRadius: BorderRadius.circular(radius))` 的 radius 每帧插值（:254-258），裁剪层无法复用；配合上面那条，整页要在新裁剪里重新合成。 | 让半径插值提前收口：`playerContainerCornerRadius` 在前 20% 行程走完，之后恒 0（退化为矩形裁剪，可用廉价的矩形 clip）；胶囊→全屏的形变观感几乎不变（一开始就是小屏）。 | 裁剪成本大幅下降。风险：观感上圆角收得比现在略快。 |
| lib/ui/now_playing.dart:115-116, 128-130 | rebuild（整页） | `_s.addListener(_refresh)`，`_refresh = if (mounted) setState(() {})`。AppState 播放时 200ms 一次 notify（lib/state.dart:384-390，来自 just_audio positionStream，lib/player.dart:270）⇒ **形变期间照样整页 rebuild**，DeferredRebuild 只管住了它自己那个 builder，管不住页面自己的监听。 | :128-130 加形变期 gate：`if (playerSheetAnimating.value) { _pending = true; return; }`，并在 notifier 结束时补一次 setState（照抄 deferred_rebuild.dart:70-82 的做法）。 | 形变期少 1~2 次整页 rebuild，并连带省掉三处 AnimatedBuilder 的重建。风险：形变期内的状态变化要补建一次（已有现成模式）。 |
| lib/ui/now_playing.dart:315 / 340 / 362 | rebuild（三处 AnimatedBuilder 的 child 现场构造） | `child: _buildLyrics(tracking)` / `_buildQueue` / `_buildControls` 是**在 build 里调用**，child 缓存只在单次 build 内有效；父级一 rebuild（含上一条的 200ms tick）三块 widget 全部重新构造。 | 把三块提到 State 字段并加缓存键（tracking / dark / episode / 队列长度变化时失效），首次构造后复用同一 widget 实例。 | 省掉每次 tick 的三块 widget 构造与 TextStyle 分配。风险：缓存失效条件要写全，否则文案不刷新。 |
| lib/ui/now_playing.dart:892 | saveLayer | `Opacity(opacity: AmLayout.actionRowAlpha)`（常量 0.5，am_layout.dart:224）：RenderOpacity 遇到非 0/1 ⇒ 每次 paint 都建一层全宽 layer，形变期每帧一次。 | 把 0.5 折进动作条自身的颜色（Icon/Text 用 `color.withValues(alpha: 0.5)`），删掉这个 Opacity。 | 形变期每帧省一层。风险：无（视觉等价）。 |
| lib/ui/lyrics_view.dart:364-376 | saveLayer（整个歌词视口一块） | 上下淡出用的 `ShaderMask(BlendMode.dstIn)` 罩住整个 ListView ⇒ 整视口一块 layer，每次歌词重绘都做一次。封面态歌词层是 `p<=0.001 → SizedBox.shrink`（now_playing.dart:293）所以形变期不付钱；**但歌词态展开/收起时**（用户最常按的那条路径）每帧都在付。 | 只给首尾两行各套一个小 ShaderMask，或彻底改成「按行距离算 alpha」不使用 mask。 | 省一块全屏 layer。风险：极顶/极底的淡出边界需微调。 |
| lib/ui/lyrics_view.dart:443-453 | 多个 ImageFiltered（最多 3 层 blur） | 距离当前行 weight>0 的非当前行各套一个 `ImageFilter.blur`（sigma = weight==1 ? 0.8 : weight*2.0），`lyricBlurCap = 3`（am_layout.dart:242）⇒ 每次歌词重绘最多 3 个额外 saveLayer + 高斯。 | 非当前行改纯 alpha 递降（去掉 blur）；或固定两档 sigma 并把结果放在 RepaintBoundary 里（行内容不变就不重算）。 | 每次歌词重绘 -2~3 层过滤。风险：景深观感弱一档，需肉眼过一遍 shots/meilox_lyrics.png。 |
| lib/ui/now_playing_backdrop.dart:95-101 | 过滤节点（σ 已置 0 但节点在） | `ValueListenableBuilder(playerSheetAnimating)` 把 sigma 降到 0（:97-99），但 `ImageFiltered` 节点仍在合成树里，每帧仍要过一个 filter layer（采样已退化为恒等，成本小但非零）。 | builder 里 `if (busy) return child!;` 直接不加 ImageFiltered。 | 形变期少一层 filter 节点。风险：无。 |
| lib/ui/now_playing.dart:832-846 | 无限动画（spinner） | `player.isLoading` 时画 `CircularProgressIndicator`（自身 60fps 动画）⇒ 页面每帧重绘；与形变叠加时最糟（缓冲+展开同时发生）。 | 给这个 spinner 单独套 `RepaintBoundary`（24×24 区域）。 | 重绘面积从整页缩到 24dp 方块。风险：无。 |
| lib/ui/play.dart:814-820 + lib/ui/mesh_backdrop.dart:142-163 | 每帧 fragment shader（BHP 流体网格全屏） | `_syncTicker` 的开关条件是 `widget.playing && !Motion.reduced(context)`，**不看 `playerSheetAnimating`** ⇒ 听书分支在形变期间仍以 60fps 重跑 `_MeshPainter`（`super(repaint: time)`，:233）。它自己裹了 RepaintBoundary（:210），所以不牵连外层录制，但 GPU 每帧仍铺一张全屏 shader。 | `_syncTicker` 的 `want` 再 `&& !playerSheetAnimating.value`（在 didChangeDependencies 里给 notifier 挂监听，变化时再 `_syncTicker`）。 | 形变期省一个全屏 shader。风险：展开瞬间流体静止——形变中它基本被裁在小圆角里，看不见。 |
| lib/ui/play.dart:2071-2085 | 过滤节点（σ64 → σ0） | 和音乐页同样的写法：busy 时 sigma=0 但 ImageFiltered 仍存在。 | busy 时不套 ImageFiltered（同 now_playing_backdrop 那条）。 | 小收益。风险：无。 |
| lib/main.dart:380-386 + lib/ui/deferred_rebuild.dart:78-82 | 落地帧双重建尖峰 | 形变结束的**同一帧**里发生两件事：`_onPlayEnterStatus` 的 setState（整个 Shell 重建）+ `_onDeferChanged` 的补建（把积压的 ping 一次性 setState 整页）。两笔撞在一帧 = 落地那下「顿一下」。 | 把 `:380-386` 的 setState 挪进 `WidgetsBinding.instance.addPostFrameCallback`；DeferredRebuild 的补建也延后一帧（`_pending` 在下一帧 rAF 里消费）。 | 削峰，落地不再顿。风险：一帧延迟，肉眼无感。 |
| lib/main.dart:851-855 + :870-885 | 收尾时 Offstage/TickerMode 翻转 | 暂停态展开：`hideUnder = !playing || progress>=1` ⇒ 形变期底层首页被 Offstage（便宜）；关闭收尾 `covered=false` ⇒ hideUnder 翻回 false，首页整棵树一次性 layout + paint、TickerMode 把动画全部复活，正好撞在落地帧上。播放中则全程 hideUnder=false（首页一直在画，这也是播放中展开更贵的原因）。 | hideUnder 的翻转同样延后到 post-frame；并给 `_TabTree` 的内容包一层 RepaintBoundary（回来时直接复用缓存层）。 | 削峰。风险：一帧内首页可能显示旧帧（届时已被播放页盖住/正在淡出，不可见）。 |
| lib/ui/player_sheet.dart:296-299、311-327 | 半透明色块每帧重绘 | 两个全屏 ColoredBox + 内容面上的 veil ColoredBox，都走普通混合（作者刻意没用 Opacity，注释 :106-112 说明了原因），成本本身很低。 | 不必改。 | — |

---

## 二、按性价比排序的前 3 个改法

1. **给页面子树加 RepaintBoundary**（`lib/ui/player_sheet.dart:306-308`，包住 `SizedBox(target)`）。单点收益最大：320ms 形变从「每帧重录整页显示列表并且整块 shadow 重栅格」变成「每帧只改裁剪、复用已录好的页面层」。一行改动，且不动任何播放语义。
2. **NowPlaying 的 `_refresh` 加形变期 gate**（`lib/ui/now_playing.dart:128-130`，照抄 `deferred_rebuild.dart:70-82` 的 pending 模式）。直接消掉形变期内 1~2 次整页 rebuild，连带省掉 `:315/:340/:362` 三块 widget 的重新构造。
3. **砍阴影 + 削落地尖峰**：`player_sheet.dart:280-289` 改成 `p<0.35` 才挂阴影、`blurRadius: 32*(1-handedOff)`；同时把 `main.dart:380-386` 的 setState 与 `deferred_rebuild.dart:78-82` 的补建各延后一帧。前者砍掉形变前半程最重的栅格，后者消掉落地那一下的双重建。

（第 4 个备选：`lyrics_view.dart:364-376` 的 ShaderMask + `:443-453` 的 3 层 blur —— 只影响「歌词态」的展开/收起，但那条路径用户按得最多。）

---

## 三、已排除（经代码核对不成立）

- **每帧重建 ImageProvider / 重新解码封面**：`common.dart:437-443` 的 `decodeSize` 就是为这个场景写的，`memCacheWidth = ((decodeSize ?? size) * dpr).round()`（:485-508）钉死解码宽度；`CachedNetworkImageProvider` 以 url 为键，widget 重建但 State 复用 ⇒ 不产生新解码任务。代价只有 paint。
- **液体玻璃 shader 在播放页**：`now_playing.dart` / `player_sheet.dart` 里没有 GlassContainer / AdaptiveGlass / BackdropFilter（`grep 'BackdropFilter(' lib` 命中 0 处）。玻璃是自绘渐变 + 边框 + 高光。
- **AppState 200ms tick 重建整个 Shell**：`main.dart:421-428` 的 `_onState` 只同步 `_pal / kGlassHiTrans / kAmbientBreath`，不 setState；会 setState 的只有 `_applyBookColor`（:432-444，换书时）。所以 tick 的成本全部落在页面内部（见上表第 4 条）。
- **PlayerSheetTransition 每帧重建页面**：`AnimatedBuilder` 的 `child`（:249）是同一个 widget 实例，`Element.updateChild` 同实例直接早退 ⇒ 页面不因换场而 rebuild；页面的 rebuild 来自 NowPlaying 自己的 listener。
- **OverflowBox 让页面每帧 relayout**：`minWidth/maxWidth = target.width`（:300-305）恒定 ⇒ 页面约束不变，layout 不重做。每帧做的是父链 relayout + paint 重录，两者要分开算。
- **Slider / 进度条每 200ms 触发整页 rebuild**：本页没有 Slider，进度是自绘 `_Scrubber`（:1098-1177），只在拖动时 setState（:730-739）。
- **NowPlayingBackdrop 的 AnimatedSwitcher 每帧动**：480ms 的 switcher 只在换封面时运行；静止期不跑。
- **封面投影（`_artwork` 的 BoxShadow，:673-687）是主因**：blurRadius 取 `frame.shadowElevation`，只在封面↔歌词两态切换的 spring 里变化，幅度 ≤28；换场时 `_lyric` 值为 0，封面位置由外层 rect 驱动（该层本身也只在页面内部重绘）。列为次要项。

---

## 四、一条容易被忽略的前提

播放中与暂停时的成本不对称：`playerHidesUnderlying`（`player_sheet.dart:77-84`）在**暂停态**会让底层首页 Offstage（形变期省掉整棵首页的绘制），而**播放中**底层一直参与绘制（这是产品要求）。所以「播放中点展开更卡」是结构性的，不是随机复现——排查时请固定在播放中复现。
