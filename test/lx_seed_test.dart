import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_seed.dart';

LxScript script(String name, {String author = 'a', String raw = 'x'}) =>
    LxScript(
      id: LxScript.idOf(name: name, author: author),
      name: name,
      author: author,
      raw: raw,
    );

/// 只认我们那十二个文件名的假 AssetBundle：其余路径抛异常，顺带验证
/// 「单个资产读失败不影响其它」。
class _FakeBundle extends AssetBundle {
  _FakeBundle(this.files);
  final Map<String, String> files;

  @override
  Future<ByteData> load(String key) async {
    final text = files[key];
    if (text == null) throw StateError('no asset $key');
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final text = files[key];
    if (text == null) throw StateError('no asset $key');
    return text;
  }
}

String header(String name, {String author = '某作者', String version = '1.0.0'}) =>
    '/*!\n * @name $name\n * @author $author\n * @version $version\n */\nvar x = 1;';

void main() {
  group('LxSeed.merge', () {
    test('把还没有的并进尾部，顺序不变', () {
      final current = [script('甲'), script('乙')];
      final bundled = [script('丙'), script('丁')];
      final out = LxSeed.merge(current, bundled);
      expect(out.map((e) => e.name), ['甲', '乙', '丙', '丁']);
    });

    test('同 id 但正文变了：换新正文，沿用用户的启用状态', () {
      final mine = LxScript(
        id: LxScript.idOf(name: '墨澜聚合音源', author: '白姬9527'),
        name: '墨澜聚合音源',
        author: '白姬9527',
        version: '2.3.4',
        raw: '老版本',
        enabled: false,
      );
      final fresh = LxScript(
        id: mine.id,
        name: '墨澜聚合音源',
        author: '白姬9527',
        version: '2.3.5',
        raw: '新版本',
      );
      final out = LxSeed.merge([mine], [fresh]);
      expect(out.length, 1);
      expect(out.single.raw, '新版本');
      expect(out.single.version, '2.3.5');
      // 用户关掉的那条不该因为升级被强行打开。
      expect(out.single.enabled, isFalse);
    });

    test('同 id 且正文一模一样：一个字都不碰', () {
      final mine = script('甲', author: '我', raw: '一样');
      final current = <LxScript>[mine];
      final out = LxSeed.merge(current, [script('甲', author: '我', raw: '一样')]);
      expect(identical(out, current), isTrue);
    });

    test('一个都加不进去时原样返回同一个实例（省一次写盘）', () {
      final current = [script('甲')];
      expect(identical(LxSeed.merge(current, [script('甲')]), current), isTrue);
    });
  });

  group('LxSeed.readBundled', () {
    test('读得到名字的留下，坏的与缺文件的跳过', () async {
      final bundle = _FakeBundle({
        'assets/lx/scripts/changqing-svip.js': header('长青SVIP音源'),
        'assets/lx/scripts/fish-music.js': header('fish_music'),
        'assets/lx/scripts/ikun-music-source.js': 'var x = 1; // 没有头部',
      });
      final out = await LxSeed.readBundled(bundle: bundle);
      expect(out.map((e) => e.name), ['长青SVIP音源', 'fish_music']);
    });
  });
}
