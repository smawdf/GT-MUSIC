# 极听 Android 120 Hz 优化计划

保留液态玻璃、歌单封面、顶部实时模糊和原有动效。以下三项可独立提交。先加测量，再逐项对比。当前没有连接真机，热点来自源码检查，收益待测。

## P0 · 单独的 profile 测量入口

- 新增 `lib/main_perf.dart`，仅在 `kProfileMode` 下初始化 binding、注册 `addTimingsCallback`，调用原 `main()`。正式入口不引用测量代码。用 `rtk flutter run --profile -t lib/main_perf.dart` 开启，恢复默认入口即可关闭。
- 用帧时间戳分窗，预热 10 秒后采集 30 秒，每次只做一组动作。回调只写预分配的微秒数组，结束后移除监听，统一输出样本数、UI build 和 raster 各自的 P50/P95/P99、超过 8333 µs 的比例及两者任一超预算的帧数。记录溢出，禁止逐帧打印。用合成样本验证空窗、跨窗批次、8333/8334 边界和同帧去重，运行 `rtk flutter test test/frame_timing_stats_test.dart`。

## P1 · 侧滑返回时固定手势区域

`lib/ui/ios/edge_swipe_back.dart` 的 `_setProgress` 在本层负责平移或阴影时逐帧触发整层 build，连固定的 GestureDetector 也重新创建。把进度通知限制在内容平移和阴影，手势区留在外层，复用带 RepaintBoundary 的内容。保留原回调顺序、键、命中区域和宿主接管路径，避免双重位移。

在 `test/edge_swipe_back_test.dart` 验证连续拖动时手势组件实例稳定、内容位移正确，覆盖取消回弹、完成返回和宿主接管。运行 `rtk flutter test test/edge_swipe_back_test.dart test/subpage_stack_test.dart`。

## P1 · 播放器直接裁剪圆角矩形

`lib/ui/player_sheet.dart` 的 `PlayerSheetTransition` 在有来源矩形时使用 ClipPath，裁剪区域变化时仅为一个 RRect 构造 Path。改用 ClipRRect 和 `CustomClipper<RRect>`，直接返回同一局部坐标的圆角矩形。保持抗锯齿、全屏布局、弹簧、背景交接和无来源分支不变。

更新 `player_sheet_test.dart` 和 `player_sheet_apple_motion_test.dart` 中依赖 ClipPath 的断言，按键定位裁剪层，继续检查视口大小、边界和圆角。运行 `rtk flutter test test/player_sheet_test.dart test/player_sheet_apple_motion_test.dart test/player_sheet_collapse_test.dart`，再运行 `rtk flutter analyze`。

## 真机验收

1. 在同一台设备确认实际显示模式为 120 Hz。MainActivity 已请求最高模式，系统仍可能降频。固定数据、缓存、温度和亮度，以仅含 P0 的版本为基线，每项改动分别测三轮，报告每轮数据和中位数。
2. 分窗重复测歌单详情进入和退出、500 首列表上下快速滑动并穿过顶部模糊区、侧滑取消和完成、播放器展开和收起。检查封面、玻璃、模糊、滚动位置、收起末帧及底栏颜色。列表若仍超预算，再根据 UI 或 raster 轨迹定位，保留现有效果。
3. 120 Hz 每帧约 8.33 ms，UI 与 raster 可流水并行，分别看预算。用 Perfetto FrameTimeline 核对连续运动区间应用图层实际呈现的新帧数除以区间秒数及漏帧情况，排除静止等待。目标是连续运动接近 120 FPS、两阶段 P95 各在预算内。若收益未超过轮间波动，标记未证实。出现视觉或性能回退则撤回对应改动。

`build/perf_checks/measure_test.dart` 的 16 ms 模拟步进只用于比较重建次数。单测通过、请求高刷或 FrameTiming 达标都不能单独证明实际呈现 120 FPS。
