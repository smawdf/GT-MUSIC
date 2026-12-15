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
import '../core/share_bridge.dart';
import '../lx_catalog.dart';
import '../lx_script.dart';
import '../lx_script_file.dart';
import '../lx_script_url.dart';
import '../lx_sandbox.dart';
import '../lx_script_store.dart';
import '../lx_source.dart';
import '../state.dart';
import 'confirm_sheet.dart';
import 'ios/app_icons.dart';
import 'ios/sheet.dart';
import 'lx_test_sheet.dart';
import 'ios/kit.dart';
import 'pressable.dart';
import 'toast.dart';

/// 分组小标题：左内距归零（外层已有 16dp 页边距）。
Widget _sectionHeader(String text) =>
    IosSectionHeader(text, padding: const EdgeInsets.fromLTRB(0, 24, 0, 8));

/// 设置 →「扩展音源」：音乐扩展音源脚本（洛雪 LX 格式，用于在线听歌）。
///
/// 这里导入的是**音乐**扩展音源，与设置里的「听书源」（有声书 / 评书线路）
/// 完全是两回事，不要混用。这一页只管一件事：把用户手上的脚本收进来、
/// 显示出来、允许关掉或删掉。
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
  const LxScriptsPage({
    super.key,
    required this.state,
    this.hub,
    this.fetchUrlScript,
  });

  final AppState state;

  /// 运行中的容器。只读它的错误表，让「这条脚本为什么没生效」有地方说。
  final LxSourceHub? hub;

  /// URL 正文抓取的注入点（测试可替换；默认复用 hub 的网络栈或直连）。
  final LxUrlTextFetcher? fetchUrlScript;

  @override
  State<LxScriptsPage> createState() => _LxScriptsPageState();
}

class _LxScriptsPageState extends State<LxScriptsPage> {
  /// 就地粘贴用的输入框。收起时不留内容 —— 半截脚本留在框里最容易被
  /// 当成「已经导入了」。
  final TextEditingController _paste = TextEditingController();
  final TextEditingController _url = TextEditingController();

  bool _pasting = false;
  bool _urlOpen = false;
  bool _importingUrl = false;

  /// 批量分享：选择模式、已勾选的脚本 id、是否正在调起分享。
  bool _selecting = false;
  final Set<String> _selectedIds = <String>{};
  bool _sharing = false;

  /// 打开链接框时收起粘贴框（反之亦然），保证页面上始终只有一个「导入」按钮。
  void _openUrl() {
    _paste.clear();
    setState(() {
      _pasting = false;
      _urlOpen = true;
    });
  }

  void _closeUrl() {
    _url.clear();
    FocusScope.of(context).unfocus();
    setState(() => _urlOpen = false);
  }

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

