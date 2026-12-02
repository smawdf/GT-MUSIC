/// 全屏覆盖层的有序栈：栈顶在最后一项。
///
/// 抽成独立类是为了让「关掉播放页回到它下面那一层」这条语义能被单测覆盖，
/// 而不是只能靠手点验证。Shell 只负责 setState 重绘，不含栈逻辑。
class LayerStack<T extends Object> {
  final List<T> _items = <T>[];

  /// 自栈底到栈顶。
  List<T> get items => List<T>.unmodifiable(_items);
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;
  int get depth => _items.length;

  T? get top => _items.isEmpty ? null : _items.last;

  bool contains(T layer) => _items.contains(layer);

  /// 推到栈顶。同一个覆盖层重复 push 只会移动到栈顶，绝不叠成两层 ——
  /// 否则连点两次搜索键之后要按两次返回才退得出来。
  void push(T layer) {
    _items.remove(layer);
    _items.add(layer);
  }

  /// 关掉指定那一层（不必是栈顶：以后若出现「从播放页直接回首页」这种动作，
  /// 中间层也要能单独摘掉）。
  bool close(T layer) => _items.remove(layer);

  /// 系统返回键：只关栈顶那一层，返回被关掉的是哪一层；栈空时返回 null。
  T? closeTop() => _items.isEmpty ? null : _items.removeLast();

  void clear() => _items.clear();
}
