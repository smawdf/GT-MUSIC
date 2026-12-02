// 核对听书站搜索给出的 albumId 能不能直接被 albuminfo 整本取到。
// 用法: flutter test tools/bench/bench_tingshu_ids.dart
import 'dart:io';

import 'package:gt_listen/kuwo_catalog.dart';

Future<void> main() async {
  final client = HttpClient();
  final cat = KuwoCatalog(client);

  for (final kw in ['白眉大侠', '三国演义', '三侠剑']) {
    final hits = await cat.searchTingshu(kw, limit: 3);
    stdout.writeln('== 搜索「$kw」命中 ${hits.length}');
    for (final h in hits.take(3)) {
      final t0 = DateTime.now();
      var n = -1;
      var head = '';
      var tail = '';
      try {
        final audio = await cat.loadTingshuBook(h);
        n = audio.episodes.length;
        if (audio.episodes.isNotEmpty) {
          head = '${audio.episodes.first.name} / ${audio.episodes.first.rid}';
          tail = '${audio.episodes.last.name} / ${audio.episodes.last.rid}';
        }
      } catch (e) {
        head = 'ERR $e';
      }
      final ms = DateTime.now().difference(t0).inMilliseconds;
      stdout.writeln(
        '   id=${h.id} 「${h.title}」/ ${h.artist} 集数=${h.episodeCount} '
        '→ 取到 $n 集 ${ms}ms',
      );
      if (head.isNotEmpty) {
        stdout.writeln('     首: $head');
        stdout.writeln('     末: $tail');
      }
    }
  }
  client.close(force: true);
}
