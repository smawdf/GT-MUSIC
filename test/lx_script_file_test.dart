// 文件导入：从「一堆选中的文件」到「并进脚本表的计划」。
//
// 这一层不碰文件系统和 UI，所以能在这里把每条拒收理由都钉死：体积上限是
// 防闪退的闸（混淆打包的脚本会把 QuickJS 进程弄死），后缀白名单是防用户
// 手滑选中图片，解析失败是防有人把 README 当成脚本存下来。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_script_file.dart';
import 'package:gt_listen/lx_script_store.dart';

const String scriptA = '''
/*!
 * @name 甲源
 * @version 1.0.0
 * @author alice
 */
globalThis.lx.on('request', async () => 'http://a')
''';

const String scriptA2 = '''
/*!
 * @name 甲源
 * @version 2.0.0
 * @author alice
 */
globalThis.lx.on('request', async () => 'http://a2')
''';

const String scriptB = '''
/*!
 * @name 乙源
 * @version 1.0.0
 * @author bob
 */
globalThis.lx.on('request', async () => 'http://b')
''';

LxScannedFile fileOf(String name, String text) =>
    LxScannedFile(name, utf8.encode(text));

void main() {
  group('后缀与体积', () {
    test('只认 js / mjs / txt，大小写不敏感', () {
      expect(LxScriptImport.acceptsName('甲源.js'), isTrue);
      expect(LxScriptImport.acceptsName('甲源.JS'), isTrue);
      expect(LxScriptImport.acceptsName('甲源.mjs'), isTrue);
      expect(LxScriptImport.acceptsName('甲源.txt'), isTrue);
      expect(LxScriptImport.acceptsName('甲源.json'), isFalse);
      expect(LxScriptImport.acceptsName('甲源'), isFalse);
      expect(LxScriptImport.acceptsName('甲源.'), isFalse);
    });

    test('选错了文件就明说，不要静默丢掉', () {
      final r = LxScriptImport.run(
        files: [
          const LxScannedFile('封面.png', <int>[1, 2, 3]),
        ],
        existing: const <LxScript>[],
      );
      expect(r.changed, 0);
      expect(r.total, 1);
      expect(r.skipped.single.fileName, '封面.png');
      expect(r.skipped.single.reason, contains('不是脚本文件'));
    });

    test('空文件与读不出来的文件都算跳过', () {
      final r = LxScriptImport.run(
        files: [const LxScannedFile('空.js', <int>[])],
        existing: const <LxScript>[],
      );
      expect(r.skipped.single.reason, contains('空文件'));
    });

    test('超过 512 KB 直接挡掉，并把体积念出来', () {
      final big = LxScannedFile(
        '混淆包.js',
        List<int>.filled(kLxScriptMaxBytes + 1, 0x20),
      );
      final r = LxScriptImport.run(files: [big], existing: const <LxScript>[]);
      expect(r.changed, 0);
      expect(r.skipped.single.reason, contains('512 KB'));
      expect(r.skipped.single.reason, contains('KB'));
    });

    test('刚好 512 KB 还是收进来（上限是闭区间）', () {
      final head = utf8.encode('/*!\n * @name 极限\n * @author x\n */\n');
      final padded = <int>[
        ...head,
        ...List<int>.filled(kLxScriptMaxBytes - head.length - 2, 0x20),
        ...utf8.encode('//'),
      ];
      expect(padded.length, kLxScriptMaxBytes);
      final r = LxScriptImport.run(
        files: [LxScannedFile('极限.js', padded)],
        existing: const <LxScript>[],
      );
      expect(r.changed, 1);
      expect(r.added.single, '极限');
    });
  });

  group('解析与合并', () {
    test('没有 @name 的文件不进表', () {
      final r = LxScriptImport.run(
        files: [fileOf('说明.txt', '这不是脚本，只是一段话。')],
        existing: const <LxScript>[],
      );
      expect(r.changed, 0);
      expect(r.skipped.single.reason, contains('@name'));
    });

    test('两个文件一次导进来，added 按名字记两条', () {
      final r = LxScriptImport.run(
        files: [fileOf('a.js', scriptA), fileOf('b.js', scriptB)],
        existing: const <LxScript>[],
      );
      expect(r.changed, 2);
      expect(r.added, <String>['甲源', '乙源']);
      expect(r.updated, isEmpty);
      expect(r.skipped, isEmpty);
      expect(r.scripts.length, 2);
      // 落进来的 raw 是文件正文，不是文件名。
      expect(r.scripts.first.raw, scriptA);
    });

    test('同一条脚本再导一次算更新，开关状态保留', () {
      final first = LxScript.parse(scriptA)!;
      final existing = LxScriptStore.setEnabled(
        LxScriptStore.upsert(const <LxScript>[], first),
        first.id,
        false,
      );
      final r = LxScriptImport.run(
        files: [fileOf('甲源.js', scriptA2)],
        existing: existing,
      );
      expect(r.changed, 1);
      expect(r.added, isEmpty);
      expect(r.updated.single, '甲源');
      expect(r.scripts.single.version, '2.0.0');
      expect(r.scripts.single.enabled, isFalse);
    });

    test('同一批里同一条出现两次，只算一条更新', () {
      final r = LxScriptImport.run(
        files: [fileOf('甲源.js', scriptA), fileOf('甲源-备份.js', scriptA2)],
        existing: const <LxScript>[],
      );
      expect(r.scripts.length, 1);
      expect(r.added, <String>['甲源']);
      expect(r.updated, <String>['甲源']);
      expect(r.scripts.single.raw, scriptA2);
    });

    test('坏字节不炸：解码不出的部分只影响注释，正文照常入库', () {
      final bytes = <int>[
        ...utf8.encode('/*!\n * @name 乱码源\n * @author x\n */\n// '),
        0xFF,
        0xFE,
        ...utf8.encode('\nglobalThis.lx.on()'),
      ];
      final r = LxScriptImport.run(
        files: [LxScannedFile('乱码.js', bytes)],
        existing: const <LxScript>[],
      );
      expect(r.changed, 1);
      expect(r.added.single, '乱码源');
    });

    test('一个文件都没有时是空结果，不是异常', () {
      final r = LxScriptImport.run(
        files: const <LxScannedFile>[],
        existing: const <LxScript>[],
      );
      expect(r.total, 0);
      expect(r.changed, 0);
      expect(r.skipped, isEmpty);
      expect(r.scripts, isEmpty);
    });
  });
}
