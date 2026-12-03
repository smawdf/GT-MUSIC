import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/shelf.dart';

/// Issue #10c：本地音乐 / 单曲下载的 bookId 是 `local:` 前缀，必须和在线音乐
/// 单曲一样进「我的收藏」，不能落进「我的书库」。
void main() {
  test('isMusicBookId：local: 前缀算音乐', () {
    expect(isMusicBookId('local:abc'), isTrue);
    expect(isMusicBookId('local:dl:book1|rid1'), isTrue);
  });

  test('isMusicBookId：五个在线音乐平台前缀仍然算音乐', () {
    expect(isMusicBookId('w123'), isTrue); // 网易云
    expect(isMusicBookId('n123'), isTrue); // QQ
    expect(isMusicBookId('g123'), isTrue); // 酷狗
    expect(isMusicBookId('u123'), isTrue); // 酷我音乐
    expect(isMusicBookId('m123'), isTrue); // 咪咕
  });

  test('isMusicBookId：有声书 / B 站 / 自建库 / 空串都不算音乐', () {
    expect(isMusicBookId(''), isFalse);
    expect(isMusicBookId('b1'), isFalse);
    expect(isMusicBookId('580137'), isFalse);
    expect(isMusicBookId('v123'), isFalse);
    expect(isMusicBookId('e123'), isFalse);
    expect(isMusicBookId('s123'), isFalse);
  });
}
