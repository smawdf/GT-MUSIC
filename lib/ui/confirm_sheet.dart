import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import 'common.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';

/// 破坏性动作的确认表：一张说明卡 + 一张动作卡。
///
/// 为什么要有它：退出登录、清空收听历史、删除音源脚本，原来全挂在行尾一个
/// 小字形上，点下去就执行、而且回不来。iOS 的规矩是这类动作先确认再动手，
/// 这里照同一套做 —— 滑掉表、点「取消」、按返回键，都等于没发生。
///
/// 只给「一次点击换不回数据」的动作用它。预加载档位、主题这类能当场改回来
/// 的设置不要挂确认，确认太多等于没有确认。
Future<bool> confirmDestructive(
  BuildContext context, {
  required String title,
  String? message,
  required String action,
}) async {
  final ok = await showIosModalSheet<bool>(
    context: context,
    isScrollControlled: false,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (ctx) =>
        _ConfirmSheet(title: title, message: message, action: action),
  );
  return ok == true;
}

class _ConfirmSheet extends StatelessWidget {
  const _ConfirmSheet({
    required this.title,
    this.message,
    required this.action,
  });

  final String title;
  final String? message;
  final String action;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          MeiloSkin.pagePad,
          0,
          MeiloSkin.pagePad,
          10,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 36,
              height: 5,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: MeiloSkin.hairline(dark),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            IosGroupedCard(
              dark: dark,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    16,
                    IosKit.rowInset,
                    14,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: MeiloType.headline(tracking),
                      ),
                      if (message != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            message!,
                            textAlign: TextAlign.center,
                            style: MeiloType.footnote(tracking)
                                .copyWith(color: MeiloSkin.sub(dark)),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            IosGroupedCard(
              dark: dark,
              children: <Widget>[
                _SheetAction(
                  label: action,
                  color: MeiloSkin.destructive(dark),
                  onTap: () {
                    HapticFeedback.mediumImpact();
                    Navigator.of(context).pop(true);
                  },
                ),
                _SheetAction(
                  label: '取消',
                  color: MeiloSkin.text(dark),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    Navigator.of(context).pop(false);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 表内的一行动作：52 高、居中、无图标（iOS 动作表的排版）。
class _SheetAction extends StatelessWidget {
  const _SheetAction({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return Pressable(
      onTap: onTap,
      builder: (context, pressed) => Container(
        height: 52,
        alignment: Alignment.center,
        color: pressed
            ? MeiloSkin.hairline(iosIsDark(context)).withValues(alpha: 0.5)
            : null,
        child: Text(
          label,
          style: MeiloType.body(
            tracking,
          ).copyWith(fontSize: 17, fontWeight: FontWeight.w600, color: color),
        ),
      ),
    );
  }
}
