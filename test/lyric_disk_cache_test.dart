import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';

void main() {
  setUp(() {
    LyricDiskCache.useDirectory(
      Directory('${Directory.systemTemp.path}/gt_lyrics_t_disk'),
    );
    LyricDiskCache.clearSync();
  });
  tearDown(() {
    LyricDiskCache.clearSync();
    LyricDiskCache.useDirectory(null);
  });

  test('歌词落盘再读回：行时间 / 译文 / 词级时间都能还原', () async {
    final words = <LyricWord>[
      const LyricWord(
        text: '逐',
        at: Duration(seconds: 1),
        dur: Duration(milliseconds: 500),
      ),
      const LyricWord(
        text: '字',
        at: Duration(milliseconds: 1500),
        dur: Duration(milliseconds: 500),
      ),
    ];
    final lrc = Lrc.fromLines(<LyricLine>[
      LyricLine(
        at: const Duration(seconds: 1),
        text: '逐字',
        translation: 'zhuzi',
        words: words,
        glyphs: LyricParser.glyphsOf(words),
      ),
      const LyricLine(at: Duration(seconds: 5), text: '第二句'),
    ]);

    await LyricDiskCache.write('逐字|某歌手|200|', LyricsFound(lrc, 'lunabeat'));
    final back = await LyricDiskCache.read('逐字|某歌手|200|');
    expect(back, isNotNull);
    expect(back!.source, 'lunabeat');
    expect(back.lrc.lines.length, 2);
    expect(back.lrc.lines.first.text, '逐字');
    expect(back.lrc.lines.first.translation, 'zhuzi');
    expect(back.lrc.lines.first.words.length, 2);
    expect(back.lrc.hasWords, isTrue);
    expect(back.lrc.lines.last.text, '第二句');
  });

  test('没写过的键返回 null；空词不落盘', () async {
    expect(await LyricDiskCache.read('没写过'), isNull);
    await LyricDiskCache.write('空', LyricsFound.none);
    expect(await LyricDiskCache.read('空'), isNull);
  });
}
