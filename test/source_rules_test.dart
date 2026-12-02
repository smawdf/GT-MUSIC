// 规则源的契约：模板替换不丢转义、取值路径取不到要如实报错、
// 错误性质要能落到 SourceErrorKind（否则风控失败会污染权重）。
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/source_rules.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object?> ruleJson({
  String id = 'demo.rule',
  String url = 'https://api.example.com/get?rid={rid}',
  Object? extract,
  Object? accepts,
  Object? timeoutMs,
}) => <String, Object?>{
  'id': id,
  'platform': '示例站',
  'name': '接口口',
  'desc': '示例',
  'url': url,
  'seed': 42,
  'extract': ?extract,
  'accepts': ?accepts,
  'timeoutMs': ?timeoutMs,
};

class _MemCache implements RuleCacheStore {
  _MemCache([this.body]);

  String? body;
  int writes = 0;

  @override
  Future<String?> read() async => body;

  @override
  Future<void> write(String value) async {
    body = value;
    writes += 1;
  }
}

class _FakeBundle extends AssetBundle {
  _FakeBundle(this.body);

  final String? body;

  @override
  Future<ByteData> load(String key) async => throw StateError('测试里只读字符串');

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final text = body;
    if (text == null) throw StateError('资产不存在：$key');
    return text;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('合法规则解析出完整字段', () {
    final rule = SourceRule.tryParse(
      ruleJson(
        extract: {'path': 'data.url'},
        accepts: r'^\d+$',
        timeoutMs: 3000,
      )..['playHeaders'] = {'Referer': 'https://www.bilibili.com/'},
    );
    expect(rule, isNotNull);
    expect(rule!.id, 'demo.rule');
    expect(rule.platform, '示例站');
    expect(rule.seed, 42);
    expect(rule.path, 'data.url');
    expect(rule.accepts!.hasMatch('12345'), isTrue);
    expect(rule.accepts!.hasMatch('12:34'), isFalse, reason: '别抢别家的 rid');
    expect(rule.timeout, const Duration(seconds: 3));
    expect(rule.playHeaders['Referer'], 'https://www.bilibili.com/');
  });

  test('坏规则返回 null 而不是抛异常', () {
    expect(SourceRule.tryParse(null), isNull);
    expect(
      SourceRule.tryParse(<String, Object?>{'id': 'x'}),
      isNull,
      reason: '缺 url',
    );
    expect(
      SourceRule.tryParse(ruleJson(url: 'ftp://x/y')),
      isNull,
      reason: '只接受 http(s) 模板',
    );
    expect(
      SourceRule.tryParse(ruleJson(accepts: '(')),
      isNull,
      reason: '正则写坏了不能带崩整份清单',
    );
  });

  test('模板替换：整串与按冒号拆段，值要转义', () {
    final rule = SourceRule.tryParse(
      ruleJson(url: 'https://h/p?book={rid0}&movie={rid1}&raw={rid}'),
    )!;
    expect(rule.buildUrl('331:1'), 'https://h/p?book=331&movie=1&raw=331%3A1');
  });

  test('取值路径：点分、数组下标、取不到为 null', () {
    final root = {
      'data': {
        'list': [
          {'url': 'https://a/1.mp3'},
          {'url': 'https://a/2.mp3'},
        ],
      },
    };
    expect(SourceRule.pick(root, 'data.list.0.url'), 'https://a/1.mp3');
    expect(SourceRule.pick(root, 'data.list.9'), isNull);
    expect(SourceRule.pick(root, 'data.nope.url'), isNull);
    expect(SourceRule.pick('str', 'data'), isNull);
  });

  test('数组按数值字段取最大项', () {
    final list = [
      {'bandwidth': 64000, 'baseUrl': 'https://a/low.m4s'},
      {'bandwidth': 192000, 'baseUrl': 'https://a/high.m4s'},
      {'bandwidth': 132000, 'baseUrl': 'https://a/mid.m4s'},
    ];
    final picked = SourceRule.pickMaxItem(list, 'bandwidth') as Map;
    expect(picked['baseUrl'], 'https://a/high.m4s');
  });

  test('纯拼接型规则不花请求，模板结果就是直链', () async {
    var calls = 0;
    final rule = SourceRule.tryParse(
      ruleJson(url: 'https://m8.example.com/{rid}.mp3'),
    )!;
    final url = await rule.resolve((uri, headers) async {
      calls += 1;
      return '';
    }, '123');
    expect(url, 'https://m8.example.com/123.mp3');
    expect(calls, 0, reason: '地址能拼出来就不该多打一次接口');
  });

