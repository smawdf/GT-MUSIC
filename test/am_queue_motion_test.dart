import 'package:flutter/animation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_motion.dart';

void main() {
  const header = Rect.fromLTWH(28, 40, 68, 68);

  test('queue artwork follows its header and fades at viewport edges', () {
    AmQueueArtworkTarget target(double offset) => amQueueArtworkTarget(
      header: header,
      scrollOffset: offset,
      viewportTop: 40,
      viewportBottom: 400,
    );
    expect(target(0).bounds, header);
    expect(target(0).opacity, 1);
    expect(target(-34).bounds.top, 6);
    expect(target(-34).opacity, 0.5);
    expect(target(-1000).opacity, 0);
    expect(target(326).opacity, 0.5);
    expect(target(1000).opacity, 0);
  });

  test('换歌封面呼吸 250ms，与源码交叉淡入同档', () {
    // AppleMusicArtworkMotion.kt：250ms（早先取 400 已经明显慢半拍）。
    expect(AmMotion.artworkSwap, const Duration(milliseconds: 250));
    expect(AmMotion.artworkSwapScaleFrom, 0.92);
  });

  test('进度条按下是欠阻尼 spring（0.6 / 200），会过冲后再贴住 1', () {
    expect(AmMotion.scrubDamping, 0.6);
    expect(AmMotion.scrubStiffness, 200);
    final s = AmMotion.scrubSimulation(0, 1);
    expect(s.x(0.05), lessThan(0.9), reason: '刚起步还没到');
    // ζ=0.6 的过冲：中途必须越过 1（源码按下时轨道会「弹」出来一点）。
    var peak = 0.0;
    for (var t = 0.0; t < 0.6; t += 0.005) {
      if (s.x(t) > peak) peak = s.x(t);
    }
    expect(peak, greaterThan(1.01));
    expect(s.x(1.0), closeTo(1, 0.02), reason: '收敛回 1');
    // 反向同样要能接管（松手）：从 1 回 0 带初速。
    final back = AmMotion.scrubSimulation(1, 0, velocity: -2);
    expect(back.x(1.0), closeTo(0, 0.02));
  });

  test('queue detail alpha stays bounded during interrupted transitions', () {
    expect(amQueueDetailAlpha(-1), 0);
    expect(amQueueDetailAlpha(1 / 6), 0);
    expect(amQueueDetailAlpha(1), 1);
    expect(amQueueDetailAlpha(2), 1);
    expect(amQueueDetailAlpha(0.5), closeTo(0.4, 0.00001));
  });
}
