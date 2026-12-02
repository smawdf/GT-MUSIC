import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_output.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/audio_output_sheet.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 内存版音频输出后端：列举 / 切换 / 系统面板全部可断言，不碰平台通道。
class _FakeAudioOutputBackend implements AudioOutputBackend {
  _FakeAudioOutputBackend(this.devices);

  List<AudioOutputDevice> devices;
  final StreamController<List<AudioOutputDevice>> _changes =
      StreamController<List<AudioOutputDevice>>.broadcast();

  final List<String> selected = <String>[];
  int pickerCalls = 0;

  @override
  Future<List<AudioOutputDevice>> listDevices() async =>
      List<AudioOutputDevice>.from(devices);

  @override
  Future<bool> openSystemOutputPicker() async {
    pickerCalls++;
    return true;
  }

  @override
  Future<bool> selectDevice(String deviceId) async {
    selected.add(deviceId);
    devices = <AudioOutputDevice>[
      for (final d in devices)
        d.id == deviceId
            ? AudioOutputDevice(
                id: d.id,
                name: d.name,
                type: d.type,
                active: true,
              )
            : d.active
                ? AudioOutputDevice(
                    id: d.id,
                    name: d.name,
                    type: d.type,
                    active: false,
                  )
                : d,
    ];
    return true;
  }

  @override
  Stream<List<AudioOutputDevice>> watchDevices() => _changes.stream;

  /// 模拟耳机插拔：推一份新的设备列表。
  void emit(List<AudioOutputDevice> next) {
    devices = next;
    _changes.add(List<AudioOutputDevice>.from(next));
  }

  Future<void> close() => _changes.close();
}

AudioOutputDevice device(
  String id,
  String name,
  AudioOutputType type, {
  bool active = false,
}) => AudioOutputDevice(id: id, name: name, type: type, active: active);

BookAudio song(String id, String title, String artist, String rid) => BookAudio(
  id: id,
  albumId: 1,
  title: title,
  artist: artist,
  total: 1,
  cover: '',
  palette: null,
  episodes: [Episode(index: 1, rid: rid, name: title, duration: 215)],
);

