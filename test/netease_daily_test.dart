import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';

void main() {
  group('parseNeteaseDailySongs', () {
    test('data.dailySongs[] 的 ar/al/dt 形状（weapi 口径）', () {
      final json = <String, Object?>{
        'code': 200,
        'data': <String, Object?>{
          'dailySongs': [
            <String, Object?>{
              'id': 1901371647,
              'name': '给我一首歌的时间',
              'ar': [
                <String, Object?>{'name': '周杰伦'},
              ],
              'al': <String, Object?>{
                'name': '魔杰座',
                'picUrl': 'http://p1.music.126.net/a.jpg',
              },
              'dt': 244000,
            },
          ],
        },
      };
      final songs = parseNeteaseDailySongs(json);
      expect(songs.length, 1);
      final s = songs.single;
      expect(s.name, '给我一首歌的时间');
      expect(s.artist, '周杰伦');
      expect(s.album, '魔杰座');
      expect(s.seconds, 244);
      expect(s.rid, 'wy:1901371647');
      expect(s.cover.startsWith('https://'), isTrue, reason: '封面一律升 https');
      expect(s.source, MusicPlatform.netease);
    });

    test('旧字段名（artists / album / duration）也吃', () {
      final json = <String, Object?>{
        'dailySongs': [
          <String, Object?>{
            'id': 42,
            'name': '旧口径',
            'artists': [
              <String, Object?>{'name': 'A'},
              <String, Object?>{'name': 'B'},
            ],
            'album': <String, Object?>{'name': '旧专辑'},
            'duration': 60000,
          },
        ],
      };
      final s = parseNeteaseDailySongs(json).single;
      expect(s.artist, 'A / B');
      expect(s.album, '旧专辑');
      expect(s.seconds, 60);
    });

    test('未登录的 code 301 / 空结构 / 脏条目都回空或跳过', () {
      expect(parseNeteaseDailySongs(<String, Object?>{'code': 301}), isEmpty);
      expect(parseNeteaseDailySongs(null), isEmpty);
      expect(
        parseNeteaseDailySongs(<String, Object?>{
          'data': <String, Object?>{
            'dailySongs': [
              <String, Object?>{'id': 'bad', 'name': 'x'},
              <String, Object?>{'id': 1, 'name': '  '},
              <String, Object?>{'id': 2, 'name': '好歌'},
            ],
          },
        }).map((s) => s.name),
        <String>['好歌'],
      );
    });
  });
}
