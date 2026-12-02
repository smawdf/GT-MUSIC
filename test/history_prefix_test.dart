import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/models.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/state.dart';

/// 历史行要能自己说明「回哪一家重新取集表」：冷启动后库里没有这本书时，
/// 全靠这条记录里的 sourceId + remoteId。以前这张前缀表漏了网易云的 'w'，
/// 听过的歌在历史里一点就回落成回声，报「源站没有可取的回目」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  BookAudio song(String id) => BookAudio(
    id: id,
    albumId: 1901371647,
    title: 'Love',
    artist: 'Keyshia Cole',
    total: 1,
    cover: '',
    palette: null,
    episodes: const <Episode>[
      Episode(index: 1, rid: 'wy:1901371647', name: 'Love', duration: 267),
    ],
  );

  String sourceOf(String id) {
    final state = AppState();
    state.db[id] = song(id);
    state.bookId = id;
    state.epIndex = 1;
    state.touchHistory();
    return state.history.first.sourceId;
  }

  test('网易云单曲（w 前缀）记成 wy，而不是回落到回声', () {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.db['w1901371647'] = song('w1901371647');
    state.bookId = 'w1901371647';
    state.epIndex = 1;
    state.touchHistory();
    expect(state.history.first.sourceId, RemoteBook.netease);
    expect(state.history.first.remoteId, '1901371647');
  });

  test('其余前缀的映射没被带坏', () {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    expect(sourceOf('k580137'), RemoteBook.kuwo);
    expect(sourceOf('t35868'), RemoteBook.kuwoTs);
    expect(sourceOf('q456275'), RemoteBook.qtfm);
    expect(sourceOf('vBV1xx'), RemoteBook.bili);
    expect(sourceOf('salbum'), RemoteBook.subsonic);
    expect(sourceOf('e101176'), RemoteBook.echo);
    expect(sourceOf('b1'), RemoteBook.echo); // 内建 id 无前缀语义，回落回声
  });

  test('本地 id 前缀优先：落盘写错的旧历史也能认回原源', () {
    expect(RemoteBook.sourceOfLocalId('w1901371647'), RemoteBook.netease);
    expect(RemoteBook.sourceOfLocalId('e101176'), RemoteBook.echo);
    expect(RemoteBook.sourceOfLocalId('salbum-1'), RemoteBook.subsonic);
    // 内建的 b1..b15 没有前缀，返回 null 交给调用方兜底
    expect(RemoteBook.sourceOfLocalId('b1'), isNull);
    expect(RemoteBook.sourceOfLocalId(''), isNull);
  });
}
