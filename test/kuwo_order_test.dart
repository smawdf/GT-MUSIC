import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/kuwo_catalog.dart';

Map<String, dynamic> row(int idx, String name, String rid) => {
  'index': idx,
  'rid': rid,
  'name': name,
  'duration': 0,
};

void main() {
  test('名字正序、音轨倒序：按音轨重排并重贴回目', () {
    // 实测 101176《白眉大侠》的形状：名字「第 1 集」贴在 580137 上，
    // 但 580137 的音频只有 11 秒，579818 的音频标签才是「白眉大侠0001」。
    final got = KuwoCatalog.fixReversedTracks([
      row(1, '第 1 集', '580137'),
      row(2, '第 2 集', '580136'),
      row(3, '第 3 集', '580135'),
    ]);

    expect(got.map((e) => e['rid']).toList(), ['580135', '580136', '580137']);
    expect(got.map((e) => e['name']).toList(), ['第 1 集', '第 2 集', '第 3 集']);
    expect(got.map((e) => e['index']).toList(), [1, 2, 3]);
  });

  test('名字倒序、音轨正序：同样归位', () {
    final got = KuwoCatalog.fixReversedTracks([
      row(1, '第 3 集', '580135'),
      row(2, '第 2 集', '580136'),
      row(3, '第 1 集', '580137'),
    ]);

    expect(got.map((e) => e['rid']).toList(), ['580135', '580136', '580137']);
    expect(got.map((e) => e['name']).toList(), ['第 1 集', '第 2 集', '第 3 集']);
  });

  test('名字与音轨同向时原样返回', () {
    final input = [
      row(1, '白眉大侠0001', '579818'),
      row(2, '白眉大侠0002', '579819'),
      row(3, '白眉大侠0003', '579820'),
    ];
    final got = KuwoCatalog.fixReversedTracks(input);

    expect(got.map((e) => e['rid']).toList(), ['579818', '579819', '579820']);
    expect(got.map((e) => e['name']).toList(), [
      '白眉大侠0001',
      '白眉大侠0002',
      '白眉大侠0003',
    ]);
  });

  test('回次读不出来时不动顺序', () {
    final got = KuwoCatalog.fixReversedTracks([
      row(1, '桃花女破周公', '580137'),
      row(2, '白宗巍坠楼', '580136'),
      row(3, '大保镖', '580135'),
    ]);

    expect(got.map((e) => e['rid']).toList(), ['580137', '580136', '580135']);
  });
}
