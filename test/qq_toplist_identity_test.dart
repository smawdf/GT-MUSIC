import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_qq.dart';

/// 回归：QQ「大家都在听」（以及所有走 fcg_v8_toplist_cp 的榜单）真实响应里
/// 曲目标识叫 songid/songmid/songname，**没有 id/mid/name**。
///
/// 2026-11-12 实测 topid=26：50 首全部只有 songid，_songOf 只读 m['id']
/// 于是每首都拿到 id=0 → toRemote().id='0' → localId 全是 'n0'。整段列表
/// 的 BookAudio 撞成同一个 id，点了哪一首都在放/显示最后一首，队列里也只剩
/// 这一首错的。这条用例把「id 必须回落到 songid、每首 localId 唯一」钉死。
void main() {
  Map<String, Object?> row(int songid, String songmid, String songname) =>
      <String, Object?>{
        'Franking_value': '1',
        'cur_count': '1',
        'data': <String, Object?>{
          'songid': songid,
          'songmid': songmid,
          'songname': songname,
          'interval': 200,
          'singer': [
            <String, Object?>{'name': '歌手'},
          ],
          'albumname': '专辑',
          'albummid': 'ALB$songid',
        },
      };

  test('真实 topid=26 形状：id 从 songid 回落，每首都要有唯一 id', () {
    final json = <String, Object?>{
      'code': 0,
      'date': '2026-11-11',
      'songlist': [
        row(8136, '001fsNdn1zuZnA', '我不难过'),
        row(101834242, '003abc', '第二首'),
        row(4829554, '004def', '第三首'),
      ],
    };
    final songs = parseTopSongs(json);
    expect(songs.map((s) => s.name), <String>['我不难过', '第二首', '第三首']);
    expect(songs.map((s) => s.id), <int>[8136, 101834242, 4829554]);
  });

  test('每首歌的播放队列 id（localId）必须互不相同', () {
    final json = <String, Object?>{
      'code': 0,
      'songlist': [
        row(8136, 'midA', 'A'),
        row(101834242, 'midB', 'B'),
        row(4829554, 'midC', 'C'),
      ],
    };
    final songs = parseTopSongs(json);
    final localIds = songs.map((s) => musicBook(s).id).toList();
    expect(
      localIds.toSet().length,
      songs.length,
      reason: 'localId 撞车会让点歌/队列全指向同一首',
    );
  });

  test("老形状（有 id/mid/name）照旧优先用自己的 id，不被 songid 顶掉", () {
    final json = <String, Object?>{
      'code': 0,
      'songlist': [
        <String, Object?>{
          'data': <String, Object?>{
            'id': 999,
            'mid': 'legacyMid',
            'name': '老形状',
            'interval': 100,
            'singer': [
              <String, Object?>{'name': '歌手'},
            ],
          },
        },
      ],
    };
    final s = parseTopSongs(json).single;
    expect(s.id, 999);
    expect(s.name, '老形状');
  });
}