void main() {
  group('AudioOutputDevice', () {
    test('fromMap 解析各类型设备与 isExternal', () {
      expect(
        AudioOutputDevice.fromMap(<String, Object?>{
          'id': 'speaker:0',
          'name': '手机扬声器',
          'type': 'speaker',
          'active': true,
        }),
        equals(
          device('speaker:0', '手机扬声器', AudioOutputType.speaker, active: true),
        ),
      );
      final bt = AudioOutputDevice.fromMap(<String, Object?>{
        'id': 'bluetooth:1',
        'name': 'AirPods Pro',
        'type': 'bluetooth',
        'active': true,
      });
      expect(bt.type, AudioOutputType.bluetooth);
      expect(bt.isExternal, isTrue);
      expect(
        AudioOutputDevice.fromMap(<String, Object?>{
          'id': 'wiredHeadset:2',
          'name': '有线耳机',
          'type': 'wiredHeadset',
        }).type,
        AudioOutputType.wiredHeadset,
      );
      expect(
        AudioOutputDevice.fromMap(<String, Object?>{
          'id': 'usb:3',
          'name': 'USB 音频',
          'type': 'usb',
        }).type,
        AudioOutputType.usb,
      );
      expect(
        AudioOutputDevice.fromMap(<String, Object?>{
          'id': 'cast:4',
          'name': '投屏',
          'type': 'cast',
        }).type,
        AudioOutputType.cast,
      );
      expect(
        AudioOutputDevice.fromMap(<String, Object?>{
          'id': 'x',
          'name': '未知',
          'type': 'unexpected',
        }).type,
        AudioOutputType.other,
      );
      // == / hashCode：同字段的设备必须相等。
      expect(
        bt,
        equals(
          device('bluetooth:1', 'AirPods Pro', AudioOutputType.bluetooth,
              active: true),
        ),
      );
      expect(
        bt.hashCode,
        device('bluetooth:1', 'AirPods Pro', AudioOutputType.bluetooth,
                active: true)
            .hashCode,
      );
    });
  });

  group('sanitizeAudioOutputDevices', () {
    test('同一副耳机的多条 profile 合并成一条，并保留 active 的那条', () {
      final raw = <AudioOutputDevice>[
        device('bluetooth:11', 'Xiaomi Buds 4 Pro', AudioOutputType.bluetooth),
        device(
          'bluetooth:12',
          ' xiaomi buds 4 pro ',
          AudioOutputType.bluetooth,
          active: true,
        ),
        device('bluetooth:13', 'Xiaomi Buds 4 Pro', AudioOutputType.bluetooth),
        device('speaker', '手机扬声器', AudioOutputType.speaker),
      ];
      final clean = sanitizeAudioOutputDevices(raw);
      expect(clean, hasLength(2));
      final buds = clean.firstWhere((d) => d.type == AudioOutputType.bluetooth);
      expect(buds.id, 'bluetooth:12', reason: '重复项里应保留 active 的那条');
      expect(buds.active, isTrue);
      expect(clean.where((d) => d.active), hasLength(1));
    });

    test('多条同时 active 时只保留第一条，其余被降为 false', () {
      final clean = sanitizeAudioOutputDevices(<AudioOutputDevice>[
        device('speaker', '手机扬声器', AudioOutputType.speaker, active: true),
        device('bt', 'AirPods Pro', AudioOutputType.bluetooth, active: true),
        device('bt2', 'Sony WH-1000XM5', AudioOutputType.bluetooth, active: true),
      ]);
      expect(clean, hasLength(3));
      expect(clean.where((d) => d.active), hasLength(1));
      expect(clean.first.active, isTrue);
      expect(clean.skip(1).every((d) => !d.active), isTrue);
    });

    test('不同设备类型同名不会被合并（蓝牙与有线各留一条）', () {
      final clean = sanitizeAudioOutputDevices(<AudioOutputDevice>[
        device('bt', '耳机', AudioOutputType.bluetooth, active: true),
        device('wired', '耳机', AudioOutputType.wiredHeadset),
      ]);
      expect(clean, hasLength(2));
    });
  });

  group('AudioOutputController', () {
    test('初始加载 / 流式更新（蓝牙插入拔出）/ 选择 / 系统面板', () async {
      final speaker = device('speaker', '手机扬声器', AudioOutputType.speaker,
          active: true);
      final bt = device('bt', 'AirPods Pro', AudioOutputType.bluetooth);
      final backend = _FakeAudioOutputBackend(<AudioOutputDevice>[speaker, bt]);
      final controller = AudioOutputController(backend: backend);
      addTearDown(() {
        controller.dispose();
        backend.close();
      });
      await controller.start();

      expect(controller.devices, hasLength(2));
      expect(controller.activeDevice, speaker);
      expect(controller.hasExternalActive, isFalse);

      // 模拟蓝牙耳机插入：active 切到蓝牙。
      backend.emit(<AudioOutputDevice>[
        device('speaker', '手机扬声器', AudioOutputType.speaker),
        device('bt', 'AirPods Pro', AudioOutputType.bluetooth, active: true),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(controller.hasExternalActive, isTrue);
      expect(controller.activeDevice.name, 'AirPods Pro');

      // 模拟拔出：回扬声器。
      backend.emit(<AudioOutputDevice>[
        device('speaker', '手机扬声器', AudioOutputType.speaker, active: true),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(controller.hasExternalActive, isFalse);

      // 选择设备 + 系统面板。
      backend.emit(<AudioOutputDevice>[speaker, bt]);
      await Future<void>.delayed(Duration.zero);
      expect(await controller.selectDevice('bt'), isTrue);
      expect(backend.selected, <String>['bt']);
      expect(controller.activeDevice.name, 'AirPods Pro');
      expect(await controller.openSystemPicker(), isTrue);
      expect(backend.pickerCalls, 1);

      await controller.refresh();
      expect(controller.devices, hasLength(2));
    });

    test('重复蓝牙设备经 controller 去重后只剩一条且只有一条 active', () async {
      final backend = _FakeAudioOutputBackend(<AudioOutputDevice>[
        device('speaker', '手机扬声器', AudioOutputType.speaker),
        device(
          'bluetooth:11',
          'Xiaomi Buds 4 Pro',
          AudioOutputType.bluetooth,
          active: true,
        ),
        device(
          'bluetooth:12',
          'Xiaomi Buds 4 Pro',
          AudioOutputType.bluetooth,
          active: true,
        ),
      ]);
      final controller = AudioOutputController(backend: backend);
      addTearDown(() {
        controller.dispose();
        backend.close();
      });
      await controller.start();

      expect(controller.devices, hasLength(2));
      expect(controller.devices.where((d) => d.active), hasLength(1));
      expect(controller.hasExternalActive, isTrue);

      // 热插拔事件同样走清洗：两条同名蓝牙仍只留一条。
      backend.emit(<AudioOutputDevice>[
        device('speaker', '手机扬声器', AudioOutputType.speaker),
        device(
          'bluetooth:11',
          'Xiaomi Buds 4 Pro',
          AudioOutputType.bluetooth,
          active: true,
        ),
        device(
          'bluetooth:12',
          'Xiaomi Buds 4 Pro',
          AudioOutputType.bluetooth,
          active: true,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(controller.devices, hasLength(2));
      expect(controller.devices.where((d) => d.active), hasLength(1));
    });

    test('PlatformAudioOutputBackend 非 Android 安全降级，不碰未注册通道', () async {
      // flutter test 跑在 Windows / Linux 上，Platform.isAndroid 为 false。
      // 下面任何一次调用若误触 MethodChannel 都会抛 MissingPluginException。
      const backend = PlatformAudioOutputBackend();
      final devices = await backend.listDevices();
      expect(devices, hasLength(1));
      expect(devices.single.id, 'speaker');
      expect(devices.single.name, '本机扬声器');
      expect(devices.single.active, isTrue);
      expect(await backend.openSystemOutputPicker(), isFalse);
      expect(await backend.selectDevice('bt'), isFalse);
      // watchDevices 返回空流：listen 不抛异常，也不会投递平台错误。
      final sub = backend.watchDevices().listen((_) {});
      await sub.cancel();
    });
  });

  group('UI', () {
    testWidgets('showAudioOutputSheet 渲染列表 / 勾选态 / 切换 / 系统面板',
        (tester) async {
      final speaker = device('speaker', '手机扬声器', AudioOutputType.speaker,
          active: true);
      final bt = device('bt', 'AirPods Pro', AudioOutputType.bluetooth);
      final backend = _FakeAudioOutputBackend(<AudioOutputDevice>[speaker, bt]);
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
      expect(find.text('手机扬声器'), findsOneWidget);
      expect(find.text('AirPods Pro'), findsOneWidget);
      expect(find.text('系统音频输出切换'), findsOneWidget);
      // 活跃设备右侧勾选标记。
      expect(find.byIcon(AppIcons.check), findsOneWidget);

      // 点击蓝牙设备：下发切换 + 面板关掉。
      await tester.tap(find.text('AirPods Pro'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(backend.selected, <String>['bt']);
      expect(controller.activeDevice.name, 'AirPods Pro');

      // 再开一次，点「系统音频输出切换」。
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.tap(find.byKey(const ValueKey<String>('audio-output-system-picker')));
      await tester.pump();
      expect(backend.pickerCalls, 1);
    });

    testWidgets('NowPlaying 注入蓝牙设备：高亮 + 设备名 + 点击弹面板（360dp 零溢出）',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tester.view.physicalSize = const Size(360, 640) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final state = AppState();
      state.db['m1'] = song('m1', '晴天', '周杰伦', 'kw:1');
      state.setBook('m1');
      final player = PlayerService(state);

      final bt = device('bt:1', 'AirPods Pro', AudioOutputType.bluetooth,
          active: true);
      final backend = _FakeAudioOutputBackend(<AudioOutputDevice>[bt]);
      final controller = AudioOutputController(backend: backend);
      addTearDown(() {
        controller.dispose();
        backend.close();
      });
      await controller.start();

      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: NowPlaying(
            state: state,
            player: player,
            palette: CoverPalette.fallback,
            dark: true,
            onClose: () {},
            audioOutput: controller,
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 320));

      final button = find.byKey(const ValueKey<String>('now-playing-audio-output-btn'));
      expect(button, findsOneWidget);
      expect(find.byIcon(AppIcons.bluetooth), findsOneWidget);
      expect(find.text('AirPods Pro'), findsOneWidget);

      // 回归：外接蓝牙键**不画**面板切换胶囊方框 —— 旧实现那枚 36×32 的
      // Positioned 方框会把图标顶出上沿、把设备名压在下沿截断。
      expect(
        find.byKey(const ValueKey<String>('am-bottom-pill-音频输出：AirPods Pro')),
        findsNothing,
      );
      // 四颗等分后蓝牙键在 360dp 屏上应拿到约 77dp，而不是旧的写死 56dp。
      final buttonWidth = tester.getSize(button).width;
      expect(buttonWidth, greaterThanOrEqualTo(74));
      // 图标在上、设备名在下，两者不重叠；设备名完整落在按键矩形内。
      final iconRect = tester.getRect(find.byIcon(AppIcons.bluetooth));
      final nameRect = tester.getRect(find.text('AirPods Pro'));
      final buttonRect = tester.getRect(button);
      expect(iconRect.bottom, lessThanOrEqualTo(nameRect.top));
      expect(nameRect.left, greaterThanOrEqualTo(buttonRect.left));
      expect(nameRect.right, lessThanOrEqualTo(buttonRect.right));
      expect(nameRect.bottom, lessThanOrEqualTo(buttonRect.bottom));

      // 点击弹出音频输出面板。
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.text('音频输出'), findsOneWidget);

      // 360dp 窄屏零溢出。
      expect(tester.takeException(), isNull);
    });
  });
}
