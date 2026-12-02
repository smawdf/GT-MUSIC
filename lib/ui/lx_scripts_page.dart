import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../lx_catalog.dart';
import '../lx_script.dart';
import '../lx_script_file.dart';
import '../lx_sandbox.dart';
import '../lx_script_store.dart';
import '../lx_source.dart';
import '../state.dart';
import 'confirm_sheet.dart';
import 'ios/app_icons.dart';
import 'lx_test_sheet.dart';
import 'ios/kit.dart';
import 'pressable.dart';
import 'toast.dart';

/// 分组小标题：左内距归零（外层已有 16dp 页边距）。
Widget _sectionHeader(String text) =>
    IosSectionHeader(text, padding: const EdgeInsets.fromLTRB(0, 24, 0, 8));

/// 设置 → 扩展 →「社区音源脚本」（洛雪 LX 格式）。
///
/// 这一页只管一件事：把用户手上的脚本收进来、显示出来、允许关掉或删掉。
/// 它不解释某条脚本里写了什么 —— 脚本是别人写的代码，这里的立场是「用户
/// 自己知道他从哪抄来的」，App 只保证三件事：
/// 1. 脚本在 QuickJS 里跑，拿不到 Dart 侧的任何一个对象（见 lib/lx_sandbox.dart）；
/// 2. 它要联网必须经过宿主的 [LxFetcher]（超时、方法、头都是宿主定的）；
/// 3. 档位只报「宿主请求成功的那一档」—— LX 契约里 `data.type` 是 preload 填的
///    请求档回显，脚本改不了它，所以脚本内部偷偷降档这里看不出来。要退档靠
///    能力表事先筛（见 lib/lx_source.dart 的 `_maybeSupports`），不靠事后识别。
///
/// 版式跟自建库页同一套：分组卡 + 行内状态，没有弹窗（全站不推 Navigator 路由，
/// 弹层会把底部玻璃簇盖住）。导入三条路：选文件、读剪贴板、就地贴一段文本。
/// 三条都落在 [LxScriptStore.upsert] 上，同一条脚本再导一次就是升级，不会变成
/// 两条；文件那条额外先过一道体积筛（见 lib/lx_script_file.dart）。
///
/// 导入成功就地试跑一次（[LxSourceHub.probe]）：脚本能给出哪些平台、哪一档，
/// 写在行上。不这么做，「导进来了」和「真的能用」是两件事，用户要等到播那首歌
/// 才知道是哪一种。
class LxScriptsPage extends StatefulWidget {
  const LxScriptsPage({super.key, required this.state, this.hub});

  final AppState state;

  /// 运行中的容器。只读它的错误表，让「这条脚本为什么没生效」有地方说。
  final LxSourceHub? hub;

  @override
  State<LxScriptsPage> createState() => _LxScriptsPageState();
}

class _LxScriptsPageState extends State<LxScriptsPage> {
  /// 就地粘贴用的输入框。收起时不留内容 —— 半截脚本留在框里最容易被
  /// 当成「已经导入了」。
  final TextEditingController _paste = TextEditingController();

  bool _pasting = false;

  /// 上一次文件导入的结果。被跳过的原因留在页面上 —— toast 两秒就没了，
  /// 「为什么这个文件没进来」得能回头看。
  LxImportResult? _report;

  /// 脚本 id → 试跑结果。导入后就地填，翻页时从容器里捡回来。
  final Map<String, LxScriptProbe> _probes = <String, LxScriptProbe>{};

  /// 正在试跑的脚本 id（行上写「试跑中…」，不要让人以为卡死了）。
  final Set<String> _probing = <String>{};

  /// 检查更新结果：脚本 id → 有没有新版本。
  final Map<String, LxScriptUpdate> _updates = <String, LxScriptUpdate>{};

  /// 正在跑「检查更新」/ 正在应用更新的脚本 id。
  bool _checkingUpdates = false;
  final Set<String> _updating = <String>{};

