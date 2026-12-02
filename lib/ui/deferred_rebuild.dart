import 'package:flutter/foundation.dart' show Listenable, ValueListenable;
import 'package:flutter/widgets.dart';

/// 形变期间先攒着、形变结束再重建一次的 [ListenableBuilder]。
///
/// 播放页外面套着它，是因为那棵树太贵：音乐页是整屏 σ45 重采样的背景 + 玻璃卡，
/// 听书页是封面模糊 + 长歌词列表。而 [listenable]（AppState）在播放时每 200ms
/// 就通知一次进度 —— 正好撞上 0.5s 的展开弹簧，等于形变期间再塞进两三次整页重建。
///
/// 语义只有两条：
/// * [defer] 为 true —— 收到通知只记一笔，不重建；形变结束补一次；
/// * [defer] 为 false —— 立刻重建，和 [ListenableBuilder] 没有区别。
///
/// 不重建 = 画面停在形变开始那一刻的状态。展开只有半秒，这半秒里进度条不动，
/// 眼睛只会盯着那个从胶囊里长出来的动作，看不出冻结。
class DeferredRebuild extends StatefulWidget {
  const DeferredRebuild({
    super.key,
    required this.listenable,
    required this.defer,
    required this.builder,
  });

  final Listenable listenable;

  /// true = 现在正在形变，别重建。
  final ValueListenable<bool> defer;

  final WidgetBuilder builder;

  @override
  State<DeferredRebuild> createState() => _DeferredRebuildState();
}

class _DeferredRebuildState extends State<DeferredRebuild> {
  /// 形变期间攒下的通知：形变结束后必须补一次，否则画面上停的是半秒前的状态。
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(covariant DeferredRebuild old) {
    super.didUpdateWidget(old);
    if (old.listenable != widget.listenable || old.defer != widget.defer) {
      _detach(old);
      _attach();
    }
  }

  @override
  void dispose() {
    _detach(widget);
    super.dispose();
  }

  void _attach() {
    widget.listenable.addListener(_onPing);
    widget.defer.addListener(_onDeferChanged);
  }

  void _detach(DeferredRebuild target) {
    target.listenable.removeListener(_onPing);
    target.defer.removeListener(_onDeferChanged);
  }

  void _onPing() {
    if (widget.defer.value) {
      _pending = true;
      return;
    }
    setState(() {});
  }

  void _onDeferChanged() {
    if (widget.defer.value || !_pending) return;
    _pending = false;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
