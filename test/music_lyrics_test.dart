import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_lyrics.dart';

/// LRC 解析：时间戳写法、偏移标签、逐字标记、译文配对。
///
/// 这些规则错一处，表现都是「歌词慢半句 / 快了半句」—— 真机上很难看出是哪
/// 一步错了，所以整条时间轴必须在这里钉死。
void main() {
  group('时间戳', () {
    test('一行一个时间戳，小数两位', () {
      final lrc = LyricParser.parse('[00:12.34] 第一句\n[01:05.50] 第二句');
      expect(lrc.lines.length, 2);
      expect(lrc.lines[0].at, const Duration(milliseconds: 12340));
      expect(lrc.lines[1].at, const Duration(milliseconds: 65500));
      expect(lrc.lines[0].text, '第一句');
    });

    test('小数一位、三位、没有小数都能读', () {
      final lrc = LyricParser.parse('[00:01.5]a\n[00:02.456]b\n[00:03]c');
      expect(lrc.lines.map((l) => l.at.inMilliseconds).toList(), [
        1500,
        2456,
        3000,
      ]);
    });

    test('一行多个时间戳（副歌复用）展开成多行', () {
      final lrc = LyricParser.parse('[00:10.00][01:10.00]同一句');
      expect(lrc.lines.length, 2);
      expect(lrc.lines.map((l) => l.text).toSet(), {'同一句'});
      expect(lrc.lines[1].at, const Duration(milliseconds: 70000));
    });

    test('同一时刻重复同一句只留一次', () {
      final lrc = LyricParser.parse('[00:10.00]同一句\n[00:10.00]同一句');
      expect(lrc.lines.length, 1);
    });

    test('offset 标签整体平移，负数提前', () {
      final lrc = LyricParser.parse('[offset:-500]\n[00:10.00]句子');
      expect(lrc.lines.single.at, const Duration(milliseconds: 9500));
    });

    test('负到零以下不出现负时间', () {
      final lrc = LyricParser.parse('[offset:-9000]\n[00:01.00]句子');
      expect(lrc.lines.single.at, Duration.zero);
    });

    test('分钟可以三位数（长音频）', () {
      final lrc = LyricParser.parse('[100:00.00]第一小时四十分');
      expect(lrc.lines.single.at, const Duration(minutes: 100));
    });
  });

  group('文本清洗', () {
    test('元信息标签不算歌词', () {
      final lrc = LyricParser.parse('[ti:漠河舞厅]\n[ar:柳爽]\n[00:01.00]词');
      expect(lrc.lines.length, 1);
      expect(lrc.lines.single.text, '词');
    });

    test('逐字内联标记被剔掉', () {
      final lrc = LyricParser.parse('[00:01.00]<00:01.00>你<00:01.32>好');
      expect(lrc.lines.single.text, '你好');
      final qrc = LyricParser.parse('[00:01.00]<0,300>你<300,200>好');
      expect(qrc.lines.single.text, '你好');
    });

    test('空文本行丢掉', () {
      final lrc = LyricParser.parse('[00:01.00]\n[00:02.00]   \n[00:03.00]有字');
      expect(lrc.lines.length, 1);
      expect(lrc.lines.single.text, '有字');
    });

    test('null 与空白串都回空表', () {
      expect(LyricParser.parse(null).isEmpty, isTrue);
      expect(LyricParser.parse('   ').isEmpty, isTrue);
      expect(LyricParser.parse('没有时间戳的普通文字').isEmpty, isTrue);
    });
  });

  group('酷狗 KRC / 翻译合并', () {
    test('parseKrc 解析逐字并对齐行首', () {
      final lrc = LyricParser.parseKrc('[1000,2000]<0,500,0>你<500,400,0>好');
      expect(lrc.lines.single.at, const Duration(milliseconds: 1000));
      expect(lrc.lines.single.text, '你好');
      expect(lrc.lines.single.hasWords, isTrue);
    });

    test('attachTranslations 把译文贴到逐字行', () {
      final base = LyricParser.parseKrc('[1000,2000]<0,500,0>Hello');
      final trans = LyricParser.parse(
        '[00:01.00]Hello',
        translation: '[00:01.00]你好',
      );
      final merged = LyricParser.attachTranslations(base, trans);
      expect(merged.lines.single.translation, '你好');
      expect(merged.lines.single.hasWords, isTrue);
    });
  });

  group('译文配对', () {
    test('毫秒差 30 以内挂上', () {
      final lrc = LyricParser.parse(
        '[00:10.00]third line',
        translation: '[00:10.03]第三句',
      );
      expect(lrc.lines.single.translation, '第三句');
    });

    test('差得太远就不挂，也不往下串行', () {
      final lrc = LyricParser.parse(
        '[00:10.00]third line',
        translation: '[00:14.00]第三句',
      );
      expect(lrc.lines.single.translation, isNull);
    });

    test('译文与正文相同的行不重复显示', () {
      final lrc = LyricParser.parse(
        '[00:10.00]same line',
        translation: '[00:10.00]same line',
      );
      expect(lrc.lines.single.translation, isNull);
    });

    test('中文原句不摆第二行（即使给了译文）', () {
      final lrc = LyricParser.parse(
        '[00:10.00]第三句',
        translation: '[00:10.00]third line',
      );
      expect(lrc.lines.single.translation, isNull);
    });
  });

  group('定位', () {
    final lrc = LyricParser.parse('[00:05.00]a\n[00:10.00]b\n[00:15.00]c');

    test('第一句之前返回 -1', () {
      expect(lrc.indexAt(const Duration(seconds: 4)), -1);
    });

    test('正好落在时间戳上算这一句', () {
      expect(lrc.indexAt(const Duration(seconds: 5)), 0);
      expect(lrc.indexAt(const Duration(seconds: 10)), 1);
      expect(lrc.indexAt(const Duration(seconds: 100)), 2);
    });

    test('中间落在上一句', () {
      expect(lrc.indexAt(const Duration(milliseconds: 9999)), 0);
    });

    test('空表永远是 -1', () {
      expect(Lrc.empty.indexAt(const Duration(seconds: 1)), -1);
    });

    test('span 是到下一句的距离，最后一句为 0', () {
      expect(lrc.spanAt(0), const Duration(seconds: 5));
      expect(lrc.spanAt(2), Duration.zero);
      expect(lrc.spanAt(-1), Duration.zero);
    });
  });

  group('逐字 yrc', () {
    const raw = '[1000,2000](1000,500,0)你(1500,500,0)好(2000,1000,0)世界';

    test('词时间是绝对毫秒，文本取标记之后', () {
      final lrc = LyricParser.parseYrc(raw);
      expect(lrc.lines.length, 1);
      final line = lrc.lines.single;
      expect(line.at, const Duration(seconds: 1));
      expect(line.text, '你好世界');
      expect(line.words.map((w) => w.text).toList(), ['你', '好', '世界']);
      expect(line.words[2].at, const Duration(seconds: 2));
      expect(line.words[2].dur, const Duration(seconds: 1));
      expect(line.hasWords, isTrue);
      expect(lrc.hasWords, isTrue);
    });

    test('词时长按字数均分到字，字与字首尾相接不重叠', () {
      final glyphs = LyricParser.parseYrc(raw).lines.single.glyphs;
      expect(glyphs.map((g) => g.ch).join(), '你好世界');
      expect(glyphs[2].at, const Duration(seconds: 2));
      expect(glyphs[3].at, const Duration(milliseconds: 2500));
      expect(glyphs[3].end, const Duration(seconds: 3));
      for (var i = 1; i < glyphs.length; i++) {
        expect(glyphs[i].at, glyphs[i - 1].end);
      }
    });

    test('litAt 连续渐亮，两端夹在 0 与 1', () {
      final g = LyricParser.parseYrc(raw).lines.single.glyphs[3];
      expect(g.litAt(const Duration(seconds: 1)), 0);
      expect(g.litAt(const Duration(milliseconds: 2500)), 0);
      expect(g.litAt(const Duration(milliseconds: 2750)), closeTo(0.5, 0.001));
      expect(g.litAt(const Duration(seconds: 5)), 1);
    });

    test('英文词尾的空格属于这个词，不被吞掉', () {
      final line = LyricParser.parseYrc('[0,1000](0,500,0)Look (500,500,0)at')
          .lines
          .single;
      expect(line.text, 'Look at');
    });

    test('空词块不生成幽灵行', () {
      final lrc = LyricParser.parseYrc(
        '[0,1000](0,1000,0)\n[2000,500](2000,500,0)有词',
      );
      expect(lrc.lines.length, 1);
      expect(lrc.lines.single.text, '有词');
    });

    test('译文按行起点就近配对，差太多就不配', () {
      final near = LyricParser.parseYrc(
        '[1000,2000](1000,2000,0)hello',
        translation: '[00:01.00]你好\n[00:20.00]无关',
      );
      expect(near.lines.single.translation, '你好');
      final far = LyricParser.parseYrc(
        '[1000,2000](1000,2000,0)hello',
        translation: '[00:20.00]无关',
      );
      expect(far.lines.single.translation, isNull);
    });

    test('offset 同时平移行与词', () {
      final lrc = LyricParser.parseYrc(
        '[1000,2000](1000,2000,0)hello',
        offsetMs: 500,
      );
      expect(lrc.lines.single.at, const Duration(milliseconds: 1500));
      expect(
        lrc.lines.single.words.single.at,
        const Duration(milliseconds: 1500),
      );
    });

    test('同一行起点重复只留一条（副歌复用）', () {
      final lrc = LyricParser.parseYrc(
        '[0,1000](0,1000,0)a\n[0,1000](0,1000,0)b',
      );
      expect(lrc.lines.length, 1);
    });

    test('整行 LRC 没有逐字数据，hasWords 为假、endAt 等于起点', () {
      final lrc = LyricParser.parse('[00:01.00]整行');
      expect(lrc.lines.single.hasWords, isFalse);
      expect(lrc.hasWords, isFalse);
      expect(lrc.lines.single.endAt, const Duration(seconds: 1));
    });
  });

  test('纯音乐占位句归一成空表，正常歌词原样保留', () {
    expect(
      LyricParser.normalize(LyricParser.parse('[00:00.00]纯音乐，请欣赏')).isEmpty,
      isTrue,
    );
    expect(
      LyricParser.normalize(LyricParser.parse('[00:01.00]有词')).lines.length,
      1,
    );
  });

  group('制作名单不是歌词', () {
    test('作词 / 作曲 / 编曲 这些行不进时间轴', () {
      final lrc = LyricParser.parse(
        '[00:00.00] 作词 : 张三\n'
        '[00:01.00] 作曲 : 李四\n'
        '[00:02.00] 编曲：王五\n'
        '[00:03.00] Produced by Someone\n'
        '[00:04.00] 词: G-DRAGON/TEDDY/TAEYANG/Alexander Tidebrink/Dan Dare\n'
        '[00:12.00] 第一句唱的\n'
        '[00:20.00] 第二句',
      );
      expect(lrc.lines.map((l) => l.text).toList(), ['第一句唱的', '第二句']);
      // 名单挂在 0s，歌手还没开口。留在时间轴上它就成了「当前行」—— 一开歌词页
      // 扫光就在走、列表停在名单那行（YG 2026-11-23：「没唱就动」「对不上」）。
      expect(lrc.indexAt(const Duration(seconds: 5)), -1);
      expect(lrc.indexAt(const Duration(seconds: 13)), 0);
    });

    test('歌词里提到这些词不误杀', () {
      final lrc = LyricParser.parse(
        '[00:05.00] 你说作词的人很傻\n'
        '[00:09.00] 作曲的话谁不会',
      );
      expect(lrc.lines.map((l) => l.text).toList(), ['你说作词的人很傻', '作曲的话谁不会']);
    });

    test('逐字（yrc）路径同样过滤名单', () {
      final lrc = LyricParser.parseYrc(
        '[0,1000](0,500,0)作词(500,500,0) : 张三\n'
        '[12000,1000](12000,500,0)第一(12500,500,0)句',
      );
      expect(lrc.lines.map((l) => l.text).toList(), ['第一句']);
      expect(lrc.lines.single.at, const Duration(milliseconds: 12000));
    });

    test('逐字（krc）路径同样过滤名单', () {
      final lrc = LyricParser.parseKrc(
        '[0,1000]<0,500,0>作曲<500,500,0> : 某人\n'
        '[1000,2000]<0,500,0>你<500,400,0>好',
      );
      expect(lrc.lines.map((l) => l.text).toList(), ['你好']);
    });

    test('整首只有名单：当作没有歌词', () {
      final lrc = LyricParser.normalize(
        LyricParser.parse('[00:00.00] 作词 : 张三\n[00:01.00] 作曲 : 李四'),
      );
      expect(lrc.isEmpty, isTrue);
    });
  });

  group('KRC / YRC 内置 offset 与时间轴对齐校验', () {
    test('parseKrc 解析文本内置 [offset:-500] 并同时平移行与词', () {
      final lrc = LyricParser.parseKrc(
        '[id:\$00000000]\n'
        '[offset:-500]\n'
        '[2000,1500]<0,500,0>你<500,500,0>好',
      );
      expect(lrc.lines.single.at, const Duration(milliseconds: 1500));
      expect(
        lrc.lines.single.words.first.at,
        const Duration(milliseconds: 1500),
      );
      expect(
        lrc.lines.single.words.last.at,
        const Duration(milliseconds: 2000),
      );
    });

    test('parseYrc 解析文本内置 [offset:300] 并同时平移行与词', () {
      final lrc = LyricParser.parseYrc(
        '[offset:300]\n'
        '[1000,2000](1000,500,0)你(1500,500,0)好',
      );
      expect(lrc.lines.single.at, const Duration(milliseconds: 1300));
      expect(
        lrc.lines.single.words.last.at,
        const Duration(milliseconds: 1800),
      );
    });

    test('alignsInTime 放行同版时间轴、拦截前奏错位 3 秒的异版', () {
      final ref = LyricParser.parse(
        '[00:10.00]第一句\n[00:15.00]第二句\n[00:20.00]第三句\n[00:25.00]第四句',
      );
      final aligned = LyricParser.parseYrc(
        '[10150,2000](10150,500,0)第一句\n'
        '[15200,2000](15200,500,0)第二句\n'
        '[19900,2000](19900,500,0)第三句\n'
        '[25100,2000](25100,500,0)第四句',
      );
      final shifted = LyricParser.parseYrc(
        '[13000,2000](13000,500,0)第一句\n'
        '[18000,2000](18000,500,0)第二句\n'
        '[23000,2000](23000,500,0)第三句\n'
        '[28000,2000](28000,500,0)第四句',
      );
      expect(LyricParser.alignsInTime(aligned, ref), isTrue);
      expect(LyricParser.alignsInTime(shifted, ref), isFalse);
    });
  });
}
