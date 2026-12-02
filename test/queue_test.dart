import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/queue.dart';

QueueItem it(String b, int e) => QueueItem(b, e);

void main() {
  group('setList / setSingle', () {
    test('起点落在 startAt，越界夹回两端', () {
      final q = PlayQueue();
      q.setList([it('a', 1), it('b', 1), it('c', 1)], startAt: 1);
      expect(q.index, 1);
      expect(q.current, it('b', 1));
      q.setList([it('a', 1), it('b', 1)], startAt: 9);
      expect(q.index, 1);
      q.setList([it('a', 1), it('b', 1)], startAt: -3);
      expect(q.index, 0);
      q.setList([]);
      expect(q.isEmpty, isTrue);
      expect(q.current, isNull);
    });

    test('单曲也占一个队列位置，长度 1 但不是「多条」', () {
      final q = PlayQueue()..setSingle('a', 3);
      expect(q.length, 1);
      expect(q.current, it('a', 3));
      expect(q.hasMultiple, isFalse);
      expect(q.peekNext(), isNull, reason: '只有一条时下一首应交回播放器老逻辑');
    });
  });

  group('peekNext / peekPrev', () {
    test('顺序播放往下走，到末尾按 repeat 决定回不回头部', () {
      final q = PlayQueue()
        ..setList([it('a', 1), it('b', 1), it('c', 1)], repeat: RepeatMode.all);
      expect(q.peekNext(), it('b', 1));
      q.jumpTo(2);
      expect(q.peekNext(), it('a', 1), reason: '列表循环从尾巴绕回第一首');
      q.setRepeat(RepeatMode.off);
      expect(q.peekNext(), isNull, reason: '播完即停：返回 null 让播放器自己收手');
    });

    test('单曲循环只在自然播完时重播；手动按下一首仍换歌', () {
      final q = PlayQueue()
        ..setList([it('a', 1), it('b', 1)], repeat: RepeatMode.one);
      expect(q.peekNext(auto: true), it('a', 1));
      expect(q.peekNext(), it('b', 1));
    });

    test('上一首：中间往回收，开头按 repeat 决定绕不绕到尾巴', () {
      final q = PlayQueue()
        ..setList([it('a', 1), it('b', 1), it('c', 1)], startAt: 1);
      expect(q.peekPrev(), it('a', 1));
      q.jumpTo(0);
      expect(q.peekPrev(), it('c', 1));
      q.setRepeat(RepeatMode.off);
      expect(q.peekPrev(), isNull);
    });

    test('播过 3 秒以后手动上一首先重播当前曲目', () {
      final q = PlayQueue();
      expect(q.shouldRestartOnPrev(const Duration(seconds: 2)), isFalse);
      expect(q.shouldRestartOnPrev(const Duration(seconds: 4)), isTrue);
    });
  });

  group('随机播放', () {
    test('顺序表第一项永远是当前曲，随机从当前往下走', () {
      final q = PlayQueue()..seedRandom(math.Random(7));
      q.setList([it('a', 1), it('b', 1), it('c', 1), it('d', 1)], startAt: 2);
      expect(q.playOrder, [it('a', 1), it('b', 1), it('c', 1), it('d', 1)]);
      q.toggleShuffle();
      expect(q.shuffle, isTrue);
      final order = q.playOrder;
      expect(order.first, it('c', 1));
      expect(order.length, 4);
      expect(order.toSet(), {it('a', 1), it('b', 1), it('c', 1), it('d', 1)});
      var walked = <QueueItem>[q.current!];
      for (var i = 0; i < 3; i++) {
        final nx = q.peekNext()!;
        walked.add(nx);
        q.commitTo(nx);
      }
      expect(walked.toSet(), order.toSet());
      expect(q.peekNext(), order.first, reason: '走完一轮回到播放顺序的头部');
    });

    test('同一种子可复现（否则测试会随机红）', () {
      List<QueueItem> run() {
        final q = PlayQueue()..seedRandom(math.Random(42));
        q.setList([for (var i = 0; i < 6; i++) it('a', i + 1)], startAt: 0);
        q.setShuffle(true);
        return q.playOrder;
      }

      expect(run(), run());
    });
  });

  group('增删改与对齐', () {
    test('拖拽重排后指针仍跟着正在播的那首', () {
      final q = PlayQueue()
        ..setList([it('a', 1), it('b', 1), it('c', 1)], startAt: 0);
      q.move(0, 2);
      expect(q.items, [it('b', 1), it('c', 1), it('a', 1)]);
      expect(q.current, it('a', 1), reason: '被拖走的是正在播的，指针要跟着走而不是换歌');
      expect(q.index, 2);
    });

    test('删掉正在播的那首，指针留在原位指向下一首', () {
      final q = PlayQueue()
        ..setList([it('a', 1), it('b', 1), it('c', 1)], startAt: 1);
      q.removeAt(1);
      expect(q.items, [it('a', 1), it('c', 1)]);
      expect(q.current, it('c', 1));
    });

    test('越界索引不抛异常', () {
      final q = PlayQueue()..setList([it('a', 1)]);
      q.removeAt(5);
      q.move(3, 4);
      expect(q.length, 1);
    });

    test('清除待播只留正在放的那首', () {
      final q = PlayQueue()
        ..setList([it('a', 1), it('b', 1), it('c', 1)], startAt: 1);
      q.clearUpcoming();
      expect(q.items, [it('b', 1)]);
      expect(q.index, 0);
    });

    test('外部换曲：命中已排好的列表只挪指针，没命中退化成单曲', () {
      final q = PlayQueue()
        ..setList([it('a', 1), it('b', 1), it('c', 1)], startAt: 0);
      q.syncExternal('c', 1);
      expect(q.index, 2);
      expect(q.length, 3, reason: '顺序听完整张专辑全靠这条');
      q.syncExternal('z', 1);
      expect(q.items, [it('z', 1)], reason: '点了新歌却还停在旧队列是明确的错');
    });

    test('commitTo 只对齐指针，不会把队列重置', () {
      final q = PlayQueue()..setList([it('a', 1), it('b', 1)], startAt: 0);
      q.commitTo(it('b', 1));
      expect(q.index, 1);
      expect(q.length, 2);
      q.commitTo(it('x', 9));
      expect(q.items, [it('x', 9)]);
    });
  });

  group('重复模式与老界面同步', () {
    test('cycleRepeat 三档循环', () {
      final q = PlayQueue()..setRepeat(RepeatMode.off);
      expect(repeatModeLabel(q.repeat), '播完即停');
      q.cycleRepeat();
      expect(q.repeat, RepeatMode.all);
      expect(repeatModeLabel(q.repeat), '列表循环');
      q.cycleRepeat();
      expect(q.repeat, RepeatMode.one);
      expect(repeatModeLabel(q.repeat), '单曲循环');
      q.cycleRepeat();
      expect(q.repeat, RepeatMode.off);
    });

    test('听书页的字符串模式与队列双向一致', () {
      final q = PlayQueue();
      q.applyLegacyMode('one');
      expect(q.repeat, RepeatMode.one);
      expect(q.shuffle, isFalse);
      expect(q.legacyMode, 'one');
      q.applyLegacyMode('shuffle');
      expect(q.shuffle, isTrue);
      expect(q.legacyMode, 'shuffle');
      q.applyLegacyMode('all');
      expect(q.repeat, RepeatMode.all);
      expect(q.shuffle, isFalse);
      expect(q.legacyMode, 'all');
    });

    test('状态没变时不惊动监听者（界面别无谓重建）', () {
      final q = PlayQueue()..applyLegacyMode('one');
      var n = 0;
      q.addListener(() => n++);
      q.applyLegacyMode('one');
      q.setRepeat(RepeatMode.one);
      q.setShuffle(false);
      expect(n, 0);
    });
  });

  group('duplicate occurrences', () {
    test('each occurrence owns its identity even for repeated const input', () {
      const song = QueueItem('a', 1);
      final q = PlayQueue()..setList([song, song, it('b', 1)]);
      expect(identical(q.items[0], q.items[1]), isFalse);
      q.commitTo(q.items[1]);
      expect(q.index, 1);
      q.syncExternal('a', 1);
      expect(q.index, 1);
      expect(q.peekNext(), it('b', 1));
    });

    test('move and remove preserve the current duplicate occurrence', () {
      final q = PlayQueue()
        ..setList([it('a', 1), it('a', 1), it('b', 1)], startAt: 1);
      final current = q.current;
      q.move(0, 2);
      expect(identical(q.current, current), isTrue);
      expect(q.index, 0);
      q.removeAt(2);
      expect(identical(q.current, current), isTrue);
    });

    test('shuffle traverses both duplicate occurrences', () {
      final q = PlayQueue()..seedRandom(math.Random(2));
      q.setList(
        [it('a', 1), it('a', 1), it('b', 1)],
        shuffle: true,
        repeat: RepeatMode.off,
      );
      final seen = <QueueItem>[q.current!];
      while (q.peekNext() != null) {
        q.commitTo(q.peekNext()!);
        seen.add(q.current!);
      }
      expect(seen.length, 3);
      expect(identical(seen[0], seen[1]), isFalse);
    });
  });

  group('insertNext / append', () {
    test('插到当前项后面，当前项不动', () {
      final q = PlayQueue()
        ..setList([it('a', 1), it('b', 1), it('c', 1)], startAt: 1);
      q.insertNext(it('x', 1));
      expect(q.items.map((e) => e.bookId).toList(), ['a', 'b', 'x', 'c']);
      expect(q.current, it('b', 1));
    });

    test('空队列插入退化成单曲，不会留下「有下一首没当前」', () {
      final q = PlayQueue()..insertNext(it('x', 1));
      expect(q.length, 1);
      expect(q.current, it('x', 1));
    });

    test('接到队尾', () {
      final q = PlayQueue()..setList([it('a', 1), it('b', 1)]);
      q.append(it('z', 1));
      expect(q.items.last, it('z', 1));
    });

    test('随机模式下新插的那首在播放顺序里紧跟当前项', () {
      final q = PlayQueue()
        ..setList([it('a', 1), it('b', 1), it('c', 1)], shuffle: true)
        ..seedRandom(math.Random(1));
      final before = q.playOrder.first;
      q.insertNext(it('x', 1));
      expect(q.playOrder.first, before);
      expect(q.playOrder[1], it('x', 1));
    });
  });
}
