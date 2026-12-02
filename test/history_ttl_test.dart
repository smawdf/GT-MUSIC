import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 收听历史只留一天：`AppState.pruneHistory` 与 `touchHistory` 的口径。
BookAudio _book(String id) => BookAudio(
  id: id,
  albumId: 1,
  title: '书 $id',
  artist: '演播',
  total: 2,
  cover: '',
  palette: null,
  episodes: const <Episode>[
    Episode(index: 1, rid: 'r1', name: '第一回', duration: 1000),
  ],
);

HistoryEntry _entry(String id, Duration age) => HistoryEntry(
  id: id,
  sourceId: 'echo',
  remoteId: id,
  title: id,
  artist: '',
  cover: '',
  total: 1,
  ep: 1,
  atMillis: DateTime.now().millisecondsSinceEpoch - age.inMilliseconds,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('记新历史前会清掉超过 24h 的旧条目，一天内的保留', () {
    final s = AppState();
    s.history.addAll(<HistoryEntry>[
      _entry('eold', const Duration(hours: 25)),
      _entry('efresh', const Duration(hours: 1)),
    ]);

    final b = _book('enew');
    s.adoptRemote(b);
    s.bookId = b.id;
    s.epIndex = 1;
    s.touchHistory();

    expect(s.history.any((h) => h.id == 'eold'), isFalse);
    expect(s.history.any((h) => h.id == 'efresh'), isTrue);
    expect(s.history.first.id, 'enew');
  });

  test('pruneHistory 以 24h 为界：23h59m 留，24h01m 删', () {
    final s = AppState();
    s.history.add(_entry('keep', const Duration(hours: 23, minutes: 59)));
    s.history.add(_entry('drop', const Duration(hours: 24, minutes: 1)));

    expect(s.pruneHistory(), isTrue);
    expect(s.history.map((h) => h.id).toList(), <String>['keep']);
  });

  test('没有过期条目时 pruneHistory 返回 false 且不动列表', () {
    final s = AppState();
    s.history.add(_entry('a', const Duration(minutes: 5)));
    expect(s.pruneHistory(), isFalse);
    expect(s.history.length, 1);
  });
}
