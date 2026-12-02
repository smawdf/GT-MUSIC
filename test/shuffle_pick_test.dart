import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/player.dart';

void main() {
  test('随机播放永远不选当前回目，且落在 1..total', () {
    final r = Random(7);
    for (var total = 2; total <= 20; total++) {
      for (var current = 1; current <= total; current++) {
        for (var i = 0; i < 50; i++) {
          final n = nextShuffleIndex(current, total, r);
          expect(n, isNot(current));
          expect(n, inInclusiveRange(1, total));
        }
      }
    }
  });

  test('同一随机种子给出同一序列（可复现）', () {
    final a = Random(42);
    final b = Random(42);
    for (var i = 0; i < 20; i++) {
      expect(nextShuffleIndex(3, 10, a), nextShuffleIndex(3, 10, b));
    }
  });

  test('只有一回时原地不动', () {
    expect(nextShuffleIndex(1, 1, Random(0)), 1);
    expect(nextShuffleIndex(0, 0, Random(0)), 0);
  });

  test('两回时只能选另一个', () {
    for (var seed = 0; seed < 10; seed++) {
      expect(nextShuffleIndex(1, 2, Random(seed)), 2);
      expect(nextShuffleIndex(2, 2, Random(seed)), 1);
    }
  });
}
