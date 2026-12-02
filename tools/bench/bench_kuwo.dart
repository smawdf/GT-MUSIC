// 酷我源端到端计时台（开发用，不进产品代码）。
//
// 验证三件事走通：搜索 → 集表 → 直链。全程真网络。
//
//   /d/flutter_sdk/bin/flutter.bat test tools/bench/bench_kuwo.dart -r expanded
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/kuwo_catalog.dart';
import 'package:gt_listen/source.dart';

void main() {
  // 不初始化 TestWidgetsFlutterBinding：它会把 HttpClient 换成返回 400 的假货。
  test('bench: 酷我搜索→集表→直链', () async {
    final catalog = KuwoCatalog(HttpClient());
    for (final kw in ['单田芳', '郭德纲 相声', '三国演义']) {
      final sw = Stopwatch()..start();
      final hits = await catalog.search(kw, limit: 6);
      // ignore: avoid_print
      print('SEARCH "$kw" ${sw.elapsedMilliseconds}ms → ${hits.length} 部');
      for (final h in hits.take(3)) {
        // ignore: avoid_print
        print('   ${h.title} · ${h.artist} · ${h.episodeCount} 集 · id=${h.id}');
      }
      if (hits.isEmpty) continue;

      final target = hits.first;
      final sw2 = Stopwatch()..start();
      try {
        final book = await catalog.loadBook(target);
        // ignore: avoid_print
        print(
          'LOAD "${target.title}" ${sw2.elapsedMilliseconds}ms → '
          '${book.total} 集，首集 rid=${book.episodes.first.rid}'
          '「${book.episodes.first.name}」',
        );
        final router = SourceRouter();
        await router.init();
        final sw3 = Stopwatch()..start();
        final r = await router.resolve(book.episodes.first.rid);
        // ignore: avoid_print
        print(
          'RESOLVE ${sw3.elapsedMilliseconds}ms · ${r.source} · '
          '${r.url.substring(0, r.url.length > 60 ? 60 : r.url.length)}…',
        );
      } catch (e) {
        // ignore: avoid_print
        print('LOAD/RESOLVE 失败：$e');
      }
    }
    catalog.dispose();
  }, timeout: const Timeout(Duration(minutes: 3)));
}
