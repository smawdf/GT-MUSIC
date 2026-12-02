// 打印若干专辑「第几行 → 印刷的集数 / 回目 / rid」，用来核对集数与内容是否错位。
// 用法: dart run tools/bench/bench_album_rows.dart
import 'dart:io';

import 'package:gt_listen/kuwo_catalog.dart';
import 'package:gt_listen/remote_catalog.dart';

Future<void> main() async {
  final client = HttpClient();
  final cat = KuwoCatalog(client);

  const targets = <String, String>{
    '101176': '白眉大侠',
    '104590': '三国演义',
    '22416501': '民间故事',
    '21981278': '奇闻秘术录',
  };

  for (final entry in targets.entries) {
    final album = entry.key;
    final book = RemoteBook(
      sourceId: RemoteBook.kuwo,
      id: album,
      title: entry.value,
      artist: '',
      author: '',
      categoryId: '',
      cover: '',
      desc: '',
      episodeCount: 0,
    );
    final t0 = DateTime.now();
    final audio = await cat.loadBook(book);
    final ms = DateTime.now().difference(t0).inMilliseconds;

    stdout.writeln('== $album  取到 ${audio.episodes.length} 集  ${ms}ms');
    final rows = [
      ...audio.episodes.take(4),
      ...audio.episodes.skip(
        audio.episodes.length > 6 ? audio.episodes.length - 2 : 4,
      ),
    ];
    for (final e in rows) {
      stdout.writeln('   #${e.index}  第${e.shownIndex}回  |${e.name}|  ${e.rid}');
    }
  }
  client.close(force: true);
}
