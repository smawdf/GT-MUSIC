import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/lyric_ttml.dart';
import 'package:gt_listen/music_lyrics.dart';

/// TTML 的**对唱声部**与**背景和声**。
///
/// 这两样以前都被丢掉：`ttm:role="x-bg"` 直接 continue，`ttm:agent` 根本不读。
/// 结果是 Apple Music 的对唱歌在歌词页上只剩「左右不分的一屏字」，和声整段消失。
/// 这里把两条解析路径钉死，同时守住既有的译文 / 容错行为不回归。
void main() {
  /// 对唱：v1 先唱、v2 接上、最后 v1 收尾。
  const duet = '''<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
<head><metadata><ttm:agent type="person" xml:id="v1"/><ttm:agent type="other" xml:id="v2"/></metadata></head>
<body><div>
<p begin="1.000" end="3.000" ttm:agent="v1"><span begin="1.000" end="2.000">我先</span><span begin="2.000" end="3.000">唱</span></p>
<p begin="3.000" end="5.000" ttm:agent="v2"><span begin="3.000" end="4.000">你接</span><span begin="4.000" end="5.000">上</span></p>
<p begin="5.000" end="7.000" ttm:agent="v1"><span begin="5.000" end="7.000">合唱</span></p>
</div></body></tt>''';

  /// 单声部（全 v1）。
  const single = '''<tt><body><div>
<p begin="1.000" end="3.000" ttm:agent="v1"><span begin="1.000" end="3.000">一个人</span></p>
<p begin="3.000" end="5.000" ttm:agent="v1"><span begin="3.000" end="5.000">唱到底</span></p>
</div></body></tt>''';

  /// 内嵌写法：主行里带一个 x-bg 块（块里还有自己的字级时间）。
  const inlineBg = '''<tt><body><div>
<p begin="10.000" end="14.000" ttm:agent="v1"><span begin="10.000" end="12.000">主唱一句</span><span ttm:role="x-bg"><span begin="10.500" end="11.000">和声</span><span begin="11.000" end="12.000">来了</span></span></p>
<p begin="14.000" end="16.000" ttm:agent="v1"><span begin="14.000" end="16.000">下一句</span></p>
</div></body></tt>''';

  /// 独立段落写法 + 译文 + 一段配不上任何主行的孤立和声。
  const looseBg = '''<tt><body><div>
<p begin="10.000" end="14.000" ttm:agent="v1"><span begin="10.000" end="14.000">主唱</span></p>
<p begin="20.000" end="24.000" ttm:agent="v2"><span begin="20.000" end="24.000">对唱</span></p>
<p begin="11.000" end="13.000" ttm:role="x-bg"><span begin="11.000" end="12.000">和声</span><span begin="12.000" end="13.000">垫底</span></p>
<p begin="10.000" end="14.000" ttm:role="x-translation"><span begin="10.000" end="14.000">main vocal</span></p>
<p begin="40.000" end="42.000" ttm:role="x-bg"><span begin="40.000" end="42.000">孤立和声</span></p>
</div></body></tt>''';

  group('ttm:agent 对唱声部', () {
    test('v1 / v2 都读进 agent，hasDuet 与主次声部判定正确', () {
      final lrc = LyricTtml.parse(duet);
      expect(lrc.lines.length, 3);
      expect(lrc.lines.map((l) => l.agent).toList(), <String>[
        'v1',
        'v2',
        'v1',
      ]);
      expect(lrc.hasDuet, isTrue);
      expect(lrc.primaryAgent, 'v1');
      expect(lrc.isSecondaryVocal(lrc.lines[0]), isFalse, reason: '第一句是主声部');
      expect(lrc.isSecondaryVocal(lrc.lines[1]), isTrue, reason: 'v2 是接唱的那一半');
      expect(lrc.isSecondaryVocal(lrc.lines[2]), isFalse, reason: '回到主声部');
      // 逐字没被声部解析弄丢
      expect(lrc.hasWords, isTrue);
      expect(lrc.lines[1].text, '你接上');
    });

    test('单声部：全 v1 或干脆没有 agent 都不算对唱', () {
      final one = LyricTtml.parse(single);
      expect(one.lines.every((l) => l.agent == 'v1'), isTrue);
      expect(one.hasDuet, isFalse);
      expect(one.primaryAgent, 'v1');
      expect(one.lines.any(one.isSecondaryVocal), isFalse);

      const noAgent = '''<tt><body><div>
<p begin="1.000" end="3.000"><span begin="1.000" end="3.000">没有声部</span></p>
<p begin="3.000" end="5.000"><span begin="3.000" end="5.000">还是同一人</span></p>
</div></body></tt>''';
      final plain = LyricTtml.parse(noAgent);
      expect(plain.lines.every((l) => l.agent == null), isTrue);
      expect(plain.hasDuet, isFalse);
      expect(plain.primaryAgent, isNull);
      expect(plain.isSecondaryVocal(plain.lines.first), isFalse);
    });
  });

  group('背景和声', () {
    test('内嵌 x-bg：挂到本行 bgLines，主行正文不含和声文字', () {
      final lrc = LyricTtml.parse(inlineBg);
      final first = lrc.lines.first;
      expect(first.text, '主唱一句', reason: '和声不能混进主行正文');
      expect(first.bgLines.length, 1);
      final bg = first.bgLines.single;
      expect(bg.text, '和声来了');
      expect(bg.at, const Duration(milliseconds: 10500));
      expect(bg.words.length, 2);
      expect(bg.words.first.at, const Duration(milliseconds: 10500));
      expect(bg.words.last.at, const Duration(milliseconds: 11000));
      // 逐字时间跟着和声自己的词块走（4 个字 = 2 个词摊开）
      expect(bg.glyphs.length, 4);
      expect(bg.glyphs.first.at, const Duration(milliseconds: 10500));
      expect(bg.glyphs.last.end, const Duration(milliseconds: 12000));
      // 同一文件里的下一行不该被顺手挂上
      expect(lrc.lines[1].bgLines, isEmpty);
    });

    test('和声自带的外层括号剥掉，只留一层由界面补', () {
      const raw = '''<tt><body><div>
<p begin="1.000" end="4.000"><span begin="1.000" end="4.000">主唱</span><span ttm:role="x-bg"><span begin="1.500" end="3.000">（和声）</span></span></p>
</div></body></tt>''';
      final bg = LyricTtml.parse(raw).lines.single.bgLines.single;
      expect(bg.text, '和声');
    });

    test('独立 x-bg 段落挂到演唱时间窗内的主行，且不影响译文配对', () {
      final lrc = LyricTtml.parse(looseBg);
      expect(lrc.lines.length, 2, reason: '和声段落不能自己变成一行歌词');
      expect(lrc.lines.first.translation, 'main vocal', reason: '译文配对保持原样');
      expect(lrc.lines.first.bgLines.length, 1);
      expect(lrc.lines.first.bgLines.single.text, '和声垫底');
      expect(
        lrc.lines.first.bgLines.single.at,
        const Duration(milliseconds: 11000),
      );
      expect(lrc.lines[1].bgLines, isEmpty);
      // 40s 那段和声离哪一行都太远：忽略，不能错位挂到别人身上
      expect(lrc.lines.any((l) => l.text.contains('孤立和声')), isFalse);
      expect(
        lrc.lines.any((l) => l.bgLines.any((b) => b.text.contains('孤立和声'))),
        isFalse,
      );
      // 对唱声部与和声可以同时成立
      expect(lrc.hasDuet, isTrue);
      expect(lrc.isSecondaryVocal(lrc.lines[1]), isTrue);
    });

    test('和声段落起点略早于主行（容差内）也能挂上', () {
      const raw = '''<tt><body><div>
<p begin="10.000" end="14.000"><span begin="10.000" end="14.000">主唱</span></p>
<p begin="9.400" end="10.000" ttm:role="x-bg"><span begin="9.400" end="10.000">抢先和声</span></p>
</div></body></tt>''';
      final lrc = LyricTtml.parse(raw);
      expect(lrc.lines.single.bgLines.single.text, '抢先和声');
    });
  });

  test('既有容错不回归：不是 TTML 一律空表', () {
    expect(LyricTtml.looksLikeTtml('<html><body>404</body></html>'), isFalse);
    expect(LyricTtml.parse('<html><body>404</body></html>').isEmpty, isTrue);
    expect(LyricTtml.parse(null).isEmpty, isTrue);
    expect(LyricTtml.parse('').isEmpty, isTrue);
    // 只有和声、没有主行：整份文件没有可唱的时间轴
    const onlyBg = '''<tt><body><div>
<p begin="1.000" end="2.000" ttm:role="x-bg"><span begin="1.000" end="2.000">只有和声</span></p>
</div></body></tt>''';
    expect(LyricTtml.parse(onlyBg).isEmpty, isTrue);
  });

  test('Lrc 的声部判定是纯计算：空表不算对唱', () {
    expect(Lrc.empty.hasDuet, isFalse);
    expect(Lrc.empty.primaryAgent, isNull);
    const line = LyricLine(at: Duration.zero, text: '词');
    expect(Lrc.empty.isSecondaryVocal(line), isFalse);
  });

  group('磁盘缓存兼容', () {
    late Directory dir;
    setUp(() {
      dir = Directory('${Directory.systemTemp.path}/gt_lyrics_t_duet_bg');
      LyricDiskCache.useDirectory(dir);
      LyricDiskCache.clearSync();
    });
    tearDown(() {
      LyricDiskCache.clearSync();
      LyricDiskCache.useDirectory(null);
    });

    const mixed = '''<tt><body><div>
<p begin="1.000" end="5.000" ttm:agent="v1"><span begin="1.000" end="3.000">主唱</span><span ttm:role="x-bg"><span begin="1.500" end="2.000">和声</span><span begin="2.000" end="2.500">来了</span></span></p>
<p begin="5.000" end="9.000" ttm:agent="v2"><span begin="5.000" end="9.000">对唱</span></p>
</div></body></tt>''';

    test('声部与和声落盘再读回不丢字段', () async {
      final lrc = LyricTtml.parse(mixed);
      await LyricDiskCache.write('对唱|某歌手|200|', LyricsFound(lrc, 'lunabeat'));
      final back = await LyricDiskCache.read('对唱|某歌手|200|');
      expect(back, isNotNull);
      final lines = back!.lrc.lines;
      expect(lines.map((l) => l.agent).toList(), <String>['v1', 'v2']);
      expect(back.lrc.hasDuet, isTrue);
      expect(lines.first.bgLines.length, 1);
      final bg = lines.first.bgLines.single;
      expect(bg.text, '和声来了');
      expect(bg.at, const Duration(milliseconds: 1500));
      expect(bg.glyphs.length, 4, reason: '字级时间按词还原，不用另存一份');
    });

    test('没有 ag / bg 字段的老缓存照常读，不会整首报废', () async {
      await dir.create(recursive: true);
      final key = '老缓存|某歌手|200|';
      final file = File('${dir.path}/${md5.convert(utf8.encode(key))}.json');
      await file.writeAsString(
        jsonEncode(<String, Object?>{
          'source': 'kugou',
          'lines': <Object?>[
            <String, Object?>{
              'at': 1000,
              't': '早先存下的词',
              'tr': 'old line',
              'w': <Object?>[
                <Object?>['早先', 1000, 800],
              ],
            },
            <String, Object?>{'at': 4000, 't': '第二句'},
          ],
        }),
      );
      final back = await LyricDiskCache.read(key);
      expect(back, isNotNull);
      expect(back!.lrc.lines.length, 2);
      expect(back.lrc.lines.first.text, '早先存下的词');
      expect(back.lrc.lines.first.translation, 'old line');
      expect(back.lrc.lines.first.hasWords, isTrue);
      expect(back.lrc.lines.first.agent, isNull);
      expect(back.lrc.lines.first.bgLines, isEmpty);
      expect(back.lrc.hasDuet, isFalse);
    });
  });
}
