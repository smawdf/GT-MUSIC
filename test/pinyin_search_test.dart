import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/pinyin_search.dart';

void main() {
  group('拼音检索', () {
    test('中文原文直接命中', () {
      expect(matchesQuery('三侠剑', '三侠'), isTrue);
    });

    test('全拼命中，大小写与空格都不影响', () {
      expect(matchesQuery('三侠剑', 'sanxiajian'), isTrue);
      expect(matchesQuery('三侠剑', 'SANXIA'), isTrue);
      expect(matchesQuery('三侠剑', 'san xia'), isTrue);
    });

    test('首字母命中', () {
      expect(matchesQuery('三侠剑', 'sxj'), isTrue);
      expect(matchesQuery('白眉大侠', 'bmdx'), isTrue);
    });

    test('不相干的词不命中', () {
      expect(matchesQuery('三侠剑', 'xyz'), isFalse);
      expect(matchesQuery('三侠剑', 'bmdx'), isFalse);
    });

    test('空关键词不过滤', () {
      expect(matchesQuery('三侠剑', ''), isTrue);
      expect(matchesQuery('三侠剑', '   '), isTrue);
    });
  });
}