  /// 批量更新状态与进度。
  bool _applyingAll = false;
  int _applyDone = 0;
  int _applyTotal = 0;

  int get _pendingUpdateCount =>
      _updates.values.where((u) => u.hasUpdate).length;

  /// 正在同步「在线公益音源」。
  bool _syncingCatalog = false;

  @override
  void initState() {
    super.initState();
    // 容器已经知道的（上次试跑过、或者真的播过），进页面就直接摆出来，
    // 不必为了这一句话再起一遍沙箱。
    final known =
        widget.hub?.known ?? const <String, Map<String, LxSourceCapability>>{};
    for (final entry in known.entries) {
      _probes[entry.key] = LxScriptProbe.ready(entry.value);
    }
    // 还没试跑过的（随包播下的那批就走这条路 —— 播种发生在启动时，那会儿
    // hub 还不存在）在这里补跑一次，否则行上只有版本和作者，用户看不到
    // 「这条脚本到底能给哪个平台、哪一档」。只补未知的，已知的不再起沙箱。
    final unknown = <LxScript>[
      for (final script in widget.state.lxScripts)
        if (!known.containsKey(script.id)) script,
    ];
    if (unknown.isNotEmpty) unawaited(_probeAll(unknown));
  }

  @override
  void dispose() {
    _paste.dispose();
    super.dispose();
  }

  List<LxScript> get _scripts => widget.state.lxScripts;

  void _apply(List<LxScript> next) {
    // 换了一种操作，上一次文件导入留下的「没导入的」就不该继续挂着。
    _report = null;
    // 内容变过或已被删掉的脚本，试跑结论作废（老结论说的是老代码）。
    final before = <String, String>{for (final s in _scripts) s.id: s.raw};
    final after = <String, String>{for (final s in next) s.id: s.raw};
    _probes.removeWhere((id, _) => before[id] != after[id]);
    widget.state.markLxScripts(next);
    setState(() {});
  }

