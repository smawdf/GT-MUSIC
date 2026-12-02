import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_output.dart';
import 'package:gt_listen/notif_controls.dart';
import 'package:gt_listen/ui/audio_output_sheet.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/context_menu.dart';

/// Batch D3 收官打磨的系统级回归：
/// - 通知栏音乐文案（isMusic）默认契约不破；
/// - 音频输出弹层顶栏副标题随设备切换实时刷新；
/// - iOS 上下文菜单毛玻璃随路由出现且可点背景关闭；
/// - Android 桌面小组件资源完整性（圆角裁剪 / 22dp 卡片 / 语义描述）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('通知栏左侧按钮文案', () {
    test('音乐模式未收藏是「收藏」，听书默认仍是「加入书架」', () {
      final music = notifLeadingControls(
        hasBook: true,
        faved: false,
        isMusic: true,
      ).single;
      expect(music.label, '收藏');
      expect(music.androidIcon, 'drawable/ic_notif_heart');
      expect(music.customAction!.name, kNotifActionLike);

      final book = notifLeadingControls(hasBook: true, faved: false).single;
      expect(book.label, '加入书架');
    });

    test('已收藏两态都是「取消收藏」，没书仍是空表', () {
      expect(
        notifLeadingControls(hasBook: true, faved: true, isMusic: true)
            .single
            .label,
        '取消收藏',
      );
      expect(notifLeadingControls(hasBook: false, faved: false, isMusic: true),
          isEmpty);
    });
  });

  group('音频输出弹层顶栏副标题', () {
    testWidgets('切换当前设备后副标题立即更新', (tester) async {
      final backend = _MemoryAudioOutputBackend(<AudioOutputDevice>[
        const AudioOutputDevice(
          id: 'speaker',
          name: '手机扬声器',
          type: AudioOutputType.speaker,
          active: true,
        ),
        const AudioOutputDevice(
          id: 'bt',
          name: 'AirPods Pro',
          type: AudioOutputType.bluetooth,
          active: false,
        ),
      ]);
      final controller = AudioOutputController(backend: backend);
      addTearDown(() {
        controller.dispose();
        backend.close();
      });
      await controller.start();

      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showAudioOutputSheet(
                  context: context,
                  controller: controller,
                  dark: true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));

      expect(find.text('音频输出'), findsOneWidget);
      expect(find.text('正在通过 手机扬声器 播放'), findsOneWidget);

      // 模拟系统把输出切到蓝牙：列表热更新，顶栏副标题必须跟着变。
      backend.emit(<AudioOutputDevice>[
        const AudioOutputDevice(
          id: 'speaker',
          name: '手机扬声器',
          type: AudioOutputType.speaker,
          active: false,
        ),
        const AudioOutputDevice(
          id: 'bt',
          name: 'AirPods Pro',
          type: AudioOutputType.bluetooth,
          active: true,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('正在通过 手机扬声器 播放'), findsNothing);
      expect(find.text('正在通过 AirPods Pro 播放'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('iOS 上下文菜单毛玻璃', () {
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }

    testWidgets('打开过程中存在 BackdropFilter，点背景可关闭', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const ValueKey<String>('open-context'),
                onPressed: () => showIosContextMenu(
                  context: context,
                  dark: true,
                  preview: const IosContextPreviewCard(
                    dark: true,
                    coverUrl: '',
                    title: '晴天',
                    subtitle: '周杰伦',
                  ),
                  actions: <IosContextAction>[
                    IosContextAction(
                      label: '下一首播放',
                      icon: AppIcons.play,
                      onTap: () {},
                    ),
                  ],
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));

      await tester.tap(find.byKey(const ValueKey<String>('open-context')));
      // 动画中途与落位后都应有毛玻璃层（渐进 sigma 从 0 涨到 18）。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byType(BackdropFilter), findsWidgets);
      await settle(tester);
      expect(find.byType(BackdropFilter), findsWidgets);
      expect(find.byKey(const ValueKey<String>('ios-context-backdrop')),
          findsOneWidget);

      // 点背景空白处关闭，交互未被模糊层挡住。
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('ios-context-menu')),
          findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Android 桌面小组件资源完整性', () {
    const res = 'android/app/src/main/res';
    const kotlin =
        'android/app/src/main/kotlin/com/yg/gt_listen/MusicAppWidgetProvider.kt';

    test('圆角裁剪函数、10dp 半径接线都在 Provider 里', () {
      final src = File(kotlin).readAsStringSync();
      expect(src, contains('fun roundCorners('));
      expect(src, contains('roundCorners(bitmap'));
      expect(src, contains('BitmapShader'));
      expect(src, contains('10f *'));
    });

    test('卡片底 22dp 圆角 + 1dp 白描边，封面占位与语义描述齐全', () {
      final bg = File('$res/drawable/widget_bg_rounded.xml').readAsStringSync();
      expect(bg, contains('android:radius="22dp"'));
      expect(bg, contains('#EB1C1C1E'));
      expect(bg, contains('#1FFFFFFF'));
      expect(bg, contains('android:width="1dp"'));

      final layout =
          File('$res/layout/widget_music_player.xml').readAsStringSync();
      expect(layout, contains('56dp'));
      expect(layout, contains('15sp'));
      expect(layout, contains('12sp'));
      expect(layout, contains('@string/widget_prev'));
      expect(layout, contains('@string/widget_play_pause'));
      expect(layout, contains('@string/widget_next'));
      expect(layout, contains('@string/widget_cover'));
      expect(layout, contains('@drawable/widget_cover_placeholder'));

      final strings = File('$res/values/strings.xml').readAsStringSync();
      for (final name in <String>[
        'widget_prev',
        'widget_play_pause',
        'widget_next',
        'widget_cover',
      ]) {
        expect(strings, contains('name="$name"'), reason: '缺 $name');
      }
      expect(File('$res/drawable/widget_cover_placeholder.xml').existsSync(),
          isTrue);
    });
  });
}

class _MemoryAudioOutputBackend implements AudioOutputBackend {
  _MemoryAudioOutputBackend(this.devices);

  List<AudioOutputDevice> devices;
  final StreamController<List<AudioOutputDevice>> _changes =
      StreamController<List<AudioOutputDevice>>.broadcast();

  @override
  Future<List<AudioOutputDevice>> listDevices() async =>
      List<AudioOutputDevice>.from(devices);

  @override
  Future<bool> openSystemOutputPicker() async => true;

  @override
  Future<bool> selectDevice(String deviceId) async => true;

  @override
  Stream<List<AudioOutputDevice>> watchDevices() => _changes.stream;

  void emit(List<AudioOutputDevice> next) {
    devices = next;
    _changes.add(List<AudioOutputDevice>.from(next));
  }

  Future<void> close() => _changes.close();
}
