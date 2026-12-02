import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_actions.dart';

/// 写操作的前置校验：没有 id / 没有登录态时要在本地就回一句人话，
/// 不能发一个必然失败的请求（真机上是几秒白等 + 一条看不懂的错误）。
void main() {
  final actions = NeteaseAccountActions();

  group('红心', () {
    test('没有可用的歌曲 id', () async {
      expect(await actions.songLike(trackId: 0), '这首歌没有能红心的 id');
      expect(await actions.songLike(trackId: -3), '这首歌没有能红心的 id');
    });

    test('没登录时提示去设置里登录', () async {
      expect(await actions.songLike(trackId: 5), '先在设置 → 账号 登录网易云');
      expect(
        await actions.songLike(trackId: 5, cookie: '   '),
        '先在设置 → 账号 登录网易云',
      );
    });
  });

  group('收藏', () {
    test('没有 id 时先报 id，不去看登录态', () async {
      expect(await actions.albumFavorite(albumId: 0), '这条没有能收藏的 id');
      expect(await actions.artistFavorite(artistId: 0), '这条没有能收藏的 id');
      expect(await actions.playlistFavorite(playlistId: 0), '这条没有能收藏的 id');
    });

    test('没登录时提示去设置里登录', () async {
      expect(await actions.albumFavorite(albumId: 9), '先在设置 → 账号 登录网易云');
    });
  });
}
