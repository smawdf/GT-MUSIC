// 社区脚本页的「从文件导入」整条路：点行 → 平台选择器 → 读字节 → 并表 → 报跳过。
//
// 这里用一个假的 FilePickerPlatform 顶掉真选择器（FilePicker 是 abstract final，
// 只能从它背后的 PlatformInterface 下手），PlatformFile 也从内存里造。这样能在
// 一次 widget 测试里把「收下的」「挡下的」两种结局都看到 —— 挡下的那条尤其
// 重要：它是防止混淆包把 QuickJS 进程弄死的闸。
import 'dart:convert';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/incoming_import_bridge.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_script_file.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/lx_scripts_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lx_fake_engine.dart';

const String _scriptA = '''
/*!
 * @name 甲源
 * @version 1.0.0
 * @author alice
 */
globalThis.lx.on('request', async () => 'http://a')
''';

const String _scriptB = '''
/*!
 * @name 乙源
 * @version 2.0.0
 * @author bob
 */
globalThis.lx.on('request', async () => 'http://b')
''';

List<int> _bundleBytes() => utf8.encode(
      LxScriptBundle.encode([
        LxScript.parse(_scriptA)!,
        LxScript.parse(_scriptB)!,
      ]),
    );

final class _MemoryFile extends PlatformFile {
  _MemoryFile(this.name, this.bytes);

  @override
  final String name;

  final List<int> bytes;

  @override
  Uri get uri => Uri.parse('memory:///$name');

  @override
  XFile get xFile => XFile.fromData(Uint8List.fromList(bytes), name: name);

  @override
  int? lengthSync() => bytes.length;

  @override
  Future<int?> length() async => bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList(bytes);

  @override
  Stream<Uint8List> readAsByteStream() =>
      Stream<Uint8List>.value(Uint8List.fromList(bytes));
}

final class _FakePicker extends FilePickerPlatform {
  _FakePicker(this.files);

  final List<PlatformFile> files;

  int calls = 0;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    calls++;
    return files;
  }
}

Widget _host(AppState state, {LxSourceHub? hub}) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: LxScriptsPage(state: state, hub: hub),
    ),
  ),
);

/// 装一只只用假引擎的容器：试跑这条路不需要真 QuickJS。
///
/// preload 也给成占位串：widget 测试里读 assets 是真 IO，假时钟推不动它，
/// 会让第二次试跑永远停在「试跑中…」（胶水本身由 lx_sandbox_test 负责）。
LxSourceHub _hubWith(FakeEngine engine) => LxSourceHub(
  preload: '// preload',
  engineFactory: (onMessage) => engine..onMessage = onMessage,
);

/// 试跑要读 assets 里的 preload，那是真异步；widget 测试的假时钟不推进它。
/// 所以「真等一下 → 回假时钟看一眼」地轮询到画面出现为止，而不是赌一个固定毫秒数。
Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('试跑结论三秒内没落到页面上：$finder');
}

/// 用假 MethodChannel 接住 shareFiles，调用后把参数原样留下。
final class _ShareLog {
  MethodCall? call;

  Future<dynamic> handle(MethodCall call) async {
    this.call = call;
    return true;
  }
}

void _installShareChannel(_ShareLog log) {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('com.yg.gt_listen/share'),
    log.handle,
  );
}

