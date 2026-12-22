/// 设置 →「听书插件」：MusicFree 格式的听书源（有声书 / 电台）管理页。
///
/// 与「扩展音源」（洛雪 JS，只管在线听歌）分开：这里导入的是 MF 插件，
/// 校验、沙箱、搜索都走 lib/mf_plugin_import.dart 与 lib/mf_hub.dart。
library;

import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../mf_hub.dart';
import '../mf_plugin.dart';
import '../mf_plugin_import.dart';
import '../mf_sandbox.dart';
import '../state.dart';
import 'confirm_sheet.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'pressable.dart';
import 'toast.dart';

Widget _sectionHeader(String text) =>
    IosSectionHeader(text, padding: const EdgeInsets.fromLTRB(0, 24, 0, 8));

/// 听书插件页。store / fetchUrl / engineFactory / preload 都是可注入的，
/// 好让 widget 测试不碰真 IO 与真 QuickJS。
class MfPluginsPage extends StatefulWidget {
  const MfPluginsPage({
    super.key,
    required this.state,
    this.hub,
    this.store,
    this.fetchUrl,
    this.engineFactory,
    this.preload,
  });

  final AppState state;
  final MfHub? hub;
  final MfPluginStore? store;
  final MfUrlTextFetcher? fetchUrl;
  final MfEngineFactory? engineFactory;
  final String? preload;

  @override
  State<MfPluginsPage> createState() => _MfPluginsPageState();
}

class _MfPluginsPageState extends State<MfPluginsPage> {
  final TextEditingController _subUrl = TextEditingController();
  final TextEditingController _jsUrls = TextEditingController();
  bool _subOpen = false;
  bool _jsOpen = false;
  bool _busy = false;

  /// id → 最近一次在线检测结论。
  final Map<String, MfPluginCheckResult> _checks =
      <String, MfPluginCheckResult>{};
  final Set<String> _checking = <String>{};

  List<MfPluginEntry> get _plugins => widget.state.mfPlugins;
  MfPluginStore get _store => widget.store ?? MfPluginStore();

  @override
  void dispose() {
    _subUrl.dispose();
    _jsUrls.dispose();
    super.dispose();
  }

  void _apply(List<MfPluginEntry> entries) => widget.state.markMfPlugins(entries);

  Future<void> _report(MfImportOutcome outcome) async {
    if (!mounted) return;
    _apply(outcome.entries);
    showToast(outcome.summaryText());
  }

