import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 断点续播的三段链路：
///   磁盘 → loadSettings（冷启动时集表还没到手，只能寄存 pending）
///        → takePendingResume（集表到手后一次性取走，交给 switchBook 的 startAt）
/// 旧版把第一步写死成「书必须已在 db 里」，而 App 不自带目录、冷启动 db 必然
/// 为空，于是断点永远恢复不出来。这组用例就是钉住这个回归。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  BookAudio bookOf(String id) => BookAudio(
    id: id,
    albumId: 1,
    title: '白眉大侠',
    artist: '单田芳',
    total: 320,
    cover: '',
    palette: null,
    episodes: const [],
  );

  group('冷启动断点寄存', () {
    test('书不在内存库里时进 pending，而不是丢掉', () async {
      SharedPreferences.setMockInitialValues({
        'pb.book': 'k6207',
        'pb.ep': 17,
        'pb.pos': 533,
      });
      final state = AppState();
      await state.loadSettings();

      // 关键：冷启动时 state.bookId 必须仍是空的 —— 集表没到手，写进去就是幽灵播放条
      expect(state.bookId, isEmpty);
      expect(state.pendingResumeBook, 'k6207');
      expect(state.pendingResumeEp, 17);
      expect(state.pendingResumePos, const Duration(seconds: 533));
    });

    test('takePendingResume 取走后第二次返回 null（一次性）', () async {
      SharedPreferences.setMockInitialValues({
        'pb.book': 'k6207',
        'pb.ep': 17,
        'pb.pos': 533,
      });
      final state = AppState();
      await state.loadSettings();

      final got = state.takePendingResume('k6207');
      expect(got, isNotNull);
      expect(got!.ep, 17);
      expect(got.pos, const Duration(seconds: 533));

      expect(state.takePendingResume('k6207'), isNull);
      expect(state.pendingResumeBook, isEmpty);
    });

    test('用户点的是另一本书时不交出断点', () async {
      SharedPreferences.setMockInitialValues({
        'pb.book': 'k6207',
        'pb.ep': 17,
        'pb.pos': 533,
      });
      final state = AppState();
      await state.loadSettings();

      expect(state.takePendingResume('e123'), isNull);
      // 不得顺手清掉，回头点回原书还要能续
      expect(state.pendingResumeBook, 'k6207');
    });

    test('断点书已在内存库（热重启）时直接落到运行时，不进 pending', () async {
      SharedPreferences.setMockInitialValues({
        'pb.book': 'k6207',
        'pb.ep': 17,
        'pb.pos': 533,
      });
      final state = AppState();
      state.adoptRemote(bookOf('k6207'));
      await state.loadSettings();

      expect(state.bookId, 'k6207');
      expect(state.epIndex, 17);
      expect(state.resumePosition, const Duration(seconds: 533));
      expect(state.pendingResumeBook, isEmpty);
      // 这条恢复路不经过 setBook：不补队列，待播清单就只剩当前这一回。
      expect(state.queue.length, 320);
      expect(state.queue.current?.bookId, 'k6207');
      expect(state.queue.current?.epIndex, 17);
    });

    test('关掉「断点续听」后既不落运行时也不进 pending', () async {
      SharedPreferences.setMockInitialValues({
        'set.autoResume': false,
        'pb.book': 'k6207',
        'pb.ep': 17,
        'pb.pos': 533,
      });
      final state = AppState();
      await state.loadSettings();

      expect(state.bookId, isEmpty);
      expect(state.pendingResumeBook, isEmpty);
    });

    test('磁盘断点是空书时不进 pending（旧版本写坏的数据）', () async {
      SharedPreferences.setMockInitialValues({
        'pb.book': '',
        'pb.ep': 3,
        'pb.pos': 90,
      });
      final state = AppState();
      await state.loadSettings();
      expect(state.pendingResumeBook, isEmpty);
    });
  });

  group('断点写盘', () {
    test('冷启动还没开书时写盘不覆盖磁盘上的真断点', () async {
      SharedPreferences.setMockInitialValues({
        'pb.book': 'k6207',
        'pb.ep': 17,
        'pb.pos': 533,
      });
      final state = AppState();
      await state.loadSettings();

      // 这时 bookId 还是空的：旧版 switchBook 开头的 force 写盘会把断点冲成
      // 「空书 + 0 秒」，重启后彻底续不上。
      await state.savePlayback(force: true);

      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('pb.book'), 'k6207');
      expect(sp.getInt('pb.ep'), 17);
      expect(sp.getInt('pb.pos'), 533);
    });

    test('逐书断点：两本书各记各的，冷启动后可查', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      state.adoptRemote(bookOf('k6207'));
      state.setBook('k6207', ep: 17);
      state.markProgress(
        const Duration(seconds: 533),
        const Duration(hours: 1),
      );
      await state.savePlayback(force: true);

      state.adoptRemote(bookOf('k8888'));
      state.setBook('k8888', ep: 3);
      state.markProgress(const Duration(seconds: 42), const Duration(hours: 1));
      await state.savePlayback(force: true);

      final restored = AppState();
      await restored.loadSettings();
      expect(restored.resumeOf('k6207'), isNotNull);
      expect(restored.resumeOf('k6207')!.ep, 17);
      expect(restored.resumeOf('k6207')!.seconds, 533);
      expect(restored.resumeOf('k8888')!.ep, 3);
      expect(restored.resumeOf('k8888')!.seconds, 42);
    });

    test('失败后 position 被清零时，不覆盖上次有效逐书断点', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      state.adoptRemote(bookOf('k6207'));
      state.setBook('k6207', ep: 5);
      state.playing = true;
      state.position = const Duration(seconds: 300);
      await state.savePlayback(force: true);

      // 解析失败路径会把 position 清成 0、playing 置 false；这不是新进度。
      state.position = Duration.zero;
      state.playing = false;
      await state.savePlayback(force: true);

      final restored = AppState();
      await restored.loadSettings();
      expect(restored.resumeOf('k6207')!.ep, 5);
      expect(restored.resumeOf('k6207')!.seconds, 300);
    });

    test('开书之后正常写盘，书 / 回 / 秒都落盘', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      state.adoptRemote(bookOf('k6207'));
      state.setBook('k6207', ep: 17);
      state.markProgress(
        const Duration(seconds: 533),
        const Duration(hours: 1),
      );
      await state.savePlayback(force: true);

      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('pb.book'), 'k6207');
      expect(sp.getInt('pb.ep'), 17);
      expect(sp.getInt('pb.pos'), 533);
    });
  });
}
