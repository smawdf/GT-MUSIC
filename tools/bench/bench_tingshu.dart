// 酷我听书端到端计时台（开发用，不进产品代码）。
//
// 验证「搜索 → 整本集表 → 直链」三跳走通，全程真网络。
//
//   /d/flutter_sdk/bin/flutter.bat test tools/bench/bench_tingshu.dart -r expanded
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/kuwo_catalog.dart';
import 'package:gt_listen/source.dart';

void main() {
  // 不初始化 TestWidgetsFlutterBinding：它会把 HttpClient 换成返回 400 的假货。
  test('bench: 酷我听书 搜索→集表→直链', () async {
    final catalog = KuwoCatalog(HttpClient());
    final router = SourceRouter();
    await router.init();

    for (final kw in ['单田芳', '白眉大侠', '相声']) {
      final sw = Stopwatch()..start();
      final hits = await catalog.searchTingshu(kw, limit: 6);
      // ignore: avoid_print
      print('SEARCH "$kw" ${sw.elapsedMilliseconds}ms → ${hits.length} 部');
      if (hits.isEmpty) continue;
      for (final h in hits.take(3)) {
        // ignore: avoid_print
        print('   ${h.title} · ${h.artist} · ${h.episodeCount} 集 · id=${h.id}');
      }

      final target = hits.first;
      final sw2 = Stopwatch()..start();
      final book = await catalog.loadTingshuBook(target);
      // ignore: avoid_print
      print(
        'LOAD "${target.title}" ${sw2.elapsedMilliseconds}ms → ${book.total} 集，'
        '首集「${book.episodes.first.name}」 rid=${book.episodes.first.rid}'
        ' 时长=${book.episodes.first.duration}s',
      );

      final sw3 = Stopwatch()..start();
      final r = await router.resolve(book.episodes.first.rid);
      // ignore: avoid_print
      print(
        'RESOLVE ${sw3.elapsedMilliseconds}ms · ${r.source} · '
        '${r.url.substring(0, r.url.length > 70 ? 70 : r.url.length)}…',
      );

      // 末集也抽一下，防止只有第一集能解析。
      final last = book.episodes.last;
      final sw4 = Stopwatch()..start();
      final r2 = await router.resolve(last.rid);
      // ignore: avoid_print
      print(
        'RESOLVE(末集 ${last.rid}) ${sw4.elapsedMilliseconds}ms · ${r2.source}',
      );
    }
    catalog.dispose();
    router.dispose();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