  int get _pendingUpdateCount {
    final ids = <String>{for (final s in _scripts) s.id};
    return _updates.entries
        .where((e) => ids.contains(e.key) && e.value.hasUpdate)
        .length;
  }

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
    _url.dispose();
    super.dispose();
  }

  List<LxScript> get _scripts => widget.state.lxScripts;

  void _apply(List<LxScript> next) {
    // 换了一种操作，上一次文件导入留下的「没导入的」就不该继续挂着。
    _report = null;
    // 内容变过或已被删掉的脚本，试跑结论与待更新记录一并作废（老结论说的是老代码，
    // 残留待更新还可能把已删脚本在「全部更新」里复活）。
    final before = <String, String>{for (final s in _scripts) s.id: s.raw};
    final after = <String, String>{for (final s in next) s.id: s.raw};
    _probes.removeWhere((id, _) => before[id] != after[id]);
    _updates.removeWhere((id, _) => before[id] != after[id]);
    _syncSelection(next);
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
  /// 别让用户点了没反应。关闭后刷新本页，让刚测出的健康度立刻落到行上。
  Future<void> _openTest() async {
    final hub = widget.hub;
    if (hub == null) {
      showToast('音源引擎准备中，请稍后再试');
      return;
    }
    HapticFeedback.selectionClick();
    await showLxTestSheet(context, hub: hub, scripts: _scripts);
    if (mounted) setState(() {});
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
    if (_checkingUpdates || _applyingAll) return;
    final hub = widget.hub;
    if (hub == null) {
      showToast('音源引擎准备中，请稍后再试');
      return;
    }
    final textFetcher = widget.fetchUrlScript ??
        (hub.fetch != null
            ? (String u) => downloadLxScriptFromUrl(u, fetch: hub.fetch)
            : downloadLxScriptFromUrl);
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
      if (!_scripts.any((s) => s.id == script.id)) continue;
      final upd = await hub.checkUpdate(script);
      if (!mounted) return;
      if (!_scripts.any((s) => s.id == script.id)) continue;
      setState(() {
        if (upd.hasUpdate) {
          _updates[script.id] = upd;
          found++;
        } else {
          _updates.remove(script.id);
        }
      });
      if (upd.hasUpdate || script.sourceUrl.isEmpty) {
        continue;
      }
      // 无头脚本或直链订阅没有触发 checkUpdate 时，再核对来源直链；
      // 严防把旧版 sourceUrl 误判为“有新版本”触发降级。
      try {
        final body = await textFetcher(script.sourceUrl);
        final fresh = LxScript.parse(
          body,
          fallbackName: script.name,
          sourceUrl: script.sourceUrl,
        );
        if (fresh != null &&
            script.canUpdateTo(fresh) &&
            fresh.raw.trim() != script.raw.trim() &&
            mounted &&
            _scripts.any((s) => s.id == script.id)) {
          final cmp = LxScript.compareVersion(fresh.version, script.version);
          // 明确更旧的版本一律不报更新；已有作者（正常支持 checkUpdate）且版本号
          // 相同也不靠直链文本差异误报。
          final allowByVersion = cmp == null
              ? script.author.trim().isEmpty
              : (cmp > 0 || (cmp == 0 && script.author.trim().isEmpty));
          if (allowByVersion) {
            setState(() {
              _updates[script.id] = LxScriptUpdate(
                script: script,
                updateUrl: script.sourceUrl,
                log: '链接内容有更新',
              );
              found++;
            });
          }
        }
      } on Object {
        // 来源链接暂时不通不打断整轮检查。
      }
    }
    if (!mounted) return;
    setState(() => _checkingUpdates = false);
    showToast(found == 0 ? '都检查过了，暂无更新' : '有 $found 条可更新');
  }

  /// 下载并应用一条更新。校验「还是同一条脚本」（同 id，或旧脚本无作者时
  /// 新版本补齐同名作者）才替换，防止 updateUrl 被换成一个不相干的脚本。
  Future<void> _applyUpdate(LxScript script) async {
    if (_applyingAll || _updating.contains(script.id)) return;
    final hub = widget.hub;
    final url = _updates[script.id]?.updateUrl;
    if (hub == null || url == null) return;
    HapticFeedback.selectionClick();
    setState(() => _updating.add(script.id));
    try {
      final raw = await hub.downloadScript(url);
      final fresh = LxScript.parse(
        raw,
        fallbackName: script.name,
        sourceUrl: script.sourceUrl,
      );
      if (fresh == null || !script.canUpdateTo(fresh)) {
        if (mounted) showToast('更新内容不是同一条脚本，已放弃');
        return;
      }
      if (!mounted) return;
      _updates.remove(script.id);
      if (!_scripts.any((s) => s.id == script.id)) {
        // 下载期间已被用户删除：绝不把已删脚本复活回列表。
        return;
      }
      _apply(LxScriptStore.replace(_scripts, script.id, fresh));
      unawaited(_probeAll(<LxScript>[fresh]));
      final ver = fresh.versionLabel;
      showToast(ver.isEmpty ? '已更新《${fresh.name}》' : '已更新《${fresh.name}》到 $ver');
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
      showToast('音源引擎准备中，请稍后再试');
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
        '在线音源：新增 ${out.added.length}，更新 ${out.updated.length}，跳过 ${out.skipped.length}',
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
      showToast('音源引擎准备中，请稍后再试');
      return;
    }
    final liveIds = <String>{for (final s in _scripts) s.id};
    final targets = <LxScriptUpdate>[
      for (final u in _updates.values)
        if (u.hasUpdate && liveIds.contains(u.script.id)) u,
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
      if (!_scripts.any((s) => s.id == script.id)) {
        _updates.remove(script.id);
        setState(() => _applyDone++);
        continue;
      }
      final url = upd.updateUrl!;
      setState(() => _updating.add(script.id));
      try {
        final raw = await hub.downloadScript(url);
        final fresh = LxScript.parse(
          raw,
          fallbackName: script.name,
          sourceUrl: script.sourceUrl,
        );
        if (fresh != null && script.canUpdateTo(fresh)) {
          _updates.remove(script.id);
          final latest = widget.state.lxScripts;
          if (!latest.any((s) => s.id == script.id)) {
            continue;
          }
          if (!mounted) {
            // 下载这段时间里用户可能已经退出这一页。结果照样落盘（下次进来
            // 就是新版本），但绝不能再走 `_apply` —— 它末尾的 setState 会在
            // 已卸载的 State 上抛 setState() called after dispose()。
            widget.state.markLxScripts(
              LxScriptStore.replace(latest, script.id, fresh),
            );
            touched.add(fresh);
            okCount++;
            continue;
          }
          _apply(LxScriptStore.replace(_scripts, script.id, fresh));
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
      showToast('这段内容不是有效的音源文件，请检查是否复制完整');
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
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      showToast('剪贴板里没有内容');
      return;
    }
    if (LxScriptUrlImport.looksLikeUrlInput(text)) {
      if (_importingUrl) {
        showToast('正在导入链接，请稍候');
        return;
      }
      await _importUrls(LxScriptUrlImport.extractUrls(text));
      return;
    }
    _import(text);
  }

  /// 多个链接一次导入：失败逐条留在「没导入的」，不因为一条坏链全盘皆输。
  Future<void> _importUrls(List<String> urls) async {
    if (_importingUrl) {
      showToast('正在导入链接，请稍候');
      return;
    }
    if (urls.isEmpty) {
      showToast('请输入有效的 http / https 链接');
      return;
    }
    HapticFeedback.selectionClick();
    final fetcher = widget.fetchUrlScript ??
        (widget.hub?.fetch != null
            ? (String u) => downloadLxScriptFromUrl(u, fetch: widget.hub!.fetch)
            : downloadLxScriptFromUrl);
    setState(() => _importingUrl = true);
    final result = await LxScriptUrlImport.run(
      urls: urls,
      existing: _scripts,
      fetchText: fetcher,
    );
    if (!mounted) {
      if (result.changed > 0) widget.state.markLxScripts(result.scripts);
      return;
    }
    setState(() => _importingUrl = false);
    if (result.changed > 0) {
      // _apply clears _report; record URL skips only after applying.
      _apply(result.scripts);
      if (result.skipped.isNotEmpty) {
        setState(() => _report = result);
      }
      final touched = <String>{...result.added, ...result.updated};
      unawaited(
        _probeAll(<LxScript>[
          for (final script in result.scripts)
            if (touched.contains(script.name)) script,
        ]),
      );
      if (result.skipped.isEmpty && _urlOpen) _closeUrl();
    } else if (result.skipped.isNotEmpty) {
      setState(() => _report = result);
    }
    if (result.skipped.isNotEmpty && result.changed == 0) {
      showToast(result.skipped.first.reason);
    } else if (result.skipped.isNotEmpty) {
      showToast(_summaryOf(result, isUrl: true));
    } else if (urls.length == 1) {
      final name = result.added.isNotEmpty
          ? result.added.single
          : result.updated.single;
      showToast(
        result.added.isNotEmpty ? '已导入《$name》' : '已更新《$name》',
      );
    } else {
      showToast(_summaryOf(result, isUrl: true));
    }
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

  static String _summaryOf(LxImportResult result, {bool isUrl = false}) {
    final noun = isUrl ? '链接' : '文件';
    if (result.changed == 0) {
      return result.total <= 1
          ? '这个$noun没能导入，原因写在下面'
          : '${result.total} 个$noun都没能导入，原因写在下面';
    }
    final parts = <String>[
      if (result.added.isNotEmpty) '已导入 ${result.added.length} 条',
      if (result.updated.isNotEmpty) '已更新 ${result.updated.length} 条',
    ];
    final head = parts.join('，');
    return result.skipped.isEmpty
        ? head
        : '$head，跳过 ${result.skipped.length} 个';
  }

  void _submitPaste() {
    HapticFeedback.selectionClick();
    final text = _paste.text;
    if (LxScriptUrlImport.looksLikeUrlInput(text)) {
      if (_importingUrl) {
        showToast('正在导入链接，请稍候');
        return;
      }
      final urls = LxScriptUrlImport.extractUrls(text);
      unawaited(_importUrls(urls));
      if (urls.isNotEmpty) {
        _paste.clear();
        FocusScope.of(context).unfocus();
        setState(() => _pasting = false);
      }
      return;
    }
    if (!_import(text)) return;
    _closePaste();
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
    required VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Pressable(
        onTap: onTap,
        builder: (context, pressed) => AnimatedOpacity(
          duration: Motion.fast,
          opacity: pressed && enabled ? 0.7 : 1,
          child: Container(
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: filled
                  ? color
                  : (pressed && enabled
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
      ),
    );
  }

  /// 进入/退出批量选择。进入时默认勾选启用的脚本；一条都没启用就全选。
  void _toggleSelection() {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selecting) {
        _selecting = false;
        _selectedIds.clear();
        return;
      }
      final enabled = _scripts.where((s) => s.enabled).toList();
      final targets = enabled.isNotEmpty ? enabled : _scripts;
      _selectedIds
        ..clear()
        ..addAll(targets.map((s) => s.id));
      _selecting = true;
    });
  }

  /// 脚本表变化时同步选中集合：已删的 id 立即剔除，表空了直接退出选择模式。
  void _syncSelection(List<LxScript> next) {
    final ids = <String>{for (final s in next) s.id};
    _selectedIds.retainWhere(ids.contains);
    if (next.isEmpty) _selecting = false;
  }

  /// 已在 _apply / _fromFiles 等变更脚本表的地方调用此处不方便时，在 build 里
  /// 统一兜一次：以当前 state 为准剔除陈旧 id，避免分享不存在的脚本。
  void _pruneSelection() {
    final ids = <String>{for (final s in _scripts) s.id};
    if (_selectedIds.any((id) => !ids.contains(id)) ||
        (_scripts.isEmpty && _selecting)) {
      // build 期间不能 setState；直接改集合即可，下一次绘制就是干净的。
      _selectedIds.retainWhere(ids.contains);
      if (_scripts.isEmpty) _selecting = false;
    }
  }

  /// 弹出批量分享动作表。三种出口：合集包 / 原始 .js / 保存到本地。
  Future<void> _showShareSheet() async {
    final selected = _scripts
        .where((s) => _selectedIds.contains(s.id))
        .toList(growable: false);
    if (selected.isEmpty || _sharing) return;
    HapticFeedback.selectionClick();
    final choice = await showIosModalSheet<int>(
      context: context,
      isScrollControlled: false,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (ctx) => _BatchShareSheet(count: selected.length),
    );
    if (!mounted || choice == null) return;
    if (choice == 0) {
      await _shareBundle(selected);
    } else if (choice == 1) {
      await _shareRawScripts(selected);
    } else if (choice == 2) {
      await _saveBundle(selected);
    }
  }

  Future<void> _shareBundle(List<LxScript> selected) async {
    setState(() => _sharing = true);
    try {
      final bytes = Uint8List.fromList(
        utf8.encode(LxScriptBundle.encode(selected)),
      );
      final payload = ShareFilePayload(
        name: LxScriptBundle.suggestedBundleFileName(selected),
        bytes: bytes,
        mimeType: 'application/json',
      );
      final ok = await ShareBridge.shareFiles(
        files: <ShareFilePayload>[payload],
        title: '分享音源合集包',
      );
      if (!mounted) return;
      if (ok) {
        setState(() {
          _selecting = false;
          _selectedIds.clear();
        });
        showToast('已调起分享（${selected.length} 条音源包）');
      } else {
        showToast('当前环境不支持系统分享，可改用“保存到本地”');
      }
    } on Object {
      if (mounted) showToast('分享失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _shareRawScripts(List<LxScript> selected) async {
    setState(() => _sharing = true);
    try {
      final used = <String>{};
      final payloads = <ShareFilePayload>[
        for (final s in selected)
          ShareFilePayload(
            name: LxScriptBundle.suggestedScriptFileName(s, used: used),
            bytes: Uint8List.fromList(utf8.encode(s.raw)),
            mimeType: 'text/plain',
          ),
      ];
      final ok = await ShareBridge.shareFiles(
        files: payloads,
        title: '分享音源脚本',
      );
      if (!mounted) return;
      if (ok) {
        setState(() {
          _selecting = false;
          _selectedIds.clear();
        });
        showToast('已调起分享（${selected.length} 个脚本文件）');
      } else {
        showToast('当前环境不支持系统分享，可改用“保存到本地”');
      }
    } on Object {
      if (mounted) showToast('分享失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _saveBundle(List<LxScript> selected) async {
    setState(() => _sharing = true);
    try {
      final fileName = LxScriptBundle.suggestedBundleFileName(selected);
      final bytes = Uint8List.fromList(
        utf8.encode(LxScriptBundle.encode(selected)),
      );
      final uri = await FilePicker.saveFile(
        dialogTitle: '保存音源合集包',
        fileName: fileName,
        mimeType: 'application/json',
        bytes: bytes,
      );
      if (!mounted) return;
      if (uri != null) {
        setState(() {
          _selecting = false;
          _selectedIds.clear();
        });
        showToast('已保存音源合集包（${selected.length} 条）');
      }
    } on Object {
      if (mounted) showToast('保存失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 监听外部对脚本表的修改（如音源体检的「按结果排序 / 清理死链」、
    // 音源优先级的上下调序、备份恢复），保证本页不捧旧快照。
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    final danger = MeiloSkin.destructive(dark);

    // 若外部（体检清理等）删掉了脚本，及时剔除不再有效的待更新条目。
    final liveIds = <String>{for (final s in _scripts) s.id};
    _updates.removeWhere((id, _) => !liveIds.contains(id));
    _pruneSelection();

    Widget importRow({
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback? onTap,
      Color? color,
      bool enabled = true,
    }) => IosListRow(
      leading: IosGlyph(icon, color: color),
      title: title,
      subtitle: subtitle,
      titleColor: color,
      enabled: enabled,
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
      final busy = _applyingAll || _updating.contains(script.id);
      final hasUpdate = _updates[script.id]?.hasUpdate == true;
      final bits = <String>[
        if (script.versionLabel.isNotEmpty) script.versionLabel,
        if (script.author.isNotEmpty) script.author,
        if (!script.enabled) '已关闭',
        if (hasUpdate) '有新版本',
        if (probing) '检测中…',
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
      final selected = _selectedIds.contains(script.id);
      return IosListRow(
        onTap: _selecting
            ? () {
                HapticFeedback.selectionClick();
                setState(() {
                  if (selected) {
                    _selectedIds.remove(script.id);
                  } else {
                    _selectedIds.add(script.id);
                  }
                });
              }
            : null,
        leading: _selecting
            ? Icon(
                selected
                    ? AppIcons.selectCircleFilled
                    : AppIcons.selectCircle,
                size: 22,
                color: selected ? accent : MeiloSkin.faint(dark),
              )
            : null,
        title: script.name,
        titleMaxLines: 1,
        titleColor: unhealthy ? MeiloSkin.sub(dark) : null,
        subtitle: bits.isEmpty ? script.description : bits.join(' · '),
        trailing: _selecting
            ? null
            : Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasUpdate) ...[
              Opacity(
                opacity: busy ? 0.45 : 1,
                child: Pressable(
                  onTap: busy ? null : () => _applyUpdate(script),
                  builder: (context, pressed) => Container(
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: pressed ? 0.22 : 0.12),
                        borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                      ),
                      child: Text(
                        _updating.contains(script.id) ? '更新中' : '更新',
                        style: MeiloType.footnote(tracking).copyWith(
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            IosSwitch(
              value: script.enabled,
              enabled: !busy,
              onChanged: busy
                  ? null
                  : (v) {
                      HapticFeedback.selectionClick();
                      final next = LxScriptStore.setEnabled(
                        _scripts,
                        script.id,
                        v,
                      );
                      _apply(next);
                      if (v &&
                          _probes[script.id] == null &&
                          !_probing.contains(script.id)) {
                        final enabledScript = next.firstWhere(
                          (s) => s.id == script.id,
                          orElse: () => script.copyWith(enabled: true),
                        );
                        unawaited(_probeAll(<LxScript>[enabledScript]));
                      }
                    },
            ),
            const SizedBox(width: 2),
            Semantics(
              button: true,
              enabled: !busy,
              label: '删除 ${script.name}',
              child: Opacity(
                opacity: busy ? 0.35 : 1,
                child: Pressable(
                  onTap: busy ? null : () => _confirmDelete(script),
                  builder: (context, pressed) => SizedBox(
                    width: 36,
                    height: 44,
                    child: Icon(AppIcons.delete, size: 18, color: danger),
                  ),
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
              icon: AppIcons.download,
              title: _importingUrl
                  ? '链接导入中…'
                  : (_urlOpen ? '收起链接框' : '从链接导入'),
              subtitle: '输入或粘贴脚本直链，支持多条链接与 GitHub 链接。',
              enabled: !_importingUrl,
              onTap: _importingUrl
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      if (_urlOpen) {
                        _closeUrl();
                      } else {
                        _openUrl();
                      }
                    },
            ),
            if (_urlOpen)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: MeiloSkin.elevated(dark),
                        borderRadius: BorderRadius.circular(
                          MeiloSkin.radiusHero,
                        ),
                      ),
                      child: TextField(
                        controller: _url,
                        enabled: !_importingUrl,
                        minLines: 2,
                        maxLines: 5,
                        autocorrect: false,
                        enableSuggestions: false,
                        keyboardType: TextInputType.url,
                        textAlignVertical: TextAlignVertical.top,
                        style: MeiloType.footnote(tracking).copyWith(
                          color: MeiloSkin.text(dark),
                        ),
                        cursorColor: accent,
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                          hintText: 'https://example.com/source.js\n支持多条链接，每行一条',
                          hintStyle: MeiloType.footnote(tracking).copyWith(
                            color: MeiloSkin.faint(dark),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _pasteAction(
                            label: '粘贴',
                            color: MeiloSkin.sub(dark),
                            filled: false,
                            onTap: _importingUrl
                                ? null
                                : () async {
                                    final data = await Clipboard.getData(
                                      Clipboard.kTextPlain,
                                    );
                                    if (mounted && data?.text != null) {
                                      setState(() => _url.text = data!.text!);
                                    }
                                  },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _pasteAction(
                            label: '取消',
                            color: MeiloSkin.sub(dark),
                            filled: false,
                            onTap: _importingUrl ? null : _closeUrl,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _pasteAction(
                            label: _importingUrl ? '导入中…' : '导入',
                            color: accent,
                            filled: true,
                            onTap: _importingUrl
                                ? null
                                : () => _importUrls(
                                      LxScriptUrlImport.extractUrls(_url.text),
                                    ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            importRow(
              icon: AppIcons.data,
              title: '从剪贴板导入',
              subtitle: '自动识别脚本全文或链接，复制后点这里导入。',
              onTap: _fromClipboard,
            ),
            importRow(
              icon: AppIcons.upload,
              title: '从文件导入',
              subtitle: '长按可多选 .js / .txt，也支持导入 .json 音源合集包。',
              onTap: _fromFiles,
            ),
            importRow(
              icon: AppIcons.add,
              title: _pasting ? '收起粘贴框' : '就地粘贴',
              subtitle: '直接贴脚本代码或链接进来。',
              onTap: () {
                HapticFeedback.selectionClick();
                if (_pasting) {
                  _closePaste();
                } else {
                  _paste.clear();
                  setState(() {
                    _urlOpen = false;
                    _pasting = true;
                  });
                }
              },
            ),
            if (_pasting) pasteBox(),
            importRow(
              icon: AppIcons.hub,
              title: _syncingCatalog ? '获取中…' : '获取在线音源',
              subtitle: '拉取在线免费音源列表，保留已有同名手动源',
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
              subtitle: '逐条检测当前音源的可用性与解析速度',
              onTap: _openTest,
            ),
            if (_scripts.isNotEmpty)
              importRow(
                icon: AppIcons.share,
                title: _selecting ? '退出批量分享' : '批量分享音源',
                subtitle: '勾选多条音源，打包发给好友或导出原始脚本',
                onTap: _toggleSelection,
                color: _selecting ? accent : null,
              ),
            importRow(
              icon: AppIcons.refresh,
              title: _checkingUpdates ? '检查中…' : '检查更新',
              subtitle: '检测已导入音源是否有新版本，不自动覆盖',
              enabled: !_checkingUpdates && !_applyingAll,
              onTap: (_checkingUpdates || _applyingAll) ? null : _checkUpdates,
            ),
            if (_pendingUpdateCount > 0)
              importRow(
                icon: AppIcons.refresh,
                title: _applyingAll
                    ? '批量更新中 $_applyDone/$_applyTotal'
                    : '全部更新（$_pendingUpdateCount 条）',
                subtitle: '把检查出来的新版本一次下载替换，不用一条条点。',
                enabled: !_applyingAll,
                onTap: _applyingAll ? null : _applyAllUpdates,
                color: accent,
              ),
            // 「X/Y」只是数字，读不出还差多远；条子随每次落位平滑长满，
            // 减动效时直接跳到终态，始终是一条有限进度（没有 repeat）。
            if (_applyingAll)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: Semantics(
                  label: '批量更新进度 $_applyDone/$_applyTotal',
                  child: SizedBox(
                    height: 6,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: ColoredBox(
                        color: MeiloSkin.segmentTrack(dark),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: AnimatedFractionallySizedBox(
                            duration: Motion.of(
                              context,
                              const Duration(milliseconds: 240),
                            ),
                            curve: Curves.easeOutCubic,
                            widthFactor: _applyTotal > 0
                                ? (_applyDone / _applyTotal).clamp(0.0, 1.0)
                                : 0.0,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: accent,
                                borderRadius: BorderRadius.circular(3),
                                boxShadow: <BoxShadow>[
                                  BoxShadow(
                                    color: accent.withValues(alpha: 0.35),
                                    blurRadius: 8,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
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
        if (_selecting)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
            child: IosGroupedCard(
              dark: dark,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: IosKit.rowInset,
                    vertical: 10,
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '已选 ${_selectedIds.length} / ${_scripts.length} 条',
                          style: MeiloType.body(tracking).copyWith(
                            color: MeiloSkin.text(dark),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 64,
                        child: _pasteAction(
                          label: _selectedIds.length == _scripts.length
                              ? '全不选'
                              : '全选',
                          color: accent,
                          filled: false,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              if (_selectedIds.length == _scripts.length) {
                                _selectedIds.clear();
                              } else {
                                _selectedIds.addAll(
                                  _scripts.map((s) => s.id),
                                );
                              }
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 52,
                        child: _pasteAction(
                          label: '分享',
                          color: accent,
                          filled: true,
                          onTap: (_selectedIds.isEmpty || _sharing)
                              ? null
                              : _showShareSheet,
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 52,
                        child: _pasteAction(
                          label: '取消',
                          color: MeiloSkin.sub(dark),
                          filled: false,
                          onTap: _toggleSelection,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (_scripts.isEmpty)
          IosEmpty(
            icon: AppIcons.hub,
            title: '还没有音乐扩展音源',
            message: '兼容洛雪音源格式，用于在线听歌；可从洛雪社区仓库导入。',
          )
        else
          IosPlainList(
            children: [for (final script in _scripts) scriptRow(script)],
          ),
      ],
    );
  }
}

/// 批量分享动作表：跟 [confirmDestructive] 同一套毛玻璃抽屉 + 分组卡样式。
/// 返回 0 = 合集包，1 = 原始 .js，2 = 保存到本地。
class _BatchShareSheet extends StatelessWidget {
  const _BatchShareSheet({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = iosAccent(context);

    Widget option({
      required IconData icon,
      required String title,
      required String subtitle,
      required int index,
    }) =>
        Pressable(
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.of(context).pop(index);
          },
          builder: (context, pressed) => Container(
            color: pressed
                ? MeiloSkin.hairline(dark).withValues(alpha: 0.5)
                : null,
            padding: const EdgeInsets.symmetric(
              horizontal: IosKit.rowInset,
              vertical: 12,
            ),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 22, color: accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        style: MeiloType.body(tracking).copyWith(
                          color: MeiloSkin.text(dark),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: MeiloType.footnote(tracking).copyWith(
                          color: MeiloSkin.sub(dark),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );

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
                  child: Text(
                    '分享 $count 条音源',
                    textAlign: TextAlign.center,
                    style: MeiloType.headline(tracking),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            IosGroupedCard(
              dark: dark,
              children: <Widget>[
                option(
                  icon: AppIcons.share,
                  title: '分享音源合集包（推荐）',
                  subtitle: '打包为 1 个 .json 文件，微信发送更稳，好友可一键批量导入',
                  index: 0,
                ),
                option(
                  icon: AppIcons.data,
                  title: '分享原始脚本（.js）',
                  subtitle: '分别导出 $count 个 .js 文件，兼容洛雪等其他播放器',
                  index: 1,
                ),
                option(
                  icon: AppIcons.download,
                  title: '保存音源合集包到本地',
                  subtitle: '导出 .json 文件到手机存储，方便发群文件或备份',
                  index: 2,
                ),
              ],
            ),
            const SizedBox(height: 8),
            IosGroupedCard(
              dark: dark,
              children: <Widget>[
                Pressable(
                  onTap: () => Navigator.of(context).pop(),
                  builder: (context, pressed) => Container(
                    height: 52,
                    alignment: Alignment.center,
                    color: pressed
                        ? MeiloSkin.hairline(dark).withValues(alpha: 0.5)
                        : null,
                    child: Text(
                      '取消',
                      style: MeiloType.body(tracking).copyWith(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: MeiloSkin.text(dark),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
