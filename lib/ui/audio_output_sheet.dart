import 'package:flutter/material.dart';

import '../audio_output.dart';
import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/skin_controller.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'sheet.dart';

/// Apple Music 风格的「音频输出」弹窗（Android 版 AirPlay）。
///
/// 结构照其它 iOS 抽屉：底衬 + 抓手 + 标题 + 当前输出状态 + 分组卡 +
/// 底部「系统音频输出切换」。整块跟主题走，不读播放页的取色强调色 ——
/// 抽屉一拉起来就是一张纸，属于全局 UI 而不是播放舞台。
Future<void> showAudioOutputSheet({
  required BuildContext context,
  required AudioOutputController controller,
  required bool dark,
}) {
  return showIosModalSheet<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (_) => _AudioOutputSheet(controller: controller, dark: dark),
  );
}

class _AudioOutputSheet extends StatelessWidget {
  const _AudioOutputSheet({required this.controller, required this.dark});

  final AudioOutputController controller;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    // 强调色**必须按抽屉自己的深浅**解析，不能用 `iosAccent(context)`：那个
    // 读的是外层 Theme 的亮度，而这张抽屉的深浅是入参 [dark]。浅色主题下拉
    // 一张深色抽屉，`iosAccent` 会给出浅色档的暗红，落在墨底上几乎看不见；
    // 反过来深色主题拉浅色抽屉就是「浅底浅字」。
    final accent =
        SkinScope.maybeOf(context)?.accentFor(dark) ??
        MeiloAccent.defaultSeed(dark);
    // 抽屉的深浅压到 Theme 上：IosListRow 的标题/副标题、按压底、发丝线都吃
    // Theme 的 onSurface。图标（IosGlyph / Icon）本身已经按 dark 取色，但文字
    // 走 Theme —— 浅色主题下弹出一张 dark: true 的深色纸时，文字会继续用浅色
    // 主题的近黑，深底黑字几乎读不出来。这里和 failover_sheet / tune_sheet
    // 用同一套写法把它钉在抽屉自己的深浅上。
    return Theme(
      data: sheetTheme(dark),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: iosSheetHeight(context)),
        child: IosSheetPlate(
          dark: dark,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                IosSheetGrip(dark: dark),
                SizedBox(
                  height: 44,
                  child: Center(
                    child: Text(
                      '音频输出',
                      style: MeiloType.style(
                        size: 17,
                        lineHeight: 22,
                        weight: FontWeight.w600,
                        tracking: tracking,
                        color: MeiloSkin.text(dark),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  // 切换输出设备后顶栏副标题立刻跟着刷新，和下方列表同一份
                  // ChangeNotifier，不必等下次打开弹层。
                  child: ListenableBuilder(
                    listenable: controller,
                    builder: (context, _) => Text(
                      '正在通过 ${controller.activeDevice.name} 播放',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.footnote(tracking).copyWith(
                        color: MeiloSkin.sub(dark),
                      ),
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) => IosGroupedCard(
                        dark: dark,
                        dividerInset: 16,
                        children: <Widget>[
                          for (final device in controller.devices)
                            _deviceRow(
                              context,
                              device: device,
                              tracking: tracking,
                              accent: accent,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: IosGroupedCard(
                    dark: dark,
                    dividerInset: 16,
                    children: <Widget>[
                      IosListRow(
                        key: const ValueKey<String>(
                          'audio-output-system-picker',
                        ),
                        leading: IosGlyph(AppIcons.airplay, dark: dark),
                        title: '系统音频输出切换',
                        onTap: () => controller.openSystemPicker(),
                        trailing: Icon(
                          AppIcons.chevronRight,
                          size: 18,
                          color: MeiloSkin.faint(dark),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _deviceRow(
    BuildContext context, {
    required AudioOutputDevice device,
    required double tracking,
    required Color accent,
  }) {
    final icon = switch (device.type) {
      AudioOutputType.bluetooth => AppIcons.bluetooth,
      AudioOutputType.wiredHeadset ||
      AudioOutputType.usb =>
        AppIcons.headphones,
      AudioOutputType.speaker => AppIcons.speaker,
      _ => AppIcons.airplay,
    };
    return IosListRow(
      key: ValueKey<String>('audio-output-device-${device.id}'),
      leading: IosGlyph(icon, dark: dark, color: device.active ? accent : null),
      title: device.name,
      titleColor: device.active ? accent : null,
      subtitle: device.active ? '当前输出' : null,
      onTap: () {
        controller.selectDevice(device.id);
        Navigator.of(context).pop();
      },
      trailing: device.active
          ? Icon(AppIcons.check, size: 20, color: accent)
          : const SizedBox(width: 20),
    );
  }
}