  /// 订阅链接 → 拉取清单 → 抽屉里勾选 → 批量下载并导入。
  Future<void> _fetchSubscription() async {
    final uri = Uri.tryParse(_subUrl.text.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      showToast('请输入有效的 http(s) 订阅链接');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _busy = true);
    List<MfSubscriptionItem> items;
    try {
      items = await MfPluginImporter.fetchSubscription(
        uri,
        fetch: widget.fetchUrl,
      );
    } on Object catch (e) {
      if (mounted) showToast('拉取订阅失败：$e');
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted || items.isEmpty) return;
    final picked = await showIosModalSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (ctx) => _SubscriptionPicker(items: items),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final selected = <MfSubscriptionItem>[
      for (var i = 0; i < items.length; i++)
        if (picked.contains(i)) items[i],
    ];
    setState(() => _busy = true);
    MfImportOutcome outcome;
    try {
      outcome = await MfPluginImporter.importFromUrls(
        urls: <Uri>[
          for (final item in selected) Uri.parse(item.url),
        ],
        existing: _plugins,
        store: _store,
        namesByUrl: <String, String>{
          for (final item in selected) item.url: item.name,
        },
        fetch: widget.fetchUrl,
        engineFactory: widget.engineFactory,
        preload: widget.preload,
      );
    } on Object catch (e) {
      if (mounted) showToast('导入失败：$e');
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _report(outcome);
  }

  /// 多行 .js 直链：extractMfUrls 负责把粘贴进来的一堆文本拆成 URL。
  Future<void> _importJsUrls() async {
    final urls = extractMfUrls(_jsUrls.text);
    if (urls.isEmpty) {
      showToast('没有找到有效的 http(s) .js 链接');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _busy = true);
    try {
      final outcome = await MfPluginImporter.importFromUrls(
        urls: urls,
        existing: _plugins,
        store: _store,
        fetch: widget.fetchUrl,
        engineFactory: widget.engineFactory,
        preload: widget.preload,
      );
      await _report(outcome);
    } on Object catch (e) {
      if (mounted) showToast('导入失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Android 上 .js 没有注册 MIME，一旦限制后缀文件会被置灰选不中；
  /// 这里全放开，读回字节后再交给 importer 校验。
  Future<void> _fromFiles() async {
    List<PlatformFile> picked;
    try {
      // 当前 file_picker 版本没有 allowMultiple/withData 两个命名参数，
      // pickFiles() 多选由平台侧决定；字节统一用 readAsBytes() 读回。
      picked = await FilePicker.pickFiles();
    } on Object catch (e) {
      if (mounted) showToast('打不开文件选择器：$e');
      return;
    }
    if (!mounted || picked.isEmpty) return;
    final items = <MfImportItem>[];
    for (final file in picked) {
      try {
        final bytes = await file.readAsBytes();
        items.add(MfImportItem(
          code: utf8.decode(bytes, allowMalformed: true),
          fallbackName: file.name,
        ));
      } on Object {
        // 读不出来的文件交给 importer 统一报「第 N 个失败」。
        items.add(MfImportItem(code: '', fallbackName: file.name));
      }
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      final outcome = await MfPluginImporter.importItems(
        items: items,
        existing: _plugins,
        store: _store,
        engineFactory: widget.engineFactory,
        preload: widget.preload,
      );
      await _report(outcome);
    } on Object catch (e) {
      if (mounted) showToast('导入失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check(MfPluginEntry entry) async {
    final hub = widget.hub;
    if (hub == null || _checking.contains(entry.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _checking.add(entry.id));
    final result = await MfPluginImporter.checkPlugin(entry, hub: hub);
    if (!mounted) return;
    setState(() {
      _checks[entry.id] = result;
      _checking.remove(entry.id);
    });
  }

  Future<void> _checkAll() async {
    final hub = widget.hub;
    if (hub == null) return;
    for (final entry in _plugins.where((e) => e.enabled)) {
      await _check(entry);
    }
  }

  Future<void> _editVariables(MfPluginEntry entry) async {
    final specs = <({String key, String name, String hint})>[
      for (final variable in entry.userVariables)
        if ((variable['key'] ?? '').trim().isNotEmpty)
          (
            key: variable['key']!.trim(),
            name: (variable['name'] ?? variable['key']!).trim(),
            hint: (variable['hint'] ?? '').trim(),
          ),
    ];
    if (specs.isEmpty) return;
    final updated = await showIosModalSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (ctx) => _VariablesSheet(
        title: '${entry.name} · 变量',
        specs: specs,
        initial: entry.userVariableValues,
      ),
    );
    if (updated == null || !mounted) return;
    _apply(<MfPluginEntry>[
      for (final item in _plugins)
        if (item.id == entry.id)
          item.copyWith(userVariableValues: updated)
        else
          item,
    ]);
    showToast('已保存变量');
  }

  Future<void> _delete(MfPluginEntry entry) async {
    final ok = await confirmDestructive(
      context,
      title: '删除《${entry.name}》？',
      message: '插件代码会从本机删除，要恢复只能再导入一次。',
      action: '删除插件',
    );
    if (!ok || !mounted) return;
    await _store.deleteCode(entry);
    _checks.remove(entry.id);
    _apply(<MfPluginEntry>[
      for (final item in _plugins)
        if (item.id != entry.id) item,
    ]);
    showToast('已删除《${entry.name}》');
  }

  Widget _action({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Color? color,
  }) =>
      IosListRow(
        leading: IosGlyph(icon, color: color),
        title: title,
        subtitle: subtitle,
        titleColor: color,
        onTap: onTap,
      );

  Widget _textBox({
    required TextEditingController controller,
    required String hint,
    required List<Widget> actions,
  }) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: MeiloSkin.elevated(iosIsDark(context)),
                borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
              ),
              child: TextField(
                controller: controller,
                enabled: !_busy,
                minLines: 2,
                maxLines: 5,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                textAlignVertical: TextAlignVertical.top,
                style: MeiloType.footnote(iosTracking(context)).copyWith(
                  color: MeiloSkin.text(iosIsDark(context)),
                ),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                  hintText: hint,
                  hintStyle: MeiloType.footnote(iosTracking(context)).copyWith(
                    color: MeiloSkin.faint(iosIsDark(context)),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: actions),
          ],
        ),
      );

  String _searchTypes(MfPluginEntry entry) => entry.supportedSearchType
      .map((type) => switch (type) {
            'album' => '专辑',
            'sheet' || 'playlist' => '歌单',
            'music' => '单集',
            _ => type,
          })
      .join('/');

  Widget _pluginRow(MfPluginEntry entry) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    final check = _checks[entry.id];
    final checking = _checking.contains(entry.id);
    final bits = <String>[
      if (entry.platform.isNotEmpty) entry.platform,
      if (entry.supportedSearchType.isNotEmpty) _searchTypes(entry),
      if (!entry.enabled) '已关闭',
      if (checking) '检测中…',
      if (check != null) check.summary,
    ];
    final checkColor = check == null
        ? null
        : check.ok
            ? accent
            : Colors.red.shade400;
    return IosListRow(
      title: '${entry.name}${entry.version.isNotEmpty ? '  v${entry.version}' : ''}',
      titleMaxLines: 1,
      subtitle: bits.join(' · '),
      subtitleWidget: check == null
          ? null
          : RichText(
              text: TextSpan(
                style: MeiloType.footnote(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
                children: <TextSpan>[
                  TextSpan(
                    text: bits.where((b) => b != check.summary).join(' · '),
                  ),
                  if (bits.length > 1) const TextSpan(text: ' · '),
                  TextSpan(
                    text: check.summary,
                    style: TextStyle(color: checkColor),
                  ),
                ],
              ),
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (entry.userVariables.isNotEmpty)
            Pressable(
              onTap: () => _editVariables(entry),
              builder: (ctx, pressed) => SizedBox(
                width: 32,
                height: 44,
                child: Icon(
                  AppIcons.listArticle,
                  size: 18,
                  color: accent.withValues(alpha: pressed ? 0.6 : 1),
                ),
              ),
            ),
          if (widget.hub != null)
            Pressable(
              onTap: () => _check(entry),
              builder: (ctx, pressed) => SizedBox(
                width: 32,
                height: 44,
                child: Icon(
                  AppIcons.searchCupertino,
                  size: 18,
                  color: accent.withValues(alpha: pressed ? 0.6 : 1),
                ),
              ),
            ),
          IosSwitch(
            value: entry.enabled,
            onChanged: (v) => _apply(<MfPluginEntry>[
              for (final item in _plugins)
                if (item.id == entry.id) item.copyWith(enabled: v) else item,
            ]),
          ),
          Pressable(
            onTap: () => _delete(entry),
            builder: (ctx, pressed) => SizedBox(
              width: 32,
              height: 44,
              child: Icon(
                AppIcons.delete,
                size: 18,
                color: Colors.red.shade400.withValues(alpha: pressed ? 0.6 : 1),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final enabled = _plugins.where((e) => e.enabled).length;

    Widget pasteButton({
      required String label,
      required bool filled,
      required VoidCallback? onTap,
    }) {
      final accent = iosAccent(context);
      return Expanded(
        child: Pressable(
          onTap: onTap,
          builder: (ctx, pressed) => Container(
            padding: const EdgeInsets.symmetric(vertical: 9),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: filled
                  ? accent.withValues(alpha: pressed ? 0.75 : 1)
                  : MeiloSkin.elevated(dark),
              borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
            ),
            child: Text(
              label,
              style: MeiloType.footnote(tracking).copyWith(
                color: filled ? MeiloAccent.content(accent) : MeiloSkin.sub(dark),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionHeader('导入听书插件'),
        IosPlainList(
          children: <Widget>[
            _action(
              icon: AppIcons.download,
              title: _subOpen ? '收起订阅链接框' : '从订阅链接导入',
              subtitle: '拉取订阅清单，勾选需要的听书插件后批量导入。',
              onTap: _busy
                  ? () {}
                  : () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _subOpen = !_subOpen;
                        if (_subOpen) _jsOpen = false;
                      });
                    },
            ),
            if (_subOpen)
              _textBox(
                controller: _subUrl,
                hint: 'https://example.com/subscription.json',
                actions: <Widget>[
                  pasteButton(
                    label: '粘贴',
                    filled: false,
                    onTap: _busy
                        ? null
                        : () async {
                            final data = await Clipboard.getData(
                              Clipboard.kTextPlain,
                            );
                            if (mounted && data?.text != null) {
                              setState(() => _subUrl.text = data!.text!);
                            }
                          },
                  ),
                  const SizedBox(width: 10),
                  pasteButton(
                    label: '取消',
                    filled: false,
                    onTap: _busy
                        ? null
                        : () => setState(() {
                              _subOpen = false;
                              _subUrl.clear();
                            }),
                  ),
                  const SizedBox(width: 10),
                  pasteButton(
                    label: _busy ? '拉取中…' : '拉取清单',
                    filled: true,
                    onTap: _busy ? null : _fetchSubscription,
                  ),
                ],
              ),
            _action(
              icon: AppIcons.listArticle,
              title: _jsOpen ? '收起网址框' : '从网址导入 .js',
              subtitle: '支持一次粘贴多条 MusicFree 插件直链。',
              onTap: _busy
                  ? () {}
                  : () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _jsOpen = !_jsOpen;
                        if (_jsOpen) _subOpen = false;
                      });
                    },
            ),
            if (_jsOpen)
              _textBox(
                controller: _jsUrls,
                hint: 'https://example.com/plugin.js\n支持多条链接，每行一条',
                actions: <Widget>[
                  pasteButton(
                    label: '粘贴',
                    filled: false,
                    onTap: _busy
                        ? null
                        : () async {
                            final data = await Clipboard.getData(
                              Clipboard.kTextPlain,
                            );
                            if (mounted && data?.text != null) {
                              setState(() => _jsUrls.text = data!.text!);
                            }
                          },
                  ),
                  const SizedBox(width: 10),
                  pasteButton(
                    label: '取消',
                    filled: false,
                    onTap: _busy
                        ? null
                        : () => setState(() {
                              _jsOpen = false;
                              _jsUrls.clear();
                            }),
                  ),
                  const SizedBox(width: 10),
                  pasteButton(
                    label: _busy ? '导入中…' : '导入',
                    filled: true,
                    onTap: _busy ? null : _importJsUrls,
                  ),
                ],
              ),
            _action(
              icon: AppIcons.folderMusic,
              title: '从本地导入 .js',
              subtitle: '从手机文件里选一个或多个插件脚本。',
              onTap: _busy ? () {} : _fromFiles,
            ),
            if (enabled > 0 && widget.hub != null)
              _action(
                icon: AppIcons.searchCupertino,
                title: '测试已启用插件',
                subtitle: '用「凡人修仙传」逐条试搜，结果标在插件行上。',
                onTap: _busy ? () {} : _checkAll,
              ),
          ],
        ),
        _sectionHeader('已安装听书插件'),
        if (_plugins.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Text(
              '支持 MusicFree 格式听书 .js 插件与订阅 JSON（喜马拉雅 / 懒人听书 / '
              '番茄畅听 / 博看 / 猫耳 FM / 网易云电台等）。听书源独立工作，'
              '不参与音乐的高解析度容灾。',
              style: MeiloType.footnote(tracking)
                  .copyWith(color: MeiloSkin.sub(dark), height: 1.45),
            ),
          )
        else
          IosPlainList(
            children: <Widget>[
              for (final entry in _plugins) _pluginRow(entry),
            ],
          ),
        const SizedBox(height: 16),
      ],
    );
  }
}

/// 订阅清单勾选抽屉：默认只勾「像听书源」的项，可在听书 / 全部之间切。
class _SubscriptionPicker extends StatefulWidget {
  const _SubscriptionPicker({required this.items});

  final List<MfSubscriptionItem> items;

  @override
  State<_SubscriptionPicker> createState() => _SubscriptionPickerState();
}

class _SubscriptionPickerState extends State<_SubscriptionPicker> {
  late bool _audioOnly = widget.items.any(
    (item) => looksLikeAudiobookPlugin(item.name, item.url),
  );
  late final Set<int> _selected = <int>{
    for (var i = 0; i < widget.items.length; i++)
      if (looksLikeAudiobookPlugin(
        widget.items[i].name,
        widget.items[i].url,
      ))
        i,
  };

  List<int> get _visible {
    final indexes = <int>[];
    for (var i = 0; i < widget.items.length; i++) {
      final item = widget.items[i];
      if (!_audioOnly || looksLikeAudiobookPlugin(item.name, item.url)) {
        indexes.add(i);
      }
    }
    return indexes;
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    final visible = _visible;

    Widget pill(String label, bool active, VoidCallback onTap) => Expanded(
          child: Pressable(
            onTap: onTap,
            builder: (ctx, pressed) => Container(
              padding: const EdgeInsets.symmetric(vertical: 9),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active
                    ? accent.withValues(alpha: pressed ? 0.75 : 1)
                    : MeiloSkin.elevated(dark),
                borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
              ),
              child: Text(
                label,
                style: MeiloType.footnote(tracking).copyWith(
                  color: active ? MeiloAccent.content(accent) : MeiloSkin.sub(dark),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        );

    return IosSheetPlate(
      dark: dark,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            MeiloSkin.pagePad,
            4,
            MeiloSkin.pagePad,
            12,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              IosSheetGrip(dark: dark),
              const SizedBox(height: 8),
            Text(
              '订阅清单（${widget.items.length} 个）',
              style: MeiloType.headline(tracking).copyWith(
                color: MeiloSkin.text(dark),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                pill('仅看听书源', _audioOnly, () => setState(() => _audioOnly = true)),
                const SizedBox(width: 10),
                pill('全部插件', !_audioOnly, () => setState(() => _audioOnly = false)),
                const SizedBox(width: 10),
                pill(
                  _selected.length == visible.length ? '取消全选' : '全选',
                  false,
                  () => setState(() {
                    if (_selected.length == visible.length) {
                      _selected.removeWhere(visible.contains);
                    } else {
                      _selected.addAll(visible);
                    }
                  }),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.52,
              ),
              child: SingleChildScrollView(
                child: IosPlainList(
                  children: <Widget>[
                    for (final index in visible)
                      IosListRow(
                        title: widget.items[index].name.isNotEmpty
                            ? widget.items[index].name
                            : widget.items[index].url,
                        subtitle: widget.items[index].url,
                        subtitleMaxLines: 1,
                        trailing: Icon(
                          _selected.contains(index)
                              ? AppIcons.checkCircle
                              : AppIcons.selectCircle,
                          size: 22,
                          color: _selected.contains(index)
                              ? accent
                              : MeiloSkin.faint(dark),
                        ),
                        onTap: () => setState(() {
                          if (_selected.contains(index)) {
                            _selected.remove(index);
                          } else {
                            _selected.add(index);
                          }
                        }),
                      ),
                    if (visible.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('没有符合条件的插件')),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Pressable(
                onTap: _selected.isEmpty
                    ? null
                    : () => Navigator.of(context).pop(Set<int>.from(_selected)),
                builder: (ctx, pressed) => Container(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: accent.withValues(
                      alpha: _selected.isEmpty ? 0.4 : (pressed ? 0.75 : 1),
                    ),
                    borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                  ),
                  child: Text(
                    '导入选中的 ${_selected.length} 个插件',
                    style: MeiloType.body(tracking).copyWith(
                      color: MeiloAccent.content(accent),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _VariablesSheet extends StatefulWidget {
  const _VariablesSheet({
    required this.title,
    required this.specs,
    required this.initial,
  });

  final String title;
  final List<({String key, String name, String hint})> specs;
  final Map<String, String> initial;

  @override
  State<_VariablesSheet> createState() => _VariablesSheetState();
}

class _VariablesSheetState extends State<_VariablesSheet> {
  late final Map<String, TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    _controllers = <String, TextEditingController>{
      for (final s in widget.specs)
        s.key: TextEditingController(text: widget.initial[s.key] ?? ''),
    };
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final out = Map<String, String>.from(widget.initial);
    for (final s in widget.specs) {
      final v = _controllers[s.key]!.text.trim();
      if (v.isEmpty) {
        out.remove(s.key);
      } else {
        out[s.key] = v;
      }
    }
    Navigator.of(context).pop(out);
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    final onAccent = MeiloAccent.content(accent);
    return IosSheetPlate(
      dark: dark,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            MeiloSkin.pagePad,
            4,
            MeiloSkin.pagePad,
            12 + MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              IosSheetGrip(dark: dark),
              const SizedBox(height: 8),
            Text(
              widget.title,
              style: MeiloType.headline(tracking).copyWith(
                color: MeiloSkin.text(dark),
              ),
            ),
            const SizedBox(height: 12),
            IosPlainList(
              children: <Widget>[
                for (final s in widget.specs)
                  IosListRow(
                    title: s.name,
                    subtitle: s.hint.isNotEmpty ? s.hint : s.key,
                    subtitleMaxLines: 1,
                    trailing: SizedBox(
                      width: 150,
                      child: TextField(
                        controller: _controllers[s.key],
                        style: MeiloType.footnote(tracking).copyWith(
                          color: MeiloSkin.text(dark),
                        ),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '留空不传',
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Pressable(
                onTap: _save,
                builder: (ctx, pressed) => Container(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: pressed ? 0.75 : 1),
                    borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '保存',
                    style: MeiloType.body(tracking).copyWith(
                      color: onAccent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
