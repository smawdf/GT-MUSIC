import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';

Map<String, dynamic> _book(List<String> names) => {
  'title': '测试书',
  'artist': '某人',
  'total': names.length,
  'episodes': [
    for (var i = 0; i < names.length; i++)
      {'index': i + 1, 'rid': '1${i + 1}', 'name': names[i], 'duration': 60},
  ],
};

void main() {
  test('倒序上传的册子被摆正：第 1 行就是第 1 回', () {
    final audio = BookAudio.fromJson(
      'x',
      _book(['第5回 结局', '第4回', '第3回', '第2回', '第1回 开篇']),
    );

    expect(audio.episodes.first.shownIndex, 1);
    expect(audio.episodes.first.name, '第1回 开篇');
    expect(audio.episodes.last.shownIndex, 5);
    expect(audio.episodes.last.name, '第5回 结局');
    // index 重新编号，播放链路按 1..N 顺序走。
    expect(audio.episodes.map((e) => e.index).toList(), [1, 2, 3, 4, 5]);
  });

  test('升序的册子原样保留', () {
    final audio = BookAudio.fromJson('x', _book(['第1回', '第2回', '第3回']));
    expect(audio.episodes.map((e) => e.name).toList(), ['第1回', '第2回', '第3回']);
  });

  test('段名末尾的数字不成序列时不乱动顺序', () {
    final audio = BookAudio.fromJson('x', _book(['桃花女破周公2', '白宗巍坠楼4', '大保镖1']));
    expect(audio.episodes.map((e) => e.name).toList(), [
      '桃花女破周公2',
      '白宗巍坠楼4',
      '大保镖1',
    ]);
  });
}
