import 'package:flutter_test/flutter_test.dart';

import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/remote_catalog.dart';

/// 历史/收藏里恢复出来的歌，rid 必须是带前缀的形态 —— 胶囊按前缀认平台
/// （music_platform.dart 的 fromRid），链路也按前缀分流。裸数字会被听书
/// 那几条数字 rid 链路抢走，播放页胶囊则退化成源名。
void main() {
  RemoteBook remote(String id, String sourceId, {String rid = ''}) =>
      RemoteBook(
        id: id,
        title: '歌',
        artist: '人',
        author: '',
        cover: '',
        desc: '',
        categoryId: '',
        sourceId: sourceId,
        episodeCount: 1,
        trackSeconds: 200,
        rid: rid,
      );

  test('酷我音乐老记录（裸数字 rid）补回 kw: 前缀', () {
    final book = musicBookOfRemote(remote('228324', RemoteBook.kuwoMusic));
    expect(book.episodes.single.rid, 'kw:228324');
  });

  test('酷我音乐新记录（已带前缀）原样保留', () {
    final book = musicBookOfRemote(
      remote('228324', RemoteBook.kuwoMusic, rid: 'kw:228324'),
    );
    expect(book.episodes.single.rid, 'kw:228324');
  });

  test('网易云老记录没有 rid，按 id 现拼 wy:<id>', () {
    final book = musicBookOfRemote(remote('1901371647', RemoteBook.netease));
    expect(book.episodes.single.rid, 'wy:1901371647');
  });

  test('QQ / 酷狗老记录拼不出 rid，保持空串（由链路如实报错，不瞎猜）', () {
    expect(
      musicBookOfRemote(remote('x', RemoteBook.qq)).episodes.single.rid,
      isEmpty,
    );
    expect(
      musicBookOfRemote(remote('y', RemoteBook.kugou)).episodes.single.rid,
      isEmpty,
    );
  });
}
