import 'dart:ui' show FramePhase, FrameTiming;

const int frameBudgetMicros = 8333;
const int frameWarmupMicros = 10000000;
const int frameWindowMicros = 30000000;

/// Fixed-capacity recorder that reuses sample arrays without sorting or printing
/// from the frame callback.
class FrameTimingStats {
  FrameTimingStats({this.capacity = 8192})
    : uiMicros = List<int>.filled(capacity, 0),
      rasterMicros = List<int>.filled(capacity, 0);

  final int capacity;
  final List<int> uiMicros;
  final List<int> rasterMicros;
  int count = 0;
  int overflow = 0;
  int overBudgetFrames = 0;
  int? startMicros;

  void addBatch(List<FrameTiming> timings) {
    for (final timing in timings) {
      final stamp = timing.timestampInMicroseconds(FramePhase.vsyncStart);
      startMicros ??= stamp;
      final elapsed = stamp - startMicros!;
      if (elapsed < frameWarmupMicros ||
          elapsed >= frameWarmupMicros + frameWindowMicros) {
        continue;
      }
      if (count == capacity) {
        overflow++;
        continue;
      }
      final ui = timing.buildDuration.inMicroseconds;
      final raster = timing.rasterDuration.inMicroseconds;
      uiMicros[count] = ui;
      rasterMicros[count] = raster;
      if (ui > frameBudgetMicros || raster > frameBudgetMicros) {
        overBudgetFrames++;
      }
      count++;
    }
  }

  Map<String, Object> summary(List<int> values) {
    if (count == 0) {
      return {
        'count': 0,
        'p50Micros': 0,
        'p95Micros': 0,
        'p99Micros': 0,
        'overBudgetPercent': 0.0,
      };
    }
    final sorted = List<int>.of(values.take(count))..sort();
    int percentile(double p) => sorted[(sorted.length * p).ceil() - 1];
    final over = sorted.where((value) => value > frameBudgetMicros).length;
    return {
      'count': count,
      'p50Micros': percentile(.50),
      'p95Micros': percentile(.95),
      'p99Micros': percentile(.99),
      'overBudgetPercent': over * 100 / count,
    };
  }
}
