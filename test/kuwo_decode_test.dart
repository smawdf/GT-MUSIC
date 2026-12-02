import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/kuwo_catalog.dart';

void main() {
  group('decodeLoose：酷我的单引号 JSON', () {
    test('纯单引号键值能解出来', () {
      final m = KuwoCatalog.decodeLoose("{'a':'1','b':'白眉大侠'}");
      expect(m['a'], '1');
      expect(m['b'], '白眉大侠');
    });

    test('单引号键 + 双引号值，值里带撇号 —— 撇号不能被当成定界符', () {
      final m = KuwoCatalog.decodeLoose("{'name':\"it's ok\"}");
      expect(m['name'], "it's ok");
    });

    test('值里带转义双引号', () {
      final m = KuwoCatalog.decodeLoose(r"""{"say":"he said \"hi\""}""");
      expect(m['say'], 'he said "hi"');
    });

    test('前后夹着非 JSON 前缀也能取到对象', () {
      final m = KuwoCatalog.decodeLoose("var x = {'k':'v'};");
      expect(m['k'], 'v');
    });

    test('标准 JSON 直接走 jsonDecode，不做改写', () {
      final m = KuwoCatalog.decodeLoose('{"k":"v","n":3}');
      expect(m['k'], 'v');
      expect(m['n'], 3);
    });
  });
}
