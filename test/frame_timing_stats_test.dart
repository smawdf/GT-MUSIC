import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/frame_timing_stats.dart';

void main() {
  FrameTiming frame(int stamp, int ui, int raster, {int buildStartDelay = 0}) =>
      FrameTiming(
        vsyncStart: stamp,
        buildStart: stamp + buildStartDelay,
        buildFinish: stamp + buildStartDelay + ui,
        rasterStart: stamp + buildStartDelay + ui,
        rasterFinish: stamp + buildStartDelay + ui + raster,
        rasterFinishWallTime: stamp + buildStartDelay + ui + raster,
      );

  test('空样本统计为零', () {
    final stats = FrameTimingStats();
    expect(stats.summary(stats.uiMicros)['count'], 0);
  });

  test('批次过滤、溢出、百分位与预算统计正确', () {
    final stats = FrameTimingStats(capacity: 3);
    stats.addBatch([frame(0, 100, 100), frame(9999999, 4000, 4000)]);
    stats.addBatch([frame(10000000, 8333, 100), frame(20000000, 8334, 8334)]);
    stats.addBatch([
      frame(30000000, 9000, 9000),
      frame(39999999, 1, 1),
      frame(40000000, 1, 1),
    ]);
    expect(stats.count, 3);
    expect(stats.overflow, 1);
    expect(stats.overBudgetFrames, 2);
    expect(stats.summary(stats.uiMicros)['p50Micros'], 8334);
    expect(stats.summary(stats.uiMicros)['p95Micros'], 9000);
    expect(stats.summary(stats.uiMicros)['p99Micros'], 9000);
    expect(
      stats.summary(stats.uiMicros)['overBudgetPercent'],
      closeTo(200 / 3, .01),
    );
  });

  test('build duration 不包含 buildStart 延迟', () {
    final stats = FrameTimingStats();
    stats.addBatch([
      frame(0, 8333, 8333),
      frame(10000000, 100, 100),
      frame(20000000, 8334, 20, buildStartDelay: 5000),
    ]);
    expect(stats.count, 2);
    expect(stats.uiMicros[0], 100);
    expect(stats.uiMicros[1], 8334);
    expect(stats.overBudgetFrames, 1);
  });
}
