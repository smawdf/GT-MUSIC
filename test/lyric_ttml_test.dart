import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_ttml.dart';

/// 真实的 ttml-hub 文件长得跟这个一样：p 里一串 span，时间是十进制秒。
const String _sample = '''<?xml version="1.0" encoding="UTF-8"?>
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="Word" xml:lang="zh-Hans">
<head><metadata><ttm:agent type="person" xml:id="v1"/></metadata></head>
<body dur="3:36.400"><div begin="17.184" end="35.717">
<p begin="17.184" end="21.260" itunes:key="L1" ttm:agent="v1"><span begin="17.184" end="17.360">我</span><span begin="17.360" end="17.711">是</span><span begin="17.711" end="18.286">个</span> <span begin="18.286" end="18.482">漫</span><span begin="18.482" end="18.755">步</span><span begin="18.755" end="19.195">者</span></p>
<p begin="21.260" end="25.000"><span begin="21.260" end="22.000">像游</span><span begin="22.000" end="22.500">魂</span></p>
<p begin="17.184" end="21.260" ttm:role="x-translation"><span begin="17.184" end="21.260">I am a walker</span></p>
<p begin="30.000" end="31.000" ttm:role="x-bg"><span begin="30.000" end="31.000">和声</span></p>
<p begin="40.000" end="41.000"></p>
</div></body></tt>''';

void main() {
  group('LyricTtml 解析', () {
    test('行、字、时间都从 TTML 里取出来', () {
      final lrc = LyricTtml.parse(_sample);
      expect(lrc.lines.length, 2);
      expect(lrc.hasWords, isTrue);

      final first = lrc.lines.first;
      expect(first.at, const Duration(milliseconds: 17184));
      expect(first.text, '我是个漫步者');
      expect(first.words.length, 6);
      expect(first.words.first.at, const Duration(milliseconds: 17184));
      expect(first.words.first.dur, const Duration(milliseconds: 176));
      // 词 → 字：'像游' 两个字均分 740ms
      final second = lrc.lines[1];
      expect(second.text, '像游魂');
      expect(second.glyphs.length, 3);
      expect(second.glyphs[0].at, const Duration(milliseconds: 21260));
      expect(second.glyphs[1].at, const Duration(milliseconds: 21630));
    });

    test('译文挂到起点相同的正文行，背景和声与空段落都丢掉', () {
      final lrc = LyricTtml.parse(_sample);
      expect(lrc.lines.first.translation, 'I am a walker');
      expect(lrc.lines[1].translation, isNull);
      expect(
        lrc.lines.any((l) => l.text.contains('和声')),
        isFalse,
        reason: 'x-bg 是背景和声，画在同一行会两层字叠在一起',
      );
    });

    test('时间写法：秒 / 分:秒 / 时:分:秒 / 毫秒都认', () {
      const raw = '''<tt><body><div>
<p begin="0.500" end="1.000"><span begin="0.500" end="1.000">a</span></p>
<p begin="0:01.500" end="0:02.000"><span begin="0:01.500" end="0:02.000">b</span></p>
<p begin="00:00:02.500" end="00:00:03.000"><span begin="00:00:02.500" end="00:00:03.000">c</span></p>
<p begin="3500ms" end="4000ms"><span begin="3500ms" end="4000ms">d</span></p>
</div></body></tt>''';
      final lrc = LyricTtml.parse(raw);
      expect(lrc.lines.map((l) => l.at.inMilliseconds).toList(), <int>[
        500,
        1500,
        2500,
        3500,
      ]);
    });

    test('实体解码与去标签', () {
      const raw = '''<tt><body><div>
<p begin="1" end="2"><span begin="1" end="2">A &amp; B</span><span begin="2" end="3"> &#65;</span></p>
</div></body></tt>''';
      final lrc = LyricTtml.parse(raw);
      expect(lrc.lines.first.words.map((w) => w.text).toList(), <String>[
        'A & B',
        'A',
      ]);
    });

    test('行级 TTML（没有 span）也能用，只是没有逐字', () {
      const raw = '''<tt><body><div>
<p begin="3" end="5">整行一句</p>
</div></body></tt>''';
      final lrc = LyricTtml.parse(raw);
      expect(lrc.lines.single.text, '整行一句');
      expect(lrc.hasWords, isFalse);
    });

    test('只给 begin 的词按字数补一个最短时长，不许全挤在同一刻', () {
      const raw = '''<tt><body><div>
<p begin="1" end="3"><span begin="1">一二三</span><span begin="2">四</span></p>
</div></body></tt>''';
      final lrc = LyricTtml.parse(raw);
      expect(lrc.hasWords, isTrue);
      expect(lrc.lines.first.words.first.dur, greaterThan(Duration.zero));
      expect(lrc.lines.first.words[1].at, const Duration(seconds: 2));
    });

    test('不是 TTML 就返回空，别把 HTML 错误页当歌词', () {
      expect(LyricTtml.looksLikeTtml('<html><body>404</body></html>'), isFalse);
      expect(LyricTtml.parse('<html><body>404</body></html>').isEmpty, isTrue);
      expect(LyricTtml.parse(null).isEmpty, isTrue);
      expect(LyricTtml.parse('').isEmpty, isTrue);
    });
  });
}