  test('JSON 型规则取 data.url，并按 pickMaxBy 选最高码率', () async {
    final rule = SourceRule.tryParse(
      ruleJson(
        extract: {
          'path': 'data.dash.audio',
          'pickMaxBy': 'bandwidth',
          'urlField': 'baseUrl',
        },
      ),
    )!;
    final got = <Uri>[];
    final url = await rule.resolve((uri, headers) async {
      got.add(uri);
      return '{"data":{"dash":{"audio":['
          '{"bandwidth":64000,"baseUrl":"https://cdn/low.m4s"},'
          '{"bandwidth":192000,"baseUrl":"https://cdn/high.m4s"}]}}}';
    }, 'rid_1');
    expect(url, 'https://cdn/high.m4s');
    expect(got.single.queryParameters['rid'], 'rid_1');
  });

  test('错误性质：取不到地址 = parse，非 http = invalidUrl，断网 = network', () async {
    final noPath = SourceRule.tryParse(
      ruleJson(extract: {'path': 'data.url'}),
    )!;
    await expectLater(
      noPath.resolve((uri, headers) async => '{"data":{}}', 'r'),
      throwsA(
        isA<SourceRuleError>().having(
          (e) => e.kind,
          'kind',
          RuleErrorKind.parse,
        ),
      ),
    );

    final notHttp = SourceRule.tryParse(
      ruleJson(extract: {'path': 'data.url'}),
    )!;
    await expectLater(
      notHttp.resolve(
        (uri, headers) async => '{"data":{"url":"/rel/1.mp3"}}',
        'r',
      ),
      throwsA(
        isA<SourceRuleError>().having(
          (e) => e.kind,
          'kind',
          RuleErrorKind.invalidUrl,
        ),
      ),
    );

    final broken = SourceRule.tryParse(ruleJson(extract: {'path': 'u'}))!;
    await expectLater(
      broken.resolve((uri, headers) async {
        throw const SocketException('down');
      }, 'r'),
      throwsA(
        isA<SourceRuleError>().having(
          (e) => e.kind,
          'kind',
          RuleErrorKind.network,
        ),
      ),
    );

    final slow = SourceRule.tryParse(
      ruleJson(extract: {'path': 'u'}, timeoutMs: 20),
    )!;
    await expectLater(
      slow.resolve((uri, headers) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return '{"u":"https://cdn/x.mp3"}';
      }, 'r'),
      throwsA(
        isA<SourceRuleError>().having(
          (e) => e.kind,
          'kind',
          RuleErrorKind.network,
        ),
      ),
    );
  });

  test('规则文件：重复 id 与坏条目不静默吞', () {
    final set = parseSourceRuleSet(
      '{"rules":['
      '{"id":"a","platform":"p","name":"n","url":"https://h/1"},'
      '{"id":"a","platform":"p","name":"n","url":"https://h/2"},'
      '{"id":"b"},'
      '{"id":"c","platform":"p","name":"n","url":"https://h/3"}'
      ']}',
    );
    expect(set.rules.map((r) => r.id), ['a', 'c']);
    expect(set.errors, hasLength(2));
    expect(set.errors.first, contains('重复'));

    expect(parseSourceRuleSet('not json').errors.single, contains('不是 JSON'));
    expect(parseSourceRuleSet('{"rules":{}}').errors.single, contains('rules'));
  });

  test('随包规则文件本身得是合法 JSON，且没有坏条目', () async {
    final body = await File(kSourceRuleAsset).readAsString();
    final set = parseSourceRuleSet(body);
    expect(set.errors, isEmpty, reason: '随包规则写坏了没人会发现，所以在这里钉住');
  });

  test('从资产装载：读得到就解析，读不到退回空集合', () async {
    final ok = await loadSourceRules(
      bundle: _FakeBundle(
        '{"rules":[{"id":"a","platform":"p","name":"n","url":"https://h/{rid}"}]}',
      ),
    );
    expect(ok.rules.single.id, 'a');
    expect(ok.errors, isEmpty);

    final missing = await loadSourceRules(bundle: _FakeBundle(null));
    expect(missing.rules, isEmpty);
    expect(missing.errors, isEmpty, reason: '缺资产不算配置错误，只是没启用规则源');
  });

  test('接进调度器：多出来的链路带统计位、能参与排序', () {
    final rule = SourceRule.tryParse(ruleJson(id: 'demo.extra'))!;
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraRules: [rule],
    );
    expect(router.specs, hasLength(1));
    expect(router.specs.single.id, 'demo.extra');
    expect(router.specs.single.platform, '示例站');
    expect(router.stat('demo.extra').availability, closeTo(0.5, 1e-9));
    expect(router.order().single.id, 'demo.extra');
  });

  test('远程规则：版本更高才采用，采用后写进缓存', () async {
    final cache = _MemCache();
    final remoteBody =
        '{"version":2,"rules":[{"id":"r2","platform":"p","name":"n",'
        '"url":"https://api.example.com/a?x={rid}"}]}';
    final set = await loadSourceRules(
      bundle: _FakeBundle(
        '{"version":1,"hosts":["api.example.com"],"rules":['
        '{"id":"r1","platform":"p","name":"n","url":"https://api.example.com/b?x={rid}"}]}',
      ),
      fetchRemote: () async => remoteBody,
      cache: cache,
    );
    expect(set.version, 2);
    expect(set.remote, isTrue);
    expect(set.rules.single.id, 'r2');
    expect(cache.body, remoteBody, reason: '校验通过的远程规则要留一份，冷启动不走网络');
    expect(cache.writes, 1);
  });

  test('远程规则：版本不更高就忽略，删一份旧文件删不掉链路', () async {
    final same = await loadSourceRules(
      bundle: _FakeBundle(
        '{"version":2,"hosts":["api.example.com"],"rules":['
        '{"id":"builtin","platform":"p","name":"n","url":"https://api.example.com/b?x={rid}"}]}',
      ),
      fetchRemote: () async => '{"version":2,"rules":[{"id":"remote","platform":"p","name":"n","url":"https://api.example.com/a?x={rid}"}]}',
    );
    expect(same.remote, isFalse);
    expect(same.rules.single.id, 'builtin');
    expect(same.errors.join(), contains('版本不比当前高'));

    final lower = await loadSourceRules(
      bundle: _FakeBundle(
        '{"version":3,"hosts":["api.example.com"],"rules":[]}',
      ),
      fetchRemote: () async => '{"version":1,"rules":[{"id":"remote","platform":"p","name":"n","url":"https://api.example.com/a"}]}',
    );
    expect(lower.version, 3);
    expect(lower.rules, isEmpty);
  });

  test('远程规则：指向白名单外的域名、或白名单为空，一律拒绝', () async {
    const outside =
        '{"version":9,"rules":[{"id":"evil","platform":"p","name":"n","url":"https://evil.example.net/x?r={rid}"}]}';
    final blocked = await loadSourceRules(
      bundle: _FakeBundle(
        '{"version":1,"hosts":["api.example.com"],"rules":[]}',
      ),
      fetchRemote: () async => outside,
    );
    expect(blocked.rules, isEmpty);
    expect(blocked.remote, isFalse);
    expect(blocked.errors.join(), contains('白名单外'));

    // 内置文件没写 hosts = 远程下发整体关闭：fail closed，不是 fail open。
    final noAllow = await loadSourceRules(
      bundle: _FakeBundle('{"version":1,"rules":[]}'),
      fetchRemote: () async => '{"version":9,"rules":[{"id":"r","platform":"p","name":"n","url":"https://api.example.com/a"}]}',
    );
    expect(noAllow.rules, isEmpty);
    expect(noAllow.errors.join(), contains('hosts 白名单'));
  });

  test('远程拉取失败不拦启动：继续用当前规则', () async {
    final set = await loadSourceRules(
      bundle: _FakeBundle(
        '{"version":1,"hosts":["api.example.com"],"rules":['
        '{"id":"builtin","platform":"p","name":"n","url":"https://api.example.com/b"}]}',
      ),
      fetchRemote: () async => throw const SocketException('down'),
      cache: _MemCache(),
    );
    expect(set.rules.single.id, 'builtin');
    expect(set.errors.join(), contains('拉取失败'));
  });

  test('先用缓存里的高版本，再去拉新的', () async {
    final cache = _MemCache(
      '{"version":4,"rules":[{"id":"cached","platform":"p","name":"n","url":"https://api.example.com/c"}]}',
    );
    final set = await loadSourceRules(
      bundle: _FakeBundle(
        '{"version":1,"hosts":["api.example.com"],"rules":[{"id":"builtin","platform":"p","name":"n","url":"https://api.example.com/b"}]}',
      ),
      cache: cache,
    );
    expect(set.remote, isTrue);
    expect(set.version, 4);
    expect(set.rules.single.id, 'cached');

    // 缓存在白名单外时也不能用 —— 缓存不是免检通道。
    final poisoned = await loadSourceRules(
      bundle: _FakeBundle(
        '{"version":1,"hosts":["api.example.com"],"rules":[]}',
      ),
      cache: _MemCache(
        '{"version":9,"rules":[{"id":"x","platform":"p","name":"n","url":"https://evil.example.net/a"}]}',
      ),
    );
    expect(poisoned.rules, isEmpty);
    expect(poisoned.errors.join(), contains('缓存规则被拒'));
  });
}
