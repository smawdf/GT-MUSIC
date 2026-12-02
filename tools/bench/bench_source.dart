// 音源解析计时台（开发用，不进 CI 的产品代码）。
//
// 用真实网络跑一遍 SourceRouter，把「冷解析 / 命中缓存 / 逐条链路 / 字节探测」
// 的耗时分别打出来 —— 改性能前后各跑一次，数字自己会说话。
//
//   /d/flutter_sdk/bin/flutter.bat test tools/bench/bench_source.dart -r expanded
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/kuwo.dart';
import 'package:gt_listen/mekui.dart';
import 'package:gt_listen/source.dart';

void main() {
  // 故意不初始化 TestWidgetsFlutterBinding：它会替换 HttpClient 让所有请求
  // 返回 400，计时台要的是真网络。SharedPreferences 只在 init()/落盘时用，
  // 落盘失败已被 SourceRouter 静默吞掉，这里直接跳过 init()。
  test('bench: 解析耗时', () async {
    // 标签 → 真实 rid（回声是 bookId:movieId，酷我是纯数字）。
    const samples = <String, String>{
      '三侠剑·第1回': '331:1',
      '岳飞传·第200回': '70731:200',
      '白眉大侠·第5回': '38545692',
      '相声·大保镖': '73944:1',
    };
    final router = SourceRouter();
    // init() 里的 SharedPreferences 在无 binding 时会抛（已内部吞掉），
    // 但它仍是把 ready 置位、让权重顺序生效的入口，所以照样调。
    await router.init();
    // 预热 DNS（真机上是应用启动时做的，这里手动触发以对比首条请求）。
    final warmSw = Stopwatch()..start();
    router.warmup();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    // ignore: avoid_print
    print('WARMUP ${warmSw.elapsedMilliseconds}ms');

    for (final e in samples.entries) {
      final rid = e.value;
      final sw = Stopwatch()..start();
      final r = await router.resolve(rid, forceRefresh: true);
      sw.stop();
      // ignore: avoid_print
      print(
        'COLD  ${e.key} ($rid) → ${r.source.label} '
        '${sw.elapsedMilliseconds}ms',
      );

      router.markAudioLoaded(r.source.id, r.url, rid, r.ms);
      final sw2 = Stopwatch()..start();
      await router.resolve(rid);
      sw2.stop();
      // ignore: avoid_print
      print('WARM  ${e.key} → ${sw2.elapsedMilliseconds}ms');
    }

    // 预取 → 点播 的组合：真机上切下一集走的就是这条路径。
    final preSw = Stopwatch()..start();
    router.prefetch('70731:199');
    while (!router.hasCached('70731:199') &&
        preSw.elapsedMilliseconds < 15000) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    // ignore: avoid_print
    print('PREFETCH 70731:199 完成于 ${preSw.elapsedMilliseconds}ms');
    final hitSw = Stopwatch()..start();
    await router.resolve('70731:199');
    hitSw.stop();
    // ignore: avoid_print
    print('PREFETCH-HIT 切集耗时 ${hitSw.elapsedMilliseconds}ms');

    // 逐条链路单独计时：看清时间花在哪条链路上。
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    final mekui = MekuiEndpoints(client);
    final kuwo = KuwoEndpoints(client);
    Future<void> time(String label, Future<String> Function() f) async {
      final sw = Stopwatch()..start();
      try {
        await f();
        sw.stop();
        // ignore: avoid_print
        print('CHAIN $label ok ${sw.elapsedMilliseconds}ms');
      } catch (err) {
        sw.stop();
        // ignore: avoid_print
        print('CHAIN $label fail ${sw.elapsedMilliseconds}ms: $err');
      }
    }

    await time('mekui', () => mekui.resolve('331:1'));
    await time('kuwo.car', () => kuwo.carSign('38545692'));
    await time('kuwo.anti.mp3', () => kuwo.anti('38545692', 'mp3'));

    // 直链字节探测本身的成本（每条候选都要付一次）。
    final resolved = await router.resolve('331:1', forceRefresh: true);
    final sw3 = Stopwatch()..start();
    final bytes = await router.probeBytes(resolved.url);
    sw3.stop();
    // ignore: avoid_print
    print('PROBE ${sw3.elapsedMilliseconds}ms → ${bytes ?? '未知'}B');

    router.dispose();
    client.close(force: true);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
