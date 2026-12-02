import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 备份/恢复的契约：只搬「设置」，不搬「数据」，粘什么进来都不许抛。
///
/// 这几条一旦松掉就会以最难受的方式出问题 —— 恢复一份设置，把用户听到第几集
/// 的断点覆盖掉，或者把别人机器上的音源统计搬过来直接判某个源已死。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const backup = SettingsBackup();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<Map<String, Object?>> decode(String body) async =>
      Map<String, Object?>.from(jsonDecode(body) as Map);

  test('同时播放开关可备份恢复，错误类型不会覆盖现有选择', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('set.allowAudioMixing', true);
    final body = await backup.exportJson();
    final exported = (await decode(body))['prefs']! as Map;
    expect(exported['set.allowAudioMixing'], isTrue);

    await prefs.setBool('set.allowAudioMixing', false);
    final result = await backup.applyJson(body);
    expect(result.ok, isTrue);
    expect(prefs.getBool('set.allowAudioMixing'), isTrue);

    final invalid = await backup.applyJson(
      jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {'set.allowAudioMixing': 'false'},
      }),
    );
    expect(invalid.skipped, 1);
    expect(prefs.getBool('set.allowAudioMixing'), isTrue);
  });

  group('导出', () {
    test('只导出白名单里的设置键，数据键一律不出现', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'set.autoResume': false,
        'pref.speed': 1.25,
        'pref.lyricScale': 1.15,
        'pref.lyricAlign': 'left',
        'pref.lyricFont': 'serif',
        'skin.glass': false,
        // 下面四个都是「数据」，不该进备份。
        'pb.book': 'e123',
        'pb.ep': 7,
        'pb.pos': 321,
        'listen.history': '[]',
        'fav.books': <String>['e1'],
        'src.kw1.ok': 9,
      });

      final body = await backup.exportJson();
      final prefs = Map<String, Object?>.from(
        (await decode(body))['prefs']! as Map,
      );

      expect(prefs['set.autoResume'], false);
      expect(prefs['pref.speed'], 1.25);
      expect(prefs['pref.lyricScale'], 1.15);
      expect(prefs['pref.lyricAlign'], 'left');
      expect(prefs['pref.lyricFont'], 'serif');
      expect(prefs['skin.glass'], false);
      expect(prefs.containsKey('pb.book'), isFalse);
      expect(prefs.containsKey('pb.ep'), isFalse);
      expect(prefs.containsKey('listen.history'), isFalse);
      expect(prefs.containsKey('fav.books'), isFalse);
      expect(prefs.containsKey('src.kw1.ok'), isFalse);
    });

    test('顶层带 app / version / savedAt，savedAt 用注入的时钟', () async {
      final body = await backup.exportJson(
        now: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final map = await decode(body);
      expect(map['app'], 'gt_listen');
      expect(map['version'], 1);
      expect(map['savedAt'], 1700000000000);
    });

    test('一个键都没有时导出仍然是合法 JSON，prefs 是空对象', () async {
      final body = await backup.exportJson();
      final prefs = (await decode(body))['prefs']! as Map;
      expect(prefs, isEmpty);
    });
  });

  group('恢复', () {
    test('正常恢复：写回值，计数等于键数', () async {
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{
            'set.autoResume': false,
            'pref.speed': 1.5,
            'app.theme_mode': 'dark',
          },
        }),
      );

      expect(result.ok, isTrue);
      expect(result.applied, 3);
      expect(result.skipped, 0);
      expect(result.unknown, 0);
      expect(result.message, '已恢复 3 项设置');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('set.autoResume'), isFalse);
      expect(prefs.getDouble('pref.speed'), 1.5);
      expect(prefs.getString('app.theme_mode'), 'dark');
    });

    test('prefs 段里不在白名单的键只计入 unknown，不会被写进去', () async {
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{'src.kw1.ok': 9, 'set.crossFade': true},
        }),
      );

      expect(result.unknown, 1);
      expect(result.applied, 1);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('src.kw1.ok'), isNull);
    });

    test('类型非法（对象/混合数组）计入 skipped', () async {
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{
            'set.autoResume': <String, Object>{'v': 1},
            'fav.books': <Object>[1, 2],
            'skin.accent': 42,
          },
        }),
      );

      expect(result.applied, 1);
      expect(result.skipped, 1);
      // fav.books 不在白名单里，先被判 unknown；类型检查只在白名单内做。
      expect(result.unknown, 1);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('skin.accent'), 42);
    });
  });

  group('整段拒绝', () {
    test('空串与非法 JSON 都返回 error，且不写任何键', () async {
      final empty = await backup.applyJson('   ');
      expect(empty.ok, isFalse);
      expect(empty.message, '剪贴板是空的');

      final broken = await backup.applyJson('{不是 json');
      expect(broken.ok, isFalse);
      expect(broken.applied, 0);
      expect(broken.message, '不是有效的 JSON');
    });

    test('app 标记不对就拒绝', () async {
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'other_app',
          'version': 1,
          'prefs': <String, Object>{'set.autoResume': true},
        }),
      );
      expect(result.ok, isFalse);
      expect(result.message, '不是 gt_music 的设置备份');
    });

    test('版本过新就拒绝（新版本可能改了某个键的含义）', () async {
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{'app': 'gt_listen', 'version': 3}),
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('v3'));
    });

    test('缺少 version 或 prefs 都拒绝', () async {
      final noVersion = await backup.applyJson(
        jsonEncode(<String, Object>{'app': 'gt_listen'}),
      );
      expect(noVersion.message, '备份缺少版本号');

      final noPrefs = await backup.applyJson(
        jsonEncode(<String, Object>{'app': 'gt_listen', 'version': 1}),
      );
      expect(noPrefs.message, '备份里没有设置内容');
    });
  });

  group('内容数据', () {
    test('导出把断点/收藏/历史/音乐库放进 content 段，运行统计不外泄', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pb.book': 'e123',
        'pb.ep': 7,
        'pb.pos': 321,
        'fav.books': <String>['e1', 'e2'],
        'listen.history': '[]',
        'library.liked': <String>['wy:1'],
        'src.kw1.ok': 9,
        'acct.sessions': '{"v":1}',
        'set.crossFade': true,
      });

      final map = await decode(await backup.exportJson());
      final content = Map<String, Object?>.from(map['content']! as Map);
      expect(content['pb.book'], 'e123');
      expect(content['pb.ep'], 7);
      expect(content['pb.pos'], 321);
      expect(content['fav.books'], <String>['e1', 'e2']);
      expect(content['library.liked'], <String>['wy:1']);
      expect(content.containsKey('src.kw1.ok'), isFalse);
      expect(content.containsKey('acct.sessions'), isFalse);
      // 设置键也不能混进 content 段。
      expect(content.containsKey('set.crossFade'), isFalse);
      expect((map['prefs']! as Map)['set.crossFade'], isTrue);
    });

    test('恢复写回内容数据，计数单独报', () async {
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{'set.crossFade': false},
          'content': <String, Object>{
            'pb.book': 'e9',
            'pb.pos': 55,
            'fav.books': <String>['e9'],
            'src.kw1.ok': 1,
          },
        }),
      );

      expect(result.ok, isTrue);
      expect(result.applied, 1);
      expect(result.content, 3);
      expect(result.unknown, 1);
      expect(result.message, '已恢复 1 项设置 · 3 项内容数据 · 忽略 1 项未知设置');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('pb.book'), 'e9');
      expect(prefs.getInt('pb.pos'), 55);
      expect(prefs.getStringList('fav.books'), <String>['e9']);
      expect(prefs.getInt('src.kw1.ok'), isNull);
    });

    test('旧版备份没有 content 段：只恢复设置，不把本机内容清空', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pb.book': 'keep',
        'pb.pos': 12,
      });
      final result = await backup.applyJson(
        jsonEncode(<String, Object>{
          'app': 'gt_listen',
          'version': 1,
          'prefs': <String, Object>{'set.crossFade': false},
        }),
      );
      expect(result.content, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('pb.book'), 'keep');
      expect(prefs.getInt('pb.pos'), 12);
    });
  });
}
