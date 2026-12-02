import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';

/// 回目名净化：原始 name 常带书名/序号/回次壳，剥完若只剩壳字残渣，
/// 必须判为「没有独立标题」—— 宁可只显示「第 N 回」，也不吐垃圾副标题。
Map<String, dynamic> _rawDb() =>
    jsonDecode(File('assets/audio_db.json').readAsStringSync())
        as Map<String, dynamic>;

Episode _ep(String name) =>
    Episode(index: 1, rid: 'x', name: name, duration: 0);

void main() {
  group('cleanTitle 剥壳', () {
    test('书名藏在序号后面要一起剥掉', () {
      // 「002龙虎风云会」先剥数字才露出书名，只剥一遍会把书名当回目名。
      expect(_ep('002龙虎风云会').cleanTitle('龙虎风云会'), '');
      expect(_ep('薛家将101集').cleanTitle('薛家将'), '');
    });

    test('裸「N集」残渣不算标题', () {
      expect(_ep('第1集').cleanTitle('三侠剑'), '');
      expect(_ep('白眉大侠0001').cleanTitle('白眉大侠'), '');
      expect(_ep('乱世枭雄 第485集（完）').cleanTitle('乱世枭雄'), '');
    });

    test('运营语不算标题', () {
      expect(_ep('龙虎风云会001集（欢迎订阅）').cleanTitle('龙虎风云会'), '');
    });

    test('书名错字变体也不算标题', () {
      // 库里书名叫「大唐侠女」，条目写成「大唐女侠02」—— 不能显示成回目名。
      expect(_ep('大唐女侠02').cleanTitle('大唐侠女'), '');
    });

    test('真实回目名完整保留', () {
      expect(
        _ep('《岳飞传》 第1回 抗金兵朝廷恩科 五兄弟进京赶考').cleanTitle('岳飞传'),
        '抗金兵朝廷恩科 五兄弟进京赶考',
      );
      expect(_ep('003 大破冲霄楼').cleanTitle('三侠剑'), '大破冲霄楼');
      expect(_ep('第12回 走马取金堤（上）').cleanTitle('隋唐演义'), '走马取金堤');
    });
  });

  test('全库回目名不产出残渣副标题', () {
    final junk = <String>[];
    for (final entry in _rawDb().entries) {
      final book = BookAudio.fromJson(
        entry.key,
        entry.value as Map<String, dynamic>,
      );
      for (final ep in book.episodes) {
        final t = ep.cleanTitle(book.title);
        if (t.isEmpty) continue;
        final han = RegExp(r'[\u4e00-\u9fff]').allMatches(t).length;
        if (han < 2 || RegExp(r'^[集回讲]').hasMatch(t) || t == book.title) {
          junk.add('${book.title}/${ep.name} -> $t');
        }
      }
    }
    expect(junk, isEmpty, reason: junk.take(5).join(' ｜ '));
  });

  test('有真回目名的书不被误伤（岳飞传 199 回全部保留）', () {
    final raw = _rawDb();
    final book = BookAudio.fromJson('b5', raw['b5'] as Map<String, dynamic>);
    final named = book.episodes
        .where((e) => e.cleanTitle(book.title).isNotEmpty)
        .length;
    expect(named, 199);
  });

  test('书名回显型书目一条副标题都不留', () {
    final raw = _rawDb();
    // b8 龙虎风云会 / b9 薛家将 / b12 大唐侠女 的原始名全是「书名+序号」。
    for (final id in const ['b8', 'b9', 'b12']) {
      final book = BookAudio.fromJson(id, raw[id] as Map<String, dynamic>);
      final named = book.episodes
          .map((e) => e.cleanTitle(book.title))
          .where((t) => t.isNotEmpty)
          .toList();
      expect(named, isEmpty, reason: '$id 残留：${named.take(3).join('、')}');
    }
  });

  group('通知大标题', () {
    test('纯数字回目补成「第N回」——超级岛不能只显示一个「1」', () {
      expect(_ep('1').notifyTitle, '第1回');
      expect(_ep('12').notifyTitle, '第12回');
    });

    test('本身有内容的回目原样保留', () {
      expect(_ep('第13回 白眉大侠').notifyTitle, '第13回 白眉大侠');
      expect(_ep('01 白眉大侠').notifyTitle, '01 白眉大侠');
    });

    test('上游没给名字时用库内序号，不是空标题', () {
      expect(_ep('').notifyTitle, '第1回');
    });
  });

  test('估算时长只有一个来源', () {
    // 首页与回目表曾各用一个常量（1500 / 1611），同一部书出现两个总时长。
    expect(kEpisodeEstimateSeconds, 1500);
  });
}
