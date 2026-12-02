import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/echo_categories.dart';
import 'package:gt_listen/echo_home.dart';

/// 一段真实形态的 flight 数据：整页数据塞在 JS 字符串里，引号写成 `\\"`，
/// 且 `initialData` 不是第一个参数。解析器必须能在这种串里找到它。
const _flight =
    r'''<html><body><script>self.__next_f.push([1,"x","{\"initialData\":{\"cats\":[{\"classid\":\"28\",\"classname\":\"有声小说\",\"classpath\":\"yousheng\",\"sonclass\":\"1|2|5\"},{\"classid\":\"30\",\"classname\":\"评书\",\"classpath\":\"pingshu\",\"sonclass\":\"42|43\"},{\"classid\":\"31\",\"classname\":\"百家讲坛\",\"sonclass\":\"\"},{\"classid\":\"\",\"classname\":\"没号的行\"}],\"swiperList\":[{\"id\":\"900\",\"title\":\"白眉大侠\",\"player\":\"单田芳\",\"classid\":\"42\",\"onclick\":\"38926\"}],\"hotList\":[{\"id\":\"901\",\"title\":\"三体\",\"player\":\"王明军\",\"playadmin\":\"刘慈欣\",\"titlepic\":\"https://pic/1.jpg\",\"moviesay\":\"科幻\",\"classid\":\"31\",\"onclick\":\"48665\"},{\"id\":\"900\",\"title\":\"白眉大侠\",\"player\":\"单田芳\",\"classid\":\"42\",\"onclick\":\"38926\"}]}}"])</script></body></html>''';

void main() {
  tearDown(EchoCategories.resetToBundled);

  test('从首页 flight 里解析出栏目树与书目', () {
    final home = EchoHome.parse(_flight);
    expect(home, isNotNull);

    // 栏目：三条有效（classid 为空的那行没有栏目号，跳过）。
    expect(home!.categoryNames, ['有声小说', '评书', '百家讲坛']);
    expect(home.cats[0].classid, '28');
    expect(home.cats[0].path, 'yousheng');
    expect(home.cats[1].children, [42, 43]);
    // 源站自己就把「百家讲坛」挂在顶级号上、没有子栏目，sonclass 是空串。
    expect(home.cats[2].children, isEmpty);

    // 书目：swiper 在前 hot 在后，同一本书出现两次只留一条。
    expect(home.books.map((b) => b.id).toList(), ['900', '901']);
    expect(home.books[1].title, '三体');
    expect(home.books[1].heat, 48665);
    // classid 42 是评书辖下的子栏目号，反查后得到顶级栏目名。
    expect(home.books[0].category, '评书');
    // classid 31 本身就是顶级号 —— 这条必须也认得出来。
    expect(home.books[1].category, '百家讲坛');
  });

  test('没有 flight 数据就回 null，不猜', () {
    expect(EchoHome.parse(''), isNull);
    expect(EchoHome.parse('<html><body>普通页面</body></html>'), isNull);
    // initialData 在、但后面不是 JSON：跳过它继续找，找不到就 null。
    expect(EchoHome.parse('initialData = 不是 JSON'), isNull);
  });

  test('install 用源站栏目树覆盖随包的表', () {
    final home = EchoHome.parse(_flight)!;
    expect(EchoCategories.nameOf('42'), '评书');

    // 源站把「评书」改名成「评话」：子栏目号 42 立刻跟着改口。
    EchoCategories.install({
      '30': (name: '评话', children: const [42, 43]),
    });
    expect(EchoCategories.nameOf('42'), '评话');
    expect(EchoCategories.nameOf('30'), '评话');
    // 运行时没覆盖到的栏目仍按随包的表认，老书不会丢分类。
    expect(EchoCategories.nameOf('28'), '有声小说');
    expect(EchoCategories.topNames, ['评话']);

    // 装回源站原本那棵树，顺序与名字都跟源站一致。
    EchoCategories.install(home.tree);
    expect(EchoCategories.topNames, ['有声小说', '评书', '百家讲坛']);
    expect(EchoCategories.nameOf('42'), '评书');

    EchoCategories.resetToBundled();
    expect(EchoCategories.topNames.length, 12);
    expect(EchoCategories.nameOf('42'), '评书');
  });
}
