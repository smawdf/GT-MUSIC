import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/echo_categories.dart';
import 'package:gt_listen/remote_catalog.dart';

void main() {
  group('回声栏目树', () {
    test('顶级栏目按源站 classid 升序，12 个一个不少', () {
      expect(EchoCategories.topNames, [
        '有声小说',
        '广播剧',
        '评书',
        '百家讲坛',
        '养生',
        '娱乐',
        '粤语',
        '车载专区',
        '戏曲',
        '相声小品',
        '音乐',
        '儿童',
      ]);
    });

    test('顶级号直接回顶级名', () {
      expect(EchoCategories.nameOf('28'), '有声小说');
      expect(EchoCategories.nameOf('30'), '评书');
      expect(EchoCategories.nameOf('31'), '百家讲坛');
      expect(EchoCategories.nameOf('91'), '相声小品');
      expect(EchoCategories.nameOf('100'), '儿童');
    });

    test('子栏目号回它所属的顶级名', () {
      // 源站搜索响应里给出的 classid 就是这一层（实测：《白眉大侠》=42）。
      expect(EchoCategories.nameOf('42'), '评书');
      expect(EchoCategories.nameOf('45'), '评书');
      expect(EchoCategories.nameOf('102'), '儿童');
      expect(EchoCategories.nameOf('16'), '有声小说');
      expect(EchoCategories.nameOf('73'), '车载专区');
      expect(EchoCategories.nameOf('99'), '音乐');
      expect(EchoCategories.nameOf(' 42 '), '评书');
    });

    test('不认识的号回空串，不猜也不兜底', () {
      expect(EchoCategories.nameOf(''), '');
      expect(EchoCategories.nameOf('9999'), '');
      expect(EchoCategories.nameOf('abc'), '');
    });

    test('子栏目总数与源站 sonclass 一致（62 个）', () {
      final total = EchoCategories.tops.values
          .map((e) => e.children.length)
          .fold(0, (a, b) => a + b);
      expect(total, 62);
    });
  });

  group('RemoteBook 的分类字段', () {
    test('回声给 classid 时反查出真实栏目名', () {
      final b = RemoteBook.fromJson(const {
        'id': '1',
        'title': '白眉大侠',
        'classid': '42',
      });
      expect(b.categoryId, '42');
      expect(b.category, '评书');
    });

    test('源站没给 classid 时是空串，而不是回填一个「评书」', () {
      final b = RemoteBook.fromJson(const {'id': '2', 'title': '某本书'});
      expect(b.categoryId, '');
      expect(b.category, '');
    });
  });
}
