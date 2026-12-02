import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/qtfm_catalog.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/source.dart';

/// 蜻蜓 FM 这条线里唯一能在单测里验的是纯逻辑部分：rid 编解码、热度换算、
/// 以及「蜻蜓的 rid 不会被回声的 accepts 抢走」这条真实回归点。
///
/// 真实链路（搜索 / 290 集翻页 / m4a 直链）用 tools/qtfm.py 在真实网络跑，
/// 结果见该脚本输出 —— 不放这里，因为 flutter_test 会 mock 掉 HttpClient，
/// 想跑真网络得 HttpOverrides.global = null，那等于让单测依赖源站存活。
void main() {
  group('蜻蜓 rid 编解码', () {
    test('q:cid:pid 拆成两段', () {
      final p = QtfmCatalog.parseRid('q:456275:23667361');
      expect(p, isNotNull);
      expect(p!.cid, '456275');
      expect(p.pid, '23667361');
    });

    test('缺前缀、少一段、多一段、空串都拒', () {
      expect(QtfmCatalog.parseRid('456275:23667361'), isNull);
      expect(QtfmCatalog.parseRid('q:456275'), isNull);
      expect(QtfmCatalog.parseRid('q:1:2:3'), isNull);
      expect(QtfmCatalog.parseRid('q::23667361'), isNull);
      expect(QtfmCatalog.parseRid('q:456275:'), isNull);
      expect(QtfmCatalog.parseRid(''), isNull);
    });

    test('accepts 只认 q: 开头', () {
      expect(QtfmCatalog.accepts('q:1:2'), isTrue);
      expect(QtfmCatalog.accepts('331:1'), isFalse);
      expect(QtfmCatalog.accepts('105284833'), isFalse);
    });
  });

  test('源站热度字符串换算成整数', () {
    expect(QtfmCatalog.parseHeat('1208.8万'), 12088000);
    expect(QtfmCatalog.parseHeat('4.4亿'), 440000000);
    expect(QtfmCatalog.parseHeat('3968'), 3968);
    expect(QtfmCatalog.parseHeat('  2.5万 '), 25000);
    expect(QtfmCatalog.parseHeat(''), 0);
    expect(QtfmCatalog.parseHeat('很多'), 0);
  });

  group('调度器分源：蜻蜓的 rid 只归蜻蜓', () {
    test('q:cid:pid 只有 qtfm 那条链路认', () {
      final router = SourceRouter();
      final rid = 'q:456275:23667361';
      final hits = router.specs.where((s) => s.handles(rid)).map((s) => s.id);
      expect(hits, ['qtfm.m4a']);
    });

    test('回声的 bookId:movieId 不会被蜻蜓认领', () {
      final router = SourceRouter();
      final hits = router.specs
          .where((s) => s.handles('14989:1'))
          .map((s) => s.id)
          .toList();
      expect(hits, containsAll(<String>['mekui.signed', 'mekui.mirror']));
      expect(hits, isNot(contains('qtfm.m4a')));
    });

    test('酷我纯数字 rid 不被蜻蜓认领', () {
      final router = SourceRouter();
      final hits = router.specs
          .where((s) => s.handles('105284833'))
          .map((s) => s.id)
          .toList();
      expect(hits, isNot(contains('qtfm.m4a')));
      expect(hits, contains('kuwo.car'));
    });
  });

  test('RemoteBook.localId 与已有三源互不撞车', () {
    RemoteBook make(String sourceId, String id) => RemoteBook(
      id: id,
      title: 't',
      artist: '',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      sourceId: sourceId,
    );
    expect(make(RemoteBook.qtfm, '456275').localId, 'q456275');
    expect(make(RemoteBook.echo, '456275').localId, 'e456275');
    expect(make(RemoteBook.kuwo, '456275').localId, 'k456275');
    expect(make(RemoteBook.kuwoTs, '456275').localId, 't456275');
    expect(make(RemoteBook.qtfm, '456275').sourceLabel, '蜻蜓');
  });
  group('演播者字段三种形态', () {
    test('单数 podcaster 是纯字符串（搜索接口实测形态）', () {
      expect(QtfmCatalog.artistLabel('老晷'), '老晷');
      expect(QtfmCatalog.artistLabel('  说书人赵亮 '), '说书人赵亮');
    });

    test('复数 podcasters 是数组两种键名（专辑接口实测形态）', () {
      expect(
        QtfmCatalog.artistLabel([
          {'name': '恒玮哥'},
        ]),
        '恒玮哥',
      );
      expect(
        QtfmCatalog.artistLabel([
          {'podcasterName': '众声喧哗时代'},
        ]),
        '众声喧哗时代',
      );
    });

    test('缺失或空值给空串，不编造', () {
      expect(QtfmCatalog.artistLabel(null), '');
      expect(QtfmCatalog.artistLabel(''), '');
      expect(QtfmCatalog.artistLabel(const <Object>[]), '');
      expect(QtfmCatalog.artistLabel(42), '');
    });
  });
}
