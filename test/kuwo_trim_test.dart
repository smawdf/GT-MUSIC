import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/kuwo_catalog.dart';

Map<String, dynamic> _t(String name, int duration) => <String, dynamic>{
  'name': name,
  'duration': '$duration',
  'rid': '1',
};

void main() {
  group('trimBumpers：只掐两头的短导流音', () {
    test('末尾一条 60 秒且读不出回次 —— 掐掉', () {
      final rows = [
        _t('三侠剑_001', 1500),
        _t('三侠剑_002', 1499),
        _t('搜索单田芳，收听更多经典评书', 42),
      ];
      final out = KuwoCatalog.trimBumpers(rows);
      expect(out.length, 2);
      expect(out.last['name'], '三侠剑_002');
    });

    test('首条读不出回次但有 1507 秒 —— 是正文，必须留', () {
      final rows = [
        _t('单田芳经典评书——《三侠剑》', 1507),
        _t('三侠剑_002', 1499),
        _t('搜索单田芳，收听更多经典评书', 42),
      ];
      final out = KuwoCatalog.trimBumpers(rows);
      expect(out.length, 2);
      expect(out.first['name'], '单田芳经典评书——《三侠剑》');
    });

    test('中间的短片不碰', () {
      final rows = [_t('三侠剑_001', 1500), _t('片花', 30), _t('三侠剑_002', 1499)];
      final out = KuwoCatalog.trimBumpers(rows);
      expect(out.length, 3);
    });

    test('时长未知（0）不当作导流音', () {
      final rows = [_t('某段', 0), _t('三侠剑_001', 1500)];
      final out = KuwoCatalog.trimBumpers(rows);
      expect(out.length, 2);
    });

    test('整本都短就原样返回，不掐成空', () {
      final rows = [_t('甲', 30), _t('乙', 20)];
      final out = KuwoCatalog.trimBumpers(rows);
      expect(out.length, 2);
    });
  });
}
