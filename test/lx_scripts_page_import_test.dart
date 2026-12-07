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
import 'package:flutter_test/flutter_test.dart';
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
}
