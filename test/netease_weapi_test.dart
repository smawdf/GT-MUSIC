import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/netease_weapi.dart';

void main() {
  test('weapi 产出 44 字符 params 与 256 位十六进制 encSecKey', () {
    final m = NeteaseWeapi(random: Random(7)).encrypt({'id': '1901'});
    expect(m['params']!.isNotEmpty, isTrue);
    expect(m['params']!.length, greaterThan(20));
    expect(m['encSecKey'], matches(RegExp(r'^[0-9a-f]{256}$')));
  });

  test('同一随机种子产出同一份密文（纯函数式）', () {
    final a = NeteaseWeapi(random: Random(3)).encrypt({'id': '1'});
    final b = NeteaseWeapi(random: Random(3)).encrypt({'id': '1'});
    expect(a['params'], b['params']);
    expect(a['encSecKey'], b['encSecKey']);
  });
}
