import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/hot_words.dart';

void main() {
  group('HotWords.merge', () {
    test('轮转交错：每家都露脸，不是先全给一家', () {
      final out = HotWords.merge(<List<String>>[
        <String>['a1', 'a2', 'a3'],
        <String>['b1', 'b2'],
      ], max: 5);
      expect(out, <String>['a1', 'b1', 'a2', 'b2', 'a3']);
    });

    test('去重不分大小写与空白，空串不算一条', () {
      final out = HotWords.merge(<List<String>>[
        <String>['Song', '  ', 'song'],
        <String>['SONG', 'other'],
      ]);
      expect(out, <String>['Song', 'other']);
    });

    test('包含式去重：丢掉歌名黏歌手的长词，保留干净的短标题', () {
      final out = HotWords.merge(<List<String>>[
        <String>['我不难过', '慌啥子嘛', '晴天'],
        <String>['我不难过李荣浩', '慌啥子嘛赵本山'],
      ]);
      expect(out, <String>['我不难过', '慌啥子嘛', '晴天']);
    });
  });

  group('HotWords.mergeMusic', () {
    test('B 站热搜（视频热榜）不参与综合热门', () {
      final out = HotWords.mergeMusic(<String, List<String>>{
        'wy': <String>['网易榜一'],
        'bili': <String>['C罗宣布从葡萄牙国家队退役'],
      });
      expect(out, <String>['网易榜一']);
      expect(out, isNot(contains('C罗宣布从葡萄牙国家队退役')));
    });

    test('按音乐源的固定顺序合并，未知新源也不参与', () {
      final out = HotWords.mergeMusic(<String, List<String>>{
        'qq': <String>['QQ榜一'],
        'wy': <String>['网易榜一'],
        'future': <String>['未知源词'],
      });
      expect(out, <String>['网易榜一', 'QQ榜一']);
    });

    test('只有 B 站有词时综合榜为空（界面据此退到歌手名）', () {
      final out = HotWords.mergeMusic(<String, List<String>>{
        'bili': <String>['IG想赢GEN突破口在哪'],
      });
      expect(out, isEmpty);
    });
  });
}