  /// 删脚本：脚本是用户自己从剪贴板/文件导进来的，删了本机没有副本，
  /// 所以先确认一次；行尾那颗删除键只有 36 宽，和开关挨着，误触代价太大。
  Future<void> _confirmDelete(LxScript script) async {
    final ok = await confirmDestructive(
      context,
      title: '删除《${script.name}》？',
      message: '删掉的脚本不在本机留副本，要恢复只能再导一次。',
      action: '删除脚本',
    );
    if (!ok || !mounted) return;
    HapticFeedback.selectionClick();
    _apply(LxScriptStore.remove(_scripts, script.id));
    // 托管集合也要摘掉这条 id：否则用户之后手动导一条同名同作者（id 相同）
    // 的自定义脚本时，会被当成「还归目录托管」而在下一次同步时被覆盖/清掉。
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('lx.catalog.managed.v1');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final ids = <String>{for (final e in decoded) '$e'}
            ..remove(script.id);
          await prefs.setString(
            'lx.catalog.managed.v1',
            jsonEncode(ids.toList()),
          );
        }
      }
    } catch (_) {
      // 托管集合只是同步辅助状态，删不掉也不影响脚本本身已经删了。
    }
    showToast('已删除《${script.name}》');
  }

  /// 「测试音源」：给一首歌，逐条脚本试一次直链。
  ///
  /// 只读操作：不改脚本开关、不写播放队列。容器还没起来（启动阶段）就直说，
  /// 别让用户点了没反应。
  void _openTest() {
    final hub = widget.hub;
    if (hub == null) {
      showToast('音源容器还没起来，稍后再试');
      return;
    }
    HapticFeedback.selectionClick();
    showLxTestSheet(context, hub: hub, scripts: _scripts);
  }

  /// 挨个试跑（导入 / 更新之后）。
  ///
  /// 串行而不是并发：QuickJS 的求值本来就跑在这条 isolate 上，并发只是把初始化
  /// 交错起来，谁也不会更快；串行还能让结果一条一条冒出来，坏脚本不会挡住好脚本
  /// 的结论太久的视线 —— 每条最多等一次 init，超时写在 [LxSandbox] 里。
  Future<void> _probeAll(List<LxScript> scripts) async {
    final hub = widget.hub;
    if (hub == null || scripts.isEmpty) return;
    for (final script in scripts) {
      if (!script.enabled) continue;
      if (!mounted) return;
      setState(() => _probing.add(script.id));
      final result = await hub.probe(script);
      if (!mounted) return;
      setState(() {
        _probing.remove(script.id);
        _probes[script.id] = result;
      });
    }
  }

  /// 逐条问脚本自带的 checkUpdate，看有没有新版本。
  ///
  /// 只读：不下载、不替换。真正换版本要用户在行上点「更新」。
  Future<void> _checkUpdates() async {
    if (_checkingUpdates) return;
    final hub = widget.hub;
    if (hub == null) {
      showToast('音源容器还没起来，稍后再试');
      return;
    }
    final targets = <LxScript>[
      for (final s in _scripts)
        if (s.enabled) s,
    ];
    if (targets.isEmpty) {
      showToast('没有启用的脚本');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _checkingUpdates = true);
    var found = 0;
    for (final script in targets) {
      if (!mounted) return;
      final upd = await hub.checkUpdate(script);
      if (!mounted) return;
      setState(() {
        if (upd.hasUpdate) {
          _updates[script.id] = upd;
          found++;
        } else {
          _updates.remove(script.id);
        }
      });
    }
    if (!mounted) return;
    setState(() => _checkingUpdates = false);
    showToast(found == 0 ? '都检查过了，暂无更新' : '有 $found 条可更新');
  }

  /// 下载并应用一条更新。校验「还是同一条脚本」（name+author 的 id 不变）才替换，
  /// 防止 updateUrl 被换成一个不相干的脚本。
  Future<void> _applyUpdate(LxScript script) async {
    final hub = widget.hub;
    final url = _updates[script.id]?.updateUrl;
    if (hub == null || url == null) return;
    HapticFeedback.selectionClick();
    setState(() => _updating.add(script.id));
    try {
      final raw = await hub.downloadScript(url);
      final fresh = LxScript.parse(raw);
      if (fresh == null || fresh.id != script.id) {
        showToast('更新内容不是同一条脚本，已放弃');
        return;
      }
      if (!mounted) return;
      _updates.remove(script.id);
      _apply(LxScriptStore.upsert(_scripts, fresh));
      unawaited(_probeAll(<LxScript>[fresh]));
      showToast('已更新《${fresh.name}》到 v${fresh.version}');
    } on Object catch (e) {
      if (mounted) showToast('更新失败：$e');
    } finally {
      if (mounted) setState(() => _updating.remove(script.id));
    }
  }

  /// 从内置公益目录拉一遍：只导免费源，同名的手动脚本不覆盖；
  /// 拉过哪些记进 SharedPreferences（托管集合），以后自动只更新/清理这些。
  Future<void> _syncCatalog() async {
    if (_syncingCatalog) return;
    final hub = widget.hub;
    if (hub == null) {
      showToast('音源容器还没起来，稍后再试');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _syncingCatalog = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final managed = <String>{};
      final rawManaged = prefs.getString('lx.catalog.managed.v1');
      if (rawManaged != null && rawManaged.isNotEmpty) {
        final dec = jsonDecode(rawManaged);
        if (dec is List) {
          for (final e in dec) {
            managed.add('$e');
          }
        }
      }
      final svc = LxSourceSyncService(fetchText: hub.downloadScript);
      final out = await svc.sync(
        manifest: jsonDecode(kDefaultLxCatalogJson),
        installed: _scripts,
        managedIds: managed,
      );
      // 同步可能要等好几条网络请求；这期间用户可能又导入/删了脚本，或在别的
      // 页面改了 state.lxScripts（备份恢复等）。以最新列表为底，只把这次真正
      // 新增/更新的托管脚本合进去，保留用户中途改动过的开关，绝不整表覆盖。
      final latest = widget.state.lxScripts;
      final byId = <String, LxScript>{for (final s in latest) s.id: s};
      final touchedNames = <String>{...out.added, ...out.updated};
      for (final script in out.scripts) {
        if (!out.managedIds.contains(script.id)) continue;
        if (!touchedNames.contains(script.name)) continue;
        final existing = byId[script.id];
        byId[script.id] = existing == null
            ? script
            : script.copyWith(enabled: existing.enabled);
      }
      final merged = byId.values.toList();
      // 托管集合只保留合并后实际存在的 id（防止中途被用户删掉的脚本死灰复燃），
      // 且写盘在 mounted 检查之前完成，避免页面 pop 掉丢标记。
      final liveManaged = <String>{
        for (final id in out.managedIds)
          if (byId.containsKey(id)) id,
      };
      await prefs.setString(
        'lx.catalog.managed.v1',
        jsonEncode(liveManaged.toList()),
      );
      if (!mounted) {
        // 页面已经 pop 掉：没有 _apply 可走，也得把合并结果落进 state。
        if (out.changed) widget.state.markLxScripts(merged);
        return;
      }
      if (out.changed) {
        // 只调 _apply：它自己会 markLxScripts，并且**先**比 before/after 再写
        // —— 提前手动 mark 一次的话，_apply 里的 before 已经是新代码，新旧
        // raw 相等，那几条被更新的脚本的旧试跑结论就永远不会作废（用户会看到
        // 新脚本配着旧的「可用 / 失败」结论）。
        _apply(merged);
        unawaited(
          _probeAll(<LxScript>[
            for (final s in merged)
              if (touchedNames.contains(s.name)) s,
          ]),
        );
      }
      showToast(
        '公益音源：新增 ${out.added.length}，更新 ${out.updated.length}，跳过 ${out.skipped.length}',
      );
    } on Object catch (e) {
      if (mounted) showToast('同步失败：$e');
    } finally {
      if (mounted) setState(() => _syncingCatalog = false);
    }
  }

  /// 一次把检查出来的更新全部下载替换，不用一条一条点。
  Future<void> _applyAllUpdates() async {
    if (_applyingAll) return;
    final hub = widget.hub;
    if (hub == null) {
      showToast('音源容器还没起来，稍后再试');
      return;
    }
    final targets = <LxScriptUpdate>[
      for (final u in _updates.values)
        if (u.hasUpdate) u,
    ];
    if (targets.isEmpty) {
      showToast('没有可更新的脚本');
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() {
      _applyingAll = true;
      _applyDone = 0;
      _applyTotal = targets.length;
    });
    var okCount = 0;
    var failCount = 0;
    final touched = <LxScript>[];
    for (final upd in targets) {
      if (!mounted) return;
      final script = upd.script;
      final url = upd.updateUrl!;
      setState(() => _updating.add(script.id));
      try {
        final raw = await hub.downloadScript(url);
        final fresh = LxScript.parse(raw);
        if (fresh != null && fresh.id == script.id) {
          _updates.remove(script.id);
          if (!mounted) {
            // 下载这段时间里用户可能已经退出这一页。结果照样落盘（下次进来
            // 就是新版本），但绝不能再走 `_apply` —— 它末尾的 setState 会在
            // 已卸载的 State 上抛 setState() called after dispose()。
            widget.state.markLxScripts(
              LxScriptStore.upsert(widget.state.lxScripts, fresh),
            );
            touched.add(fresh);
            okCount++;
            continue;
          }
          _apply(LxScriptStore.upsert(_scripts, fresh));
          touched.add(fresh);
          okCount++;
        } else {
          failCount++;
        }
      } on Object {
        failCount++;
      } finally {
        if (mounted) {
          setState(() {
            _updating.remove(script.id);
            _applyDone++;
          });
        }
      }
    }
    if (!mounted) return;
    setState(() => _applyingAll = false);
    unawaited(_probeAll(touched));
    showToast('批量更新完成：成功 $okCount 条${failCount > 0 ? '，失败 $failCount 条' : ''}');
  }

  /// 一段文本 → 一条脚本。失败时说清缺什么，不说「格式错误」。
  bool _import(String raw) {
    final script = LxScript.parse(raw);
    if (script == null) {
      showToast('这段文字里没找到 @name 注释，不像是 LX 脚本');
      return false;
    }
    final before = _scripts.length;
    _apply(LxScriptStore.upsert(_scripts, script));
    unawaited(_probeAll(<LxScript>[script]));
    showToast(
      _scripts.length == before ? '已更新《${script.name}》' : '已导入《${script.name}》',
    );
    return true;
  }

  Future<void> _fromClipboard() async {
    HapticFeedback.selectionClick();
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    _import(data?.text ?? '');
  }

  Future<void> _fromFiles() async {
    HapticFeedback.selectionClick();
    List<PlatformFile> picked;
    try {
      // 不用 FileType.custom + allowedExtensions：Android 把后缀映射成 MIME，
      // .js 在不少机型上没有注册，文件会被置灰选不中。这里全放开选，回到 Dart
      // 里再按后缀筛（为什么筛、筛掉的怎么解释，都在 lib/lx_script_file.dart）。
      picked = await FilePicker.pickFiles();
    } on Object catch (e) {
      if (!mounted) return;
      showToast('打不开文件选择器：$e');
      return;
    }
    if (!mounted || picked.isEmpty) return;

    final scanned = <LxScannedFile>[];
    for (final file in picked) {
      scanned.add(LxScannedFile(file.name, await _readBytes(file)));
    }
    if (!mounted) return;

    final result = LxScriptImport.run(files: scanned, existing: _scripts);
    if (result.changed > 0) {
      _apply(result.scripts);
      // added / updated 记的是名字（一行一条），这里按名字换回脚本对象。
      final touched = <String>{...result.added, ...result.updated};
      unawaited(
        _probeAll(<LxScript>[
          for (final script in result.scripts)
            if (touched.contains(script.name)) script,
        ]),
      );
    }
    setState(() => _report = result);
    showToast(_summaryOf(result));
  }

  /// 读不出来就返回空表 —— 空的在 [LxScriptImport] 里会变成「空文件，或者
  /// 读不出来」，用户至少知道是这个文件的问题，不是 App 卡住了。
  static Future<List<int>> _readBytes(PlatformFile file) async {
    try {
      return await file.readAsBytes();
    } on Object {
      return const <int>[];
    }
  }

  static String _summaryOf(LxImportResult result) {
    if (result.changed == 0) {
      return result.total <= 1
          ? '这个文件没能导入，原因写在下面'
          : '${result.total} 个文件都没能导入，原因写在下面';
    }
    final head = result.updated.isEmpty
        ? '已导入 ${result.added.length} 条'
        : '已导入 ${result.added.length} 条，更新 ${result.updated.length} 条';
    return result.skipped.isEmpty
        ? head
        : '$head，跳过 ${result.skipped.length} 个';
  }

  void _submitPaste() {
    HapticFeedback.selectionClick();
    if (!_import(_paste.text)) return;
    _paste.clear();
    FocusScope.of(context).unfocus();
    setState(() => _pasting = false);
  }

  /// 收起粘贴框：半截脚本留在框里最容易被当成「已经导入了」，所以清空文本
  /// 并把键盘一并收掉。
  void _closePaste() {
    _paste.clear();
    FocusScope.of(context).unfocus();
    setState(() => _pasting = false);
  }

  /// 粘贴框下方的居中按钮：取消 / 导入，各自的文字由调用方给。
  Widget _pasteAction({
    required String label,
    required Color color,
    required bool filled,
    required VoidCallback onTap,
  }) {
    return Pressable(
      onTap: onTap,
      builder: (context, pressed) => AnimatedOpacity(
        duration: Motion.fast,
        opacity: pressed ? 0.7 : 1,
        child: Container(
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: filled
                ? color
                : (pressed
                      ? color.withValues(alpha: 0.12)
                      : Colors.transparent),
            borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
            border: filled
                ? null
                : Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Text(
            label,
            style: MeiloType.body(iosTracking(context)).copyWith(
              color: filled ? MeiloAccent.content(color) : color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    final danger = MeiloSkin.destructive(dark);

    Widget importRow({
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
      Color? color,
    }) => IosListRow(
      leading: IosGlyph(icon, color: color),
      title: title,
      subtitle: subtitle,
      titleColor: color,
      onTap: onTap,
    );

    Widget pasteBox() => Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: MeiloSkin.elevated(dark),
              borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
            ),
            child: TextField(
              controller: _paste,
              minLines: 6,
              maxLines: 10,
              autocorrect: false,
              enableSuggestions: false,
              textAlignVertical: TextAlignVertical.top,
              style: MeiloType.footnote(tracking)
                  .copyWith(color: MeiloSkin.text(dark)),
              cursorColor: accent,
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
                hintText: '/* @name 某源\n * @author somebody\n */\n…脚本正文…',
                hintStyle: MeiloType.footnote(tracking)
                    .copyWith(color: MeiloSkin.faint(dark)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _pasteAction(
                  label: '取消',
                  color: MeiloSkin.sub(dark),
                  filled: false,
                  onTap: _closePaste,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _pasteAction(
                  label: '导入',
                  color: accent,
                  filled: true,
                  onTap: _submitPaste,
                ),
              ),
            ],
          ),
        ],
      ),
    );

    /// 一行脚本：名字 + 身份/状态 + 开关 + 删除。
    Widget scriptRow(LxScript script) {
      final probe = _probes[script.id];
      final probing = _probing.contains(script.id);
      final bits = <String>[
        if (script.version.isNotEmpty) 'v${script.version}',
        if (script.author.isNotEmpty) script.author,
        if (!script.enabled) '已关闭',
        if (_updates[script.id]?.hasUpdate == true) '有新版本',
        if (probing) '试跑中…',
        if (probe != null) probe.summary,
      ];
      // 试跑结论里已经写着「跑不起来：…」，别再把同一句原文贴一遍。
      final error = probe == null && !probing
          ? widget.hub?.errorOf(script.id)
          : null;
      if (error != null && error.isNotEmpty) bits.add('最近报错：$error');
      // 最近一次「测试音源」的实际回包：说了「这一档真给了什么」。
      // 档位不符或体积不对的脚本，标题压暗 —— 一眼能看出哪条是摆设。
      final health = widget.hub?.healthOf(script.id);
      if (health != null) {
        if (health.mismatch != null) {
          bits.add('实取 ${health.format ?? '认不出'}：${health.mismatch}');
        } else if (health.ok && health.bytes != null) {
          final mb = (health.bytes! / 1048576).toStringAsFixed(1);
          bits.add('实取 ${health.format ?? '?'} · ${mb}MB');
        }
      }

      final unhealthy = health != null && !health.ok;
      return IosListRow(
        title: script.name,
        titleMaxLines: 1,
        titleColor: unhealthy ? MeiloSkin.sub(dark) : null,
        subtitle: bits.isEmpty ? script.description : bits.join(' · '),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_updates[script.id]?.hasUpdate == true) ...[
              Pressable(
                onTap: _updating.contains(script.id)
                    ? null
                    : () => _applyUpdate(script),
                builder: (context, pressed) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    _updating.contains(script.id) ? '更新中' : '更新',
                    style: MeiloType.footnote(tracking).copyWith(color: accent),
                  ),
                ),
              ),
            ],
            IosSwitch(
              value: script.enabled,
              onChanged: (v) {
                HapticFeedback.selectionClick();
                _apply(LxScriptStore.setEnabled(_scripts, script.id, v));
              },
            ),
            const SizedBox(width: 2),
            Semantics(
              button: true,
              label: '删除 ${script.name}',
              child: Pressable(
                onTap: () => _confirmDelete(script),
                builder: (context, pressed) => SizedBox(
                  width: 36,
                  height: 44,
                  child: Icon(AppIcons.delete, size: 18, color: danger),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final enabledCount = _scripts.where((s) => s.enabled).length;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 七个动作原来摊成一段：用户想「把脚本收进来」和想「看看这些脚本还
        // 能不能用」是两件事，混在一起读起来像七件等价的事。分成两组之后，
        // 第一组只管进来，第二组只管验货与升级。
        _sectionHeader('导入脚本'),
        IosPlainList(
          children: [
            importRow(
              icon: AppIcons.data,
              title: '从剪贴板导入',
              subtitle: '把全文复制过来，点这里读进来。',
              onTap: _fromClipboard,
            ),
            importRow(
              icon: AppIcons.upload,
              title: '从文件导入',
              subtitle: '一次可以选多个 .js / .txt，单条上限 512 KB。',
              onTap: _fromFiles,
            ),
            importRow(
              icon: AppIcons.add,
              title: _pasting ? '收起粘贴框' : '就地粘贴',
              subtitle: '直接贴一段进来。',
              onTap: () {
                HapticFeedback.selectionClick();
                if (_pasting) {
                  _closePaste();
                } else {
                  setState(() => _pasting = true);
                }
              },
            ),
            if (_pasting) pasteBox(),
            importRow(
              icon: AppIcons.hub,
              title: _syncingCatalog ? '同步中…' : '同步公益音源',
              subtitle: '拉取内置公益目录，只导免费源；同名手动源不会被动。',
              onTap: _syncCatalog,
            ),
          ],
        ),
        const SizedBox(height: MeiloSkin.gapTight),
        _sectionHeader('测试与维护'),
        IosPlainList(
          children: [
            importRow(
              icon: AppIcons.hub,
              title: '测试音源',
              subtitle: '拿一首歌逐条试，看哪条现在真能给链。',
              onTap: _openTest,
            ),
            importRow(
              icon: AppIcons.refresh,
              title: _checkingUpdates ? '检查中…' : '检查更新',
              subtitle: '问脚本自带的更新口，看有几条有新版本（只查不改）。',
              onTap: _checkUpdates,
            ),
            if (_pendingUpdateCount > 0)
              importRow(
                icon: AppIcons.refresh,
                title: _applyingAll
                    ? '批量更新中 $_applyDone/$_applyTotal'
                    : '全部更新（$_pendingUpdateCount 条）',
                subtitle: '把检查出来的新版本一次下载替换，不用一条条点。',
                onTap: _applyingAll ? () {} : _applyAllUpdates,
                color: accent,
              ),
          ],
        ),
        if (_report != null && _report!.skipped.isNotEmpty) ...[
          const SizedBox(height: MeiloSkin.gapTight),
          _sectionHeader('没导入的'),
          IosPlainList(
            children: [
              for (final skip in _report!.skipped)
                IosListRow(
                  title: skip.fileName,
                  titleMaxLines: 1,
                  subtitle: skip.reason,
                ),
            ],
          ),
        ],
        const SizedBox(height: MeiloSkin.gapTight),
        // 已导入清单也要有个标题：紧挨着上面两组动作，没有它的话第一行脚本
        // 看起来像是「测试与维护」里的又一项操作。
        _sectionHeader('已导入脚本（$enabledCount/${_scripts.length}）'),
        if (_scripts.isEmpty)
          IosEmpty(icon: AppIcons.hub, title: '还没有脚本', message: '脚本来自洛雪社区仓库。')
        else
          IosPlainList(
            children: [for (final script in _scripts) scriptRow(script)],
          ),
      ],
    );
  }
}
