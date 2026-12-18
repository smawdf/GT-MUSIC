import 'dart:async';
import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart' show kProfileMode;
import 'package:flutter/widgets.dart';

import 'core/frame_timing_stats.dart';
import 'main.dart' as app;

void main() {
  if (kProfileMode) {
    WidgetsFlutterBinding.ensureInitialized();
    final stats = FrameTimingStats();
    final binding = WidgetsBinding.instance;
    var timerStarted = false;
    void record(List<FrameTiming> batch) {
      stats.addBatch(batch);
      if (!timerStarted) {
        timerStarted = true;
        Timer(
          Duration(
            microseconds: frameWarmupMicros + frameWindowMicros + 2000000,
          ),
          () {
            binding.removeTimingsCallback(record);
            debugPrint(
              'FrameTiming (durations in microseconds): '
              'ui=${stats.summary(stats.uiMicros)} '
              'raster=${stats.summary(stats.rasterMicros)} '
              'overflow=${stats.overflow} framesOverEitherBudget=${stats.overBudgetFrames}',
            );
          },
        );
      }
    }

    binding.addTimingsCallback(record);
  }
  app.main();
}
