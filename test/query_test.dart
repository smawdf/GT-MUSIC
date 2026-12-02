import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/query.dart';

/// 搜索词处理：拆词、拼音扩展、去重键、相关度打分。
///
/// 这些函数决定了「sxj」能不能搜到《三侠剑》、「三国 单田芳」会不会被
/// 当成一整串打给源站、以及搜「单田芳」时他的书排不排得上去。全是纯字符串
/// 运算，所以能在这里钉死。
void main() {
  group('Query.normalize', () {
    test('全角与半角写法归一后完全相同', () {
      expect(
        Query.normalize('《单田芳：水浒全传（150回）》'),
        Query.normalize('单田芳:水浒全传(150回)'),
      );
      expect(Query.normalize('《单田芳：水浒全传（150回）》'), '单田芳水浒全传150回');
    });

    test('去标点、去空格、转小写', () {
      expect(Query.normalize(' ABC-def '), 'abcdef');
      expect(Query.normalize('三国 演义'), '三国演义');
    });

    test('纯标点归一成空串', () {
      expect(Query.normalize(' 《》()—— '), '');
    });
  });

  group('Query.terms', () {
    test('按空格与标点切开', () {
      expect(Query.terms('三国 单田芳'), ['三国', '单田芳']);
      expect(Query.terms('三国、单田芳；水浒'), ['三国', '单田芳', '水浒']);
    });

    test('最多三个词', () {
      expect(Query.terms('a b c d e').length, Query.maxTerms);
    });

    test('重复词只留一个，空串返回空表', () {
      expect(Query.terms('三国 三国'), ['三国']);
      expect(Query.terms('   '), isEmpty);
    });
  });

  group('Query.expand', () {
    test('拼音首字母翻回汉字', () {
      expect(Query.expand('sxj', ['三侠剑']), ['三侠剑']);
      expect(Query.expand('bmdx', ['三侠剑', '白眉大侠']), ['白眉大侠']);
    });

    test('中文已经包含时不扩展（省一次请求）', () {
      expect(Query.expand('三国', ['三国演义']), isEmpty);
      expect(Query.expand('单田', ['单田芳']), isEmpty);
    });

    test('空输入不扩展', () {
      expect(Query.expand('  ', ['三侠剑']), isEmpty);
    });
  });

  group('Query.bookKey', () {
    test('同一本书的两种写法给同一个键', () {
      expect(
        Query.bookKey('《单田芳：水浒全传（150回）》', '单田芳'),
        Query.bookKey('单田芳：水浒全传(150回)', '单田芳'),
      );
    });

    test('不同演播者算两条', () {
      expect(Query.bookKey('白眉大侠', '单田芳'), isNot(Query.bookKey('白眉大侠', '袁阔成')));
    });
  });

  group('Query.score', () {
    test('标题整串命中给最高分', () {
      expect(Query.score('三国演义', '单田芳', ['三国演义']), 100);
    });

    test('标题包含次之，演播者再次', () {
      expect(Query.score('三国演义', '单田芳', ['三国']), 40);
      expect(Query.score('三国演义', '单田芳', ['单田芳']), 25);
    });

    test('多个词累加', () {
      expect(Query.score('三国演义', '单田芳', ['三国', '单田芳']), 65);
    });

    test('只是拼音命中也能得分', () {
      expect(Query.score('三侠剑', '某某', ['sxj']), 20);
    });

    test('毫无关系就是 0 分', () {
      expect(Query.score('三侠剑', '某某', ['盗墓笔记']), 0);
    });

    test('没给词就是 0 分', () {
      expect(Query.score('三国演义', '单田芳', const []), 0);
    });
  });

  group('Query.rankFuse', () {
    test('两路交替出现：没有人被另一路的量级埋掉', () {
      final songs = ['歌1', '歌2', '歌3'];
      final books = ['书1', '书2', '书3', '书4'];
      final merged = Query.rankFuse<String>([songs, books]);
      // 名次同权，第 1 首与第 1 部并列时按入参顺序（歌在前）
      expect(merged.take(6).toList(), ['歌1', '书1', '歌2', '书2', '歌3', '书3']);
      expect(merged, containsAll(<String>['歌1', '书4']));
      expect(merged.length, 7);
    });

    test('真实场景：10 首歌不该被 16 部书整段压到末尾', () {
      final songs = [for (var i = 0; i < 10; i++) 'song$i'];
      final books = [for (var i = 0; i < 16; i++) 'book$i'];
      final merged = Query.rankFuse<String>([songs, books]);
      // 前 10 位里歌和书都在：以前拿 score + heat 混排时这里全是书
      final head = merged.take(10).toSet();
      expect(
        head.where((s) => s.startsWith('song')).length,
        greaterThanOrEqualTo(5),
      );
      expect(
        head.where((s) => s.startsWith('book')).length,
        greaterThanOrEqualTo(5),
      );
      // 第一首书的歌排在第 1 位
      expect(merged.first, 'song0');
    });

    test('空列表与单路原样通过', () {
      expect(Query.rankFuse<String>(const []), isEmpty);
      expect(Query.rankFuse<String>([const <String>[], const []]), isEmpty);
      expect(
        Query.rankFuse<String>([
          const ['a', 'b'],
          const [],
        ]),
        ['a', 'b'],
      );
    });

    test('结果可重现：同样的入参永远同样的顺序', () {
      final a = Query.rankFuse<String>([
        ['x', 'y'],
        ['x', 'z'],
      ]);
      final b = Query.rankFuse<String>([
        ['x', 'y'],
        ['x', 'z'],
      ]);
      expect(a, b);
    });
  });
}
