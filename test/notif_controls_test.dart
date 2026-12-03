import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/notif_controls.dart';

void main() {
  group('卡片左侧按钮', () {
    test('没在放书时不给按钮', () {
      expect(notifLeadingControls(hasBook: false, faved: false), isEmpty);
    });

    test('未收藏是空心心 + 加入书架', () {
      final c = notifLeadingControls(hasBook: true, faved: false).single;
      expect(c.androidIcon, 'drawable/ic_notif_heart');
      expect(c.label, '加入书架');
      expect(c.customAction!.name, kNotifActionLike);
    });

    test('已收藏是实心心 + 取消收藏', () {
      final c = notifLeadingControls(hasBook: true, faved: true).single;
      expect(c.androidIcon, 'drawable/ic_notif_heart_on');
      expect(c.label, '取消收藏');
      expect(c.customAction!.name, kNotifActionLike);
    });
  });

  group('卡片右侧按钮', () {
    test('图标跟着播放模式走，文案原样透传', () {
      for (final c in [
        notifTrailingControls(mode: 'all', label: '顺序连播全集').single,
        notifTrailingControls(mode: 'one', label: '单回循环').single,
        notifTrailingControls(mode: 'shuffle', label: '随机播放').single,
      ]) {
        expect(c.customAction!.name, kNotifActionMode);
      }
      expect(
        notifTrailingControls(mode: 'all', label: '顺序连播全集').single.androidIcon,
        'drawable/ic_notif_repeat_all',
      );
      expect(
        notifTrailingControls(mode: 'one', label: '单回循环').single.androidIcon,
        'drawable/ic_notif_repeat_one',
      );
      expect(
        notifTrailingControls(
          mode: 'shuffle',
          label: '随机播放',
        ).single.androidIcon,
        'drawable/ic_notif_shuffle',
      );
      expect(
        notifTrailingControls(mode: 'off', label: '播完即停').single.androidIcon,
        'drawable/ic_notif_list_play',
      );
      expect(
        notifTrailingControls(mode: 'one', label: '单回循环').single.label,
        '单回循环',
      );
    });
  });

  group('图标资源', () {
    // androidIcon 是资源名字符串，Dart 侧拼错只有真机才看得出，这里对齐文件名。
    const names = [
      'ic_notif_heart',
      'ic_notif_heart_on',
      'ic_notif_repeat_all',
      'ic_notif_repeat_one',
      'ic_notif_list_play',
      'ic_notif_shuffle',
    ];
    const densities = ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'];
    const res = 'android/app/src/main/res';

    test('六个图标都是 drawable/ 下的 24dp 统一 VectorDrawable', () {
      for (final n in names) {
        final f = File('$res/drawable/$n.xml');
        expect(f.existsSync(), isTrue, reason: '缺 ${f.path}');
        final xml = f.readAsStringSync();
        expect(xml, contains('<vector'), reason: n);
        expect(xml, contains('android:width="24dp"'), reason: n);
        expect(xml, contains('android:height="24dp"'), reason: n);
        expect(xml, contains('android:viewportWidth="24"'), reason: n);
        expect(xml, contains('android:viewportHeight="24"'), reason: n);
        // 统一 1.9dp 圆角描边、纯白：六个图标在通知卡片上要一样重。
        expect(xml, contains('android:strokeWidth="1.9"'), reason: n);
        expect(xml, contains('android:strokeColor="#FFFFFFFF"'), reason: n);
        expect(xml, contains('android:strokeLineCap="round"'), reason: n);
        expect(xml, contains('android:strokeLineJoin="round"'), reason: n);
      }
    });

    test('旧的五档光栅 PNG 已删除，不再和 XML 撞资源名', () {
      for (final d in densities) {
        for (final n in names) {
          final f = File('$res/drawable-$d/$n.png');
          expect(f.existsSync(), isFalse, reason: '应删除 ${f.path}');
        }
      }
    });

    test('Dart 里的图标名都能在 drawable/ 找到对应 xml', () {
      for (final icon in [
        notifLeadingControls(hasBook: true, faved: false).single.androidIcon,
        notifLeadingControls(hasBook: true, faved: true).single.androidIcon,
        notifModeIcon('all'),
        notifModeIcon('one'),
        notifModeIcon('shuffle'),
        notifModeIcon('off'),
      ]) {
        final file = icon.substring('drawable/'.length);
        expect(
          File('$res/drawable/$file.xml').existsSync(),
          isTrue,
          reason: icon,
        );
      }
    });

    test('keep.xml 仍把 ic_notif_* 钉给资源收缩器', () {
      final keep = File('$res/raw/keep.xml').readAsStringSync();
      expect(keep, contains('@drawable/ic_notif_*'));
    });
  });

  group('播放命令该不该认', () {
    test('用户自己按过暂停、中断刚结束：不认（系统替用户按的）', () {
      expect(
        shouldAcceptPlayCommand(
          pausedBeforeInterruption: true,
          sinceInterruptionEnd: const Duration(milliseconds: 200),
        ),
        isFalse,
      );
    });

    test('中断结束很久之后按播放：认', () {
      expect(
        shouldAcceptPlayCommand(
          pausedBeforeInterruption: true,
          sinceInterruptionEnd: const Duration(seconds: 30),
        ),
        isTrue,
      );
    });

    test('中断前我们在放（不是用户按的暂停）：中断结束后的续播要认', () {
      expect(
        shouldAcceptPlayCommand(
          pausedBeforeInterruption: false,
          sinceInterruptionEnd: Duration.zero,
        ),
        isTrue,
      );
    });

    test('窗口边界：差一毫秒还算自动恢复，到点就放行', () {
      expect(
        shouldAcceptPlayCommand(
          pausedBeforeInterruption: true,
          sinceInterruptionEnd:
              kAutoResumeGuard - const Duration(milliseconds: 1),
        ),
        isFalse,
      );
      expect(
        shouldAcceptPlayCommand(
          pausedBeforeInterruption: true,
          sinceInterruptionEnd: kAutoResumeGuard,
        ),
        isTrue,
      );
    });
  });
}
