import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';

/// 数据自检：库里 index 是「第几个文件」，回次来自上游名字，两者可能不等。
/// 岳飞传上游缺第 13 回（rid 188/189 是同一回重复上传），库里 index 13 起
/// 的文件其实是第 14 回 —— 界面若直接印 index，从缺口处开始整体少 1，
/// 用户听到的就是「选集和内容对不上」。这组用例把这类退化钉死。
Map<String, dynamic> _rawDb() =>
    jsonDecode(File('assets/audio_db.json').readAsStringSync())
        as Map<String, dynamic>;

BookAudio _book(String id, Map<String, dynamic> db) =>
    BookAudio.fromJson(id, db[id] as Map<String, dynamic>);

void main() {
  final db = _rawDb();

  group('audio_db 结构', () {
    test('每部书的 index 连续且从 1 开始', () {
      for (final id in db.keys) {
        final b = _book(id, db);
        for (var i = 0; i < b.episodes.length; i++) {
          expect(
            b.episodes[i].index,
            i + 1,
            reason: '$id 第 $i+1 个文件的 index 不连续',
          );
        }
      }
    });

    test('rid 全局唯一', () {
      final seen = <String>{};
      for (final id in db.keys) {
        for (final ep in _book(id, db).episodes) {
          expect(seen.add(ep.rid), isTrue, reason: 'rid 重复：${ep.rid}');
        }
      }
    });

    test('名字里带编号的书，回次必须严格递增', () {
      for (final id in db.keys) {
        final b = _book(id, db);
        final nums = b.episodes.map((e) => e.chapterNo).toList();
        if (nums.any((n) => n == null)) continue;
        for (var i = 1; i < nums.length; i++) {
          expect(
            nums[i]!,
            greaterThan(nums[i - 1]!),
            reason: '$id 第 ${i + 1} 个文件的回次没有递增',
          );
        }
      }
    });
  });

  group('chapterNo 取值', () {
    test('三种上游写法都能取出回次', () {
      expect(
        Episode(
          index: 1,
          rid: 'x',
          name: '《岳飞传》 第7回 岳飞单骑闯敌营',
          duration: 0,
        ).chapterNo,
        7,
      );
      expect(
        Episode(index: 2, rid: 'x', name: '第12集', duration: 0).chapterNo,
        12,
      );
      expect(
        Episode(index: 3, rid: 'x', name: '白眉大侠0320', duration: 0).chapterNo,
        320,
      );
      expect(
        Episode(index: 4, rid: 'x', name: '320龙虎风云会(完', duration: 0).chapterNo,
        320,
      );
    });

    test('名字里没有编号时退回文件序号', () {
      final ep = Episode(index: 9, rid: 'x', name: '大破冲霄楼', duration: 0);
      expect(ep.chapterNo, isNull);
      expect(ep.shownIndex, 9);
    });
  });

  group('缺集不再冒充前一回', () {
    test('岳飞传第 13 个文件要显示成第 14 回', () {
      final b = _book('b5', db);
      expect(b.episodes.length, 199);
      final ep13 = b.at(13)!;
      expect(ep13.index, 13);
      expect(ep13.shownIndex, 14);
      // 文件最后一集是第 200 回（大结局），不能印成「第 199 回」。
      expect(b.episodes.last.shownIndex, 200);
    });

    test('不缺集的书，显示回次与文件序号一致', () {
      for (final id in db.keys) {
        if (id == 'b5') continue;
        final b = _book(id, db);
        for (final ep in b.episodes) {
          expect(
            ep.shownIndex,
            ep.index,
            reason: '$id 第 ${ep.index} 个文件的显示回次偏离',
          );
        }
      }
    });
  });
}
