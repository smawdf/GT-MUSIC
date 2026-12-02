import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/track_group.dart';

TrackCandidate c(
  String source,
  String rid,
  String title,
  String artist, {
  String quality = '',
  int seconds = 0,
}) => TrackCandidate(
  sourceId: source,
  rid: rid,
  title: title,
  artist: artist,
  quality: quality,
  seconds: seconds,
);

void main() {
  group('trackKeyOf 归一化', () {
    test('括号里的版本说明不参与比对', () {
      final a = trackKeyOf('晴天', '周杰伦');
      expect(trackKeyOf('晴天 (Live)', '周杰伦'), a);
      expect(trackKeyOf('晴天（现场版）', '周杰伦'), a);
      expect(trackKeyOf('晴天 [Remastered]', '周杰伦'), a);
      expect(trackKeyOf('晴天【重制】', '周杰伦'), a);
    });

    test('「- Live」这种尾巴也剥掉', () {
      expect(trackKeyOf('晴天 - Live', '周杰伦'), trackKeyOf('晴天', '周杰伦'));
    });

    test('全角转半角、大小写、标点空格都不算差别', () {
      expect(trackKeyOf('ＬＯＶＥ！', 'ＡＢＣ'), trackKeyOf('love', 'abc'));
      expect(
        trackKeyOf('Love Story!', 'Taylor Swift'),
        trackKeyOf('love story', 'taylor swift'),
      );
    });

    test('合唱只按第一歌手比对', () {
      final a = trackKeyOf('因为爱情', '陈奕迅');
      expect(trackKeyOf('因为爱情', '陈奕迅/王菲'), a);
      expect(trackKeyOf('因为爱情', '陈奕迅、王菲'), a);
      expect(trackKeyOf('因为爱情', '陈奕迅 feat. 王菲'), a);
      expect(trackKeyOf('因为爱情', '陈奕迅 ft. 王菲'), a);
    });

    test('歌名不同就是不同的键', () {
      expect(trackKeyOf('晴天', '周杰伦'), isNot(trackKeyOf('晴天娃娃', '周杰伦')));
    });
  });

  group('groupTracks 聚合', () {
    test('同曲不同平台并成一组，保持首次出现顺序', () {
      final groups = groupTracks([
        c('wy', '1', '晴天', '周杰伦'),
        c('kw', '2', '稻香', '周杰伦'),
        c('kwts', '3', '晴天 (Live)', '周杰伦'),
      ]);
      expect(groups.map((g) => g.title), ['晴天', '稻香']);
      expect(groups.first.length, 2);
      expect(groups.first.copies.map((x) => x.sourceId), ['wy', 'kwts']);
    });

    test('同源同 rid 去重，空 rid 直接丢', () {
      final groups = groupTracks([
        c('wy', '1', '晴天', '周杰伦'),
        c('wy', '1', '晴天', '周杰伦'),
        c('kw', '', '晴天', '周杰伦'),
      ]);
      expect(groups.single.copies.length, 1);
    });

    test('组内副本带着音质，空音质不写成 null', () {
      final groups = groupTracks([
        c('kw', '9', '稻香', '周杰伦', quality: 'flac'),
        c('wy', '8', '稻香', '周杰伦'),
      ]);
      final copies = groups.single.copies;
      expect(copies.first.quality, 'flac');
      expect(copies.last.quality, '');
      expect(copies.first.toString(), 'kw:9 @flac');
      expect(copies.last.toString(), 'wy:8');
    });
  });

  group('TrackResolver', () {
    TrackGroup group() => groupTracks([
      c('wy', '1', '晴天', '周杰伦', quality: '128k'),
      c('kw', '2', '晴天', '周杰伦', quality: 'flac'),
      c('kwts', '3', '晴天', '周杰伦', quality: '320k'),
    ]).single;

    test('可用性优先，同可用性看音质', () {
      final r = TrackResolver(
        sourceIds: ['wy', 'kw', 'kwts'],
        availabilityOf: (s) => s == 'kw' ? 0.9 : 0.5,
        resolve: (copy) async => 'http://x/${copy.rid}',
      );
      final order = r.order(group());
      expect(order.map((x) => x.sourceId), [
        'kw',
        'kwts',
        'wy',
      ], reason: 'kw 可用性最高排第一；其余同分时 flac/320k 优先于 128k');
    });

    test('完全没有统计时也能排（音质决定顺序）', () {
      final r = TrackResolver(
        sourceIds: ['wy', 'kw', 'kwts'],
        availabilityOf: (_) => 0.5,
        resolve: (copy) async => 'http://x',
      );
      expect(r.order(group()).map((x) => x.sourceId), ['kw', 'kwts', 'wy']);
    });

    test('拿不到地址就换下一个副本，成功即返回', () async {
      final tried = <String>[];
      final r = TrackResolver(
        sourceIds: ['wy', 'kw', 'kwts'],
        availabilityOf: (s) => s == 'kw' ? 0.9 : 0.5,
        resolve: (copy) async {
          tried.add(copy.sourceId);
          if (copy.sourceId == 'kw') throw Exception('版权下架');
          return 'http://ok/${copy.rid}';
        },
      );
      final v = await r.resolveBest(group());
      expect(v.url, 'http://ok/3');
      expect(v.copy.sourceId, 'kwts');
      expect(tried, ['kw', 'kwts']);
    });

    test('全挂时抛异常，绝不返回假地址', () async {
      final r = TrackResolver(
        sourceIds: ['wy', 'kw', 'kwts'],
        availabilityOf: (_) => 0.5,
        resolve: (copy) async => throw Exception('断了:${copy.sourceId}'),
      );
      await expectLater(r.resolveBest(group()), throwsA(isA<Exception>()));
    });
  });
}
