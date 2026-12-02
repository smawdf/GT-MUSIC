import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/song_queue.dart';
import 'package:gt_listen/state.dart';

/// B 站分 P 就是一个视频里的 N 回：进播放列表时应当是同一本书的 1..N，
/// 而不是 N 首互不相干的单集。
BookAudio _biliBook(String id, int parts) => BookAudio(
  id: id,
  albumId: 0,
  title: 'B 站合集',
  artist: 'UP 主',
  total: parts,
  cover: '',
  palette: CoverPalette.fallback,
  episodes: List.generate(
    parts,
    (i) => Episode(
      index: i + 1,
      rid: 'bili:BV1xx:' + (1000 + i).toString(),
      name: 'P' + (i + 1).toString(),
      duration: 0,
    ),
  ),
);

void main() {
  test('分 P 整份入队：同一本书、epIndex 1..N，指针落在第 1 个', () {
    final state = AppState();
    state.adoptRemote(_biliBook('bili:BV1xx', 3));

    enqueueEpisodes(state, state.db['bili:BV1xx']!);

    final order = state.queue.playOrder;
    expect(order.length, 3);
    expect(order.map((e) => e.bookId).toSet(), {'bili:BV1xx'});
    expect(order.map((e) => e.epIndex).toList(), [1, 2, 3]);
    expect(state.queue.current?.epIndex, 1);
  });

  test('单 P 视频不塞队列：留下空表，交给播放器走「这本书下一回」', () {
    final state = AppState();
    state.adoptRemote(_biliBook('bili:BVsolo', 1));

    enqueueEpisodes(state, state.db['bili:BVsolo']!);

    expect(state.queue.length, 0);
    expect(state.queue.peekNext(), isNull);
  });

  test('整本入队后再开播：上一首 / 下一首都有目标（可切换）', () {
    final state = AppState();
    state.adoptRemote(_biliBook('bili:BV1xx', 5));
    // 顺序必须是「先入队、后 setBook」：setBook 会 syncExternal，
    // 队列里没有这一条时会被折成单曲（这就是以前只能靠选集跳的原因）。
    enqueueEpisodes(state, state.db['bili:BV1xx']!);
    state.setBook('bili:BV1xx', ep: 2);

    expect(state.queue.length, 5, reason: '整本回目都还在队列里');
    expect(state.queue.current?.epIndex, 2, reason: '指针跟着用户落到第 2 回');
    expect(state.queue.peekNext()?.epIndex, 3);
    expect(state.queue.peekPrev()?.epIndex, 1);
    // 上一首不再是「灰的点不动」：canPrev 的判据是 hasMultiple。
    expect(state.queue.hasMultiple, isTrue);
  });

  test('total 字段缺失（=0）时按真实回目数入队，不会退化成单集', () {
    final state = AppState();
    final broken = BookAudio(
      id: 'bili:BVzero',
      albumId: 0,
      title: 'B 站合集',
      artist: 'UP 主',
      total: 0, // 源站字段缺失：只能靠 episodes 兜底
      cover: '',
      palette: CoverPalette.fallback,
      episodes: _biliBook('tmp', 4).episodes,
    );
    state.adoptRemote(broken);

    enqueueEpisodes(state, state.db['bili:BVzero']!);

    expect(state.queue.length, 4);
    expect(state.queue.peekNext()?.epIndex, 2);
  });

  test('不入队直接开播也会补回整本：最近播放 / 历史那条路不再丢集', () {
    final state = AppState();
    state.adoptRemote(_biliBook('bili:BV1xx', 5));
    // 从「最近播放」点进来：队列里还是上一本书的残迹，syncExternal 会先把它
    // 折成单条，然后由 AppState 兜底补回整本。
    state.queue.setSingle('bili:other', 1);

    state.setBook('bili:BV1xx', ep: 2);

    expect(state.queue.length, 5, reason: '整本回目都回到队列里');
    expect(state.queue.current?.epIndex, 2, reason: '指针落在点的那一回');
    expect(state.queue.peekNext()?.epIndex, 3);
    expect(state.queue.peekPrev()?.epIndex, 1);
  });

  test('选集跳集（setEpisode）同样补回整本', () {
    final state = AppState();
    state.adoptRemote(_biliBook('bili:BV1xx', 4));
    state.queue.setSingle('netease:other', 1);

    state.setBook('bili:BV1xx', ep: 1);
    state.setEpisode(3);

    expect(state.queue.length, 4);
    expect(state.queue.current?.epIndex, 3);
  });

  test('单集歌保持单曲队列：不因为兜底变成整本', () {
    final state = AppState();
    state.adoptRemote(_biliBook('bili:BVsolo', 1));
    state.setBook('bili:BVsolo', ep: 1);

    expect(state.queue.length, 1);
    expect(state.queue.peekNext(), isNull);
  });

  test('用户排过多首的队列不被兜底覆盖', () {
    final state = AppState();
    state.adoptRemote(_biliBook('bili:BV1xx', 5));
    state.setBook('bili:BV1xx', ep: 1);
    // 用户拖拽重排：把第 1 回挪到最后。
    state.queue.move(0, 4);
    final before = state.queue.items.map((e) => e.epIndex).toList();

    state.setEpisode(3);

    expect(state.queue.items.map((e) => e.epIndex).toList(), before);
  });

  test('手动清空待播后在同一本书里切集：不被铺回整本', () {
    final state = AppState();
    state.adoptRemote(_biliBook('bili:BV1xx', 5));
    state.setBook('bili:BV1xx', ep: 1);
    state.queue.clearUpcoming();

    state.setEpisode(2);

    expect(state.queue.length, 1, reason: '清空是用户的选择');
    expect(state.queue.current?.epIndex, 2);
  });

  test('清空待播后换到另一本书：兜底照旧补整本', () {
    final state = AppState();
    state.adoptRemote(_biliBook('bili:BV1xx', 5));
    state.adoptRemote(_biliBook('bili:BV2yy', 3));
    state.setBook('bili:BV1xx', ep: 1);
    state.queue.clearUpcoming();

    state.setBook('bili:BV2yy', ep: 1);

    expect(state.queue.length, 3);
  });
}
