import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui_layer_stack.dart';

void main() {
  test('空栈没有栈顶，closeTop 返回 null（此时交给路由退出 App）', () {
    final s = LayerStack<String>();
    expect(s.isEmpty, isTrue);
    expect(s.top, isNull);
    expect(s.closeTop(), isNull);
  });

  test('push 之后栈顶是最后进来的那层', () {
    final s = LayerStack<String>();
    s.push('search');
    expect(s.top, 'search');
    s.push('nowPlaying');
    expect(s.top, 'nowPlaying');
    expect(s.items, ['search', 'nowPlaying']);
  });

  test('关掉栈顶（播放页）之后，剩下的最上层是它下面那层（搜索页）', () {
    final s = LayerStack<String>();
    s.push('search');
    s.push('nowPlaying');
    expect(s.closeTop(), 'nowPlaying');
    expect(s.top, 'search');
    expect(s.contains('search'), isTrue);
  });

  test('同一个覆盖层重复 push 只移位不叠层：按两次搜索键，一次返回就退干净', () {
    final s = LayerStack<String>();
    s.push('search');
    s.push('search');
    expect(s.depth, 1);
    expect(s.closeTop(), 'search');
    expect(s.isEmpty, isTrue);
  });

  test('重推已在下层的那一层会把它提到栈顶，顺序随之改变', () {
    final s = LayerStack<String>();
    s.push('search');
    s.push('allBooks');
    s.push('search');
    expect(s.items, ['allBooks', 'search']);
    expect(s.top, 'search');
  });

  test('close 可以单独摘掉中间层，不影响栈顶', () {
    final s = LayerStack<String>();
    s.push('allBooks');
    s.push('search');
    s.push('nowPlaying');
    expect(s.close('search'), isTrue);
    expect(s.top, 'nowPlaying');
    expect(s.contains('search'), isFalse);
    expect(s.close('search'), isFalse); // 已经不在栈里，重复关是空操作
  });

  test('items 是只读快照，外部拿不到内部列表', () {
    final s = LayerStack<String>();
    s.push('search');
    expect(() => s.items.add('x'), throwsUnsupportedError);
  });
}
