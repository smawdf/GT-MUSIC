import 'ios/app_icons.dart';

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../models.dart';
import '../state.dart';
import '../subsonic.dart';
import 'common.dart';
import 'confirm_sheet.dart';
import 'ios/kit.dart';
import 'toast.dart';

/// 一次读多少张专辑。
///
/// 40 不是随手定的：设置页整页是一个 CustomScrollView，二级页里没有自己的
/// 滚动容器，所有行都真实地长在同一个 SliverToBoxAdapter 里。一次塞 100 行
/// 就是 100 张封面同时发起请求、同时解码缩略图，在骁龙 6 系的老机上滚起来
/// 会掉帧；40 行比一屏多一点，翻到底再要下一批，体感和全量列表一样。
const int kSubsonicPageSize = 40;

/// 分组小标题：左内距归零（外层已有 16dp 页边距），传 padding 可覆盖上下留白。
Widget _sectionHeader(String text, {EdgeInsetsGeometry? padding}) =>
    IosSectionHeader(
      text,
      padding: padding ?? const EdgeInsets.fromLTRB(0, 24, 0, 8),
    );

/// 设置 →「自建库（Subsonic）」。
///
/// 不推 Navigator 路由，理由和设置页里其它二级板块相同：全站是单壳 + 底部
/// 玻璃簇，推整页会把簇盖住、也会把背景换成不透明 Scaffold 底。所以这一页
/// 是一个纯 Column，由设置页放进同一个 CustomScrollView 里。
///
/// 版式照 Apple Music 的设置页：一句说明 → 三项表单一张卡 → 动作一张卡 →
/// 书库一张卡。表单标签在左、输入框右对齐贴着行尾，手指从左往右扫时标签始终
/// 在同一个位置。
class SubsonicPage extends StatefulWidget {
  const SubsonicPage({
    super.key,
    required this.state,
    this.config,
    this.onConfigChanged,
  });

  /// 入库要写进这个 state，之后书架/首页才找得到这本书。
  final AppState state;

  /// 设置页已经读到的配置。null 有两种可能：真没配过，或者设置页还没读完盘
  /// —— 后者由 initState 里那次 load() 补上，所以从别处嵌进来也能用。
  final SubsonicConfig? config;

  /// 保存 / 清除之后回传，让设置里那一行立刻改副标题（不用退回目录再进）。
  final ValueChanged<SubsonicConfig?>? onConfigChanged;

  @override
  State<SubsonicPage> createState() => SubsonicPageState();
}

class SubsonicPageState extends State<SubsonicPage> {
  /// 探活和读书库共用同一个超时：8 秒是局域网 NAS 的合理上限（换盘重建索引
  /// 时会慢一些，那时用户该看到「连不上」而不是无限转圈）。
  static const Duration _timeout = Duration(seconds: 8);

  final TextEditingController _baseCtl = TextEditingController();
  final TextEditingController _userCtl = TextEditingController();
  final TextEditingController _passCtl = TextEditingController();

  /// 已经落盘的配置；null = 还没保存过。
  SubsonicConfig? _saved;

  /// 上一次「测试连接」的结果，null = 还没测过。
  SubsonicPing? _ping;

  bool _testing = false;
  bool _saving = false;

  /// 密码默认遮住。在局域网里填口令时旁边常常坐人，遮住是默认礼貌。
  bool _showPass = false;

  /// 浏览书库用的客户端。只在有已保存配置时才建，换配置就整个丢掉重建。
  SubsonicClient? _client;

  List<SubsonicAlbum> _albums = const [];
  bool _loadingAlbums = false;

  /// 读过一次没有。用来区分「还没点过」和「读完了但库里是空的」。
  bool _albumsLoaded = false;
  bool _hasMore = true;
  String? _albumError;

  /// 正在入库的专辑 id：那一行换成转圈，同时挡住连点。
  String? _openingId;

