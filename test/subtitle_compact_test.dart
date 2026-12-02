import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';

MusicSong _song(String artist, {String album = ''}) => MusicSong(
  id: 1,
  name: '手牵手',
  artist: artist,
  album: album,
  source: MusicPlatform.netease,
);

void main() {
  test('三位以内歌手照原样显示', () {
    expect(
      _song('周杰伦 / 温岚 / 吴宗宪', album: '男女情歌对唱').subtitleCompact,
      '周杰伦 / 温岚 / 吴宗宪 · 男女情歌对唱',
    );
    expect(_song('周杰伦', album: '叶惠美').subtitleCompact, '周杰伦 · 叶惠美');
  });

  test('超过三位歌手折成「等 N 位」，不把整行撑爆', () {
    final s = _song('王力宏 / 陶喆 / 蔡琴 / 江蕙 / 苏芮 / 庾澄庆', album: '用音乐加油！！手牵手大合唱');
    expect(s.subtitleCompact, '王力宏 / 陶喆 / 蔡琴 等 6 位 · 用音乐加油！！手牵手大合唱');
    // 完整副标仍然保留全部歌手（详情/播放页用）
    expect(s.subtitle, contains('庾澄庆'));
  });

  test('顿号分隔也认；专辑与歌手同名只留一份', () {
    expect(_song('A、B、C、D').subtitleCompact, 'A / B / C 等 4 位');
    expect(_song('周杰伦', album: '周杰伦').subtitleCompact, '周杰伦');
  });

  test('没有歌手时回落到专辑', () {
    expect(_song('', album: '叶惠美').subtitleCompact, '叶惠美');
  });
}
