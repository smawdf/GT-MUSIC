import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('回声搜索结果映射：字段落到 RemoteBook，localId 加 e 前缀避免撞内建 id', () {
    final b = RemoteBook.fromJson({
      'id': '331',
      'title': '三侠剑',
      'player': '单田芳',
      'playadmin': '张杰鑫',
      'titlepic': 'https://example.invalid/cover.jpg',
      'moviesay': '单田芳评书三侠剑',
      'classid': '42',
    });
    expect(b.id, '331');
    expect(b.title, '三侠剑');
    expect(b.artist, '单田芳');
    expect(b.author, '张杰鑫');
    expect(b.categoryId, '42');
    expect(b.localId, 'e331');
  });

  test('远程集表拼出的 rid 就是播放链路要的 bookId:movieId', () {
    final book = BookAudio.fromJson('e331', {
      'title': '三侠剑',
      'artist': '单田芳',
      'cover': '',
      'episodes': [
        {'index': 1, 'rid': '331:1', 'name': '第1集', 'duration': 0},
        {'index': 2, 'rid': '331:2', 'name': '第2集', 'duration': 0},
      ],
    });
    expect(book.episodes.map((e) => e.rid).toList(), ['331:1', '331:2']);
    expect(book.total, 2);
  });

  testWidgets('adoptRemote 之后 setBook 才认这本远程书', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);

    const id = 'e331';
    state.setBook(id);
    expect(state.bookId, isNot(id)); // 未收编前会被 setBook 静默丢弃

    final book = BookAudio.fromJson(id, {
      'title': '三侠剑',
      'artist': '单田芳',
      'episodes': [
        {'index': 1, 'rid': '331:1', 'name': '第1集', 'duration': 0},
      ],
    });
    state.adoptRemote(book);
    expect(state.book(id), isNotNull);

    state.setBook(id);
    expect(state.bookId, id);
  });
}
