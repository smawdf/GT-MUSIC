# 接力：播放页对齐 Apple Music（session-ef45e55c）

## 会话元数据
- 会话 ID：`session-ef45e55c-788f-48e0-9eb9-30c338416edc`
- 时间跨度：2026-10-25 → 2026-11-07（150+ 轮）
- 日志：`~/.dsh/sessions/--D-kaifa-gt_listen--/session-ef45e55c-.../session.v4.jsonl.zstd`（56MB 压缩 / 10 万事件）
- 项目：`D:\kaifa\gt_listen`（Flutter，GT Listen 极听听书/音乐）

## 为什么停了（日志 turn 150 原文）
1. `413 payload too large`：51,258,086 bytes > 16,777,216（网关 16MB 单请求体上限）
2. `400 prompt is too long`：9,060,322 tokens > 1,048,576 maximum
3. `compact` 也失败：`prompt is too long: 100,001 > 100,000` → 压缩模型只有 100k 窗口
→ 历史 9M tokens，内置压缩一次塞不下，死锁。不能就地续。

## 目标
GT Listen 全 App 对齐 Apple Music / MeiloX；本线程后期专攻**播放页**。

## 已完成里程碑（近期）
- `AmLayout.playPlan(Size)` 全分辨率比例适配：`k=(w/360).clamp(0.90,1.25)`，矮屏只压控制区、不压封面
- 控制区 `Transform.scale` 横向补偿 `contentWidth = plan.side / controlsScale`，进度条与封面齐宽
- 歌词前奏不再整页糊死：以首行为锚算 blur（`lib/core/am_layout.dart` + `lib/ui/lyrics_view.dart`）
- 进度条加粗：`scrubHeightIdle=7 / scrubHeightActive=12 / scrubCanvasHeight=14 / scrubHitHeight=28 / scrubBlockHeight=47`；实测 4dp→7dp；apk sha1 `89fa0e9dbf286bbd7d582281b5ee2e25bdb3b13a`
- 文档同步：`docs/ui-design.md`、`docs/architecture.md`、`docs/testing.md`

## 断点 & 待办（turn 147 最后一条 + 用户最后指令「全做」）
用户最后指令：**全做**（2026-11-06 21:48，+08）。之后 3 次「继续」都被 413/超长挡下，未执行。
对照 `docs/meilox-src/02-player.md` 逐条核过的剩余项：
1. **进度条“按下”动效**：`spring(dampingRatio .6, stiffness 200)` 从 7 弹到 12；整块 `scale 1.0→1.05`；轨道 `α0.6→0.8`；时间文字 `α0.45→0.62`。现状：`active ? 12 : 7` 单帧跳变。
2. **松手反馈**：松手才 seek + `HapticFeedbackType.LongPress` + 1000ms `pendingSeek` 锁；现状 `_seekTo`（`lib/ui/now_playing.dart:349`）在 `onDone` 立即清 `_dragValue`、无触感，流式源回报慢时圆点会先弹回旧位。
3. **时间行**：`heightIn(min: 22dp)`、左 12sp Medium、右「-剩余」11sp Bold。
4. **（turn 138 提过的四项大项，若“全做”涵盖）**：同态截图矩阵（GT vs MeiloX 同状态逐页）、mesh 双端逐像素同比、运输键字形与队列 sticky 标题、听书模式发现页骨架。

## 关键文件
- `lib/core/am_layout.dart`（尺寸/节奏常量、playPlan）
- `lib/ui/now_playing.dart`（播放页主体，进度条/控制区/布局接线）
- `lib/ui/lyrics_view.dart`、`lib/ui/mesh_backdrop.dart`、`lib/ui/music_queue_page.dart`
- `docs/meilox-src/02-player.md`（上游数值来源）、`docs/meilox-page-alignment-plan.md`

## 续接首条消息（复制到新会话）
```
接着 gt_listen 播放页对齐 Apple Music。先读 docs/resume/handoff-ef45e55c-player.md 的“断点 & 待办”，按 1→2→3 顺序做：进度条按下动效（spring .6/200，7→12，scale1→1.05，轨道α.6→.8，时间α.45→.62）、松手 seek+HapticFeedback+1000ms pendingSeek 锁、时间行 22dp/12sp Medium/11sp Bold「-剩余」。每项对照 docs/meilox-src/02-player.md 的源码数值；改完 flutter analyze + flutter test 全量 + 装机截图验证。
```
