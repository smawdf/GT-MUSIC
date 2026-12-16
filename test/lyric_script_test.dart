import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_script.dart';
import 'package:gt_listen/music_lyrics.dart';

/// 繁 → 简转换器：单字覆盖率、词组修正、快路径零分配、整首 LRC 的逐字/译文。
void main() {
  group('单字表', () {
    test('覆盖面够用：至少 2500 组常用繁简字', () {
      // 华语歌词里会冒出来的繁体字远不止「愛 / 夢 / 淚」这几个；表太小就会
      // 出现「一句里三个字是简体、两个字还是繁体」。2500 是最低线（OpenCC
      // TSCharacters 的 BMP 子集实测 2965 组）。
      expect(lyricScriptPairCount, greaterThanOrEqualTo(2500));
    });

    test('歌词高频繁体字逐个转换', () {
      const pairs = <String, String>{
        '憂': '忧', '鬱': '郁', '愛': '爱', '戀': '恋', '夢': '梦', '淚': '泪',
        '塵': '尘', '煙': '烟', '遠': '远', '離': '离', '別': '别', '還': '还',
        '這': '这', '個': '个', '為': '为', '從': '从', '來': '来', '時': '时',
        '間': '间', '聽': '听', '見': '见', '說': '说', '話': '话', '記': '记',
        '憶': '忆', '遺': '遗', '風': '风', '雲': '云', '歲': '岁', '裡': '里',
        '裏': '里', '後': '后', '發': '发', '髮': '发', '點': '点', '頭': '头',
        '邊': '边', '飛': '飞', '鳥': '鸟', '樹': '树', '葉': '叶', '開': '开',
        '關': '关', '門': '门', '燈': '灯', '熱': '热', '霧': '雾', '電': '电',
        '藍': '蓝', '綠': '绿', '紅': '红', '黃': '黄', '銀': '银', '鐵': '铁',
        '鋼': '钢', '聲': '声', '響': '响', '詞': '词', '調': '调', '節': '节',
        '轉': '转', '輪': '轮', '車': '车', '橋': '桥', '樓': '楼', '閣': '阁',
        '鄉': '乡', '國': '国', '園': '园', '牆': '墙', '磚': '砖', '畫': '画',
        '書': '书', '寫': '写', '讀': '读', '學': '学', '習': '习', '問': '问',
        '題': '题', '錯': '错', '對': '对', '實': '实', '虛': '虚', '滿': '满',
        '無': '无', '盡': '尽', '窮': '穷', '極': '极', '總': '总', '終': '终',
        '結': '结', '繼': '继', '續': '续', '進': '进', '東': '东', '萬': '万',
        '億': '亿', '兩': '两', '雙': '双', '隻': '只', '條': '条', '張': '张',
        '顆': '颗', '塊': '块', '場': '场', '種': '种', '類': '类', '樣': '样',
        '顏': '颜', '鏡': '镜', '覺': '觉', '睜': '睁', '閉': '闭', '臉': '脸',
        '龐': '庞', '輕': '轻', '緩': '缓', '長': '长', '淺': '浅', '寬': '宽',
        '舊': '旧', '親': '亲', '侶': '侣', '誰': '谁', '麼': '么', '嗎': '吗',
        '囉': '啰', '嚕': '噜', '唄': '呗', '罷': '罢', '讓': '让', '給': '给',
        '將': '将', '與': '与', '於': '于', '當': '当', '經': '经', '過': '过',
        '會': '会', '願': '愿', '該': '该', '應': '应', '須': '须', '驚': '惊',
        '亂': '乱', '靜': '静', '寧': '宁', '穩': '稳', '樂': '乐', '歡': '欢',
        '傷': '伤', '鹹': '咸', '癡': '痴', '聰': '聪', '溫': '温', '堅': '坚',
        '強': '强', '獨': '独', '華': '华', '滄': '沧', '涼': '凉', '燦': '灿',
        '爛': '烂', '輝': '辉', '閃': '闪', '爍': '烁', '飄': '飘', '蕩': '荡',
        '墜': '坠', '淪': '沦', '燒': '烧', '滅': '灭', '擁': '拥', '牽': '牵',
        '掛': '挂', '懷': '怀', '約': '约', '諾': '诺', '謊': '谎', '蹟': '迹',
        '運': '运', '緣': '缘', '獄': '狱', '陽': '阳', '鐘': '钟', '錶': '表',
        '徵': '征', '複': '复', '聯': '联', '繫': '系', '鬆': '松',
      };
      for (final e in pairs.entries) {
        expect(
          toSimplifiedChinese(e.key),
          e.value,
          reason: '「${e.key}」应转成「${e.value}」',
        );
      }
    });

    test('一整句歌词：逐字转换，标点与简体原样保留', () {
      expect(
        toSimplifiedChinese('我們在繁華的城市裡相遇，後來的故事都寫在風裡。'),
        '我们在繁华的城市里相遇，后来的故事都写在风里。',
      );
    });
  });

  group('词组修正', () {
    test('需求里点名的高频词组', () {
      const cases = <String, String>{
        '頭髮': '头发',
        '出發': '出发',
        '發現': '发现',
        '皇后': '皇后',
        '以後': '以后',
        '然後': '然后',
        '最後': '最后',
        '裏面': '里面',
        '裡面': '里面',
        '為甚麼': '为什么',
        '為什麼': '为什么',
        '乾脆': '干脆',
        '乾淨': '干净',
        '乾燥': '干燥',
        '餅乾': '饼干',
        '徵兆': '征兆',
        '複雜': '复杂',
        '覆蓋': '覆盖',
        '聯繫': '联系',
        '關係': '关系',
        '鐘錶': '钟表',
        '手錶': '手表',
        '鬆開': '松开',
        '放鬆': '放松',
      };
      for (final e in cases.entries) {
        expect(
          toSimplifiedChinese(e.key),
          e.value,
          reason: '「${e.key}」应转成「${e.value}」',
        );
      }
    });

    test('多义字保护：「乾」不是「干」的场合不被改坏', () {
      expect(toSimplifiedChinese('乾坤'), '乾坤');
      expect(toSimplifiedChinese('扭轉乾坤'), '扭转乾坤');
      expect(toSimplifiedChinese('乾隆'), '乾隆');
      expect(toSimplifiedChinese('乾隆皇帝'), '乾隆皇帝');
      // 「慰藉」保留「藉」；「藉口」才改成「借口」。
      expect(toSimplifiedChinese('慰藉'), '慰藉');
      expect(toSimplifiedChinese('藉口'), '借口');
      expect(toSimplifiedChinese('憑藉'), '凭借');
      // 「瞭望」保留；「瞭解」才改成「了解」。
      expect(toSimplifiedChinese('瞭望'), '瞭望');
      expect(toSimplifiedChinese('瞭解'), '了解');
      // 「覆轍」在简体里也写「覆辙」。
      expect(toSimplifiedChinese('覆轍'), '覆辙');
      expect(toSimplifiedChinese('反覆'), '反复');
    });

    test('最长匹配优先：短词不会抢在长词前面改掉一个字', () {
      expect(toSimplifiedChinese('乾隆皇帝'), '乾隆皇帝');
      expect(toSimplifiedChinese('覆蓋面'), '覆盖面');
    });
  });

  group('快路径（零额外分配）', () {
    test('纯英文 / 数字 / 标点：原样返回同一个对象', () {
      const input = 'We were both young when I first saw you (2024)';
      expect(identical(toSimplifiedChinese(input), input), isTrue);
    });

    test('本来就是简体 / 空串：原样返回', () {
      const simplified = '我们在繁华的城市里相遇';
      expect(identical(toSimplifiedChinese(simplified), simplified), isTrue);
      const empty = '';
      expect(identical(toSimplifiedChinese(empty), empty), isTrue);
    });

    test('日文（出现假名）整段跳过：不把「愛」改成「爱」', () {
      const jp = '愛してる、ずっと';
      expect(identical(toSimplifiedChinese(jp), jp), isTrue);
      const katakana = 'アイシテル';
      expect(identical(toSimplifiedChinese(katakana), katakana), isTrue);
    });

    test('真的繁体才分配新字符串', () {
      const traditional = '愛';
      final out = toSimplifiedChinese(traditional);
      expect(out, '爱');
      expect(identical(out, traditional), isFalse);
    });
  });

  group('整首 LRC', () {
    test('正文、译文、罗马音、逐字（词 / 字）与和声一起转', () {
      final lrc = Lrc.fromLines(<LyricLine>[
        LyricLine(
          at: Duration.zero,
          text: '愛與夢',
          translation: '愛與夢',
          romaji: 'kore wa',
          words: const <LyricWord>[
            LyricWord(text: '愛', at: Duration.zero, dur: Duration(seconds: 1)),
            LyricWord(
              text: '與',
              at: Duration(seconds: 1),
              dur: Duration(seconds: 1),
            ),
            LyricWord(
              text: '夢',
              at: Duration(seconds: 2),
              dur: Duration(seconds: 1),
            ),
          ],
          glyphs: <LyricGlyph>[
            const LyricGlyph(ch: '愛', at: Duration.zero, dur: Duration(seconds: 1)),
            LyricGlyph(
              ch: '與',
              at: const Duration(seconds: 1),
              dur: const Duration(seconds: 1),
            ),
            LyricGlyph(
              ch: '夢',
              at: const Duration(seconds: 2),
              dur: const Duration(seconds: 1),
            ),
          ],
          bgLines: <LyricLine>[
            const LyricLine(at: Duration.zero, text: '和聲'),
          ],
        ),
      ]);

      final out = convertLrcToSimplified(lrc);
      final line = out.lines.single;
      expect(line.text, '爱与梦');
      expect(line.translation, '爱与梦');
      expect(line.romaji, 'kore wa', reason: '罗马音是拉丁字母，原样跳过');
      expect(line.words.map((w) => w.text).toList(), <String>['爱', '与', '梦']);
      expect(line.glyphs.map((g) => g.ch).toList(), <String>['爱', '与', '梦']);
      expect(line.bgLines.single.text, '和声');
      // 时间轴不能被动过。
      expect(line.at, Duration.zero);
      expect(line.glyphs.last.end, const Duration(seconds: 3));
    });

    test('没有需要转换的字时返回原对象，不重建 Lrc', () {
      final lrc = LyricParser.parse('[00:01.00]hello\n[00:02.00]world');
      expect(identical(convertLrcToSimplified(lrc), lrc), isTrue);
    });

    test('空歌词原样返回', () {
      expect(identical(convertLrcToSimplified(Lrc.empty), Lrc.empty), isTrue);
    });

    test('港台高频「著→着」「妳→你」与书面词「著/徵」保护', () {
      expect(
        toSimplifiedChinese('我看著妳笑著聽著歌，執著地等著睡不著，著急又徘徊著'),
        '我看着你笑着听着歌，执着地等着睡不着，着急又徘徊着',
      );
      expect(toSimplifiedChinese('著名作家原著與著作權顯著卓著'), '著名作家原著与著作权显著卓著');
      expect(toSimplifiedChinese('見微知著，臭名昭著，土著名著'), '见微知著，臭名昭著，土著名著');
      expect(toSimplifiedChinese('宮商角徵羽，藉著微風一目瞭然'), '宫商角徵羽，借着微风一目了然');
      // 纯简体含保护词也满足零修改快路径。
      const keep = '扭转乾坤与著名著作';
      expect(identical(toSimplifiedChinese(keep), keep), isTrue);
    });

    test('逐字歌词（words / glyphs）按整行上下文转换：跨字词组与保护词不再失灵', () {
      List<LyricWord> makeWords(List<String> parts) => <LyricWord>[
        for (var i = 0; i < parts.length; i++)
          LyricWord(
            text: parts[i],
            at: Duration(milliseconds: i * 300),
            dur: const Duration(milliseconds: 300),
          ),
      ];
      List<LyricGlyph> makeGlyphs(List<String> chars) => <LyricGlyph>[
        for (var i = 0; i < chars.length; i++)
          LyricGlyph(
            ch: chars[i],
            at: Duration(milliseconds: i * 300),
            dur: const Duration(milliseconds: 300),
          ),
      ];

      final lrc = Lrc.fromLines(<LyricLine>[
        LyricLine(
          at: const Duration(seconds: 1),
          text: '為甚麼扭轉乾坤瞭解著妳',
          words: makeWords(<String>['為', '甚', '麼', '扭轉', '乾', '坤', '瞭', '解', '著', '妳']),
          glyphs: makeGlyphs(<String>['為', '甚', '麼', '扭', '轉', '乾', '坤', '瞭', '解', '著', '妳']),
        ),
        LyricLine(
          at: const Duration(seconds: 5),
          text: '著名原著',
          words: makeWords(<String>['著', '名', '原', '著']),
          glyphs: makeGlyphs(<String>['著', '名', '原', '著']),
        ),
      ]);

      final out = convertLrcToSimplified(lrc);
      final first = out.lines[0];
      expect(first.text, '为什么扭转乾坤了解着你');
      expect(
        first.words.map((w) => w.text).toList(),
        <String>['为', '什', '么', '扭转', '乾', '坤', '了', '解', '着', '你'],
      );
      expect(
        first.glyphs.map((g) => g.ch).toList(),
        <String>['为', '什', '么', '扭', '转', '乾', '坤', '了', '解', '着', '你'],
      );

      final second = out.lines[1];
      expect(second.text, '著名原著');
      expect(second.words.map((w) => w.text).toList(), <String>['著', '名', '原', '著']);
      expect(second.glyphs.map((g) => g.ch).toList(), <String>['著', '名', '原', '著']);
    });

    test('日文逐字歌词整行跳过（不把单字「愛」改成简体），但繁体中文译文正常转简体', () {
      final lrc = Lrc.fromLines(<LyricLine>[
        const LyricLine(
          at: Duration(seconds: 1),
          text: '愛してる',
          translation: '我愛妳，一直看著妳',
          words: <LyricWord>[
            LyricWord(text: '愛', at: Duration(seconds: 1), dur: Duration(milliseconds: 400)),
            LyricWord(text: 'し', at: Duration(milliseconds: 1400), dur: Duration(milliseconds: 300)),
            LyricWord(text: 'て', at: Duration(milliseconds: 1700), dur: Duration(milliseconds: 300)),
            LyricWord(text: 'る', at: Duration(seconds: 2), dur: Duration(milliseconds: 300)),
          ],
          glyphs: <LyricGlyph>[
            LyricGlyph(ch: '愛', at: Duration(seconds: 1), dur: Duration(milliseconds: 400)),
            LyricGlyph(ch: 'し', at: Duration(milliseconds: 1400), dur: Duration(milliseconds: 300)),
            LyricGlyph(ch: 'て', at: Duration(milliseconds: 1700), dur: Duration(milliseconds: 300)),
            LyricGlyph(ch: 'る', at: Duration(seconds: 2), dur: Duration(milliseconds: 300)),
          ],
        ),
      ]);

      final out = convertLrcToSimplified(lrc);
      final line = out.lines.single;
      expect(line.text, '愛してる');
      expect(line.words.map((w) => w.text).toList(), <String>['愛', 'し', 'て', 'る']);
      expect(line.glyphs.map((g) => g.ch).toList(), <String>['愛', 'し', 'て', 'る']);
      expect(line.translation, '我爱你，一直看着你');
    });
  });
}
