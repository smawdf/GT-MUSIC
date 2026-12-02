import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('播放日志带时分秒，超出上限只留最近的那些', () {
    final state = AppState();
    for (var i = 1; i <= AppState.eventLogLimit + 5; i++) {
      state.logEvent('事件$i');
    }
    expect(state.eventLog.length, AppState.eventLogLimit);
    expect(state.eventLog.first.endsWith('事件6'), isTrue);
    expect(
      state.eventLog.last.endsWith('事件${AppState.eventLogLimit + 5}'),
      isTrue,
    );
    expect(
      RegExp(r'^\d{2}:\d{2}:\d{2} ').hasMatch(state.eventLog.last),
      isTrue,
    );
  });

  test('日志落盘，重开 App 还能读到上一次的现场', () async {
    final first = AppState();
    first.logEvent('僵死重建（第 1 次）续听 93s');
    await pumpEventQueue();

    final second = AppState();
    await second.loadSettings();
    expect(second.eventLog.any((l) => l.endsWith('僵死重建（第 1 次）续听 93s')), isTrue);
  });

  test('清空现场后内存与磁盘一起清干净', () async {
    final state = AppState();
    state.logEvent('断流 socket closed');
    await pumpEventQueue();
    await state.clearEventLog();
    await pumpEventQueue();
    expect(state.eventLog, isEmpty);

    final reopened = AppState();
    await reopened.loadSettings();
    expect(reopened.eventLog, isEmpty);
  });
}
