import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/marquee_text.dart';
import 'package:gt_listen/ui/music_queue_page.dart';

/// B 站分 P / 有声书这种「一条视频多回目」：队列行副标必须给「这一回的名字」，
/// 否则同一视频的每个分 P 主标相同、副标都成了 UP 主名，整列一模一样。长标题
/// 用 MarqueeText 溢出滚动，不再被一行省略号永久截断。
BookAudio _collection() => BookAudio(
  id: 'vBW1x2y3',
  albumId: 1,
  title: '相声合集',
  artist: '今晚睡这',
  total: 3,
  cover: '',
  palette: null,
  episodes: const <Episode>[
    Episode(index: 1, rid: 'v:BW1:101', name: '我的黑帮爷爷1', duration: 900),
    Episode(index: 2, rid: 'v:BW1:102', name: '我的黑帮爷爷2', duration: 900),
    Episode(index: 3, rid: 'v:BW1:103', name: '我的黑帮爷爷3', duration: 900),
  ],
);

void main() {
  testWidgets('多回目队列行的副标是回目名（分 P 可区分），且标题走 MarqueeText', (tester) async {
    final state = AppState();
    state.db['vBW1x2y3'] = _collection();
    state.queue.setList(const <QueueItem>[
      QueueItem('vBW1x2y3', 1),
      QueueItem('vBW1x2y3', 2),
      QueueItem('vBW1x2y3', 3),
    ], startAt: 0);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 650,
            child: MusicQueuePage(state: state),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 第 2/3 个分 P 的行副标各自是回目名，不再都是 UP 主「今晚睡这」。
    expect(find.text('我的黑帮爷爷2'), findsOneWidget);
    expect(find.text('我的黑帮爷爷3'), findsOneWidget);
    // 标题使用 MarqueeText（溢出才滚），行里至少有两个实例（当前头 + 待播行）。
    expect(find.byType(MarqueeText), findsWidgets);
  });
}
