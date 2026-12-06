import 'ios/app_icons.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import 'common.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'sheet.dart';

/// 打开「定时关闭」选择表。
///
/// 点哪一条就是哪一条；滑掉表不改任何设置。返回选中的分钟数（0 = 不开启）。
/// 外框与「简介 / 选集」共用 [playerSheetHeight] + [SheetPlate]，三张表同一个框；
/// 底衬与表内文字**同源**取 `iosIsDark(context)`（应用主题）：早先这里写死
/// `dark: true`，浅色主题下弹出一块黑底表，跟设置页的白底不是一套。
Future<int?> showSleepSheet({
  required BuildContext context,
  required int minutes,
}) {
  return showModalBottomSheet<int>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    isScrollControlled: true,
    useRootNavigator: false,
    builder: (ctx) => AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      // 键盘弹起时把整张表顶上去，避免在固定高度 SizedBox 内被压扁塌陷。
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SizedBox(
        height: playerSheetHeight(ctx),
        child: SheetPlate(
          dark: iosIsDark(ctx),
          child: Theme(
            data: sheetTheme(iosIsDark(ctx)),
            child: SleepSheet(minutes: minutes),
          ),
        ),
      ),
    ),
  );
}

/// 定时关闭的档位表。
///
/// 预设之外还能自己填：点「自定义」展开一个可键盘输入的数字框（5–180，
/// 配合 ±5 档微调），再点最后那行才真正开始计时 —— 手滑点到的中间态不会立刻生效。
class SleepSheet extends StatefulWidget {
  const SleepSheet({super.key, required this.minutes});

  /// 当前已设的分钟数；0 = 未开启。
  final int minutes;

  @override
  State<SleepSheet> createState() => _SleepSheetState();
}

class _SleepSheetState extends State<SleepSheet> {
  static const List<int> _presets = <int>[0, 10, 15, 20, 30, 45, 60, 90];

  static const int _minMinutes = 5;
  static const int _maxMinutes = 180;

  bool _custom = false;
  int _customMin = 25;

  final TextEditingController _ctl = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    final m = widget.minutes;
    // 上次是自定义值：进来直接停在自定义档上，不要假装它属于某个预设。
    if (m > 0 && !_presets.contains(m)) {
      _custom = true;
      _customMin = m;
    }
    _ctl.text = '$_customMin';
  }

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 边打边跟：只认数字，超范围先夹住，但不抢走用户正在敲的内容。
  void _onType(String raw) {
    final n = int.tryParse(raw);
    if (n == null || n == 0) return;
    final v = n.clamp(_minMinutes, _maxMinutes);
    if (v != _customMin) setState(() => _customMin = v);
  }

  /// 收手时把框里定稿成合法值（空、太小的补成下限）。
  void _commitText() {
    final n = int.tryParse(_ctl.text) ?? _customMin;
    final v = n.clamp(_minMinutes, _maxMinutes);
    setState(() => _customMin = v);
    _ctl.text = '$v';
  }

  void _bump(int delta) {
    final v = (_customMin + delta).clamp(_minMinutes, _maxMinutes);
    setState(() => _customMin = v);
    _ctl.text = '$v';
    _focus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = iosIsDark(context);
    final tracking = iosTracking(context);
    final textColor = MeiloSkin.text(isDark);
    final mutedColor = MeiloSkin.sub(isDark);

    return SafeArea(
      top: false,
      // 小屏/大字号下八档列表会超出弹层高度 —— 让它自己滚，别压出溢出条。
      child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IosSheetGrip(dark: isDark),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
                child: Text(
                  '定时关闭',
                  style: MeiloType.title2(tracking)
                      .copyWith(color: textColor, fontWeight: FontWeight.w700),
                ),
              ),
              // 分组小标题只用六个字，避免和行内的「自定义」撞 find.text。
              const IosSectionHeader('自己定'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: IosGroupedCard(
                  dark: isDark,
                  children: [
                    IosListRow(
                      title: '自定义',
                      subtitle: _custom ? '$_customMin 分钟' : '自己填，5–180 分钟',
                      trailing: _custom
                          ? Icon(AppIcons.check, size: 20, color: textColor)
                          : null,
                      onTap: () {
                        setState(() => _custom = true);
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) _focus.requestFocus();
                        });
                      },
                      // 输入区挂在行脚：开着才出现，收起来时列表高度不跳。
                      footer: _custom ? _customEditor(isDark, tracking) : null,
                    ),
                    if (_custom)
                      IosListRow(
                        title: '开始计时：$_customMin 分钟后停止',
                        trailing: Icon(
                          AppIcons.arrowForward,
                          size: 20,
                          color: mutedColor,
                        ),
                        onTap: () {
                          _commitText();
                          Navigator.of(context).pop(_customMin);
                        },
                      ),
                  ],
                ),
              ),
              const IosSectionHeader('预设'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: IosGroupedCard(
                  dark: isDark,
                  children: [
                    for (final m in _presets)
                      IosListRow(
                        title: m == 0 ? '不开启' : '$m 分钟',
                        trailing: !_custom && widget.minutes == m
                            ? Icon(AppIcons.check, size: 20, color: textColor)
                            : null,
                        onTap: () => Navigator.of(context).pop(m),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
    );
  }

  /// 自定义分钟数的输入区：−5 / 键盘输入 / +5。
  ///
  /// 放在行脚而不是独立一屏 —— 用户只是微调一个数字，不该为此多一次页面跳转。
  Widget _customEditor(bool isDark, double tracking) {
    return Row(
      children: [
        _stepBtn(AppIcons.remove, '减少 5 分钟', isDark, () => _bump(-5)),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextField(
              controller: _ctl,
              focusNode: _focus,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              textAlign: TextAlign.center,
              cursorColor: MeiloSkin.text(isDark),
              style: MeiloType.title3(tracking).copyWith(
                color: MeiloSkin.text(isDark),
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3),
              ],
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                suffixText: '分钟',
                suffixStyle: MeiloType.footnote(tracking)
                    .copyWith(color: MeiloSkin.sub(isDark)),
                filled: true,
                fillColor: MeiloSkin.segmentTrack(isDark),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(MeiloSkin.radiusCard),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(MeiloSkin.radiusCard),
                  borderSide: BorderSide(
                    color: MeiloSkin.faint(isDark),
                    width: 1,
                  ),
                ),
              ),
              onChanged: _onType,
              onSubmitted: (_) => _commitText(),
              onTapOutside: (_) => _commitText(),
            ),
          ),
        ),
        _stepBtn(AppIcons.add, '增加 5 分钟', isDark, () => _bump(5)),
      ],
    );
  }

  Widget _stepBtn(IconData icon, String hint, bool isDark, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: hint,
      child: Pressable(
        onTap: onTap,
        builder: (context, pressed) => Container(
          width: MeiloSkin.iconButton,
          height: MeiloSkin.iconButton,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: pressed
                ? MeiloSkin.elevated(isDark)
                : MeiloSkin.segmentTrack(isDark),
            borderRadius: BorderRadius.circular(MeiloSkin.radiusCard),
          ),
          child: Icon(icon, size: 22, color: MeiloSkin.text(isDark)),
        ),
      ),
    );
  }
}