void _clearShareChannel() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('com.yg.gt_listen/share'),
    null,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('选中两个文件：收下能解析的，挡下超大的，并把原因留在页面上', (tester) async {
    final state = AppState();
    final picker = _FakePicker(<PlatformFile>[
      _MemoryFile('甲源.js', utf8.encode(_scriptA)),
      _MemoryFile('混淆包.js', List<int>.filled(kLxScriptMaxBytes + 1, 0x20)),
    ]);
    final before = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = before);

    await tester.pumpWidget(_host(state));
    await tester.tap(find.text('从文件导入'));
    await tester.pumpAndSettle();

    expect(picker.calls, 1);
    expect(state.lxScripts.length, 1);
    expect(state.lxScripts.single.name, '甲源');
    expect(find.text('甲源'), findsOneWidget);
    // 没导入的那块要写明是哪个文件、为什么。
    expect(find.text('没导入的'), findsOneWidget);
    expect(find.text('混淆包.js'), findsOneWidget);
    expect(find.textContaining('512 KB'), findsWidgets);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('用户取消选择时什么都不发生', (tester) async {
    final state = AppState();
    final picker = _FakePicker(<PlatformFile>[]);
    final before = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = before);

    await tester.pumpWidget(_host(state));
    await tester.tap(find.text('从文件导入'));
    await tester.pumpAndSettle();

    expect(picker.calls, 1);
    expect(state.lxScripts, isEmpty);
    expect(find.text('还没有音乐扩展音源'), findsOneWidget);
    expect(find.text('没导入的'), findsNothing);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('导入之后就地试跑，把「它能给到哪一档」写在行上', (tester) async {
    final state = AppState();
    final hub = _hubWith(FakeEngine());
    addTearDown(hub.dispose);
    final picker = _FakePicker(<PlatformFile>[
      _MemoryFile('甲源.js', utf8.encode(_scriptA)),
    ]);
    final before = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = before);

    await tester.pumpWidget(_host(state, hub: hub));
    await tester.tap(find.text('从文件导入'));
    await tester.pump();
    // 默认假引擎只声明 wy 的 128k/320k/flac/master —— 最高就是母带。
    await _until(tester, find.textContaining('wy 最高 母带'));

    expect(find.textContaining('wy 最高 母带'), findsOneWidget);
    expect(find.text('试跑中…'), findsNothing);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('脚本跑不起来时，行上直接写原因，不留给「最近报错」', (tester) async {
    final state = AppState();
    final hub = _hubWith(FakeEngine(mode: 'badInit'));
    addTearDown(hub.dispose);
    final picker = _FakePicker(<PlatformFile>[
      _MemoryFile('甲源.js', utf8.encode(_scriptA)),
    ]);
    final before = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = before);

    await tester.pumpWidget(_host(state, hub: hub));
    await tester.tap(find.text('从文件导入'));
    await tester.pump();
    await _until(tester, find.textContaining('跑不起来：'));

    expect(find.textContaining('跑不起来：脚本写坏了'), findsOneWidget);
    expect(find.textContaining('LxScriptError'), findsNothing);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('导入 .json 音源合集包：一次收下多条脚本', (tester) async {
    final state = AppState();
    final picker = _FakePicker(<PlatformFile>[
      _MemoryFile('合集包.json', _bundleBytes()),
    ]);
    final before = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = before);

    await tester.pumpWidget(_host(state));
    await tester.tap(find.text('从文件导入'));
    await tester.pumpAndSettle();

    expect(picker.calls, 1);
    expect(state.lxScripts.length, 2);
    expect(
      state.lxScripts.map((s) => s.name).toSet(),
      <String>{'甲源', '乙源'},
    );
    expect(find.text('甲源'), findsOneWidget);
    expect(find.text('乙源'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('批量分享合集包：shareFiles 收到 1 个 .json payload，内容可被 LxScriptBundle 解析',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = AppState();
    final log = _ShareLog();
    _installShareChannel(log);
    addTearDown(_clearShareChannel);
    state.markLxScripts([
      LxScript.parse(_scriptA)!,
      LxScript.parse(_scriptB)!,
    ]);

    await tester.pumpWidget(_host(state));
    await tester.tap(find.text('批量分享音源'));
    await tester.pumpAndSettle();

    // 两条脚本都启用了，进入选择模式时已全部预选。
    expect(find.text('已选 2 / 2 条'), findsOneWidget);
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();

    expect(find.text('分享 2 条音源'), findsOneWidget);
    await tester.tap(find.text('分享音源合集包（推荐）'));
    await tester.pumpAndSettle();

    expect(log.call, isNotNull);
    expect(log.call!.method, 'shareFiles');
    final args = log.call!.arguments as Map<dynamic, dynamic>;
    expect(args['title'], '分享音源合集包');
    final files = args['files'] as List<dynamic>;
    expect(files.length, 1);
    final file = files.single as Map<dynamic, dynamic>;
    expect(file['name'], endsWith('.json'));
    expect(file['mime'], 'application/json');
    final bytes = file['bytes'] as Uint8List;
    final decoded = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    expect(decoded['format'], kLxBundleFormat);
    final scripts = decoded['scripts'] as List<dynamic>;
    expect(scripts.length, 2);
    final result = LxScriptImport.run(
      files: [LxScannedFile(file['name'] as String, bytes)],
      existing: const <LxScript>[],
    );
    expect(result.scripts.length, 2);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('批量分享原始脚本：shareFiles 收到 N 个 .js payload', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = AppState();
    final log = _ShareLog();
    _installShareChannel(log);
    addTearDown(_clearShareChannel);
    state.markLxScripts([
      LxScript.parse(_scriptA)!,
      LxScript.parse(_scriptB)!,
    ]);

    await tester.pumpWidget(_host(state));
    await tester.tap(find.text('批量分享音源'));
    await tester.pumpAndSettle();
    // 取消勾选乙源，只分享一条，验证 payload 数量跟选择走。
    await tester.tap(find.text('乙源'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 / 2 条'), findsOneWidget);

    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分享原始脚本（.js）'));
    await tester.pumpAndSettle();

    expect(log.call, isNotNull);
    expect(log.call!.method, 'shareFiles');
    final args = log.call!.arguments as Map<dynamic, dynamic>;
    expect(args['title'], '分享音源脚本');
    final files = args['files'] as List<dynamic>;
    expect(files.length, 1);
    final file = files.single as Map<dynamic, dynamic>;
    expect(file['name'], endsWith('.js'));
    expect(file['mime'], 'text/plain');
    expect(utf8.decode(file['bytes'] as Uint8List), _scriptA);

    await tester.pump(const Duration(seconds: 3));
  });

  test('IncomingImportBridge: parseFiles 把原生 payload 转成 LxScannedFile', () {
    final bytes = Uint8List.fromList(utf8.encode(_scriptA));
    final parsed = IncomingImportBridge.parseFiles(<Object?>[
      <String, Object>{'name': '甲源.js', 'bytes': bytes},
      <String, Object>{'name': '坏条目', 'bytes': 'not bytes'},
      <String, Object>{'bytes': bytes},
    ]);
    expect(parsed.length, 1);
    expect(parsed.single.fileName, '甲源.js');
    expect(parsed.single.bytes, bytes);
  });

  testWidgets('IncomingImportBridge: onFiles 与 consumePending 都把原生文件交给 handler',
      (tester) async {
    final bytes = Uint8List.fromList(utf8.encode(_scriptA));
    final channel = MethodChannel('com.yg.gt_listen/incoming_import');
    final received = <List<LxScannedFile>>[];
    IncomingImportBridge.setHandler(received.add);
    addTearDown(() => IncomingImportBridge.setHandler(null));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'consumePending') {
        return <Map<String, Object>>[
          <String, Object>{'name': '甲源.js', 'bytes': bytes},
        ];
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final pending = await IncomingImportBridge.consumePending();
    expect(pending.length, 1);
    expect(pending.single.fileName, '甲源.js');

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('onFiles', <Map<String, Object>>[
          <String, Object>{'name': '乙源.js', 'bytes': bytes},
        ]),
      ),
      (data) {},
    );
    await tester.pump();

    expect(received.length, 1);
    expect(received.single.single.fileName, '乙源.js');
  });
}
