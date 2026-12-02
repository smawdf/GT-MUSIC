// LX 脚本元数据与落盘的契约。
//
// 两条不许悄悄变坏的：
//   1. 脚本 id 只跟着「名字 + 作者」走 —— 改注释、升版本号都不能换身份，
//      否则用户升级脚本会丢掉启用状态；
//   2. 落盘数据坏了只丢坏的那一条，别让整张脚本表消失。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_script_store.dart';

const String sampleScript = '''
/*!
 * @name 某源
 * @description 支持 kg / wy
 * @version 1.2.0
 * @author somebody
 * @repository https://github.com/example/lx
 */
const axios = () => {}
globalThis.lx.on('request', async ({ source, action, info }) => 'http://x')
''';

const String sampleScriptV2 = '''
/*!
 * @name 某源
 * @version 2.0.0
 * @author somebody
 */
globalThis.lx.on('request', async () => 'http://y')
''';

void main() {
  group('头部解析', () {
    test('读出名字、版本、作者、主页', () {
      final script = LxScript.parse(sampleScript);
      expect(script, isNotNull);
      expect(script!.name, '某源');
      expect(script.description, '支持 kg / wy');
      expect(script.version, '1.2.0');
      expect(script.author, 'somebody');
      expect(script.homepage, 'https://github.com/example/lx');
      expect(script.raw, sampleScript);
      expect(script.enabled, isTrue);
    });

    test('没有 @name 就不算合法脚本', () {
      expect(LxScript.parse('console.log(1)'), isNull);
      expect(LxScript.parse('/* @version 1.0 */'), isNull);
      expect(LxScript.parse(''), isNull);
    });

    test('id 只跟名字和作者有关：升版本不变，换作者才变', () {
      final a = LxScript.parse(sampleScript)!;
      final b = LxScript.parse(sampleScriptV2)!;
      expect(b.id, a.id);
      expect(LxScript.idOf(name: '某源', author: 'somebody'), a.id);
      expect(LxScript.idOf(name: '某源', author: '另一个人'), isNot(a.id));
    });

    test('subtitle 缺字段就少念', () {
      expect(LxScript.parse(sampleScript)!.subtitle, 'somebody · v1.2.0');
      final onlyName = LxScript.parse('/* @name 甲 */')!;
      expect(onlyName.subtitle, '');
    });
  });

  group('落盘', () {
    test('编解码走一圈不变样', () {
      final script = LxScript.parse(sampleScript)!;
      final list = <LxScript>[script];
      final back = LxScriptStore.decode(LxScriptStore.encode(list));
      expect(back.length, 1);
      expect(back.first.id, script.id);
      expect(back.first.raw, script.raw);
      expect(back.first.enabled, isTrue);
    });

    test('坏数据不炸：坏 JSON 当空表，坏条目只丢那一条', () {
      expect(LxScriptStore.decode(null), isEmpty);
      expect(LxScriptStore.decode('  '), isEmpty);
      expect(LxScriptStore.decode('{'), isEmpty);
      expect(LxScriptStore.decode('"a"'), isEmpty);

      final good = LxScript.parse(sampleScript)!.toJson();
      final raw = '[{"name":"缺源码"},${_json(good)},123]';
      final back = LxScriptStore.decode(raw);
      expect(back.length, 1);
      expect(back.first.name, '某源');
    });

    test('同 id 只留一条', () {
      final one = LxScript.parse(sampleScript)!.toJson();
      final back = LxScriptStore.decode('[${_json(one)},${_json(one)}]');
      expect(back.length, 1);
    });

    test('upsert 覆盖内容但保留启用状态', () {
      final v1 = LxScript.parse(sampleScript)!;
      final list = LxScriptStore.setEnabled(<LxScript>[v1], v1.id, false);
      expect(list.first.enabled, isFalse);

      final v2 = LxScript.parse(sampleScriptV2)!;
      final merged = LxScriptStore.upsert(list, v2);
      expect(merged.length, 1);
      expect(merged.first.version, '2.0.0');
      expect(merged.first.enabled, isFalse, reason: '升级脚本不该把用户关掉的开关重新打开');
    });

    test('新增、删除、开关', () {
      final a = LxScript.parse(sampleScript)!;
      const bRaw =
          "/*\n * @name 乙\n * @author 某人\n */\nglobalThis.lx.on('request', async () => 1)";
      final b = LxScript.parse(bRaw)!;
      var list = LxScriptStore.upsert(const <LxScript>[], a);
      list = LxScriptStore.upsert(list, b);
      expect(list.length, 2);

      list = LxScriptStore.setEnabled(list, b.id, false);
      expect(list.last.enabled, isFalse);

      list = LxScriptStore.remove(list, a.id);
      expect(list.length, 1);
      expect(list.single.id, b.id);
    });
  });
}

String _json(Map<String, Object?> json) => jsonEncode(json);