  /// 配置/浏览会话代次：保存、清除或重置浏览态时递增，让在途的探活、
  /// 读专辑列表、单本入库返回时自动丢弃，绝不覆写新服务器状态。
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    final cfg = widget.config ?? activeSubsonicConfig;
    if (cfg != null) {
      _apply(cfg);
    } else {
      unawaited(_loadFromStore());
    }
  }

  @override
  void dispose() {
    _dropClient();
    _baseCtl.dispose();
    _userCtl.dispose();
    _passCtl.dispose();
    super.dispose();
  }

  /// 设置页没给配置时的兜底：自己读一次盘。
  Future<void> _loadFromStore() async {
    final epoch = _epoch;
    final cfg = await const SubsonicStore().load();
    if (!mounted || cfg == null || epoch != _epoch) return;
    // 读盘期间用户可能已经自己填了：盘上的旧值不许覆盖他正在打的字。
    if (_saved != null || _baseCtl.text.isNotEmpty) return;
    setState(() => _apply(cfg));
  }

  /// 把一份配置铺到输入框和状态上。
  void _apply(SubsonicConfig cfg) {
    _baseCtl.text = cfg.baseUrl;
    _userCtl.text = cfg.user;
    _passCtl.text = cfg.password;
    _saved = cfg;
    _resetBrowse();
  }

  SubsonicConfig get _draft => SubsonicConfig(
    baseUrl: _baseCtl.text,
    user: _userCtl.text,
    password: _passCtl.text,
  );

  /// 输入框和已保存的配置是否已经不一致。
  ///
  /// 不一致时不许浏览：否则用户改完地址还没保存就点「读书库」，读到的其实
  /// 是上一台服务器的库，入库的书也带着旧服务器的 stream 地址。
  bool get _dirty {
    final saved = _saved;
    if (saved == null) return false;
    final draft = _draft;
    return draft.baseUrl.trim() != saved.baseUrl.trim() ||
        draft.user.trim() != saved.user.trim() ||
        draft.password != saved.password;
  }

  int get _booksInDb => subsonicBookCount(widget.state.db.values);

  SubsonicClient? _ensureClient() {
    final cfg = _saved;
    if (cfg == null || !cfg.usable) return null;
    return _client ??= SubsonicClient(cfg, timeout: _timeout);
  }

  void _dropClient() {
    _client?.dispose();
    _client = null;
  }

  void _resetBrowse() {
    _epoch++;
    _dropClient();
    _albums = const [];
    _loadingAlbums = false;
    _albumsLoaded = false;
    _hasMore = true;
    _albumError = null;
    _openingId = null;
  }

  /// 把异常翻译成人话。SubsonicException 里已经是给用户看的句子；别的异常
  /// （返回 JSON 形状不对之类）没人写过文案，就原样带上，便于排查。
  String _readable(Object e) => e is SubsonicException ? e.message : '$e';

  Future<void> _test() async {
    if (_testing) return;
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    final epoch = _epoch;
    setState(() {
      _testing = true;
      _ping = null;
    });
    // 探活用一次性客户端：它读的是输入框里的当前值（可能还没保存），用完
    // 立刻关掉 —— 不能拿浏览书库那条连接去试，试完配置就对不上了。
    final client = SubsonicClient(_draft, timeout: _timeout);
    late final SubsonicPing ping;
    try {
      ping = await client.ping();
    } catch (e) {
      ping = SubsonicPing.classify(0, _readable(e));
    } finally {
      client.dispose();
      if (mounted && epoch == _epoch) setState(() => _testing = false);
    }
    if (!mounted || epoch != _epoch) return;
    setState(() => _ping = ping);
  }

  Future<void> _save() async {
    if (_saving) return;
    final cfg = _draft;
    if (!cfg.usable) {
      showToast('地址、用户名、密码都要填');
      return;
    }
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    _epoch++;
    setState(() {
      _saving = true;
      _testing = false;
      _ping = null;
    });
    try {
      await const SubsonicStore().save(cfg);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    // 与 Store.save 保持同一套裁剪：盘上存的是 trim 过的地址和用户名，
    // 界面里的「已保存」也必须是同一份，否则一进来就显示成「改过没存」。
    final stored = SubsonicConfig(
      baseUrl: cfg.baseUrl.trim(),
      user: cfg.user.trim(),
      password: cfg.password,
    );
    setState(() {
      _saved = stored;
      _resetBrowse();
    });
    widget.onConfigChanged?.call(stored);
    showToast('已保存，这就去读曲库');
    // 保存完直接读一次：省掉「再点一下才能看到书」的来回。
    unawaited(_loadAlbums());
  }

  Future<void> _clear() async {
    if (_saving || _testing) return;
    final ok = await confirmDestructive(
      context,
      title: '清除自建库配置？',
      message: '清掉服务器地址和账号后，已经入库的书还在，但再要联网读新书得重新配置。',
      action: '清除配置',
    );
    if (!ok || !mounted || _saving || _testing) return;
    HapticFeedback.mediumImpact();
    _epoch++;
    await const SubsonicStore().clear();
    if (!mounted) return;
    setState(() {
      _baseCtl.clear();
      _userCtl.clear();
      _passCtl.clear();
      _saved = null;
      _ping = null;
      _testing = false;
      _showPass = false;
      _resetBrowse();
    });
    widget.onConfigChanged?.call(null);
    showToast('已清除自建库配置');
  }

  Future<void> _loadAlbums({bool more = false}) async {
    if (_loadingAlbums) return;
    final client = _ensureClient();
    if (client == null) return;
    final epoch = _epoch;
    final offset = more ? _albums.length : 0;
    setState(() {
      _loadingAlbums = true;
      _albumError = null;
      if (!more) {
        _albums = const [];
        _hasMore = true;
      }
    });
    try {
      final page = await client.albums(
        size: kSubsonicPageSize,
        offset: offset,
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _albums = [..._albums, ...page];
        // 不满一批就是到底了：Subsonic 没有「总数」可问，只能靠这一批的长度
        // 判断。正好整批时多要一次空列表，比提前断掉少一批书便宜。
        _hasMore = page.length >= kSubsonicPageSize;
        _loadingAlbums = false;
        _albumsLoaded = true;
      });
    } catch (e) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loadingAlbums = false;
        _albumsLoaded = true;
        _albumError = _readable(e);
      });
    }
  }

  /// 点一本 → 读成 BookAudio → 入库。
  ///
  /// 入库用 state.adoptRemote：它只写 db + 通知监听者，不碰播放器。点进来
  /// 就开播是播放页的事，设置页抢着播会在用户没戴耳机时突然出声。
  Future<void> _open(SubsonicAlbum album) async {
    if (_openingId != null) return;
    final client = _ensureClient();
    if (client == null) return;
    final epoch = _epoch;
    HapticFeedback.selectionClick();
    setState(() => _openingId = album.id);
    try {
      final book = await client.album(album.id);
      if (!mounted || epoch != _epoch) return;
      widget.state.adoptRemote(book);
      showToast(
        book.total <= 0
            ? '《${book.title}》已入库'
            : '《${book.title}》已入库 · ${book.total} 首',
      );
    } catch (e) {
      if (!mounted || epoch != _epoch) return;
      showToast('这本没读下来：${_readable(e)}');
    } finally {
      if (mounted && epoch == _epoch) setState(() => _openingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final saved = _saved;
    final savedOk = saved != null && saved.usable;
    final dirty = _dirty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IosPlainList(
          dark: dark,
          children: [
            _inputRow(
              label: '服务器地址',
              controller: _baseCtl,
              hint: '192.168.1.10:4533',
              keyboardType: TextInputType.url,
            ),
            _inputRow(
              label: '用户名',
              controller: _userCtl,
              hint: 'Navidrome 的登录名',
            ),
            _inputRow(
              label: '密码',
              controller: _passCtl,
              hint: 'NAS 的登录口令',
              obscure: !_showPass,
              action: _eyeButton(context),
            ),
          ],
        ),
        IosFooterText('密码仅安全保存在本机，用于生成服务器认证凭证。'),
        const SizedBox(height: MeiloSkin.gapCard),
        IosPlainList(
          dark: dark,
          children: [
            _ActionRow(
              label: _testing ? '测试中…' : '测试连接',
              onTap: _testing ? null : _test,
            ),
            _ActionRow(
              label: _saving ? '保存中…' : '保存',
              onTap: _saving ? null : _save,
            ),
          ],
        ),
        AnimatedSwitcher(
          duration: Motion.of(context, Motion.fast),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: _statusLine(),
        ),
        if (saved != null) ...[
          // 与上面的状态行拉开一个卡片间距：紧贴着会把「清除配置」读成状态行
          // 的一部分。
          const SizedBox(height: MeiloSkin.gapCard),
          IosPlainList(
            dark: dark,
            children: [
              _ActionRow(
                label: '清除配置',
                color: MeiloSkin.destructive(dark),
                onTap: _saving || _testing ? null : _clear,
              ),
            ],
          ),
        ],
        if (savedOk && !dirty)
          _library()
        else if (saved == null)
          IosEmpty(
            icon: AppIcons.server,
            title: '还没接自建库',
            message: '保存之后，这里会出现这台 NAS 上的书。',
          )
        else
          IosFooterText('改过配置还没保存：先点保存，再读曲库。'),
      ],
    );
  }

  /// 一格输入：标签在左，输入框右对齐贴行尾。
  ///
  /// 不用 SurfaceSearchField：那一枚是搜索框（放大镜 + 清除键），摆在口令格上
  /// 会给出相反的暗示。标签也不并进 hint —— 地址的 hint 要放示例 IP，并进去
  /// 就没人说得出这格填的是什么。
  Widget _inputRow({
    required String label,
    required TextEditingController controller,
    required String hint,
    TextInputType? keyboardType,
    bool obscure = false,
    Widget? action,
  }) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    // 不用 IosListRow 的 trailing：那一格是行内右侧的**定宽**槽位，早先这里
    // 写死 126 / 168 —— 一个 https://music.example.com:4533 的地址会在中间被
    // 切掉，用户看不见自己填的是哪台机器。改成「标签 + 弹性输入框」这一行，
    // 输入框吃掉剩余宽度，长 URL 也读得全。
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: IosKit.rowInset,
        vertical: 8,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: IosKit.rowHeight - 16),
        child: Row(
          children: [
            Text(
              label,
              style: MeiloType.body(tracking)
                  .copyWith(color: MeiloSkin.text(dark)),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: TextField(
                controller: controller,
                keyboardType: keyboardType,
                obscureText: obscure,
                autocorrect: false,
                enableSuggestions: false,
                textAlign: TextAlign.right,
                style: MeiloType.body(tracking)
                    .copyWith(color: MeiloSkin.text(dark)),
                cursorColor: iosAccent(context),
                // 改了就要重算「有没有没保存的改动」，所以这里必须 setState。
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: hint,
                  hintStyle: MeiloType.body(tracking)
                      .copyWith(color: MeiloSkin.faint(dark)),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }

  /// 口令格尾部的眼睛：44dp 热区、无涟漪，读屏念「显示密码 / 遮住密码」。
  Widget _eyeButton(BuildContext context) {
    final dark = iosIsDark(context);
    return Pressable(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _showPass = !_showPass);
      },
      builder: (context, pressed) => Semantics(
        button: true,
        label: _showPass ? '遮住密码' : '显示密码',
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(
            _showPass ? AppIcons.hidden : AppIcons.visible,
            size: 20,
            color: pressed ? MeiloSkin.text(dark) : MeiloSkin.sub(dark),
          ),
        ),
      ),
    );
  }

  /// 测试结果那一行：三种结果三种颜色，因为三种情况该做的事不一样
  /// （查网络 / 改口令 / 重新核对地址）。
  Widget _statusLine() {
    final dark = iosIsDark(context);
    if (_testing) {
      return _statusText(
        AppIcons.sync,
        '正在连 NAS…',
        MeiloSkin.sub(dark),
        key: const ValueKey<String>('sub-ping-busy'),
      );
    }
    final ping = _ping;
    if (ping == null) {
      return const SizedBox.shrink(key: ValueKey<String>('sub-ping-none'));
    }
    // 皮肤里没有 warn 档：连不上用次级灰 + 云朵图标（它多半是网段问题，不是
    // 用户填错），口令/权限不对才用 destructive，逼人停下来改。
    final color = switch (ping.kind) {
      SubsonicPingKind.ok => iosAccent(context),
      SubsonicPingKind.denied => MeiloSkin.destructive(dark),
      SubsonicPingKind.offline => MeiloSkin.sub(dark),
    };
    final icon = switch (ping.kind) {
      SubsonicPingKind.ok => AppIcons.checkCircleOutline,
      SubsonicPingKind.denied => AppIcons.lock,
      SubsonicPingKind.offline => AppIcons.cloudOff,
    };
    return _statusText(
      icon,
      ping.message,
      color,
      key: ValueKey<String>('sub-ping-${ping.kind.name}'),
    );
  }

  Widget _statusText(IconData icon, String text, Color color, {Key? key}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: MeiloType.footnote(iosTracking(context))
                  .copyWith(color: color, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }

  Widget _library() {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final muted = MeiloSkin.sub(dark);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            // 复用分节小标题，只在右端补一个「已入库 N 张专辑」；两处字号、字距、
            // 颜色都来自同一个组件，不会和别的板块对不齐。标题左内距为 0，
            // 右端那行数字才和对齐行文字同一条基线。
            Expanded(
              child: _sectionHeader(
                '曲库',
                padding: const EdgeInsets.fromLTRB(0, 24, 0, 8),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 24, 0, 8),
              child: Text(
                '已入库 $_booksInDb 张专辑',
                style: MeiloType.footnote(tracking).copyWith(color: muted),
              ),
            ),
          ],
        ),
        ..._libraryBody(),
      ],
    );
  }

  List<Widget> _libraryBody() {
    final dark = iosIsDark(context);

    if (_loadingAlbums && _albums.isEmpty) {
      return [_busyCard('正在读曲库…')];
    }
    final error = _albumError;
    if (error != null && _albums.isEmpty) {
      return [
        IosEmpty(
          icon: AppIcons.cloudOff,
          title: '没读到曲库',
          message: error,
          action: _ActionRow(label: '再试一次', onTap: () => _loadAlbums()),
        ),
      ];
    }
    if (_albums.isEmpty && !_albumsLoaded) {
      return [
        IosEmpty(
          icon: AppIcons.library,
          title: '尚未同步此服务器曲库',
          message: '轻点下方按钮即可拉取服务器中的专辑与曲目。',
          action: _ActionRow(label: '同步曲库', onTap: () => _loadAlbums()),
        ),
      ];
    }
    if (_albums.isEmpty) {
      return [
        const IosEmpty(
          icon: AppIcons.inbox,
          title: '这台服务器上还没有专辑',
          message: '曲库可能还没扫描完，或这个账号看不到任何音乐库。',
        ),
      ];
    }

    return [
      IosPlainList(
        dark: dark,
        children: [
          for (final album in _albums) _albumRow(album),
          if (_loadingAlbums)
            _busyRow('正在读下一批…')
          else if (_hasMore)
            _ActionRow(
              label: '加载更多',
              onTap: () {
                HapticFeedback.selectionClick();
                _loadAlbums(more: true);
              },
            ),
        ],
      ),
      if (!_loadingAlbums && !_hasMore)
        IosFooterText('到底了 · ${_albums.length} 张专辑'),
    ];
  }

  Widget _busyCard(String text) {
    return IosPlainList(dark: iosIsDark(context), children: [_busyRow(text)]);
  }

  Widget _busyRow(String text) {
    return IosListRow(
      leading: SizedBox(
        width: 18,
        height: 18,
        child: CupertinoActivityIndicator(radius: 9, color: iosAccent(context)),
      ),
      title: text,
    );
  }

  Widget _albumRow(SubsonicAlbum album) {
    final dark = iosIsDark(context);
    final muted = MeiloSkin.sub(dark);
    final client = _client;
    final coverId = album.coverArtId ?? album.id;
    final opening = _openingId == album.id;
    // 副标题固定「曲目数 · 总时长」；没有曲目数时报演播者，什么都没有就报未知。
    // 这一行走的是固定高度行，第二行字必须始终在，否则列表节奏会一段一段断掉。
    final time = album.duration > 0
        ? ' · ${BookMeta.formatDuration(album.duration)}'
        : '';
    final subtitle = album.songCount > 0
        ? '${album.songCount} 首$time'
        : (album.artist.isEmpty ? '曲目数未知' : album.artist);

    return IosListRow(
      leading: client == null
          ? Icon(AppIcons.album, size: IosKit.iconSize, color: muted)
          : CoverArt(
              url: client.coverUrl(coverId, size: 200),
              size: 44,
              radius: MeiloSkin.radiusRowCover,
              placeholderColor: MeiloSkin.segmentTrack(dark),
            ),
      title: album.displayName,
      subtitle: subtitle,
      trailing: opening
          ? SizedBox(
              width: 18,
              height: 18,
              child: CupertinoActivityIndicator(
                radius: 9,
                color: iosAccent(context),
              ),
            )
          : Icon(AppIcons.chevronRight, size: 18, color: muted),
      onTap: opening || _openingId != null ? null : () => _open(album),
    );
  }
}

/// 分组卡里的整行动作：文字居中、高 52dp、按下整行泛灰。
///
/// 不用 IosListRow：那一枚的标题是左对齐的，而 iOS 设置里「测试 / 保存 / 清除」
/// 这类动作行一律居中；也不用 Material 的 TextButton —— 它自带水波纹、最小宽度
/// 和 tapTargetSize.shrinkWrap，铺进 26dp 圆角卡里会把内距顶歪。
class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.label, required this.onTap, this.color});

  final String label;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1 : 0.38,
      child: Pressable(
        onTap: onTap,
        builder: (context, pressed) => ColoredBox(
          color: pressed && enabled
              ? MeiloSkin.segmentTrack(dark)
              : iosTransparent,
          child: SizedBox(
            height: IosKit.rowHeight,
            child: Center(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: MeiloType.body(iosTracking(context)).copyWith(
                  fontWeight: FontWeight.w600,
                  color: color ?? iosAccent(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
