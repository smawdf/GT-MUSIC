import 'package:flutter/widgets.dart';

/// 全站系统字号上限。
///
/// 播放页的运输区、歌曲行、iOS 设置卡的行高，以及迷你播放条，都是照
/// 1.0× 排版定死的几何（AmLayout / IosKit 里那些 dp 常量）。系统字号
/// 放到 2.0× 时，长标题一换行就压到进度条和下一行上（2026-11-09 实测：
/// 播放页歌手行被进度条横穿、设置页两行副标叠压）。这里统一封顶到 1.3×：
/// 常用大字号仍然放大，但不会再撑破固定版式。
const double kMaxTextScale = 1.3;

/// 把 [MediaQuery.textScaler] 钳到 [max] 之内，其余 MediaQuery 字段原样透传。
///
/// 挂在 [MaterialApp.builder] 上才能罩住整个 Navigator（含弹层路由）。
class TextScaleClamp extends StatelessWidget {
  const TextScaleClamp({
    super.key,
    required this.child,
    this.max = kMaxTextScale,
  });

  final Widget child;
  final double max;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final scaler = mq.textScaler.clamp(maxScaleFactor: max);
    if (scaler == mq.textScaler) return child;
    return MediaQuery(
      data: mq.copyWith(textScaler: scaler),
      child: child,
    );
  }
}
