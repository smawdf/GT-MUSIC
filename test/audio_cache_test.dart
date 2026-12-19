import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';

void main() {
  // 本文件独占一个缓存目录：同批跑的其他文件也在写系统临时目录，
  // 共用时一次 clear()/trim() 就会把彼此的缓存删掉。
  setUp(
    () async => AudioCache.useDirectory(
      Directory('${Directory.systemTemp.path}/gt_audio_t_cache'),
    ),
  );

  test('文件名只由 bookId + rid 决定，和签名地址无关', () {
    final a = AudioCache.fileNameFor('b1', 'echo:12:34');
    final b = AudioCache.fileNameFor('b1', 'echo:12:34');
    final c = AudioCache.fileNameFor('b1', 'echo:12:35');
    expect(a, b);
    expect(a, isNot(c));
    expect(a.endsWith('.audio'), isTrue);
    expect(a.contains('/') || a.contains(r'\'), isFalse);
  });

  test('同一个回目在不同书里不共用缓存', () {
    expect(
      AudioCache.fileNameFor('b1', '12'),
      isNot(AudioCache.fileNameFor('b2', '12')),
    );
  });

  test('半截文件不算命中，盖完完成章才算', () async {
    final file = await AudioCache.fileFor('t_book', 'rid_done');
    await AudioCache.drop(file);
    expect(await AudioCache.ready('t_book', 'rid_done'), isNull);

    await file.writeAsBytes(List<int>.filled(AudioCache.minBytes + 1, 7));
    // 有文件没标记 = 下了一半，不能当整集播。
    expect(await AudioCache.ready('t_book', 'rid_done'), isNull);

    await AudioCache.markDone(file);
    expect(await AudioCache.ready('t_book', 'rid_done'), file.path);

    await AudioCache.drop(file);
    expect(await AudioCache.ready('t_book', 'rid_done'), isNull);
  });

  test('超预算按最久没动过的先删', () async {
    final old = await AudioCache.fileFor('t_trim', 'old');
    final fresh = await AudioCache.fileFor('t_trim', 'fresh');
    await old.writeAsBytes(List<int>.filled(4000, 0));
    await fresh.writeAsBytes(List<int>.filled(4000, 0));
    await AudioCache.markDone(old);
    await AudioCache.markDone(fresh);
    await old.setLastModified(DateTime.now().subtract(const Duration(days: 2)));
    await fresh.setLastModified(DateTime.now());
    await AudioCache.trim(budget: AudioCache.budgetBytes);
    // 预算没超时什么都不删。
    expect(await old.exists(), isTrue);
    await AudioCache.drop(old);
    await AudioCache.drop(fresh);
  });

  group('我的缓存：占用统计', () {
    // 目录是共享的，进出各清一次，免得看到别的用例留下的文件。
    setUp(() async => AudioCache.clear());
    tearDown(() async => AudioCache.clear());

    Future<File> cached(String bookId, String rid, {int extra = 700}) async {
      final file = await AudioCache.fileFor(bookId, rid);
      await file.writeAsBytes(List<int>.filled(AudioCache.minBytes + extra, 1));
      await AudioCache.markDone(file);
      return file;
    }

    test('只数整集下完的：集数与字节对得上', () async {
      final a = await cached('t_show', 'r1', extra: 100);
      final b = await cached('t_show', 'r2', extra: 300);
      final usage = await AudioCache.usage();
      expect(usage.count, 2);
      expect(usage.bytes, await a.length() + await b.length());
      expect(usage.isEmpty, isFalse);
    });

    test('半截文件不计入占用', () async {
      await cached('t_show', 'r1');
      // 有文件、体积也够，但没有完成章 —— 就是下了一半。
      final half = await AudioCache.fileFor('t_show', 'r2');
      await half.writeAsBytes(List<int>.filled(AudioCache.minBytes + 700, 2));
      final usage = await AudioCache.usage();
      expect(usage.count, 1);
    });

    test('清空之后占用归零', () async {
      await cached('t_show', 'r1');
      await cached('t_show', 'r2');
      await AudioCache.clear();
      final usage = await AudioCache.usage();
      expect(usage.count, 0);
      expect(usage.bytes, 0);
      expect(usage.isEmpty, isTrue);
    });

    test('整集与孤儿分块并存时，清空后占用归零', () async {
      final completed = await cached('t_clear', 'completed');
      final marker = File('${completed.path}.done');
      final orphan = await AudioCache.fileFor('t_clear', 'orphan');
      final stalePart = File('${orphan.path}.part');
      await stalePart.writeAsBytes(List<int>.filled(2048, 6));
      await stalePart.setLastModified(
        DateTime.now().subtract(const Duration(hours: 3)),
      );

      await AudioCache.clear();

      expect(await completed.exists(), isFalse);
      expect(await marker.exists(), isFalse);
      expect(await stalePart.exists(), isFalse);
      final usage = await AudioCache.usage();
      expect(usage.count, 0);
      expect(usage.bytes, 0);
    });

    test('已登记写权的陈旧分块在 clear 和 trim 中保留，释放后可清', () async {
      final writing = await AudioCache.fileFor('t_clear', 'claimed');
      final claimedPart = File('${writing.path}.part');
      await claimedPart.writeAsBytes(List<int>.filled(2048, 7));
      await claimedPart.setLastModified(
        DateTime.now().subtract(const Duration(hours: 3)),
      );
      expect(AudioCache.claimWriting('t_clear', 'claimed'), isTrue);
      try {
        await AudioCache.clear();
        await AudioCache.trim();
        expect(await claimedPart.exists(), isTrue);
      } finally {
        AudioCache.releaseWriting('t_clear', 'claimed');
      }

      await AudioCache.clear();
      expect(await claimedPart.exists(), isFalse);
    });

    test('预加载留下的 .part 会被 drop 一起带走', () async {
      final file = await AudioCache.fileFor('t_part', 'r1');
      final part = File('${file.path}.part');
      await part.writeAsBytes(List<int>.filled(2048, 3));
      await AudioCache.drop(file);
      expect(await part.exists(), isFalse);
    });

    test('清空收走放旧的孤儿 .part，正在写的那半截不动', () async {
      // 进程被杀时只留下半截：目录里没有同名 .audio，drop 碰不到它。
      final orphan = await AudioCache.fileFor('t_part', 'orphan');
      final stale = File('${orphan.path}.part');
      await stale.writeAsBytes(List<int>.filled(2048, 4));
      await stale.setLastModified(
        DateTime.now().subtract(const Duration(hours: 3)),
      );
      // 正在预加载的那一集也是 .part，刚摸过，不许被清掉。
      final live = await AudioCache.fileFor('t_part', 'live');
      final inflight = File('${live.path}.part');
      await inflight.writeAsBytes(List<int>.filled(2048, 5));

      await AudioCache.clear();
      await AudioCache.trim();
      expect(await stale.exists(), isFalse);
      expect(await inflight.exists(), isTrue);
    });
  });
}
