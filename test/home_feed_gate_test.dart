import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/echo_categories.dart';
import 'package:gt_listen/home_feed.dart';
import 'package:gt_listen/remote_catalog.dart';

RemoteBook _rb(String id, String classid) => RemoteBook(
  id: id,
  title: 't$id',
  artist: '',
  author: '',
  cover: '',
  desc: '',
  categoryId: classid,
);

/// 一批回声搜索结果：`own` 条属于某个栏目号，`other` 条属于另一个号。
List<RemoteBook> _probe(
  String ownClassid,
  int own,
  String otherClassid,
  int other,
) => [
  for (var i = 0; i < own; i++) _rb('o$i', ownClassid),
  for (var i = 0; i < other; i++) _rb('x$i', otherClassid),
];

void main() {
  tearDown(EchoCategories.resetToBundled);

  group('栏目名当检索词的质量闸门', () {
    test('回声结果大半真属于该栏目才算数', () {
      // 实测「有声小说」20 条全是 classid 28（顶级号本身）。
      expect(HomeFeed.groundedIn('有声小说', _probe('28', 20, '35', 0)), isTrue);
      // 实测「评书」20 条里 12 条是评书子栏目（42/43）。
      expect(HomeFeed.groundedIn('评书', _probe('42', 12, '28', 8)), isTrue);
      // 实测「戏曲」回声只有 4 条，3 条属于戏曲。
      expect(HomeFeed.groundedIn('戏曲', _probe('82', 3, '28', 1)), isTrue);
      // 实测「音乐」20 条里只有 7 条属于音乐栏目。
      expect(HomeFeed.groundedIn('音乐', _probe('98', 7, '28', 13)), isFalse);
    });

    test('标题撞词的网文不算：搜得到不等于搜得准', () {
      // 搜「娱乐」回 196 条，但 20 条里 0 条属于娱乐栏目，全是网文。
      expect(HomeFeed.groundedIn('娱乐', _probe('28', 0, '28', 20)), isFalse);
      expect(HomeFeed.groundedIn('粤语', _probe('28', 0, '28', 20)), isFalse);
    });

    test('样本不足不判：回声没收录的栏目留给听书站', () {
      // 「车载专区」在回声一条都搜不到，不能因为这个把词丢掉。
      expect(HomeFeed.groundedIn('车载专区', const []), isTrue);
      expect(HomeFeed.groundedIn('相声小品', _probe('91', 1, '28', 1)), isTrue);
    });
  });

  group('戏曲唱段与歌曲不进听书区', () {
    RemoteBook book(String title, {String track = ''}) => RemoteBook(
      id: title,
      title: title,
      artist: '',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      trackTitle: track,
    );

    test('真机上混进单段精选的那两条被判弃', () {
      // 截图实测：「单段精选」第一屏是《打金枝(唱段2) 豫剧 · 单集 2:46》
      // 与《历年春晚 · 2 回》，用户原话「怎么歌曲都有啊」。
      expect(HomeFeed.looksLikeBook(book('打金枝(唱段2)')), isFalse);
      expect(HomeFeed.looksLikeBook(book('历年春晚')), isFalse);
    });

    test('戏曲与歌曲的常见标签词都拦得住', () {
      for (final t in <String>[
        '京剧名段选段',
        '黄梅戏：天仙配',
        '评弹开篇',
        '淮剧名家经典',
        '评剧《花为媒》',
        '花鼓戏选场',
        '月亮代表我的心(单曲)',
        '经典老歌伴奏',
        '晚会主题曲',
        '电影原声带',
        '手机铃声合集',
      ]) {
        expect(HomeFeed.looksLikeBook(book(t)), isFalse, reason: t);
      }
    });

    test('曲目名命中同样拦得住（书名是专辑名时靠 trackTitle）', () {
      expect(HomeFeed.looksLikeBook(book('名家荟萃', track: '豫剧《花木兰》选段')), isFalse);
    });

    test('线上实测那条淮剧专辑：书名带戏种，唱段名在曲目里', () {
      // 1218 包真机跑 HomeFeed.load() 抓到的原样数据：书名「淮剧名家经典」，
      // 曲目名「陈明矿最新专辑系列唱段《自从我娘改嫁后》」。入库那一刻
      // trackTitle 还是空串，所以只有补完再补一刀才拦得住。
      expect(HomeFeed.looksLikeBook(book('淮剧名家经典')), isFalse);
      expect(
        HomeFeed.looksLikeBook(book('淮剧名家经典', track: '陈明矿最新专辑系列唱段《自从我娘改嫁后》')),
        isFalse,
      );
    });

    test('真正的听书一条都不误杀', () {
      for (final t in <String>[
        '单田芳：白眉大侠(320回)',
        '易中天品三国',
        '郭德纲相声精选',
        '百家讲坛 · 谁是苏东坡',
        '科学公开课2 科技如何改变生活',
        '第一部 魏武挥鞭（5）何去何从',
      ]) {
        expect(HomeFeed.looksLikeBook(book(t)), isTrue, reason: t);
      }
    });
  });
}
