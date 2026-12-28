import 'dart:async';
import 'dart:io';
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'app_mode.dart';
import 'app_update.dart';
import 'audio_cache.dart';
import 'cover_cache.dart';
import 'queue.dart';
import 'core/anim_scope.dart';
import 'core/am_layout.dart';
import 'core/incoming_import_bridge.dart';
import 'core/dock_compact.dart';
import 'core/liquid_reveal_path.dart';
import 'core/liquid_theme_audio.dart';
import 'core/liquid_theme_reveal.dart';
import 'core/meilo_skin.dart';
import 'core/meilo_type.dart';
import 'core/net_image.dart';
import 'core/motion.dart';
import 'core/player_orientation.dart';
import 'core/skin_controller.dart';
import 'core/skia_glass.dart';
import 'core/text_scale.dart';
import 'account/account_actions.dart';
import 'account/account_platform.dart';
import 'account/account_store.dart';
import 'bili_catalog.dart';
import 'core/theme_controller.dart';
import 'core/theme_preset.dart';
import 'downloaded_library.dart';
import 'downloads.dart';
import 'home_feed.dart';
import 'home_widget_bridge.dart';
import 'local_music.dart';
import 'kuwo_catalog.dart';
import 'lx_script_file.dart';
import 'lx_source.dart';
import 'mf_hub.dart';
import 'models.dart';
import 'music_feed.dart';
import 'library_playlist.dart';
import 'music_platform.dart';
import 'music_search.dart';
import 'music_search_rows.dart';
import 'music_book.dart';
import 'palette.dart';
import 'player.dart';
import 'qtfm_catalog.dart';
import 'remote_catalog.dart';
import 'song_queue.dart';
import 'source.dart';
import 'source_rules.dart';
import 'state.dart';
import 'subsonic.dart';
import 'ui/all_books.dart';
import 'ui/artist_page.dart';
import 'ui/back_policy.dart';
import 'ui/book_search_surface.dart';
import 'ui/common.dart';
import 'ui/disclaimer_sheet.dart';
import 'ui/update_sheet.dart';
import 'ui/custom_playlist_page.dart';
import 'ui/deferred_rebuild.dart';
import 'ui/failover_sheet.dart';
import 'ui/discover.dart';
import 'ui/download_pill.dart';
import 'ui/home.dart';
import 'ui/ios/app_icons.dart';
import 'ui/ios/edge_swipe_back.dart';
import 'ui/ios/kit.dart';
import 'ui/meilo_dock.dart';
import 'ui/music_library_page.dart';
import 'ui/album_page.dart';
import 'ui/music_playlist.dart';
import 'ui/music_search_view.dart';
import 'ui/now_playing.dart';
import 'ui/mesh_backdrop.dart';
import 'ui/play.dart';
import 'ui/player_sheet.dart';
import 'ui/settings.dart';
import 'ui/sheet.dart';
import 'ui/shelf.dart';
import 'ui/toast.dart';
import 'ui_layer_stack.dart';

/// 底栏强调色（发现 / 书库 / 设置 选中态 + 指示器光晕）。
/// 跟随皮肤：深浅各取自己的系统红，不再写死暖玫红。
Color _dockAccent(BuildContext context) => iosAccent(context);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 媒体会话：通知栏 / 锁屏 / 蓝牙耳机按键 / 车机，以及小米超级岛识别「正在播放」
  // 的前提，全部来自这里的 MediaSession 前台服务。没有它，系统只看到一团
  // 无声的 AudioTrack，通知栏一片空白，任何岛都不会亮。
  //
  // 必须在第一个 AudioPlayer 构造之前完成 —— PlayerService 是 late final，
  // 首次访问才建实例（见 PingshuAppState.initState），所以这里安全。
  await JustAudioBackground.init(
    // 通道 id 里的 .v2 不是版本洁癖：audio_service 建通道时写死 IMPORTANCE_LOW，
    // 而 Android 一旦建好通道就不许应用再改等级（只有用户能改）。小米要把媒体
    // 通知认成「正在播放」才让上岛，LOW 会被折叠，所以由 MainActivity 在建
    // AudioService 之前用 DEFAULT 抢建这个新 id —— 名字和这里必须逐字一致。
    androidNotificationChannelId: 'com.yg.gt_listen.channel.audio.v2',
    androidNotificationChannelName: 'gt_music 播放',
    androidNotificationChannelDescription: '播放进度与上一集/下一集控制',
    // 小图标必须是单色 PNG 剪影。原先用库默认的 'mipmap/ic_launcher'，
    // 而桌面图标改成自适应图标后，它在 API 26+ 解析到的是 adaptive-icon XML ——
    // 通知栏小图标给一张分层自适应的图，多数 ROM 直接画不出来甚至丢掉整条通知。
    androidNotificationIcon: 'drawable/ic_stat_gt_listen',
    // 常驻通知：这一项**必须**与下面的 androidStopForegroundOnPause 同向。
    // audio_service 的 AudioServiceConfig 有断言（third_party/audio_service/
    // lib/audio_service.dart:3525）：ongoing 为真而 stopForegroundOnPause 为假时
    // 直接抛 Unhandled Exception，debug 包连首帧都到不了（release 里 assert 被
    // 剥掉，但那是把崩溃藏起来，不是修好）。这两个开关对小米「岛」是同一件事的
    // 两种做法，只能留一个 —— 我们留「暂停也不退前台」（见下一行），所以这里
    // 必须是 false：通知的常驻由前台服务本身维持，不靠 setOngoing。
    androidNotificationOngoing: false,
    // 暂停也不退前台：退前台后通知会变成可划除的普通通知，小米侧很容易连同
    // 媒体会话一起收走，表现就是「通知栏里没有音乐通知」，岛自然也不会亮。
    // 听书 app 暂停后按一下继续才是常态，通知留着才有意义。
    androidStopForegroundOnPause: false,
  );
  // 音频焦点改由 PlayerService 自己接管：别的 App 抢走焦点再还回来时，
  // 「用户按过暂停就不续播、我们在放才续播」的规则在 PlayerService 里实现。
  PlayerService.handleSystemInterruptions = true;
  // 这些启动任务彼此独立：一起等，避免冷启动时把各自的文件/网络延迟串成一条线。
  // JustAudioBackground.init 必须留在最前面（第一个 AudioPlayer 之前完成）。
  final results = await Future.wait<Object?>(<Future<Object?>>[
    LiquidGlassWidgets.initialize(),
    warmUpSkiaGlass(),
    ThemeController.load(),
    SkinController.load(),
    ModeController.load(),
    loadSourceRules(
      // 声明式音源：assets/sources/rules.json 打底，叠一次版本更高的远程规则。
      // 远程地址由 --dart-define=SRC_RULES_URL=… 注入，没注入就只读内置文件。
      // 三层都不拦启动：文件缺失、远程拉不到、规则被白名单拒掉，都只意味着
      // 「按现有的链路跑」；每种原因都打日志，不静默吞。
      fetchRemote: kSourceRuleRemoteUrl.isEmpty
          ? null
          : () => fetchRuleFile(kSourceRuleRemoteUrl),
      cache: const PrefsRuleCache(),
    ),
  ]);
  final themeCtrl = results[2] as ThemeController;
  // 皮肤开关（动态主题 / 强调色 / 字间距 / 液态玻璃）在这里读一次，
  // 再用 SkinScope 罩住整棵树：页面就地取，不必把控制器塞进 Shell 那 20 多个
  // 构造参数里一层层往下透传。
  final skin = results[3] as SkinController;
  // 内容模式已收口成音乐：听书那套独立界面（听书版搜索、书架分区、模式开关）
  // 全部退出决策链，整站按音乐 App 走。这里仍然读一次盘并把值钉成 music ——
  // 老版本落盘的 'book' 会在启动时被就地改回，用户不再看到切换入口。
  // set 同值早返回，所以已是 music 时不写盘、不通知。
  final mode = results[4] as ModeController;
  await mode.set(AppMode.music);
  final rules = results[5] as SourceRuleSet;
  for (final e in rules.errors) {
    debugPrint('[音源规则] $e');
  }
  if (rules.remote) {
    debugPrint('[音源规则] 已采用远程规则 v${rules.version}（${rules.rules.length} 条）');
  }
  runApp(
    LiquidGlassWidgets.wrap(
      brightnessResolver: (BuildContext context) =>
          (LiquidThemeRevealScope.maybeOf(context)
                  ?.effectiveIsDark(context, themeCtrl.themeMode) ??
              themeCtrl.isDarkMode(context))
          ? Brightness.dark
          : Brightness.light,
      // 不传 adaptiveQuality：库默认为 false。开启它会在滚动/掉帧时
      // 按实时帧耗自动降低全局玻璃档位（P95 > 目标×1.5 连续两个窗口就降，
      // 恢复要 P95 < 目标×0.6 连续十个窗口 + 8s 冷却），表现为
      // 「一滑动背景就掉一档、过一会儿才回来」，且库自己标注为实验特性。
      child: SkinScope(
        controller: skin,
        child: ModeScope(
          controller: mode,
          child: PingshuApp(themeController: themeCtrl, rules: rules),
        ),
      ),
    ),
  );
}

class PingshuApp extends StatefulWidget {
  final ThemeController themeController;

  /// 随包资产 / 远程下发的那份音源规则。
  ///
  /// 整份传下来（而不是只传 rules 列表）是因为设置里的「音源链路」面板要显示
  /// 版本、来源、白名单和装载告警 —— 那些信息只在这一份里。
  final SourceRuleSet rules;

  /// 可选外部液体切换音效适配器（默认使用内置本地合成音效且默认关闭）。
  final LiquidThemeAudioAdapter? liquidAudioAdapter;

  /// 可选液体切换动画时长覆写。
  final Duration? liquidRevealDuration;

  const PingshuApp({
    super.key,
    required this.themeController,
    this.rules = SourceRuleSet.empty,
    this.liquidAudioAdapter,
    this.liquidRevealDuration,
  });

  @override
  State<PingshuApp> createState() => _PingshuAppState();
}

class _PingshuAppState extends State<PingshuApp> with WidgetsBindingObserver {
  LiquidThemeAudioController? _ownedAudio;
  late final LiquidThemeRevealController _revealController;

  /// App 是否在前台。
  ///
  /// 它不是「给某个动画用的开关」，而是整棵页面树的 Ticker 总闸：从播放页上滑
  /// 进 Android 多任务栏的那一瞬间（`inactive`）就要把全 App 的 60/120fps
  /// 动画全部冻住 —— 系统此时仍按刷新率给帧，不冻就是一边看不见一边白烧
  /// GPU，回到前台还会攒出一个巨大的 `elapsed` 差值（背景「唰」地转过一大截、
  /// 歌词整屏跳行）。
  ///
  /// 与 [appInForeground] 分工：[appInForeground] 是给埋在深处的**原始 Ticker**
  /// （mesh 背景、歌词展示时钟）用的信号，这里是给框架自己那套 controller 的
  /// 总闸。两者由同一个生命周期回调同时写。
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    appInForeground.value = true;
    final LiquidThemeAudioAdapter audio =
        widget.liquidAudioAdapter ??
        (_ownedAudio = LiquidThemeAudioController());
    _revealController = LiquidThemeRevealController(
      duration:
          widget.liquidRevealDuration ?? LiquidRevealGeometry.defaultDuration,
      audioAdapter: audio,
      onCommitThemeMode: widget.themeController.setThemeMode,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        // 只翻真假，不每帧 setState：这三个状态会连着来（inactive →
        // hidden → paused），第一次就把闸拉下来，后面几次都是空操作。
        appInForeground.value = false;
        if (_appResumed) setState(() => _appResumed = false);
      case AppLifecycleState.resumed:
        appInForeground.value = true;
        if (!_appResumed) setState(() => _appResumed = true);
    }
  }

  @override
  void didUpdateWidget(covariant PingshuApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.themeController, widget.themeController)) {
      _revealController.onCommitThemeMode = widget.themeController.setThemeMode;
    }
    if (widget.liquidRevealDuration != null &&
        widget.liquidRevealDuration != oldWidget.liquidRevealDuration) {
      _revealController.duration = widget.liquidRevealDuration!;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _revealController.dispose();
    final LiquidThemeAudioController? owned = _ownedAudio;
    _ownedAudio = null;
    if (owned != null) {
      unawaited(owned.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 全 App 的 Ticker 总闸：退到后台 / 切多任务栏的瞬间把整棵页面树冻住
    // （见 [_appResumed] 与 [didChangeAppLifecycleState]）。放在 MaterialApp
    // 之外，路由转场、播放页弹簧、底栏形变、跑马灯与全部 AnimationController
    // 一起停表 —— 不冻的话系统照样按 60/120Hz 给帧，只是没人看得见。
    return TickerMode(
      enabled: _appResumed,
      child: LiquidThemeRevealScope(
        controller: _revealController,
        child: ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[
            widget.themeController,
            _revealController,
          ]),
          builder: (context, _) {
            // 字间距来自皮肤滑杆（绝对值 sp）。这里 dependOn 了 SkinScope，
            // 拖滑杆时 MaterialApp 会跟着重建 —— 字号表必须重建才能生效。
            final SkinController? skin = SkinScope.maybeOf(context);
            // 同步音效开关与音量到内置控制器（关闭或音量归零时立刻停声）。
            _ownedAudio?.configure(
              enabled: skin?.liquidSound ?? false,
              volume:
                  skin?.liquidSoundVolume ??
                  SkinController.defaultLiquidSoundVolume,
            );
            // 全局配色主题落在 MeiloSkin 的静态读口上：任何页面读色都在这一帧
            // 之前吃过最新值（SkinScope 通知 → 本 build 先于子页面跑）。
            MeiloSkin.activeStyle = skin?.themeStyle ?? MeiloSkin.activeStyle;
            // 封面取色「低调 / 鲜艳」档：只在对封面取色时生效。
            MeiloSkin.vividCover =
                skin != null &&
                skin.themeSource == ThemeSource.cover &&
                skin.coverMood == CoverMood.vivid;
            final double tracking =
                skin?.letterSpacing ?? MeiloType.defaultTracking;
            final bool liquidAnimating = _revealController.isAnimating;
            final ThemeMode effectiveMode = _revealController
                .effectiveThemeMode(widget.themeController.themeMode);
            // 固定配色主题不随封面种子变化：连订阅都不挂，换歌时 MaterialApp 不重建。
            Widget buildApp() {
              final Color? coverSeed = kCoverSeed.value;
              // 主题来源：固定配色用 skin.preset；封面取色用当前封面种子色。
              MeiloSkin.activePreset =
                  (skin != null &&
                      skin.themeSource == ThemeSource.cover &&
                      coverSeed != null)
                  ? coverPreset(coverSeed, seed2: kCoverSeed2.value)
                  : (skin?.preset ?? MeiloSkin.activePreset);
              return MaterialApp(
                  debugShowCheckedModeBanner: false,
                  title: 'GT Listen',
                  themeMode: effectiveMode,
                  themeAnimationDuration: liquidAnimating
                      ? Duration.zero
                      : kThemeAnimationDuration,
                  theme: _appTheme(Brightness.light, tracking),
                  darkTheme: _appTheme(Brightness.dark, tracking),
                  // MaterialApp 会把 WidgetsApp.textStyle 设成 _errorTextStyle
                  // （material/app.dart:45-54：红字 monospace 48 + 黄色双下划线
                  //   decorationColor=Color(0xFFFFFF00)），作为全局兜底 DefaultTextStyle。
                  // 修正样式必须挂在 builder: 上才能包住整个 Navigator；挂在 home: 上
                  // 只覆盖 home 这一条路由，而 showGeneralDialog 推入的弹层路由
                  // （GlassSheet 等）不在其子树内，会拿到那套兜底样式 ——
                  // 表现为弹层里每一个文字都被画上纯黄 #FFFF00 下划线。
                  // builder 外面再套一层字号封顶：固定高度版式（播放页运输区、设置
                  // 列表行、迷你条）最多按 1.3× 排版，系统大字号不再把行压穿。
                  // 必须包在 DefaultTextStyle 外层，弹层路由才一起吃这个上限。
                  builder: (context, child) {
                    final bool dark = _revealController.effectiveIsDark(
                      context,
                      widget.themeController.themeMode,
                    );
                    return TextScaleClamp(
                      child: DefaultTextStyle(
                        style: MeiloType.style(
                          size: MeiloSkin.body,
                          tracking: tracking,
                          decoration: TextDecoration.none,
                        ),
                        child: LiquidThemeReveal(
                          controller: _revealController,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              // 全局背景层：纯色 / 渐变由 MeiloSkin.pageDecoration 决定。
                              // 路由页把 Scaffold 底色设透明，整站背景就同源这一层。
                              // 液体切换进行中把过渡时长压为 0，保证揭示层立刻呈现目标主题色。
                              AnimatedContainer(
                                duration: liquidAnimating
                                    ? Duration.zero
                                    : MeiloSkin.accentMorph,
                                curve: Curves.easeInOut,
                                decoration: MeiloSkin.pageDecoration(dark),
                              ),
                              child ?? const SizedBox.shrink(),
                              // 全局 Toast 挂在这里（而不是 Shell 的 Stack）：
                              // builder 包住的是整个 Navigator，`child` 里既有
                              // 首页也有 showGeneralDialog 推入的弹层路由 ——
                              // 设置页 / 液态预览页是全屏路由、底部抽屉是弹层，
                              // 原先 ToastLayer 在 Shell 里，是被这两者盖住的：
                              // 在那些页面上点出提示，用户什么都看不到。放在
                              // builder 顶层（child 之后）就永远是最上面一层。
                              const ToastLayer(),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                  home: Shell(
                    themeController: widget.themeController,
                    rules: widget.rules,
                  ),
                );
            }
            final bool useCover = skin != null &&
                skin.themeSource == ThemeSource.cover;
            return useCover
                ? ListenableBuilder(
                    listenable: kCoverSeedChanges,
                    builder: (context, _) => buildApp(),
                  )
                : buildApp();
          },
        ),
      ),
    );
  }
}

/// 主题：字体与字号表全部来自 MeiloType（照抄 MeiloX `Type.kt`）。
///
/// 以前这里是空的 ThemeData —— 全站字都是 Roboto + 系统中文回退，字号散在
/// 六档硬编码（那套表已随这轮迁移退役）与各处字面量里。现在 Material 的 12 档字号一次性换成 MeiloX 的
/// 那 12 档（34/28/22/20/17/17/15/13/12/10 …），页面自己写 `fontSize` 的地方
/// 仍然以自己为准，但"没写"的默认值全部对齐了。
ThemeData _appTheme(Brightness brightness, double tracking) => ThemeData(
  brightness: brightness,
  // 全 App 的推页动效统一成 Cupertino 那一条（Apple Music 的手感）：从右侧
  // 整页滑入、旧页跟着左移 1/3 并压暗。Material 默认的 Android 转场是
  // 「淡入 + 从下方升起」的手机壳味，和我们满屏自绘的页面不搭。
  //
  // 只列 android / iOS：桌面与 Web 保持 Flutter 默认（那里没有边缘返回手势，
  // 也没有 Cupertino 的整页推入语义）。
  pageTransitionsTheme: const PageTransitionsTheme(
    builders: <TargetPlatform, PageTransitionsBuilder>{
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    },
  ),
  // 必须透明：否则 Scaffold 会盖死 LiquidAtmosphere 极光层，
  // 玻璃背后只剩均匀纯色，折射/模糊输出同一个纯色 → 玻璃退化成死板色块。
  scaffoldBackgroundColor: Colors.transparent,
  fontFamily: MeiloType.family,
  fontFamilyFallback: CozyType.fallbackFamilies,
  textTheme: MeiloType.textTheme(tracking),
  splashFactory: NoSplash.splashFactory,
);

/// 主 Tab 的切换壳：**0ms 直切**，不淡入、不压暗。
///
/// 早先这里在切 Tab 时先把整页压到 0.62 再 140ms 淡回 1.0。真机上那一下读起来
/// 是「闪了一下」：整屏明暗跳变，而用户其实只是换了一页内容。Apple Music /
/// 微信 / 网易云的底栏切换都是**瞬间换页** —— 页与页之间只有内容差别。
///
/// 直切不等于重建：里面那棵 IndexedStack 原样保留，四个 Tab 的 State、滚动
/// 位置与 TickerMode 全部照旧。这个壳留着，是为了给「切换点」一个稳定的 key
/// （`tab-fade-transition`），以后要加别的切换效果也只改这一处。
class TabFadeSwitcher extends StatelessWidget {
  const TabFadeSwitcher({super.key, required this.index, required this.child});

  /// 当前选中的 Tab 序号。换页本身由 `IndexedStack.index` 完成，这里留着它
  /// 是因为调用方按 Tab 序号组织视图树。
  final int index;

  /// 被包裹的视图（Shell 里是一棵 IndexedStack，State 与滚动位置全留着）。
  final Widget child;

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: const ValueKey<String>('tab-fade-transition'),
    child: child,
  );
}

/// 全屏覆盖层。栈序即层级：越靠后越在上。
enum _Layer {
  search,
  allBooks,
  nowPlaying,
  playlist,
  customPlaylist,
  artist,
  album,
  musicList,
}

/// 一条覆盖层历史记录。[id] 在同一会话内唯一，用来给 Overlay Slot 做 key、
/// 让进出场动画和边缘返回精确作用于「那一次打开」而不是仅仅某个枚举层。
class _LayerEntry {
  _LayerEntry(
    this.layer, {
    required this.id,
    this.payload,
    this.entityKey,
  });

  final _Layer layer;
  final int id;
  final Object? payload;
  final String? entityKey;

  // 跟随这一条历史的生命周期。详情页自行订阅数据，转场只改变外层位置。
  Widget? page;
}

/// 可单测的多级覆盖层历史（Artist → Album → Artist → Album → NowPlaying…）。
///
/// 语义与旧的 [LayerStack] 不同：只有 singleton 层（search / allBooks /
/// nowPlaying）按层去重并移到栈顶；详情层（artist / album / playlist /
/// customPlaylist / musicList）每次打开都压入新条目，只有「栈顶已经是同一
/// 层且 entityKey 相同」时忽略重复点击。深度上限 16，超出时丢最老的非单例
/// 条目，防止极端连续跳转把内存撑爆。
///
/// 这是一个纯数据类，不依赖 Flutter widget 树；Shell 里保存的
/// `List<_LayerEntry>` 与这里的条目一一对应，测试可以独立验证五层钻取与回退。
@visibleForTesting
class OverlayLayerStack<T extends Object> {
  OverlayLayerStack({Set<T>? singletons, this.maxDepth = 16})
    : singletons = singletons ?? <T>{};

  /// 按层去重的层集合（打开时移除旧条目并重压到栈顶）。
  final Set<T> singletons;
  final int maxDepth;
  final List<OverlayLayerEntry<T>> _entries = <OverlayLayerEntry<T>>[];

  List<OverlayLayerEntry<T>> get entries =>
      List<OverlayLayerEntry<T>>.unmodifiable(_entries);
  bool get isEmpty => _entries.isEmpty;
  bool get isNotEmpty => _entries.isNotEmpty;
  int get length => _entries.length;
  OverlayLayerEntry<T>? get top => _entries.isEmpty ? null : _entries.last;
  bool contains(T layer) => _entries.any((e) => e.layer == layer);
  int indexWhere(bool Function(T layer) test) =>
      _entries.indexWhere((e) => test(e.layer));

  /// 推一层。singleton 层移除旧条目后重压；详情层压新条目，除非栈顶是同一层
  /// 且 [entityKey] 相同（防连点重复）。
  ///
  /// 返回压入（或移动到栈顶）的那一条目，重复点击被忽略时返回 null。
  OverlayLayerEntry<T>? push(T layer, {Object? payload, String? entityKey}) {
    if (singletons.contains(layer)) {
      _entries.removeWhere((e) => e.layer == layer);
    } else if (_entries.isNotEmpty &&
        _entries.last.layer == layer &&
        entityKey != null &&
        _entries.last.entityKey == entityKey) {
      return null;
    }
    final entry = OverlayLayerEntry<T>(
      layer,
      id: ++_nextId,
      payload: payload,
      entityKey: entityKey,
    );
    _entries.add(entry);
    _trim();
    return entry;
  }

  int _nextId = 0;

  OverlayLayerEntry<T>? closeTop() =>
      _entries.isEmpty ? null : _entries.removeLast();

  /// 关掉最上面那一条匹配 [layer] 的条目。
  bool close(T layer) {
    final idx = _entries.lastIndexWhere((e) => e.layer == layer);
    if (idx < 0) return false;
    _entries.removeAt(idx);
    return true;
  }

  /// 关掉指定 id 的那一条目（Shell 的 onClose 用）。
  bool closeId(int id) {
    final idx = _entries.indexWhere((e) => e.id == id);
    if (idx < 0) return false;
    _entries.removeAt(idx);
    return true;
  }

  void clear() => _entries.clear();

  void _trim() {
    while (_entries.length > maxDepth) {
      final idx = _entries.indexWhere((e) => !singletons.contains(e.layer));
      if (idx < 0) return;
      _entries.removeAt(idx);
    }
  }
}

/// [OverlayLayerStack] 的一条记录。与 Shell 里的 [_LayerEntry] 形状相同。
@visibleForTesting
class OverlayLayerEntry<T extends Object> {
  const OverlayLayerEntry(
    this.layer, {
    required this.id,
    this.payload,
    this.entityKey,
  });

  final T layer;
  final int id;
  final Object? payload;
  final String? entityKey;

  @override
  String toString() => 'OverlayLayerEntry($layer#$id, key=$entityKey)';
}

/// 主架构 Shell（MeiloX 1.55.1 实机为基准）
/// - 底部悬浮胶囊：4 个 Tab [ 🏠 首页 · 🧭 发现 · 📚 书库 · ⚙️ 设置 ]，
///   尺寸/圆角/模糊全部取自 [MeiloSkin]（高 56、R28、左右 24、距底 16）
/// - 胶囊右侧同排的圆形搜索键（56dp 正圆，卡面色底，全屏呼出独立搜索页）
/// - 悬浮 Mini 播放条：未播放彻底隐藏；播放时浮现在胶囊正上方，绝对不与胶囊重叠
/// - 沉浸播放页与独立搜索页全屏打开时，底栏彻底隐藏
class Shell extends StatefulWidget {
  final ThemeController? themeController;

  /// 见 [PingshuApp.rules]。
  final SourceRuleSet rules;

  /// 仅测试注入：让测试在没有真实播放时也能构造出「已播放过」的迷你条。
  final AppState? testState;

  const Shell({
    super.key,
    this.themeController,
    this.rules = SourceRuleSet.empty,
    this.testState,
  });

  @override
  State<Shell> createState() => _ShellState();
}

/// 底栏的几何只在 0..1 内有意义。弹簧第一次到达边界就收工，
/// 避免越界后持续刷新同一幅画面，又因回弹反复切换玻璃材质。
class _DockSpring extends SpringSimulation {
  _DockSpring(SpringDescription spring, double start, this.target, double speed)
      : super(spring, start, target, speed);

  final double target;

  @override
  bool isDone(double time) {
    final position = super.x(time);
    return (target == 1 ? position >= 1 : position <= 0) || super.isDone(time);
  }

  @override
  double x(double time) => isDone(time) ? target : super.x(time);
}

/// 艺术家页是整屏不透明的。搜索列表和底部玻璃只需要绘制左侧露出的部分。
class _SearchRevealClipper extends CustomClipper<Rect> {
  const _SearchRevealClipper(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(_SearchRevealClipper oldClipper) =>
      fraction != oldClipper.fraction;
}

class _ShellState extends State<Shell>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AppState _state;

  /// 音源路由器只建一套：播放、整本下载、换源后的直链失效都要打在同一个实例上
  /// （各建一套等于三份直链缓存、三份权重统计，谁也不知道对方刚把哪家拉黑）。
  late final _sources = SourceRouter(
    // 缓存命中的直链也验一次死活：QQ/网易云的直链常被源站提前作废，
    // 不验就会把 404 的地址交给播放器（起播失败 + 错误日志）。
    verifyCachedUrls: true,
    extraRules: widget.rules.rules,
    // 音乐只走 LX 脚本（用户 2026-11-12：取消内置兜底）。
    // 内置音乐直连（网易 wy.ikun / QQ qq-direct / 酷我 kuwo.music）不再登记：
    // 脚本没装、全挂、或某首歌脚本给不出时，不再退回内置接口，直接交给
    // 跨平台换源。听书那几条内置链路不受影响。
    includeMusicBuiltin: false,
    // 自建库排在写死链路之后、规则源之前；没配过就是一条永远可用的兜底？
    // 不是 —— 它的 fetch 在未配置时抛「未配置自建库」，权重自己会把它沉底。
    extraSpecs: [
      subsonicSourceSpec(),
      // 用户导入的 LX 音源脚本：按平台各挂一条，priority 把权重压在所有
      // 固定链路之上（见 SourceSpec.priority）。没有任何脚本时都不接 rid，
      // 等于不存在。
      ..._lxHub.specs,
      _mfHub.spec,
    ],
    // 盘上的值要在这里接上：路由器的默认值是「脚本优先」，用户关过就得按
    // 他关的来。之后每次改动由 _onState 同步。
  )..setScriptsFirst(_state.scriptsFirst);

  /// LX 脚本的运行容器。脚本表跟着 [AppState] 走（导入/删除/开关都在设置页），
  /// 这里只负责把它同步进去、并把三条 SourceSpec 交给调度器。
  late final _lxHub = LxSourceHub(
    scripts: _state.lxScripts,
    // 单条脚本前台最多等 10 秒；后台走 18 秒，给息屏冷握手 + 代理往返留余量。
    attemptTimeout: const Duration(seconds: 10),
    backgroundAttemptTimeout: const Duration(seconds: 18),
  );

  /// MF 听书插件的运行容器；插件表跟着 [AppState] 走。
  late final _mfHub = MfHub(plugins: _state.mfPlugins);
  late final _player = PlayerService(
    _state,
    sources: _sources,
    // 智能换源逐 (平台, 脚本, 档位) 调 hub.askScript；没有它就只能走老的
    // 整组链路调度（母带一失败就整组轮转，正是「卡在这首」的来源）。
    lxHub: _lxHub,
    // 音质降级 / 跨脚本换源 / 播放失败自动下一首：三类顶部轻提示。
    onToast: showToast,
  );
  late final _downloads = DownloadManager(state: _state, sources: _sources);
  final _localMusic = LocalMusicStore.shared;
  final _downloadedLibrary = DownloadedLibraryStore.shared;

  /// 桌面小组件：播放态变化经 [_pushHomeWidget] 同步，按钮点击回到播放器。
  late final _homeWidget = HomeWidgetBridge();

  /// 往网易云账号里收藏（专辑页那枚「收藏到网易云」）。cookie 从本机账号读。
  late final _neteaseActions = NeteaseAccountActions();

  /// 0: 首页, 1: 发现, 2: 书库, 3: 设置。
  ///
  /// 加「首页」时整条索引往后顺延了一位 —— 返回键策略、底栏选中态、
  /// [_CachedTree] 的覆盖抑制全都按这个编号走，改一处必须同步全部。
  int _tabIndex = 0;

  /// 已经打开过的 Tab。用 IndexedStack 保住它们的 State（首页的 feed、滚动位置等），
  /// 切走再回来不再重建/重新拉网络，避免“切回来一片骨架”和切换卡顿。
  final Set<int> _visitedTabs = <int>{0};

  /// 底栏是否收成紧凑态（一颗圆）。
  ///
  /// 只记**目标值**，形变过程由 MeiloDock 内部的 tween 跑（见
  /// lib/core/dock_compact.dart 头注释）。触发源只有一个：页面在纵向滚动
  /// 时往上推 → 收；往下回 → 展开（MeiloX `MainActivity.kt:473-507` 的
  /// `onPreScroll` 也是只看方向、不看位置，滚到哪儿都不影响判断）。
  ///
  /// 换 Tab 时强制复位：新页面通常停在顶部，带着一颗收起来的圆进去
  /// 看起来像没加载完。
  bool _dockCompact = false;

  /// 用户点左侧圆钮手动展开过底栏（问题 #16）。
  ///
  /// 展开那一刻列表通常还在惯性滑行；若下一帧滚动通知照常按位置判定，底栏会
  /// 立刻又缩回去（「点了没反应」）。置真之后惯性帧一律忽略，只有真实手指
  /// 往下拖出 [kDockMergeAfter] 或回到顶部才交还自动收起。
  bool _dockManuallyExpanded = false;

  /// 手动展开后，最近一次**真实手指**开始拖拽时的滚动位置。
  ///
  /// 只在 `ScrollStartNotification.dragDetails != null` 时记录；惯性帧不写，
  /// 用来判断「用户到底把列表往下拉了多少」。
  double? _dockExpandDragStartPixels;

  /// 底栏两态**形变本身**的进度（0 = 普通，1 = 紧凑）。
  ///
  /// 与 [_dockCompact] 分工：那个是目标值（决定图标、命中区、文字颜色），
  /// 这个是每帧的插值。分开之后胶囊可以拿同一个实例当 [ValueListenable]，
  /// 320ms 里只重建「下一首」那一小块，封面 / 两行字 / 玻璃一次都不动。
  late final AnimationController _dockMorph = AnimationController(
    vsync: this,
    duration: kDockCompactDuration,
    value: 0,
  );

  /// 子页只留迷你条时底栏的退场进度（0 = 顶栏在，1 = 只剩播放条）。
  late final AnimationController _navHide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 220),
    value: 0,
  );

  /// 目标变化时把 [_navHide] 平滑推到 0/1；只在目标真翻转时起跑。
  void _syncNavVisibility() {
    if (!mounted) return;
    if (Motion.reduced(context)) {
      _navHide.value = _inSubpage ? 1.0 : 0.0;
      return;
    }
    final hide = _inSubpage;
    // 同方向重复通知不重启动画。进场第一帧就返回时，即使值还是 0 也要取消进场。
    if (_navHide.isAnimating) {
      if ((_navHide.status == AnimationStatus.forward) == hide) return;
      _navHide.stop();
    }
    if (_navHide.value == (hide ? 1.0 : 0.0)) return;

    // 任意非播放覆盖层（搜索 / 歌单 / 专辑 / 歌手 / 全部书目等）进退场都走
    // 统一的整页时钟，底栏与它们同频，避免非搜索页退场时底栏提前 100ms 弹出。
    final layerSync = _layerStack.any((e) => e.layer != _Layer.nowPlaying);
    final duration = layerSync
        ? (hide ? kLayerEnterDuration : kLayerExitDuration)
        : const Duration(milliseconds: 220);
    _navHide.duration = duration;
    _navHide.reverseDuration = duration;
    if (hide) {
      _navHide.animateTo(
        1,
        curve: layerSync ? kLayerEnterCurve : Curves.easeOutCubic,
      );
    } else {
      _navHide.animateBack(0, curve: Curves.easeOutCubic);
    }
  }

  /// 底栏形变的唯一物理参数 —— 与库组件收窄药丸用的那条**完全一样**：
  /// `TabBarSearchableLayout._kSpring`（mass 1 / stiffness 350 / damping 30）。
  ///
  /// 以前这里用 320ms `easeOutCubic`：落点相同，但胶囊的左右边界（我们算）
  /// 和药丸宽度（库算）两条节奏，中间几十毫秒会对不齐，看起来像胶囊"追"着
  /// 药丸跑。改成同一条弹簧、并且继承当前速度（`_dockMorph.velocity`），
  /// 中途反向也接得上，视觉上才是一条动作。
  static const SpringDescription _kDockMorphSpring = SpringDescription(
    mass: 1,
    stiffness: 350,
    damping: 30,
  );

  /// 底栏簇的实测高度（px，含安全区）。
  ///
  /// 形变期间**不**回填给 [AppState]：那 320ms 里高度每帧都在变，而
  /// `markBottomClusterHeight` 只要变化超过 0.5dp 就 notifyListeners，
  /// 三个 Tab 页（首页一整列封面、发现页滑轨…）就会跟着重建一整轮。
  /// 实测形变前 7 帧 raster 61–77ms 全是这笔账（easeOutCubic 前段每帧
  /// 高度差 6dp+，后段小于 0.5dp 自然停 —— 帧耗用的分布正好对上）。
  /// 现在只在形变两端回填一次：中途留白沿用上一态的实测值，差 68dp 也
  /// 只是滚动末尾多/少一点呼吸缝，比每帧重建整页便宜得多。
  double _bottomClusterPx = 0;

  /// 底栏簇的**实时**实测高度（含安全区），每帧都写。
  ///
  /// 与 [_bottomClusterPx] 分工：那个是「内容页该预留多少」的答案，只按展开态
  /// 回填；这个是「底栏现在实际有多高」，专门驱动下载胶囊的 `bottom`。混用会
  /// 二选一地出问题：给内容页用实时值 → 一收折留白缩 50dp，短列表跳回顶部；
  /// 给胶囊用展开值 → 收折后胶囊悬在半空。
  double _liveBottomClusterPx = 0;

  String? _searchSeed; // 搜索页的预填关键词（点「名家」进来时是演播者名）
  MusicSearchKind? _searchKind; // 音乐搜索页的预选类型（点播放页歌手进来时是「歌手」）
  bool _searchBookSurface = false; // 搜索页落下来先看听书面（点发现页题材进来时）

  /// 全屏覆盖层历史栈（栈顶在最后一项）。
  ///
  /// 每条 [ _LayerEntry ] 自带 payload（歌单 / 歌手 / 专辑 / 音乐库请求 /
  /// 自建歌单 id），所以 Artist(A) → Artist(B) 再返回能精确回到 A；
  /// 旧版用单一字段 + LayerStack(enum) 去重，第二次打开直接把第一次的
  /// 数据覆盖掉，返回后只能看到 B 或空白。
  /// 底下的页面仍只是被盖住（Offstage，State 保留）：关掉播放页就回到
  /// 它下面那一层，搜索词、结果、滚动位置都还在。
  static const Set<_Layer> _singletonLayers = <_Layer>{
    _Layer.search,
    _Layer.allBooks,
    _Layer.nowPlaying,
  };

  final List<_LayerEntry> _layerStack = <_LayerEntry>[];
  int _nextLayerId = 0;

  /// 唯一口径：当前是否停在「非顶层 Tab」的子页。
  ///
  /// 播放页不算子页（它有自己的全屏壳）；正在退场（[_closingEntryIds]）的
  /// 浏览层也算「已经离开」，好让底栏在页面右滑出去时同步淡回来。
  /// 设置页二级板块不在 [_layerStack] 里，单独按 [_tabIndex]/[_settingsDeep] 判。
  bool get _inSubpage =>
      _layerStack.any(
        (e) => e.layer != _Layer.nowPlaying && !_closingEntryIds.contains(e.id),
      ) ||
      (_tabIndex == 3 && _settingsDeep);

  /// Search 层实时浮在最上面且未处于退场动画中：迷你条需让出底部 58dp。
  bool get _searchLayerOnTop => _topLayer == _Layer.search &&
      (_layerStack.isEmpty || !_closingEntryIds.contains(_layerStack.last.id));

  static const int _maxLayerDepth = 16;

  /// 播放页展开动画（0 → 1）。
  ///
  /// 播放页展开/收起的单一弹簧时钟（unbounded 允许末段约 0.4% 的自然微弹呼吸，
  /// 容器裁切与不透明度各自 clamp 在 [0, 1] 保证零越界）。
  late final AnimationController _playEnter = AnimationController.unbounded(
    vsync: this,
    value: 1,
  );

  /// 每次新开/关闭/抓手拖曳自增：旧动画回调若已被打断，不再误删新打开的播放页。
  int _playAnimGen = 0;

  /// 手指正抓着迷你条上拉或抓着播放页下拉。
  bool _draggingPlay = false;

  /// 手势松手后的回弹/收起弹簧仍在跑：这期间**继续走** `interactiveDrag`
  /// 几何（两阶段厚卡片）。
  ///
  /// 之前松手那一帧就把 `interactiveDrag` 关掉，容器立刻从「跟手路径」跳回
  /// 线性 `playerContainerRect` —— 同一帧两张矩形不同值，容器和封面瞬移几像素。
  /// 现在让跟手轨迹一直用到落位完成（两端矩形完全相等，换路径零像素差）。
  /// 只有「点迷你条 / 关闭点击」这种非手势开启才从第一帧就走展开轨迹。
  bool _playSettleInteractive = false;
  double _playDragLastDy = 0;
  bool _playDragStartedOpen = false;

  /// 次级覆盖层（搜索 / 全部书目 / 歌单 / 专辑 / 艺术家 / 音乐库二级）的进出场。
  /// 0 = 收起、1 = 展开。播放页有自己那条弹簧（[_playEnter]），不走这条。
  ///
  /// 这些层原来是 Offstage 硬切的：进去「啪」地出现、返回「啪」地消失。现在给
  /// 进场从右侧整页推入、退场反向滑出，和系统页面的推入感一致。
  late final AnimationController _layerEnter = AnimationController(
    vsync: this,
    duration: kLayerEnterDuration,
    value: 1,
  );

  /// 推入是 350ms 的 [kLayerEnterCurve]（Apple Music 那条：起步快、收尾贴着
  /// 不动），退出是独立的 320ms [Curves.easeOutCubic]。
  ///
  /// **绝不**把进场曲线倒放成退场：`Cubic(0.32, 0.72, 0, 1)` 倒着播就是一条
  /// easeIn —— 返回的头几帧页面几乎不动，读起来像点了没反应，然后「啪」地
  /// 滑走。方向不同，曲线也必须是两条。
  static const Duration kLayerEnterDuration = Duration(milliseconds: 350);
  static const Duration kLayerExitDuration = Duration(milliseconds: 320);
  static const Cubic kLayerEnterCurve = Cubic(0.32, 0.72, 0, 1);

  /// 推入 / 退出期间压在新页左侧的那道 18dp 柔和投影（Apple Music 的推页
  /// 会在两页之间留一条阴影，提示「这是压上来的一层」）。
  static const double kLayerPushShadowBlur = 18;

  /// MiniPlayerCapsule 的统一 bottom（0↔58dp），所有场景共用一条时钟：
  /// 搜索层进出场 / 左边缘 1:1 跟手 / 在搜索之上推入或返回详情页。
  double _miniPlayerSearchBottom() {
    final _LayerEntry? top = _topEntry;
    final double edgeP = _edgeSwipeProgress.value.clamp(0.0, 1.0);
    // 左边缘跟手返回搜索层：58dp 按手势进度实时回落，完全跟手。
    if (edgeP > 0 && _edgeSwipeEntryId == top?.id) {
      if (_topLayer == _Layer.search) return 58.0 * (1.0 - edgeP);
      if (_layerStack.length > 1 &&
          _layerStack[_layerStack.length - 2].layer == _Layer.search) {
        return 58.0 * edgeP;
      }
    }
    // 搜索层正在进出场：逐帧跟随全站统一的整页转场曲线，零 220ms 延迟。
    if (_topLayer == _Layer.search &&
        _animEntryId == top?.id &&
        !Motion.reduced(context)) {
      return 58.0 * _layerEnter.value;
    }
    // 从搜索页推入详情页（或返回搜索页）：栈顶正在进/退场，按它的进度插值。
    // topT 0→1 时 bottom 58→0；topT 1→0 时 bottom 0→58，全程零跳变。
    final int? topId = top?.id;
    if (topId != null &&
        _animEntryId == topId &&
        _layerEnter.value < 0.999 &&
        !Motion.reduced(context)) {
      final int topIdx = _layerStack.length - 1;
      if (topIdx > 0 && _layerStack[topIdx - 1].layer == _Layer.search) {
        return 58.0 * (1.0 - _layerEnter.value);
      }
    }
    return _searchLayerOnTop ? 58.0 : 0.0;
  }

  /// 正在进场/退场的那一层（用 entry id 精确标识）；只有它吃 transform，别的层保持原样。
  int? _animEntryId;

  /// 正在退场的覆盖层 id 集合：退场期间禁止内部触控与重复触发关闭；
  /// 若中途推入新层，会在推入前被干净移除，绝不残留在栈底形成僵尸层。
  final Set<int> _closingEntryIds = <int>{};

  /// 非播放覆盖层进出场动画代数：旧动画取消回调发现代数不匹配直接忽略。
  int _layerAnimGen = 0;

  /// 次级页左边缘跟手返回的实时进度（0..1）。
  ///
  /// 拖动期间由 [IosEdgeSwipeBack] 上报，Shell 据此把栈顶下面那一层（或
  /// `topIdx == 0` 时的主页 Tab）从 Offstage 放出来做视差；松手收尾后归零。
  final ValueNotifier<double> _edgeSwipeProgress = ValueNotifier<double>(0.0);

  /// 边缘返回手势当前作用的层（entry id）。与 [_edgeSwipeProgress] 成对设置：
  /// 进度 > 0 时非空，松手归零后清空。
  int? _edgeSwipeEntryId;

  /// 底栏显隐的合并时钟：同时监听播放页弹簧与上层边缘右滑手势，避免返回到
  /// 播放页的退场或拖拽期间底栏闪现。
  late final Listenable _bottomBarVisibilityAnim = Listenable.merge(
    <Listenable>[_playEnter, _edgeSwipeProgress],
  );

  /// 展开的起点：迷你条胶囊在**覆盖层坐标系**里的矩形。
  ///
  /// 打开播放页那一瞬间量一次：胶囊随后会被盖住（`showBottomBars` 在层栈非空时
  /// 为假），量晚了就只剩 null，于是整页变成硬切。
  Rect? _sheetFrom;

  /// 覆盖层 Stack 与迷你条胶囊的锚点，用来把全局坐标换算回 Stack 局部坐标。
  final GlobalKey _rootKey = GlobalKey();

  /// 底栏玻璃的采样源：整页（含页面平色底）那块 RepaintBoundary。
  /// 见 lib/core/skia_glass.dart —— Skia 上玻璃要靠它每帧抓背景才有折射。
  final GlobalKey _pageBgKey = GlobalKey();

  /// 播放页槽位的固定身份（P0-1）。
  ///
  /// 播放页要在「底栏之上」和「底栏之下的层栈里」两处之间移动，而这棵子树里
  /// 装着 [NowPlaying] / [PlayView] 的整份 State（选集、歌词滚动、页签…）。
  /// 用 GlobalKey 标记它，同一帧内的搬迁由框架直接 reparent，State 不重建；
  /// 换成位置 key 就是整棵重挂 —— 用户从播放页点进搜索再返回，播放页会像
  /// 刚打开一样。
  final GlobalKey _npSlotKey = GlobalKey(debugLabel: 'shell-now-playing');
  final GlobalKey _capsuleKey = GlobalKey();
  final GlobalKey _miniArtworkKey = GlobalKey();
  Rect? _sheetArtworkFrom;

  /// 正在跑「收起」的弹簧；这期间再点关闭不重复触发。
  bool _closingPlay = false;
  final GlobalKey<NowPlayingState> _musicPageKey = GlobalKey<NowPlayingState>();
  final GlobalKey<BookSearchSurfaceState> _bookSearchKey =
      GlobalKey<BookSearchSurfaceState>();

  /// 设置页二级板块的返回键同样归 Shell 收口：二级页不是 Navigator 路由，
  /// 不在 [_layerStack] 里，靠这把 key 把它退回板块目录。
  final GlobalKey<SettingsViewState> _settingsKey =
      GlobalKey<SettingsViewState>();

  /// 设置页是否停在二级板块。只有它变化时 Shell 才重建 —— canPop 要跟着变：
  /// 目录页允许返回直接退出，二级页必须先退回目录。
  bool _settingsDeep = false;

  /// 四个 Tab 各自的根 key。再点一次当前 Tab 时，要从这里往下找到该页
  /// 自己的纵向滚动视图把它滚回顶部 —— 这是 iOS 的常识（微信/网易云都这样），
  /// 而这里原先直接 return，点了像没点。
  final Map<int, GlobalKey> _tabRootKeys = <int, GlobalKey>{
    for (final int i in <int>[0, 1, 2, 3]) i: GlobalKey(),
  };

  /// B 站目录：音乐模式搜索页那张「B站」卡片用。第一次搜到才建，dispose 时关。
  BiliCatalog? _biliCatalog;

  /// 应用内更新服务：启动静默检查与设置页「检查更新 / 更新日志」共用一份缓存。
  final AppUpdateService _updateService = AppUpdateService();
  bool _postBootPromptsRan = false;

  /// 正在取集表的那本书。冷启动点历史书要现场拉整本集表（1-3 秒），
  /// 非空期间拒绝第二次点击 —— 以前这里毫无反馈，用户连点几下就是连发
  /// 几次整本集表请求。
  ///
  /// 它只是**闸门**，不等于「遮罩在不在」：遮罩由 [_openingHudShown] 决定，
  /// 要等 [_openingHudDelay] 之后才浮出来。
  String? _openingBookId;

  /// 闸门期间遮罩是否已经浮出来。
  ///
  /// 与 [_openingBookId] 分开的理由：闸门一挂上就要挡住连点，但"要不要给
  /// 用户看一层暗罩"是另一件事 —— 百毫秒级就回来的请求不该闪一帧全屏。
  bool _openingHudShown = false;

  /// 遮罩上要显示的书名。此刻书还没进库，只能从收藏快照 / 收听历史里借；
  /// 都借不到时留空串，遮罩退回不带书名的那句。
  String _openingTitle = '';

  Timer? _openingHudTimer;

  /// 遮罩延迟：短于它就不显示。
  ///
  /// 250ms 是「还没反应」与「已经卡了」的分界。命中收藏快照 / 历史回填的
  /// 请求大多在这个窗口内就结束 —— 一闪而过的暗罩比没有更让人不安。
  static const Duration _openingHudDelay = Duration(milliseconds: 250);

  bool _hasPlayedOnce = false; // 播放条一旦出现过就常驻（换集时 position 会归零，不能再用它判断）
  bool _savedOnBackground = false; // 一次退后台只强存一次（inactive→hidden→paused→detached）

  CoverPalette _pal = CoverPalette.fallback;
  int _palGen = 0;

  ThemeController get _effectiveThemeController =>
      widget.themeController ?? _fallbackThemeController;
  late final ThemeController _fallbackThemeController = ThemeController();

  /// 皮肤开关的兜底实例：单测里会裸 pump 某个页面（没有 SkinScope），
  /// 走 maybeOf + 一份内存副本，别让皮肤变成硬依赖。
  late final SkinController _fallbackSkin = SkinController();

  SkinController _skinOf(BuildContext context) =>
      SkinScope.maybeOf(context) ?? _fallbackSkin;

  ModeController? _modeControllerListened;

  /// 合并监听在 State 初始化时建一次；过去放在 build 里，每帧重绘都会 new 一个
  /// [Listenable.merge]，反复注册/注销监听器。下面这些组合都是固定控制器，安全提升。
  late final Listenable _tabUnderlayEntries = Listenable.merge(<Listenable>[
    _playEnter,
    _edgeSwipeProgress,
    _layerEnter,
  ]);
  late final Listenable _dockLiftEntries = Listenable.merge(<Listenable>[
    _layerEnter,
    _edgeSwipeProgress,
  ]);

  late final Listenable _downloadBadgeTaskEntries = Listenable.merge(<Listenable>[
    _downloads,
    _state.structuralChanges,
    _edgeSwipeProgress,
  ]);
  late final Listenable _layerParallaxEntries = Listenable.merge(<Listenable>[
    _layerEnter,
    _playEnter,
    _edgeSwipeProgress,
  ]);
  late final Listenable _dockMorphNavEntries = Listenable.merge(<Listenable>[
    _dockMorph,
    _navHide,
  ]);
  late final Listenable _downloadBadgePositionEntries =
      Listenable.merge(<Listenable>[
        _dockMorph,
        _navHide,
        _layerEnter,
        _edgeSwipeProgress,
      ]);

  /// 迷你播放条紧凑进度（与外层 Positioned 左右收窄完全同源 `c * (1 - h)`）：
  /// 进出子页或边缘右滑返回时「下一曲」按钮与胶囊宽度逐帧同步过渡，不再 0/1 跳切。
  final ValueNotifier<double> _miniCompact = ValueNotifier<double>(0.0);

  void _syncMiniCompact() {
    final double next =
        _dockMorph.value.clamp(0.0, 1.0) *
        (1.0 - _navHide.value.clamp(0.0, 1.0));
    if ((_miniCompact.value - next).abs() > 0.0005) {
      _miniCompact.value = next;
    }
  }

  /// 迷你播放条自己的形变只依赖 `_dockMorph`，在 initState 建一次即可。
  @override
  void initState() {
    super.initState();
    _state = widget.testState ?? AppState();
    // 退后台要强存断点（见 didChangeAppLifecycleState）。
    WidgetsBinding.instance.addObserver(this);
    // 外部「打开方式 / 分享到 GT Music」的文件回调：热启动由原生直接推 onFiles，
    // 冷启动暂存的文件等 load 完成后再 consumePending（见 _boot）。
    IncomingImportBridge.setHandler(_handleIncomingImportFiles);
    // 形变在进行时把大半径模糊收掉（订阅方见 lib/core/anim_scope.dart）。
    _playEnter.addListener(_syncSheetAnimating);
    // 形变起止各重建一次：中途首页要留着可见（见 build 里的 hideUnder），
    // 走到 1 才把它 offstage。这个 controller 每帧都回调，所以只在状态翻转时
    // setState，不能再挂一个无条件的 listener。
    _playEnter.addStatusListener(_onPlayEnterStatus);
    _dockMorph.addStatusListener(_onMorphStatus);
    _navHide.addStatusListener(_onNavHideStatus);
    _dockMorphNavEntries.addListener(_syncMiniCompact);
    // 封面主色与第二色相变化都要让主壳重建：底栏留白 / 各 Tab 的纸面是在 Shell
    // 里画的，只靠 MaterialApp.builder 重建会漏掉它们，看起来就是“换歌背景不变”。
    kCoverSeedChanges.addListener(_onCoverSeedChange);
    _boot();
  }

  /// 退到后台：把当前断点与聆听统计**立刻**强存一次。
  ///
  /// [AppState.savePlayback] 平时按 10 秒节流（每前进 10 秒才写一次盘）。
  /// 用户没点暂停就直接划掉 App（或系统回收后台进程）时，最后一次写盘之后
  /// 听到的那几秒到十几秒会全部丢掉。
  /// 注意：后台连续播放数十分钟后才收到 `detached` 时，`_savedOnBackground`
  /// 早在首次进入 `inactive` 时就是 `true`，因此 `detached` 必须无视节流标记
  /// 再强刷一次断点与聆听统计。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        if (!_savedOnBackground) {
          _savedOnBackground = true;
          unawaited(_player.flushListeningStats());
          if (_state.bookId.isNotEmpty) {
            unawaited(_state.savePlayback(force: true));
          }
        }
      case AppLifecycleState.detached:
        _savedOnBackground = true;
        unawaited(_player.flushListeningStats());
        if (_state.bookId.isNotEmpty) {
          unawaited(_state.savePlayback(force: true));
        }
      case AppLifecycleState.resumed:
        _savedOnBackground = false;
        _downloads.resetHttpClient();
        // 后台切歌时延后的封面取色与流体预热在回前台后立即补同步。
        final deferred = _deferredCoverBook;
        _deferredCoverBook = null;
        final wantCoverFor = _resumeId;
        if ((deferred != null || _palBook != wantCoverFor) &&
            wantCoverFor.isNotEmpty) {
          _applyBookColor(wantCoverFor);
        }
        // 后台因网络 / 装载失败停在错误态时安全自愈；_player 是本 State 自己
        // 持有的 late final，进入 resumed 时必然已装配完成，无 late 风险。
        unawaited(_player.onAppResumed());
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    // 屏幕旋转 / 窗口尺寸变化后统一由主壳同步沉浸态（横屏进沉浸、竖屏退沉浸）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPlayerOrientation();
    });
  }

  void _onCoverSeedChange() {
    final skin = _skinListened;
    if (!mounted || skin == null || skin.themeSource != ThemeSource.cover) {
      return;
    }
    setState(() {});
  }

  /// 皮肤变了（配色 / 字间距 / 玻璃 / 主题来源 / 封面取色档）都会走到这里，
  /// 但只有「封面取色这一档的种子该不该重取」才需要动手：
  /// 种子只在发起取色时定 variant（tonalSpot / fidelity），切档后旧种子仍带着
  /// 旧档的彩度，[MeiloSkin.surfacesOf] 里的乘子救不回来（它只压/放彩度上限）。
  void _onSkinChanged() {
    final skin = _skinListened;
    if (skin == null || !mounted) return;
    // 关掉「底栏滑动自动收起」后，底栏必须立刻摊开：形变进度可能停在 1
    // （用户是在收起状态下进的设置），而这一档下滚动不再驱动形变，没人会
    // 再把它放回去 —— 表现就是「底栏一直是一枚圆，还压在内容上」。
    if (!skin.dockAutoCollapse) _dockTo(false);
    final bool wantVivid =
        skin.themeSource == ThemeSource.cover &&
        skin.coverMood == CoverMood.vivid;
    // 先同步全局开关：_syncCoverSeedFromImage 读的就是它。
    MeiloSkin.vividCover = wantVivid;
    // 固定配色下种子不参与出图，别为了它白跑一次网络；这里也不改
    // _seedTriedVivid，回到「封面取色」时才能按当前档位正确判定要不要重取。
    if (skin.themeSource != ThemeSource.cover) return;
    if (wantVivid == _seedTriedVivid) return;
    if (_palUrl.isEmpty) {
      // 这本书没封面（或还没取过）：记下档位，下次 _applyBookColor 自然按新档取，
      // 不要为了一张不存在的封面去发请求。
      _seedTriedVivid = wantVivid;
      return;
    }
    _syncCoverSeedFromImage(_palUrl, ++_seedGen);
  }

  /// 形变落到两端时把实测高度回填一次（中途不回填，见 [_bottomClusterPx]）。
  void _onMorphStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed &&
        status != AnimationStatus.dismissed) {
      return;
    }
    // 只回填**展开态**：收折落到 completed 时量到的是 68dp 的紧凑高度，
    // 写回去会让三个内容页的底部留白跟着缩 50dp，内容不足一屏的短列表
    // 当场被弹回顶部（P2-1）。留白恒按展开态预留。
    if (_dockCompact) return;
    if (!_inSubpage && _bottomClusterPx > 0) {
      _state.markBottomClusterHeight(_bottomClusterPx);
    }
  }

  /// 退场落地时把实测高度回填一次（中途不广播，见 [_bottomClusterPx]）。
  void _onNavHideStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed &&
        status != AnimationStatus.dismissed) {
      return;
    }
    if (!_inSubpage && !_dockCompact && _bottomClusterPx > 0) {
      _state.markBottomClusterHeight(_bottomClusterPx);
    }
  }

  /// 把「播放页正在形变」广播出去。
  ///
  /// 只在真假翻转时写一次 —— 这个 controller 每帧都回调，无条件 setState 或
  /// 无条件赋值会让所有订阅方每帧重建一遍，正好是我们要省掉的那笔开销。
  void _syncSheetAnimating() {
    final busy = _playEnter.isAnimating || _draggingPlay;
    if (playerSheetAnimating.value != busy) playerSheetAnimating.value = busy;
  }

  /// 展开/收起落到两端时重建一次：build 里的 hideUnder 要跟着翻。
  void _onPlayEnterStatus(AnimationStatus status) {
    _syncSheetAnimating();
    _syncPlayerOrientation();
    if (status != AnimationStatus.completed &&
        status != AnimationStatus.dismissed) {
      return;
    }
    // 落点这一帧本身就要干最重的活（页面第一次整屏栅格 / 弹层销毁 + 底栏
    // 重挂），Offstage 翻转会再叠一次整页 relayout。推迟一帧，两笔账分开算。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 引擎要在「没有 context 的时刻」也能问一句「现在是不是听音乐」（队列里
    // 没有下一首时怎么兜底，见 player.dart 的 next）。这里把控制器实例交出去，
    // 而不是让播放器自己去读 ModeScope。
    final mode = ModeScope.maybeOf(context);
    _player.isMusic = () => mode?.isMusic ?? true;
    // 从音乐模式切走（例如恢复备份把模式改回听书）时，播放页自动旋转也必须收口。
    if (!identical(mode, _modeControllerListened)) {
      _modeControllerListened?.removeListener(_onModeChanged);
      _modeControllerListened = mode;
      mode?.addListener(_onModeChanged);
    }
    // 「低调 / 鲜艳」和「主题来源」都是 SkinController 的字段，改它们不一定伴随
    // 换书 —— 但种子是按发起时的档位取的，不重取就会一直沿用旧档的颜色，
    // 表现是「切了风格要等下一首歌才变」。所以在这里挂一条监听。
    final skin = _skinOf(context);
    if (!identical(skin, _skinListened)) {
      _skinListened?.removeListener(_onSkinChanged);
      _skinListened = skin;
      skin.addListener(_onSkinChanged);
    }
  }

  void _onModeChanged() {
    _syncPlayerOrientation();
  }

  /// 外部应用分享 / 打开方式送进来的音源文件。
  ///
  /// 只做并表与提示：不碰文件选择器，也不碰播放队列。所有异常都吞掉，
  /// 外部文件永远不能把 App 弄崩。
  void _handleIncomingImportFiles(List<LxScannedFile> files) {
    if (!mounted || files.isEmpty) return;
    try {
      final result = LxScriptImport.run(
        files: files,
        existing: _state.lxScripts,
      );
      if (result.changed > 0) {
        _state.markLxScripts(result.scripts);
      }
      final added = result.added.length;
      final updated = result.updated.length;
      final skipped = result.skipped.length;
      if (result.changed > 0) {
        final parts = <String>[
          if (added > 0) '新增 $added 条',
          if (updated > 0) '更新 $updated 条',
        ];
        final suffix = skipped > 0 ? '（跳过 $skipped 条）' : '';
        showToast('已导入：${parts.join('、')}$suffix');
      } else if (skipped > 0) {
        showToast('未导入：${result.skipped.first.reason}');
      }
    } on Object {
      // 分享进来的文件是外部输入，解析失败只提示，不让 App 崩。
      if (mounted) showToast('外部音源文件导入失败');
    }
  }

  Future<void> _boot() async {
    // 彼此无依赖的初始加载并发进行；播放器初始化仍留在后面按序执行。
    await Future.wait<void>(<Future<void>>[
      _state.load(),
      // 预热账号落盘的 raw-keyed 缓存：启动后首次读登录态零 Keystore IPC。
      // 登录态是可选增强，失败不该拦住整个启动。
      () async {
        try {
          await const AccountStore().load();
        } catch (_) {}
      }(),
      _localMusic.load(),
    ]);
    if (!mounted) return;
    await _state.loadSettings(); // 设置页开关 + 上次播放进度
    if (!mounted) return;
    // 配色、音源脚本和开关只随结构变化同步，播放进度不需要重复复制脚本表。
    _state.structuralChanges.addListener(_onState);
    // 监听只在下一次 notify 时才触发；冷启动必须先同步一次，否则脚本表 /
    // 脚本优先 / 主题开关在 init 甚至用户点 Play 之前都还是旧值（空表）。
    _onState();
    // 冷启动时原生把分享文件攒在队列里；必须在 load/loadSettings 都完成、
    // lxScripts 已经从盘上恢复之后再取，绝不能让空表覆盖已保存的脚本。
    try {
      final pending = await IncomingImportBridge.consumePending();
      _handleIncomingImportFiles(pending);
    } on Object {
      // 桥接失败只影响这一次外部导入，不能拦住启动。
    }
    if (!mounted) return;
    // 预热已启用脚本的沙箱：冷启动第一次换源不必等 sandbox 冷初始化超时。
    if (_state.lxScripts.any((s) => s.enabled)) {
      unawaited(_lxHub.warmUpEnabled());
    }
    await _player.init();
    if (!mounted) return;
    await _player.restoreMode();
    if (!mounted) return;
    _homeWidget.bindActions((action) {
      if (!mounted) return;
      switch (action) {
        case HomeWidgetAction.prev:
          unawaited(_player.prev());
        case HomeWidgetAction.toggle:
          // 冷启动时历史断点还没进播放器：_toggleFromCapsule 会先恢复再切，
          // 直接 toggle() 只会按空播放器，用户点小组件没反应。
          _toggleFromCapsule();
        case HomeWidgetAction.next:
          unawaited(_player.next());
      }
    });
    // 预热 DNS：首条请求 2.9s、次条 1.2s，差的 1.7s 全在域名解析与握手上。
    // 放在应用启动（而不是 PlayerService）里，服务层就不会在测试中发真实 DNS。
    _player.sources.warmup();
    unawaited(_warmUpResumeEpisode());
    // 冷启动时 App 不带目录、断点书还没进内存库，_state.bookId 是空的；
    // 只按它取色 → 封面取色主题永远回落到默认色，直到用户点进播放页。
    // 用 _resumeId（本会话当前书 → 否则历史里最近那本）当取色目标，
    // 重启后全局主题立刻就是上一张封面的颜色。
    final coverFor = _resumeId;
    if (coverFor.isNotEmpty) _applyBookColor(coverFor);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_runPostBootPrompts());
    });
  }

  /// 启动后的两段交互提示：先确保首次免责声明已确认，再按偏好静默检查更新。
  Future<void> _runPostBootPrompts() async {
    if (_postBootPromptsRan || !mounted) return;
    _postBootPromptsRan = true;

    if (!_state.disclaimerAccepted) {
      final accepted = await showDisclaimerSheet(
        context,
        requireAcceptance: true,
      );
      if (!mounted) return;
      if (accepted != true) {
        await SystemNavigator.pop();
        return;
      }
      await _state.acceptDisclaimer();
      if (!mounted) return;
    }

    if (!_state.autoCheckUpdate) return;
    await _checkAutoUpdate();
  }

  /// 静默检查 GitHub 最新正式版：失败不弹错打扰用户；发现未被跳过的更新时自动提醒。
  Future<void> _checkAutoUpdate() async {
    AppUpdateCheck check;
    try {
      check = await _updateService.checkForUpdate();
    } on Object {
      return;
    }
    if (!mounted) return;
    _state.setLatestUpdateCheck(check);
    final latest = check.latest;
    if (!check.hasUpdate || latest == null) return;
    if (!_state.shouldAutoRemindUpdate(latest.tag)) return;
    await showAppUpdateSheet(
      context,
      service: _updateService,
      initialCheck: check,
      autoPrompt: true,
      onSkipVersion: (tag) {
        unawaited(_state.ignoreUpdateTag(tag));
        showToast('已跳过版本 ${latest.version.label}');
      },
    );
  }

  /// 启动时先把「上次在听的那一集」的直链换好，点播放就是零等待。
  /// 只预取一条，不预读音频本体。
  Future<void> _warmUpResumeEpisode() async {
    await _player.sources.whenReady;
    if (!mounted) return;
    final ep = _state.episode(_state.bookId, _state.epIndex);
    if (ep != null) _player.sources.prefetch(ep.rid);
  }

  /// 把当前播放态同步到桌面小组件。状态值相同会被 bridge 去重，所以这里可以
  /// 跟着每次结构性 AppState 通知调用，不会造成无谓 MethodChannel 流量。
  int _widgetPushGen = 0;

  Future<void> _pushHomeWidget() async {
    final gen = ++_widgetPushGen;
    final book = _state.book(_state.bookId);
    final ep = _state.episode(_state.bookId, _state.epIndex);
    final cover = book?.cover ?? '';
    final coverPath = cover.isEmpty
        ? ''
        : (await CoverCache.cachedPathFor(cover) ?? '');
    // 封面可能要下好几秒：期间用户已经切歌/暂停，旧结果不能再盖上去。
    if (!mounted || gen != _widgetPushGen) return;
    final Color accentColor = _pal.accent;
    await _homeWidget.push(
      HomeWidgetState(
        title: ep?.name ?? book?.title ?? '',
        artist: book?.artist ?? '',
        playing: _state.playing,
        accentColor: homeWidgetAccent(accentColor),
        coverPath: coverPath,
        hasTrack: _state.bookId.isNotEmpty || _state.hasActiveTrack,
      ),
    );
  }

  /// 本地曲目收编、排队列并起播：rid 带 local: 前缀，PlayerService 会直接
  /// 从 LocalMusicStore 注册表取 URI，不走在线解析。
  Future<void> _playLocalTracks(List<LocalTrack> tracks, int startIndex) async {
    if (tracks.isEmpty) return;
    final books = <BookAudio>[for (final t in tracks) t.toBookAudio()];
    var at = startIndex;
    if (at < 0 || at >= books.length) at = 0;
    _state.adoptMany(books);
    _state.queue.setList(<QueueItem>[
      for (final b in books) QueueItem(b.id, 1),
    ], startAt: at);
    await _player.playQueueItem(
      _state.queue.current ?? QueueItem(books[at].id, 1),
    );
  }

  /// 已下载条目按离线直链起播：整份列表逐个装载缓存文件后入队，从
  /// [startIndex] 起播（缓存缺失项跳过并正确映射起播下标）。
  ///
  /// 若起始条目属于多回目听书 / 多 P B站（同 bookId 多集），优先走原书：
  /// `_state.book(bookId)` 存在时对整本书调 enqueueEpisodes，再播到该集，
  /// 保留封面、收藏和断点。
  Future<void> _playDownloadedTracks(
    List<DownloadedEntry> entries,
    int startIndex,
  ) async {
    if (entries.isEmpty) return;
    var at = startIndex;
    if (at < 0 || at >= entries.length) at = 0;

    // 多集书优先走原书：保留封面 / 收藏 / 断点。
    final chosen = entries[at];
    final original = _state.book(chosen.bookId);
    // `episodes` 为空时不要进这一支：`clamp(1, 0)` 会抛
    // 「Invalid argument(s): Invalid value range」，点一下已下载就整页红屏。
    if (original != null &&
        (original.total > 1 || original.episodes.length > 1) &&
        original.episodes.isNotEmpty) {
      enqueueEpisodes(_state, original);
      final ep = (chosen.epIndex > 0 ? chosen.epIndex : 1).clamp(
        1,
        original.episodes.length,
      );
      // 不要先 setBook：那会让 _playQueueItem 看到 same == true 只重头播旧轨。
      // 直接调用 playQueueItem，由它内部 applyQueueItem 切书并真正装载新集。
      await _player.playQueueItem(QueueItem(original.id, ep));
      return;
    }

    // 逐条 ready，缺失的直接跳过；映射「原下标 → 队列下标」让起播不跑偏。
    final tracks = <LocalTrack>[];
    var mappedStart = 0;
    var chosenReady = false;
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      final path = await AudioCache.ready(e.bookId, e.rid);
      if (path == null) continue;
      // toBookAudio().episodes.single.rid == local:${e.bookId}|${e.rid}：
      // 必须按这个完整 rid 注册，PlayerService 才能从 LocalMusicStore 取到 URI。
      // 少写 `local:` 前缀时注册表里是裸 `book|rid`，播放器按 local: 查必然落空
      // —— 表现就是「离线下载的单一首歌点了不响」。
      LocalMusicStore.debugRegisterUri(
        LocalTrack.localRidFor('${e.bookId}|${e.rid}'),
        path,
      );
      if (i == at) {
        mappedStart = tracks.length;
        chosenReady = true;
      }
      tracks.add(
        LocalTrack(
          id: '${e.bookId}|${e.rid}',
          uri: path,
          title: e.title,
          artist: e.artist,
          album: e.album,
          durationSec: e.durationSec,
          sizeBytes: e.sizeBytes,
        ),
      );
    }
    if (tracks.isEmpty) {
      // 一条都取不到：索引还在、文件已经被清掉了。
      showToast('离线音频文件不可用，请重新下载');
      return;
    }
    if (!chosenReady) {
      // 点的那一条缓存没了，但列表里别条还在。静默从别条起播 = 「点了这首，
      // 放的是另一首」，比不播更糟；说清楚让用户重下。
      showToast('该曲目缓存已清理，请重新下载');
      return;
    }
    await _playLocalTracks(tracks, mappedStart);
  }

  Future<void> _importLocalFiles() async {
    final result = await FilePicker.pickFiles(type: FileType.audio);
    final picked = <LocalTrack>[];
    for (final f in result) {
      if (f.path == null || f.path!.isEmpty) continue;
      final file = File(f.path!);
      int size = 0;
      try {
        size = await file.length();
      } catch (_) {}
      picked.add(
        LocalTrack(
          id: PlatformLocalMusicBackend.stableIdFor(f.path!),
          uri: f.path!,
          title: f.name,
          sizeBytes: size,
          dateAddedMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    if (picked.isNotEmpty) await _localMusic.importFiles(picked);
  }

  void _onState() {
    unawaited(_pushHomeWidget());
    // 取色目标与 _boot 同一条口径（_resumeId，冷启动回落到历史最近那本）：
    // 否则 _palBook 记的是历史书 id、而这里拿 _state.bookId（可能为空）去比，
    // 每次 notify 都会重新 apply 一次空 id，把封面种子打回默认色 —— 表现就是
    // 「刚进 app 主题是默认色，点一下播放页才变回封面色」。
    final wantCoverFor = _resumeId;
    if (_palBook != wantCoverFor) {
      if (!appInForeground.value) {
        // 退后台自动切歌时不做封面取色与 4 万顶点流体 GPU 预热，避免息屏白烧电；
        // 回前台时由 didChangeAppLifecycleState(resumed) 立即补齐。
        _deferredCoverBook = wantCoverFor;
      } else {
        _applyBookColor(wantCoverFor);
      }
    }
    // 脚本表变了（导入/删除/开关）就交给容器：它自己比原文，没变就什么都不做。
    _lxHub.setScripts(_state.lxScripts);
    _mfHub.setPlugins(_state.mfPlugins);
    // 脚本优先/兜底：设置页那个开关，改完下一次换源就按新顺序试。
    _sources.setScriptsFirst(_state.scriptsFirst);
    // 设置页开关同步到全局：玻璃质感 / 环境光晕呼吸。
    kGlassHiTrans = _state.hiTransGlass;
    kAmbientBreath = _state.ambientBreath;
    // 液态玻璃的两个连续参数同一条口径：材质层同步读它们。
    final skin = _skinListened;
    if (skin != null) {
      kGlassRefraction = skin.glassRefraction;
      kGlassTransparency = skin.glassTransparency;
    }
  }

  String _palBook = '';
  String? _deferredCoverBook;

  /// 当前封面「主色」的异步代数：换封面后旧结果直接丢弃。
  int _seedGen = 0;

  /// 官方取色已经成功写入种子的封面 URL。CoverSampler 的兜底色不再覆盖它。
  String _coverSeedUrl = '';

  /// 当前这一轮取色对应的封面 URL（空 = 这本书没有封面 / 还没取）。
  /// 「低调 / 鲜艳」切档时凭它重取种子，不必等下一次换书。
  String _palUrl = '';

  /// 最近一次**发起**取色时用的档位（false = 低调 tonalSpot / true = 鲜艳 fidelity）。
  /// 与 [MeiloSkin.vividCover] 比对：档位变了就按新档重取一次种子。
  bool _seedTriedVivid = false;

  /// 订阅皮肤控制器的那个实例（didChangeDependencies 挂上，dispose 摘下）。
  SkinController? _skinListened;

  /// 全局「封面取色」主题的种子 —— 用 Flutter 官方的 [ColorScheme.fromImageProvider]
  /// 从封面图取。
  ///
  /// 它内部就是 material_color_utilities 的 Celebi 量化 → Score 打分 → HCT 生成，
  /// 比手搓 dominant（palette_generator 已停更）稳定：会剔掉近白/近灰、按可用性
  /// 挑出真正适合当 UI 主色的那个，而不是「出现像素最多的 RGB」。
  ///
  /// [gen] 由 [_applyBookColor] 在换书那一刻分配：代数必须在那里就推进，不能等
  /// 函数内部才自增 —— 切到没有封面的书会直接跳过本函数，上一本迟到的结果就会
  /// 以「代数没变」的身份通过校验，盖到新书上。
  Future<void> _syncCoverSeedFromImage(
    String url,
    int gen, {
    CoverPalette? samplerPalette,
  }) async {
    if (url.isEmpty) return;
    // 档位在发起时就定死：await 期间用户又切了档，这一发也按旧档收尾，
    // 新档由 [_onSkinChanged] 另起一轮（那一轮推进代数，把这一发作废）。
    final bool vivid = MeiloSkin.vividCover;
    _seedTriedVivid = vivid;
    // 封面取色与全局种子原本会各自解码同一张图：CoverSampler 已经拿到色板时，
    // 直接复用它的 accent 作为种子（真实色板就是量化后的结果），不再让
    // ColorScheme.fromImageProvider 重复解码、量化整张封面。
    if (samplerPalette != null) {
      if (!mounted || gen != _seedGen) return;
      _coverSeedUrl = url;
      kCoverSeed.value = samplerPalette.accent;
      return;
    }
    try {
      // 优先复用 CoverCache 已落盘的本地封面文件，避免二次走网络且响应更快。
      final String? cachedPath =
          CoverCache.peekCachedPath(url) ??
          await CoverCache.pathFor(url, budget: const Duration(seconds: 3));
      if (!mounted || gen != _seedGen) return;
      final ImageProvider provider = cachedPath != null
          ? FileImage(File(cachedPath)) as ImageProvider
          : CachedNetworkImageProvider(url, headers: imageHeadersFor(url));
      final scheme = await ColorScheme.fromImageProvider(
        provider: provider,
        // 只用它挑出的主色当「种子」：MeiloSkin.surfacesOf 会按种子的色相/彩度
        // 重新派生浅/深两套面，所以固定按浅色档取一个饱和的 primary 即可
        // （深色档会把种子压灰）。fidelity = 尽量贴近封面原色，不做粉彩化。
        brightness: Brightness.light,
        // 低调档用 tonalSpot（Material 默认的柔和低彩度）；鲜艳档用 fidelity
        // （尽量保留封面原色的高彩度）。两者色相一致，差别主要在彩度，正合
        // 「低调 / 鲜艳」这一档。
        dynamicSchemeVariant: vivid
            ? DynamicSchemeVariant.fidelity
            : DynamicSchemeVariant.tonalSpot,
      ).timeout(const Duration(seconds: 7));
      if (!mounted || gen != _seedGen) return;
      _coverSeedUrl = url;
      // 第二色相不在这里给：Material 的 tertiary 是把主色相硬旋 60°，跟封面里
      // 到底有没有第二种颜色无关（灰阶封面也会被塞进一个假色相）。真实第二色相
      // 由 CoverSampler 从封面的实际色族里取（见下面 _applyBookColor 的回调）。
      kCoverSeed.value = scheme.primary;
    } catch (_) {
      // 取色失败就维持当前兜底种子，不影响页面。
    }
  }

  /// 取当前曲目封面 URL：内存库里查不到时回退到历史条目，避免冷启动续播
  /// 时背景与取色拿空串退成纯灰/兜底色。
  String _coverUrlFor(String bid) {
    final direct = _state.book(bid)?.cover ?? '';
    if (direct.isNotEmpty) return direct;
    for (final h in _state.history) {
      if (h.id == bid && h.cover.isNotEmpty) return h.cover;
    }
    return '';
  }

  void _applyBookColor(String bid) {
    if (!appInForeground.value) {
      _deferredCoverBook = bid;
      return;
    }
    _deferredCoverBook = null;
    _palBook = bid;
    // 换书先把两条取色链的代数一起推进：在途的旧结果一律作废。
    // 以前只在「这本有封面」的分支里自增，于是切到无封面的书时，上一张封面
    // 迟到的结果仍能通过 gen 校验，把 _pal / seed2 / kCoverSeed 改成上一本的颜色。
    final int gen = ++_palGen;
    final int seedGen = ++_seedGen;

    final url = _coverUrlFor(bid);

    final cached = _state.book(bid)?.palette;
    // 同步窥视一眼会话内已算过的色板：命中就不必先摆兜底色再等异步结果。
    final memo = CoverSampler.peekMemo(url);
    final preset = cached ?? memo;
    if (preset != null) {
      if (_pal != preset) setState(() => _pal = preset);
      // 先写第二色相再写主色：命中缓存时直接双色到位，不先闪回单色或旧色。
      setCoverSeeds(
        preset.accent,
        secondary: preset.accent2 ?? preset.accent3,
      );
    } else if (url.isEmpty) {
      // 真没有封面：兜底朱红是唯一诚实的答案，同时清掉上一曲的第二色相。
      final fallback = CoverPalette.fallback;
      if (_pal != fallback) setState(() => _pal = fallback);
      setCoverSeeds(_pal.accent, secondary: null);
    } else {
      // 有封面、但颜色还没算出来：**保持上一曲的 _pal 与 seed2**，不要先闪成
      // 单色或兜底朱红。收藏键 / 背景读同一份种子，颜色只会平滑晚到，不会先错一帧。
      setCoverSeeds(_pal.accent, updateSecondary: false);
    }

    _palUrl = url;
    if (url.isEmpty) return;
    // 提前把当前封面的流体色浆、GPU 纹理与网格预热进缓存：点开播放页第 0 帧
    // 即可直接画彩色流体底，避免展开途中在主线程解码建网掉帧或闪灰。
    //
    // 只有选了「封面动态流体」才预热：另外三档（封面渐变 / 深色纯色 / 深色
    // 渐变）根本不建 4 万顶点网格，替它们预热只是白烧 CPU 与显存。
    final bgMode = _skinListened?.playerBackground ?? PlayerBackground.cover;
    if (bgMode == PlayerBackground.cover) {
      unawaited(MeshFlowBackdrop.prewarm(url));
    }
    // 全局主题种子与调色板共用同一次 CoverSampler 解码/量化结果：
    // 同步命中色板就喂给种子，避免 ColorScheme.fromImageProvider 再解一遍大图；
    // 未命中时才走它自己的封面缓存链路。种子 gen/URL/mounted 校验保持不变。
    // 先让 CoverSampler 解码/量化同一张封面：已缓存则同步拿到色板，首次则
    // 等它这一次解码完成，再把结果同时用于调色板和全局种子，避免
    // ColorScheme.fromImageProvider 对同一 URL 再解一遍整图。
    final presetPalette = CoverSampler.peekMemo(url);
    if (presetPalette != null) {
      _syncCoverSeedFromImage(url, seedGen, samplerPalette: presetPalette);
    }
    // memo 已在上面同步命中：CoverSampler 内部也有记忆，不必再排一次同一张图。
    if (memo == null) {
      CoverSampler.fromUrl(url).then((p) {
        if (p != null &&
            presetPalette == null &&
            seedGen == _seedGen &&
            mounted) {
          _syncCoverSeedFromImage(url, seedGen, samplerPalette: p);
        }
        if (p == null || gen != _palGen || !mounted) return;
        if (_pal != p) setState(() => _pal = p);
        // 先更新响应式第二色相（真实第二族色；没有则 null），再按需补主种子，
        // 保证双色渐变立刻通知重建，不会落后一首歌。
        setCoverSeeds(
          _coverSeedUrl == url ? kCoverSeed.value ?? p.accent : p.accent,
          secondary: p.accent2 ?? p.accent3,
        );
      });
    }
  }

  /// 冷启动后库里没有这本书时，按历史里存下的「哪一家 + 源站 id」现场取回集表。
  ///
  /// [HomeFeed.adopt] 只认得本次会话首页/搜索抓回来的书（它在内存缓存里查
  /// RemoteBook），所以点「历史」里的书必然查不到 —— 那正是点进去一片黑的原因。
  Future<BookAudio?> _adoptFromHistory(String bookId) async {
    HistoryEntry? entry;
    for (final h in _state.history) {
      if (h.id == bookId) {
        entry = h;
        break;
      }
    }
    if (entry == null) return null;
    // 认本地 id 前缀优先：落盘的 sourceId 可能是旧版本写错的（网易云那批
    // 歌曾被记成回声），而 id 是当场由源站 id 拼出来的，不会错。
    return _adoptFromRemoteBook(
      RemoteBook(
        id: entry.remoteId,
        title: entry.title,
        artist: entry.artist,
        author: '',
        cover: entry.cover,
        desc: '',
        categoryId: '',
        sourceId: RemoteBook.sourceOfLocalId(entry.id) ?? entry.sourceId,
        episodeCount: entry.total,
        rid: entry.playRid,
      ),
    );
  }

  /// 收藏快照兜底：收藏自己带着源站 id、书名、封面、回数与播放标识。
  ///
  /// 这条路是「收藏过一天以上、首页又换了推荐位」时唯一还站得住的一条 ——
  /// 历史只留一天（[AppState.historyTtl]），收藏却是长期的，不能拿短命数据
  /// 当收藏的存档（见 `fav_store.dart`）。
  Future<BookAudio?> _adoptFromFavMeta(String bookId) async {
    final meta = _state.favMetaOf(bookId);
    if (meta == null) return null;
    return _adoptFromRemoteBook(meta.toRemoteBook());
  }

  /// 按「哪一家 + 源站 id」现取整本集表。历史行与收藏快照共用这一支。
  Future<BookAudio?> _adoptFromRemoteBook(RemoteBook rb) async {
    // 歌：QQ / 酷狗那几条 rid 拼不回来，回搜一次把播放标识补上。
    final rescued = await _rescueMusicBook(rb);
    if (rescued != null) return rescued;
    // 历史收藏里的七八听书旧书：源站已下线，明确报错而不是拿旧 rid 去撞
    // 别家接口。RemoteBook.t78 常量与 'x' 前缀解析保留只为只读兼容。
    if (rb.sourceId == RemoteBook.t78) {
      throw const RemoteCatalogException('该听书源已下线，请改用其他听书源');
    }
    // 只按这本书的来源惰性建一个目录 + 一个 HttpClient：历史/收藏里大量
    // netease/qq/kugou 等歌曲根本不走网络目录，没必要为它们各建 4 个 client。
    KuwoCatalog? kuwo;
    RemoteCatalog? echo;
    QtfmCatalog? qtfm;
    BiliCatalog? bili;
    // 自建库要按设置里那份配置现拼签名地址，所以单独一支，晚建晚关。
    SubsonicClient? sub;
    try {
      if (rb.sourceId == RemoteBook.subsonic) {
        final cfg = await const SubsonicStore().load();
        // 配置被清掉之后再点历史：这不是「取表失败」，是这本书的来源没了。
        if (cfg == null) return null;
        sub = SubsonicClient(cfg);
        return await sub.album(rb.id);
      }
      return switch (rb.sourceId) {
        RemoteBook.kuwo => await (kuwo ??= KuwoCatalog(HttpClient())).loadBook(rb),
        RemoteBook.kuwoTs => await (kuwo ??= KuwoCatalog(HttpClient())).loadTingshuBook(rb),
        RemoteBook.qtfm => await (qtfm ??= QtfmCatalog(HttpClient())).loadBook(rb),
        RemoteBook.bili => await (bili ??= BiliCatalog(HttpClient())).loadBook(rb),
        RemoteBook.mf => await _mfHub.loadBook(rb),
        // 歌曲的单集表是本地拼的（一首歌一条音轨），不打网络；直链等到真
        // 开播那一刻才去换。
        // 酷我音乐（localId 前缀 u）也走这条：它的 rid 就是数字歌曲 id，
        // 不给这个分支会一路掉进下面的回声取表，历史里点旧歌直接打不开。
        RemoteBook.netease ||
        RemoteBook.qq ||
        RemoteBook.kugou ||
        RemoteBook.kuwoMusic ||
        RemoteBook.migu => musicBookOfRemote(rb),
        _ => await (echo ??= RemoteCatalog(HttpClient())).loadBook(rb),
      };
    } catch (e) {
      debugPrint('重新取表失败（${rb.sourceId}:${rb.id}）：$e');
      return null;
    } finally {
      kuwo?.dispose();
      echo?.dispose();
      qtfm?.dispose();
      bili?.dispose();
      sub?.dispose();
    }
  }

  /// 历史里的歌可能没留下播放标识（rid）：QQ 的 rid 是打包过的 base64、酷狗
  /// 的是 hash，都不可能从源站 id 反推。这里按「歌名 + 歌手」回搜一次，命中
  /// 同一首就把它的 rid 借过来；找不回来返回 null，让调用方照旧如实报错。
  Future<BookAudio?> _rescueMusicBook(RemoteBook rb) async {
    final platform = MusicPlatform.tryOf(rb.sourceId);
    if (platform == null) return null;
    // 归一化之后就有 rid 的（网易云 / 酷我音乐）不必多打一次网络。
    if (musicBookOfRemote(rb).episodes.first.rid.isNotEmpty) return null;
    final title = rb.title.trim();
    final keyword = <String>[
      title,
      rb.artist.trim(),
    ].where((s) => s.isNotEmpty).join(' ');
    if (keyword.isEmpty) return null;
    final search = MusicSongSearch();
    try {
      final hits = await search.search(platform, keyword, limit: 5);
      MusicSong? pick;
      for (final s in hits) {
        // 只认歌名对得上的那条：历史里存的就是这首歌，宁可不救也不能换错歌。
        if (s.name.trim().toLowerCase() != title.toLowerCase()) continue;
        final artist = rb.artist.trim();
        final sameArtist =
            artist.isEmpty ||
            s.artist.contains(artist) ||
            artist.contains(s.artist);
        if (sameArtist) {
          pick = s;
          break;
        }
      }
      if (pick == null || pick.playRid.isEmpty) return null;
      return musicBookOfRemote(
        RemoteBook(
          id: rb.id,
          title: rb.title,
          artist: rb.artist,
          author: rb.author,
          cover: rb.cover.isNotEmpty ? rb.cover : pick.cover,
          desc: rb.desc,
          categoryId: rb.categoryId,
          sourceId: rb.sourceId,
          episodeCount: 1,
          trackTitle: rb.trackTitle,
          trackSeconds: pick.seconds > 0 ? pick.seconds : rb.trackSeconds,
          rid: pick.playRid,
        ),
      );
    } catch (_) {
      return null;
    } finally {
      search.dispose();
    }
  }

  /// 保证这本书已进内存库；取不回来就返回 false（绝不放行到空播放页）。
  Future<bool> _ensureAdopted(String bookId) async {
    if (_state.book(bookId) != null) return true;
    // 本机曲目的 id 带 `local:` 前缀（已下载单曲 / 导入的本地文件）：
    // 它根本不在任何音源里，走下面那条「按源站 id 重新取」的路必然失败 ——
    // 冷启动点 MiniPlayer / 最近播放 / 历史 / 音乐回忆里的本地曲目就会得到
    // 一个空播放页。这里直接从 LocalMusicStore 还原成单集 BookAudio。
    final local = await _adoptLocalTrack(bookId);
    if (local != null) {
      _state.adoptRemote(local);
      return true;
    }
    // 顺序即优先级：本次会话真抓到过的书最准 → 收藏自己的快照（长期有效）
    // → 收听历史（只留一天，放最后）。
    final adopted =
        await HomeFeed.adopt(bookId) ??
        await _adoptFromFavMeta(bookId) ??
        await _adoptFromHistory(bookId);
    if (adopted != null) {
      _state.adoptRemote(adopted);
      return true;
    }
    // 最后一道兜底（问题 #15）：书 id 本身带源前缀（w/n/g/u/m/k/t/q/v/x/s/e），
    // 即使本次会话缓存、收藏快照与历史都落空，也能反推出「哪一家 + 源站 id」，
    // 现场取一次集表。成功之后 [AppState.adoptRemote] 会顺手回填 favMetas，
    // 下次冷启动就有快照可用了。
    final remoteSource = RemoteBook.sourceOfLocalId(bookId);
    if (remoteSource != null && bookId.length > 1) {
      final remote = await _adoptFromRemoteBook(
        RemoteBook(
          id: bookId.substring(1),
          title: '',
          artist: '',
          author: '',
          cover: '',
          desc: '',
          categoryId: '',
          sourceId: remoteSource,
        ),
      );
      if (remote != null) {
        _state.adoptRemote(remote);
        return true;
      }
    }
    return false;
  }

  /// 本地曲目（`local:` 前缀）→ 单集 [BookAudio]，找不到返回 null。
  ///
  /// 两种来源：
  /// 1. 本机曲库（导入 / 扫描）：[LocalMusicStore] 里有完整元数据。冷启动时
  ///    它可能还没读过盘（`tracks` 是空列表），所以先 `load()` 一次再查；
  /// 2. 已下载单曲（`local:<bookId>|<rid>`）：不在本地曲库里，但缓存文件名
  ///    是由这对 (bookId, rid) 决定的，直接问 [AudioCache] 要路径即可 ——
  ///    拿到后顺手把 URI 登记进 registry，播放器这一轮就能装载。
  Future<BookAudio?> _adoptLocalTrack(String bookId) async {
    if (!LocalTrack.isLocalRid(bookId)) return null;
    final id = bookId.substring(LocalTrack.ridPrefix.length);
    if (id.isEmpty) return null;
    if (_localMusic.tracks.isEmpty) {
      try {
        await _localMusic.load();
      } catch (_) {
        // 读盘失败就当没有：下面还会退回线上取表那条路。
      }
    }
    for (final t in _localMusic.tracks) {
      if (t.id == id) return t.toBookAudio();
    }
    // 已下载单曲：id 形如 `<bookId>|<rid>`。
    final sep = id.lastIndexOf('|');
    if (sep <= 0 || sep >= id.length - 1) return null;
    final sourceId = id.substring(0, sep);
    final rid = id.substring(sep + 1);
    String? path;
    try {
      path = await AudioCache.ready(sourceId, rid);
    } catch (_) {
      path = null;
    }
    if (path == null || path.isEmpty) return null;
    LocalMusicStore.debugRegisterUri(bookId, path);
    // 索引里还留着这条下载时，标题 / 歌手 / 时长就用它；没有也不影响播放。
    DownloadedEntry? meta;
    for (final e in DownloadedLibraryStore.shared.index) {
      if (e.bookId == sourceId && e.rid == rid) {
        meta = e;
        break;
      }
    }
    final title = meta?.title ?? '';
    return LocalTrack(
      id: id,
      uri: path,
      title: title.isEmpty ? '本地曲目' : title,
      artist: meta?.artist ?? '',
      album: meta?.album ?? '',
      durationSec: meta?.durationSec ?? 0,
      sizeBytes: meta?.sizeBytes ?? 0,
    ).toBookAudio();
  }

  /// 覆盖层栈的原子操作。返回键、各页返回按钮、各页 onClose 全部只走
  /// 这几个，不再有「谁该清哪个标志位」的分叉。
  bool _has(_Layer layer) => _layerStack.any((e) => e.layer == layer);
  _Layer? get _topLayer => _layerStack.isEmpty ? null : _layerStack.last.layer;
  _LayerEntry? get _topEntry => _layerStack.isEmpty ? null : _layerStack.last;

  /// 排除正在退场的层后，真正即将露在最上面的那一层。
  ///
  /// 例如 `[nowPlaying, search]` 且 `search` 正在右滑退场时，`_topLayer`
  /// 仍是 `search`，但 `_effectiveTopLayer` 已经是 `nowPlaying`。
  _LayerEntry? get _effectiveTopEntry {
    for (var i = _layerStack.length - 1; i >= 0; i--) {
      final e = _layerStack[i];
      if (!_closingEntryIds.contains(e.id)) return e;
    }
    return null;
  }

  _Layer? get _effectiveTopLayer => _effectiveTopEntry?.layer;

  /// 当前是否正处于播放页（或正在通过退场动画 / 边缘右滑回到下层播放页）。
  ///
  /// 用于在从播放页进入搜索等次级页再返回时，第一帧就藏起底部 Dock /
  /// 迷你播放条，避免退场那 320ms 里底栏闪在播放页上。
  bool get _returningToNowPlaying {
    if (_effectiveTopLayer == _Layer.nowPlaying) return true;
    if (_edgeSwipeEntryId != null && _edgeSwipeProgress.value > 0) {
      final idx = _layerStack.indexWhere((e) => e.id == _edgeSwipeEntryId);
      if (idx > 0 && _layerStack[idx - 1].layer == _Layer.nowPlaying) {
        return true;
      }
    }
    return false;
  }

  /// 唯一的方向/沉浸状态收口：只在音乐 NowPlaying 真正位于栈顶（或即将随
  /// 上层退场露出）且未关闭时允许自动旋转；其余任何层（搜索、详情等）或模式
  /// 切换都立刻回竖屏并退出沉浸。
  /// 用控制器而非 [ModeScope.of(context)] 读取模式，避免 dispose 期间访问 context。
  void _syncPlayerOrientation() {
    final bool nowPlayingOnTop = _effectiveTopLayer == _Layer.nowPlaying &&
        !_closingPlay &&
        _modeControllerListened?.mode == AppMode.music;
    if (nowPlayingOnTop) {
      // 不覆盖用户已显式点按钮锁定的横屏 (landscapeForced)。
      if (PlayerOrientation.instance.mode ==
          PlayerOrientationMode.portraitLocked) {
        PlayerOrientation.instance.enableNowPlayingAutoRotate();
      }
      if (mounted) {
        PlayerOrientation.instance.setImmersive(
          AmLayout.isLandscapePlay(MediaQuery.sizeOf(context)),
        );
      }
    } else {
      PlayerOrientation.instance.lockPortrait(exitImmersive: true);
    }
  }

  /// 清理所有正在退场的旧覆盖层：推入新层时先调用，防止旧退场层在动画被取消后
  /// 残留在栈底形成僵尸层。
  void _purgeClosingEntries({required _Layer incomingLayer}) {
    if (_closingEntryIds.isEmpty) return;
    final closing = Set<int>.of(_closingEntryIds);
    _closingEntryIds.clear();
    final removedSearch = _layerStack.any(
      (e) => closing.contains(e.id) && e.layer == _Layer.search,
    );
    _layerStack.removeWhere((e) => closing.contains(e.id));
    if (removedSearch && incomingLayer != _Layer.search) {
      _searchSeed = null;
      _searchKind = null;
      _searchBookSurface = false;
    }
    _layerAnimGen++;
    if (closing.contains(_animEntryId)) {
      _animEntryId = null;
    }
    if (_layerEnter.isAnimating) {
      _layerEnter.stop();
    }
    _layerEnter.value = 1;
    if (closing.contains(_edgeSwipeEntryId)) {
      _edgeSwipeEntryId = null;
      _edgeSwipeProgress.value = 0;
    }
  }

  _LayerEntry _pushLayer(
    _Layer layer, {
    Object? payload,
    String? entityKey,
    int? fromEntryId,
  }) {
    _state.cancelPendingPlay();
    // 覆盖层是透明的：键盘若留在被盖住的搜索框上，MediaQuery.viewInsets 仍然
    // 非零，底栏会被一直判定成「键盘可见」而压在屏幕外。
    FocusManager.instance.primaryFocus?.unfocus();
    // Input layers own their autofocus. Only an overlay above them gets the
    // second dismissal, and a newer search must keep the focus it just took.
    if (layer != _Layer.search) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _topLayer == _Layer.search) return;
        FocusManager.instance.primaryFocus?.unfocus();
        SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      });
    }
    // 起点必须在这一帧、胶囊还 laid out 的时候量。
    if (layer == _Layer.nowPlaying) {
      _captureSheetOrigin();
      if (!_has(layer)) {
        _playEnter.value = Motion.reduced(context) ? 1 : 0;
      }
    }
    late final _LayerEntry entry;
    late final bool animateLayer;
    setState(() {
      _purgeClosingEntries(incomingLayer: layer);
      // 关闭播放页的弹簧还在跑就推入非播放层：立刻结算这次关闭，避免旧
      // 弹簧回调在新层之上误删后来重新打开的 nowPlaying。
      if (layer != _Layer.nowPlaying && _closingPlay) {
        _playAnimGen++;
        _closingPlay = false;
        _playSettleInteractive = false;
        _playEnter.stop();
        _playEnter.value = 0;
        _layerStack.removeWhere((e) => e.layer == _Layer.nowPlaying);
      }
      final int? prevTopId = _topEntry?.id;
      entry = _pushEntry(
        layer,
        payload: payload,
        entityKey: entityKey,
        fromEntryId: fromEntryId,
      );
      animateLayer =
          entry.id != prevTopId &&
          layer != _Layer.nowPlaying &&
          !Motion.reduced(context);
      if (animateLayer) {
        _animEntryId = entry.id;
        _layerEnter.value = 0; // 先归零，下面 setState 后第一帧就是收起态
      }
      _syncNavVisibility();
    });
    if (animateLayer) {
      final int animId = entry.id;
      final int animGen = ++_layerAnimGen;
      // 搜索页与其余次级页统一 350ms 进场时钟。
      // 与 _syncNavVisibility() 的 _navHide 在同一帧启动，共享完全一致的
      // Ticker 首个 vsync 起点（首帧建树完成后才打 _startTime），零错拍。
      _layerEnter.duration = kLayerEnterDuration;
      // 控制器直接保存屏幕上的位移进度。中途返回时从当前画面反向，
      // 避免对同一个时间点突然改用另一条曲线。
      _layerEnter.animateTo(1, curve: kLayerEnterCurve).whenComplete(() {
        if (!mounted ||
            animGen != _layerAnimGen ||
            _animEntryId != animId ||
            _closingEntryIds.contains(animId)) {
          return;
        }
        // 进场落地就把「正在动的那一层」清掉（P1-2）：否则 [_animEntryId]
        // 会一直指着这一层，根 Tab 那边「栈顶正在动」的视差条件永远成立，
        // 推入一次详情页之后它就长驻 -25% 左移 + 10% 压暗。
        if (_layerEnter.value < 0.999) return;
        // 末帧已经由 _layerEnter 通知各槽位，无需再重建整个 Shell。
        _animEntryId = null;
      });
    }
    // 播放页每次都从头「长」一次：不然第二次进来是硬切，跟第一次的手感不同。
    if (layer == _Layer.nowPlaying && !Motion.reduced(context)) {
      _closingPlay = false;
      _draggingPlay = false;
      // 点开（非手势）走展开轨迹，不沿用跟手厚卡片。
      _playSettleInteractive = false;
      final gen = ++_playAnimGen;
      // 从**当前值**出发：收起途中反悔再次点开时直接承接位置与速度。
      final from = _playEnter.value;
      final velocity = _playEnter.velocity;
      final launchV = velocity == 0 && from < 0.05
          ? kPlayerSheetOpenLaunchVelocity
          : velocity;
      // 推迟一帧起跑让新挂载的播放页先完成首帧布局，随后带起步初速进入灵动弹簧。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_has(_Layer.nowPlaying) ||
            _closingPlay ||
            _draggingPlay ||
            gen != _playAnimGen) {
          return;
        }
        _playEnter
            .animateWith(
              SpringSimulation(
                playerSheetOpenSpring(),
                from,
                1,
                launchV,
                tolerance: const Tolerance(distance: 0.0005, velocity: 0.005),
                snapToEnd: true,
              ),
            )
            .then((_) {
              if (!mounted || gen != _playAnimGen) return;
              _playEnter.value = 1;
            });
      });
    }
    _syncPlayerOrientation();
    return entry;
  }

  /// 真正把一条记录压进历史栈。singleton 层移除旧条目后重压；详情层压新条目，
  /// 栈顶同一层且 entityKey 相同则忽略重复点击。若由栈内较低层（如搜索页）直接发起
  /// 跳转，则先截断该层之上的旧子层再压入新页。深度上限 16。
  _LayerEntry _pushEntry(
    _Layer layer, {
    Object? payload,
    String? entityKey,
    int? fromEntryId,
  }) {
    if (_singletonLayers.contains(layer)) {
      _layerStack.removeWhere((e) => e.layer == layer);
    } else {
      if (fromEntryId != null) {
        final parentIdx = _layerStack.indexWhere((e) => e.id == fromEntryId);
        if (parentIdx >= 0 && parentIdx < _layerStack.length - 1) {
          final nextChild = _layerStack[parentIdx + 1];
          if (_layerStack.length == parentIdx + 2 &&
              nextChild.layer == layer &&
              entityKey != null &&
              nextChild.entityKey == entityKey) {
            return nextChild;
          }
          _layerStack.removeRange(parentIdx + 1, _layerStack.length);
        }
      }
      if (_layerStack.isNotEmpty &&
          _layerStack.last.layer == layer &&
          entityKey != null &&
          _layerStack.last.entityKey == entityKey) {
        // 防连点重复：栈顶已经是同一实体，直接复用它。
        return _layerStack.last;
      }
    }
    final entry = _LayerEntry(
      layer,
      id: ++_nextLayerId,
      payload: payload,
      entityKey: entityKey,
    );
    _layerStack.add(entry);
    // 超出深度上限时丢最老的非 singleton 条目（singleton 由去重自行控制数量）。
    while (_layerStack.length > _maxLayerDepth) {
      final idx = _layerStack.indexWhere(
        (e) => !_singletonLayers.contains(e.layer),
      );
      if (idx < 0) break;
      _layerStack.removeAt(idx);
    }
    return entry;
  }

  /// 量一次迷你条胶囊的矩形（Stack 局部坐标）。
  ///
  /// 拿不到就留 null —— 展开退化成硬切，而不是拿一个瞎猜的矩形去插值。
  void _captureSheetOrigin() {
    _sheetArtworkFrom = null;
    // 胶囊只有在「播放过一首（迷你条常驻）且键盘没顶起底栏」时才真的画在
    // 屏幕下方。键盘弹起时 showBottomBars 为假，胶囊已被移出视野；这时若还
    // 拿旧矩形当展开起点，播放页会从屏幕外一块看不见的地方长出来。
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 50;
    if (!_hasPlayedOnce || keyboardUp) {
      _sheetFrom = null;
      return;
    }
    final capsule = _capsuleKey.currentContext?.findRenderObject();
    final root = _rootKey.currentContext?.findRenderObject();
    if (capsule is! RenderBox ||
        root is! RenderBox ||
        !capsule.hasSize ||
        !root.hasSize) {
      _sheetFrom = null;
      return;
    }
    if (capsule.size.isEmpty || root.size.isEmpty) {
      _sheetFrom = null;
      return;
    }
    final rect = capsule.localToGlobal(Offset.zero, ancestor: root) &
        capsule.size;
    // 胶囊被挪到屏幕外（Offstage 塌陷 / 键盘顶起）时不要拿瞎猜的矩形当
    // 起点，否则播放页会从屏幕下方之外长出来。让过渡层干净地回落硬切。
    if (rect.isEmpty || rect.top >= root.size.height - 1) {
      _sheetFrom = null;
      return;
    }
    _sheetFrom = rect;
    final artwork = _miniArtworkKey.currentContext?.findRenderObject();
    if (artwork is RenderBox &&
        artwork.hasSize &&
        !artwork.size.isEmpty) {
      _sheetArtworkFrom =
          artwork.localToGlobal(Offset.zero, ancestor: root) & artwork.size;
    }
  }

  /// 展开过渡里「背景接管」那一层用的底色。
  ///
  /// 必须跟着**播放页自己**的明暗走，而不是跟着首页：音乐模式的播放页有
  /// 浅/深两套底图（浅色是封面提白后的亮场，实测中位亮度约 130；深色是压黑
  /// 的暗场，约 20），听书模式的播放页则恒为彩色暗场（_CoverBackdrop 把封面
  /// 亮度锁到 0.62 再叠黑幕、白字）。这里早先恒取暗色那一档 —— 浅色主题下
  /// 点开/收起播放页，中段会先铺一块近黑色再退场，就是「展开和回缩黑屏」。
  Color _playerBackdropFor(BuildContext context) {
    if (ModeScope.of(context) == AppMode.music) {
      // Apple Music 的干净深暗遮罩：不再是死板的中灰 0xFF606060（那块灰
      // 在浅色封面上像一块脏塑料）。具体透明度由过渡层乘
      // `playerBackgroundAlpha(p)`（≈ p³）得到，等效 `0.36 * p`。
      return Colors.black.withValues(alpha: 0.36);
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pageDark = ModeScope.of(context) == AppMode.music ? dark : true;
    if (SkinScope.maybeOf(context)?.dynamicTheme ?? true) {
      return playerBackdropColor(_pal, dark: pageDark);
    }
    return MeiloSkin.page(pageDark);
  }

  /// 关掉最上面那一条匹配 [layer] 的记录。兼容原来「按层关闭」的调用点。
  void _closeLayer(_Layer layer, {bool animate = true}) {
    final entry = _layerStack.lastWhere(
      (e) => e.layer == layer,
      orElse: () => _LayerEntry(_Layer.search, id: -1),
    );
    if (entry.id < 0) return;
    _closeEntry(entry, animate: animate);
  }

  /// 关掉指定的那一条历史记录。详情页的 onClose 必须走这里，否则多层同类
  /// 页面（Artist(A) → Artist(B)）会关错层。
  void _closeEntry(_LayerEntry entry, {bool animate = true}) {
    // entry 可能已被拆掉（动画回调迟到）：按 id 再确认一次。
    if (!_layerStack.any((e) => e.id == entry.id)) return;
    if (entry.layer == _Layer.nowPlaying && _closingPlay) return;
    if (animate && _closingEntryIds.contains(entry.id)) return;
    // 播放器一关就立刻恢复竖屏锁定与 edge-to-edge；不能等退场动画结束。
    final bool closingFromLandscape = entry.layer == _Layer.nowPlaying &&
        (AmLayout.isLandscapePlay(MediaQuery.sizeOf(context)) ||
            PlayerOrientation.instance.immersive);
    if (entry.layer == _Layer.nowPlaying) {
      PlayerOrientation.instance.lockPortrait(exitImmersive: true);
    } else if (_topEntry?.id == entry.id || entry.layer == _Layer.search) {
      // 关闭栈顶或搜索等带输入框的覆盖层时立即收起软键盘，避免键盘晚于退场动画
      // 收完导致 keyboardOpen 延迟翻转、底栏突兀跳出；不误关上层活跃搜索框的键盘。
      FocusManager.instance.primaryFocus?.unfocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    }
    if (!animate) {
      _layerAnimGen++;
      _closingEntryIds.remove(entry.id);
      _edgeSwipeEntryId = null;
      _edgeSwipeProgress.value = 0;
      if (closingFromLandscape) {
        _sheetFrom = null;
        _sheetArtworkFrom = null;
      }
      _dropEntry(entry);
      return;
    }
    // Return to the measured capsule with a crisp close spring.
    // Repeated back presses share the same exit.
    if (entry.layer == _Layer.nowPlaying &&
        !_closingPlay &&
        !Motion.reduced(context) &&
        _playEnter.value > 0.02) {
      _closingPlay = true;
      _draggingPlay = false;
      _playSettleInteractive = false;
      final gen = ++_playAnimGen;
      // 立刻重建一次，让底栏的「回缩微升」动画从第一帧就跟上（不再等 post-frame）。
      setState(() {});
      // 缓存好有效的起点（胶囊此刻仍 laid out），**立刻**起跑收起弹簧。
      //
      // 旧写法先 setState 再等一个 post-frame 才量胶囊，那段停顿是 2 帧的
      // 「点关闭没反应」；现在把量测提前到手势回调里，动画第一帧就走。
      if (_dockMorph.isAnimating) _dockMorph.value = _dockCompact ? 1 : 0;
      _captureSheetOrigin();
      // 从横屏退回时胶囊坐标与竖屏布局不匹配，改走干净的滑出/淡出。
      if (closingFromLandscape) {
        _sheetFrom = null;
        _sheetArtworkFrom = null;
      }
      _animatePlaySheetTo(
        target: 0,
        velocity: _playEnter.velocity.clamp(-6.0, 0.0),
        gen: gen,
      );
      return;
    }
    // 非播放页：先跑一段 320ms 的退场（整页右移滑出），跑完再真正摘层；
    // 早先是直接 _dropEntry，返回时「啪」地消失。
    //
    // 进场还没走完就按返回：从**当前进度**平滑反向退回，不再等进场落地、
    // 也不再 0ms 硬切 —— 用户的手指比动画快，界面必须跟着他的节奏走。
    if (entry.layer != _Layer.nowPlaying &&
        !Motion.reduced(context) &&
        _topEntry?.id == entry.id) {
      if (_closingEntryIds.contains(entry.id)) return;
      final int animGen = ++_layerAnimGen;
      // 必须 setState：`_animEntryId` 与 `_closingEntryIds` 决定这一层位移与禁触控，
      // 写在 setState 外面的话主 build 不重跑、AnimatedBuilder 也不会立刻醒（P0-3）。
      setState(() {
        _closingEntryIds.add(entry.id);
        _syncNavVisibility();
        _animEntryId = entry.id;
      });
      // 上层（例如从播放页点进的搜索页）开始退场即同步方向与沉浸态，
      // 避免系统底部导航栏在 320ms 退场动画期间留在播放页上。
      _syncPlayerOrientation();
      // 控制器存的是实际位移，返回从当前值开始，按剩余行程缩短时长。
      _layerEnter.duration = kLayerExitDuration;
      _layerEnter
          .animateBack(0, curve: Curves.easeOutCubic)
          .whenCompleteOrCancel(() {
            if (!mounted || animGen != _layerAnimGen) return;
            if (_closingEntryIds.contains(entry.id) || _topEntry?.id == entry.id) {
              _dropEntry(entry);
            }
          });
      return;
    }
    if (closingFromLandscape) {
      _sheetFrom = null;
      _sheetArtworkFrom = null;
    }
    _dropEntry(entry);
  }

  /// 用展开或收起弹簧把 `_playEnter` 送到目标端（0 或 1），并承接手势初速。
  void _animatePlaySheetTo({
    required double target,
    required double velocity,
    required int gen,
  }) {
    final opening = target >= 0.5;
    _closingPlay = !opening;
    _playEnter
        .animateWith(
          SpringSimulation(
            opening ? playerSheetOpenSpring() : playerSheetCloseSpring(),
            _playEnter.value,
            target,
            velocity,
            tolerance: const Tolerance(distance: 0.0005, velocity: 0.005),
            snapToEnd: true,
          ),
        )
        .then((_) {
          if (!mounted || gen != _playAnimGen) return;
          _playEnter.value = target;
          // 落位完成才切回展开轨迹：两端矩形相等，切换零像素差。
          if (_playSettleInteractive) {
            setState(() => _playSettleInteractive = false);
          }
          if (!opening) {
            // 防御：若关闭已被新层打断结算（_playAnimGen 已递增或 _closingPlay 已清），
            // 旧回调不得再删掉后来重新打开的 nowPlaying。
            if (_closingPlay) {
              _closingPlay = false;
              _playSettleInteractive = false;
              _dropTopOf(_Layer.nowPlaying);
            }
          }
        });
  }

  double _playDragSpan() =>
      (MediaQuery.sizeOf(context).height * 0.58).clamp(240.0, 560.0);

  void _onMiniDragStart(DragStartDetails d) {
    if (Motion.reduced(context)) return;
    final bookId = _resumeId;
    // 冷启动断点书还没被取回内存库：走续播链路先取表，别把上滑吞掉。
    if (bookId.isNotEmpty && _state.book(bookId) == null) {
      _resumeCurrent();
      return;
    }
    if (bookId.isEmpty) return;
    // 与 _onNowPlayingDragStart 同口径：形变途中量起点，避免 dock 还在动时
    // 胶囊矩形半路变化。
    if (_dockMorph.isAnimating) _dockMorph.value = _dockCompact ? 1 : 0;
    _playAnimGen++;
    _closingPlay = false;
    _draggingPlay = true;
    _playSettleInteractive = false;
    _playDragStartedOpen = false;
    _playDragLastDy = 0;
    _playEnter.stop();
    if (!_has(_Layer.nowPlaying)) {
      _captureSheetOrigin();
      _playEnter.value = 0;
      setState(() => _pushEntry(_Layer.nowPlaying));
    } else if (_topLayer != _Layer.nowPlaying) {
      // nowPlaying 被浏览层压在下面（迷你条可见）：上滑应把它提到栈顶。
      // 不能落进 else 只 setState —— 那会让 _playEnter 还停在 1 时乱跟手。
      _captureSheetOrigin();
      _playEnter.value = 0;
      setState(() => _pushEntry(_Layer.nowPlaying));
    } else {
      setState(() {});
    }
    _syncSheetAnimating();
  }

  void _onNowPlayingDragStart(DragStartDetails d) {
    if (Motion.reduced(context) || !_has(_Layer.nowPlaying)) return;
    _playAnimGen++;
    _closingPlay = false;
    _draggingPlay = true;
    _playSettleInteractive = false;
    _playDragStartedOpen = true;
    _playDragLastDy = 0;
    _playEnter.stop();
    if (_dockMorph.isAnimating) _dockMorph.value = _dockCompact ? 1 : 0;
    _captureSheetOrigin();
    setState(() {});
    _syncSheetAnimating();
  }

  void _onPlayDragUpdate(DragUpdateDetails d) {
    if (!_draggingPlay) return;
    final dy = d.primaryDelta ?? 0;
    if (dy == 0) return;
    _playDragLastDy = dy;
    final span = _playDragSpan();
    final cur = _playEnter.value;
    // 拖过 1.0 以上给温和橡皮筋阻尼，往下拉则 1:1 跟手缩回胶囊。
    final step = (cur >= 1.0 && dy < 0) ? (dy * 0.18) / span : dy / span;
    _playEnter.value = (cur - step).clamp(0.0, 1.04);
  }

  void _finishPlayDrag({double velocityY = 0}) {
    if (!_draggingPlay) return;
    _draggingPlay = false;
    _syncSheetAnimating();
    final gen = ++_playAnimGen;
    final span = _playDragSpan();
    final p = _playEnter.value;
    final bool shouldOpen = playerDragShouldOpenProjected(
      progress: p,
      velocityY: velocityY,
      lastDeltaY: _playDragLastDy,
      dragSpan: span,
      startedOpen: _playDragStartedOpen,
    );
    final vNorm = (-velocityY / span).clamp(-9.0, 9.0);
    if (!shouldOpen && p <= 0.01) {
      _playEnter.value = 0;
      _closingPlay = false;
      _playSettleInteractive = false;
      if (AmLayout.isLandscapePlay(MediaQuery.sizeOf(context)) ||
          PlayerOrientation.instance.immersive) {
        _sheetFrom = null;
        _sheetArtworkFrom = null;
      }
      PlayerOrientation.instance.lockPortrait(exitImmersive: true);
      _dropTopOf(_Layer.nowPlaying);
      return;
    }
    HapticFeedback.selectionClick();
    // 松手后的弹簧全程沿用跟手轨迹：松手那一帧容器与封面零像素跳变。
    _playSettleInteractive = true;
    setState(() {});
    if (!shouldOpen) {
      if (AmLayout.isLandscapePlay(MediaQuery.sizeOf(context)) ||
          PlayerOrientation.instance.immersive) {
        _sheetFrom = null;
        _sheetArtworkFrom = null;
      }
      PlayerOrientation.instance.lockPortrait(exitImmersive: true);
    }
    _animatePlaySheetTo(target: shouldOpen ? 1 : 0, velocity: vNorm, gen: gen);
  }

  /// 拖拽被系统手势/导航打断（没有 end 速度）时，按「 originated 的那一端」
  /// 归位，而不是用 _finishPlayDrag 的投影预测 —— 后者在半路取消时会误判方向。
  void _cancelPlayDrag() {
    if (!_draggingPlay) return;
    _draggingPlay = false;
    _syncSheetAnimating();
    final gen = ++_playAnimGen;
    if (!_playDragStartedOpen && _playEnter.value <= 0.01) {
      _playEnter.value = 0;
      _closingPlay = false;
      _playSettleInteractive = false;
      if (AmLayout.isLandscapePlay(MediaQuery.sizeOf(context)) ||
          PlayerOrientation.instance.immersive) {
        _sheetFrom = null;
        _sheetArtworkFrom = null;
      }
      _syncPlayerOrientation();
      _dropTopOf(_Layer.nowPlaying);
      return;
    }
    _playSettleInteractive = true;
    setState(() {});
    _animatePlaySheetTo(
      target: _playDragStartedOpen ? 1.0 : 0.0,
      velocity: 0,
      gen: gen,
    );
    _syncPlayerOrientation();
  }

  /// 真正把一条记录从栈里摘掉的那一步。数据跟着记录走（payload），
  /// 不再有「关掉时清掉某个共享字段、把下面那层的数据也顺手抹掉」的问题。
  void _dropEntry(_LayerEntry entry) {
    setState(() {
      _closingEntryIds.remove(entry.id);
      _layerStack.removeWhere((e) => e.id == entry.id);
      _syncNavVisibility();
      // 搜索页一关就丢掉它的检索条件：下次从题材/名家进来会重新给，从底栏
      // 搜索进来则是干净的一页。
      if (entry.layer == _Layer.search) {
        _searchSeed = null;
        _searchKind = null;
        _searchBookSurface = false;
      }
      if (_animEntryId == entry.id) {
        _animEntryId = null;
        _layerEnter.value = 1;
      }
      if (_edgeSwipeEntryId == entry.id) _edgeSwipeEntryId = null;
    });
    _syncPlayerOrientation();
  }

  /// 按层关掉最上面那一条（给动画回调等「只记得层、不记得 id」的地方用）。
  void _dropTopOf(_Layer layer) {
    final idx = _layerStack.lastIndexWhere((e) => e.layer == layer);
    if (idx >= 0) _dropEntry(_layerStack[idx]);
  }

  /// 系统返回键：只关栈顶那一层；栈空了才轮到退出 App（见 build 里的 PopScope）。
  void _closeTopLayer() {
    final top = _topEntry;
    if (top == null) return;
    if (top.layer == _Layer.nowPlaying &&
        ModeScope.of(context) == AppMode.music &&
        (_musicPageKey.currentState?.backToSong() ?? false)) {
      return;
    }
    // 栈顶那一层按层关闭即可：_closeLayer 内部取最上面那条匹配的 entry，
    // 与 _closeEntry(top) 完全等价，同时保留这个兼容入口的引用。
    _closeLayer(top.layer);
  }

  void _openSearch({String? seed, String? category, MusicSearchKind? kind}) {
    // 题材（相声 / 评书 / 儿童…）是听书那边的分类，音乐五家没有这个概念：
    // 带题材进来就落在同一页的**听书面**上（不另压一层），关键词就是题材名，
    // 用户落地即见那个类别的一整串书。
    _searchSeed = seed ?? category;
    _searchKind = category != null ? null : kind;
    _searchBookSurface = category != null;
    _pushLayer(_Layer.search);
  }

  /// 闸门期间要显示的书名。走到这里时 [bookId] 一定还不在内存库里
  /// （[_adoptGate] 已经把在库的情况直接放行），所以标题只能从收藏快照 /
  /// 收听历史里借；两只都空就留空串，遮罩退回不带书名的那句。
  String _expectedTitleOf(String bookId) {
    final fav = _state.favMetaOf(bookId);
    if (fav != null && fav.title.isNotEmpty) return fav.title;
    for (final h in _state.history) {
      if (h.id == bookId && h.title.isNotEmpty) return h.title;
    }
    return '';
  }

  /// 取集表闸门。三条判定，按代价从低到高：
  ///
  /// 1. 书已在内存库 → 直接放行，**不点遮罩、也不等一帧**。首页 / 搜索 /
  ///    书库点进来的绝大多数是这种；以前一律无条件点亮遮罩，于是每一次
  ///    正常点击都先闪一层没有内容的暗屏。
  /// 2. 上一次点击还在路上 → 丢弃这次点击。连点靠这一条挡，不靠遮罩吸收。
  /// 3. 真要发整本集表请求（冷启动点历史书，实测 1-3 秒）→ 挂闸门。遮罩
  ///    等 [_openingHudDelay] 才浮现：真慢的那几次才需要「正在取回」这句话。
  Future<bool> _adoptGate(String bookId) async {
    _state.cancelPendingPlay();
    if (_state.book(bookId) != null) return true;
    if (_openingBookId != null) return false; // 上一次点击还在路上
    setState(() {
      _openingBookId = bookId;
      _openingTitle = _expectedTitleOf(bookId);
    });
    _openingHudTimer?.cancel();
    _openingHudTimer = Timer(_openingHudDelay, () {
      if (!mounted || _openingBookId != bookId) return;
      setState(() => _openingHudShown = true);
    });
    var ok = false;
    try {
      ok = await _ensureAdopted(bookId);
    } finally {
      _openingHudTimer?.cancel();
      _openingHudTimer = null;
      if (mounted && _openingBookId == bookId) {
        setState(() {
          _openingBookId = null; // 集表到手，剩下的交给播放页
          _openingHudShown = false;
          _openingTitle = '';
        });
      }
    }
    if (!ok) showToast('加载曲目失败，请稍后重试');
    return ok;
  }

  /// 开书（首页/搜索/书库都是这条路）：取表 → 压播放页 → 开播。
  Future<void> _openBook(String bookId) =>
      _startBook(bookId, openNowPlaying: true);

  /// 从「我的书库/收藏」点开：除了取表，还要回到这本书自己的断点。
  Future<void> _openBookFromLibrary(String bookId) =>
      _startBook(bookId, openNowPlaying: true, resumeSaved: true);

  /// 点开搜索页里的 B 站结果：现拉集表 → 入库 → 走 [_openBook]。
  ///
  /// 集表照摊（分 P / 合集的每一集都进待播清单），但**起播点是用户点的那条**：
  /// 目录层把它在第几回写进 [BookAudio.startIndex]，[_startBook] 没有断点时就用
  /// 它。这样点「晴天」播的就是晴天，待播清单里仍是这一个系列的全部集。
  ///
  /// 失败一律抛给调用方（页面会带书名说一句），不在这里 toast：这一层拿不到
  /// 用户看到的那张卡是哪一条。
  Future<void> _openBiliBook(RemoteBook rb) async {
    final bili = _biliCatalog ??= BiliCatalog(HttpClient());
    final book = await bili.loadBook(rb);
    if (!mounted) return;
    _state.adoptRemote(book);
    // 集表已在上面入库：入队交给 [_startBook] 统一处理（单回目才不塞队列，
    // 见 song_queue.dart 的 enqueueEpisodes）。
    // 队列仍是唯一事实来源：单曲会被 syncExternal 折成一条，不会残留上一条。
    await _openBook(book.id);
  }

  /// 取表 + 开播的真正实现。[openNowPlaying] 为 false 时不压播放页 ——
  /// 迷你条那颗播放键只要出声，不要弹出一整页（见 [_toggleFromCapsule]）。
  Future<void> _startBook(
    String bookId, {
    required bool openNowPlaying,
    bool resumeSaved = false,
  }) async {
    // 首页/搜索来的书不在本地库里：先把整本集表现取回来，才谈得上播放。
    if (!await _adoptGate(bookId)) return;
    if (!mounted) return;
    if (openNowPlaying) _pushLayer(_Layer.nowPlaying);
    // 正在放同一本书才算「接着放」。解析卡住时 state.playing 可能被乐观置真，
    // 但播放器其实 isLoading / hasError —— 这时不能走 play() 空转，必须重新
    // 走一遍 switchBook，从这本书保存的断点重新装载。
    if (bookId == _state.bookId &&
        _state.hasActiveTrack &&
        !_player.isLoading &&
        !_player.hasError) {
      if (!_state.playing) await _player.play();
    } else {
      // 载入反馈交给播放页的回次胶囊（就地的「载入中…」）。
      // 这里绝不能再弹全局 toast：它原本写在 await switchBook 之后，
      // 于是加载期间用户点暂停，会等载入结束才冒出「正在载入《…》」，
      // 看起来像是「点暂停触发了重新载入」。
      //
      // 断点：冷启动时 loadSettings 把「书/回/秒」寄存在 pending 里（那一刻
      // 这本书的集表还没到手），现在 _adoptGate 已把集表补上，正好取走。
      // 多回目（有声书 / B 站合集）：把整本回目排进待播队列再开播。
      //
      // 队列是「播放列表」的唯一事实来源：待播清单画的就是这本的整本回目，
      // 上一首 / 下一首也由它说了算（[PlayerService._followQueue]）。缺这一步时
      // 队列被 [AppState.setBook] 折成单条，用户在待播里看不到能切的东西，
      // 只能退回选集去点 —— 就是「上下一首切不动、只能靠列表」的那条反馈。
      final book = _state.book(bookId);
      if (book != null) enqueueEpisodes(_state, book);
      final pending = _state.takePendingResume(bookId);
      final saved = resumeSaved && _state.autoResume
          ? _state.resumeOf(bookId)
          : null;
      // 老版本没有逐书秒数时，至少拿收听历史里的「听到第几回」当断点；
      // 不能因为新加的 map 是空的，就把从书库点开的书打回第 1 回。
      HistoryEntry? fromHistory;
      if (resumeSaved) {
        for (final h in _state.history) {
          if (h.id == bookId) {
            fromHistory = h;
            break;
          }
        }
      }
      // 没有断点时从「用户点开的那一回」起播：B 站的搜索结果往往躺在合集
      // 中段，目录层把它的位置写进 startIndex（其余源恒为 1）。
      final startEp =
          book != null &&
              book.startIndex >= 1 &&
              book.startIndex <= book.episodes.length
          ? book.startIndex
          : 1;
      final ep = pending?.ep ?? saved?.ep ?? fromHistory?.ep ?? startEp;
      final pos = pending != null && pending.ep == ep
          ? pending.pos
          : (saved != null && saved.ep == ep
                ? Duration(seconds: saved.seconds)
                : null);
      await _player.switchBook(bookId, ep: ep, startAt: pos);
    }
  }

  /// 打开音乐库里那四个入口之一（最近播放 / 我喜欢 / 我的歌单 / 我的收藏）。
  ///
  /// 库页只留入口，列表在二级页里看；内容由入口那条路带过来（账号两档的
  /// 数据抓在 ShelfView 里，AppState 里没有），所以这里把它原样存一层再压页。
  void _openMusicList(MusicListRequest request) {
    HapticFeedback.selectionClick();
    _pushLayer(
      _Layer.musicList,
      payload: request,
      entityKey: '${request.kind}:${request.titleOverride ?? ''}',
    );
  }

  /// 首页「每日推荐 · 查看全部」：把整份混排列表压成二级竖排页。
  /// 复用 MusicListPage 的「歌曲列表」渲染（kind=liked 那套），只改标题。
  void _openDailySongs(List<MusicSong> songs) {
    if (songs.isEmpty) return;
    HapticFeedback.selectionClick();
    _pushLayer(
      _Layer.musicList,
      payload: MusicListRequest(
        MusicListKind.liked,
        liked: songs,
        titleOverride: '每日推荐',
      ),
      entityKey: 'daily',
    );
  }

  /// 打开歌单 / 榜单详情。数据由页面自己取（一次一页，不必缓存整个库），
  /// 这里只负责压层；点上曲目仍走 [_openBook]，与搜索出来的歌同一条路。
  void _openPlaylist(MusicPlaylist pl, {int? fromEntryId}) {
    HapticFeedback.selectionClick();
    // 专辑走自己那一页：封面大图 + 简介 + 播放/随机播放 + 曲目，和歌单不是
    // 一个形态（歌单页没有艺人、发行日期与简介）。
    if (pl.kind == 'album') {
      _pushLayer(
        _Layer.album,
        payload: pl,
        entityKey: '${pl.source.name}:${pl.id}:${pl.mid}',
        fromEntryId: fromEntryId,
      );
      return;
    }
    if (pl.kind == 'artist') {
      final row = MusicSearchRow(
        kind: MusicSearchKind.artist,
        source:
            MusicSearchSource.tryOfPlatform(pl.source) ??
            MusicSearchSource.netease,
        id: pl.mid.isNotEmpty ? pl.mid : '${pl.id}',
        mid: pl.mid,
        title: pl.name,
        subtitle: pl.desc,
        cover: pl.cover,
      );
      _openArtistPage(row, fromEntryId: fromEntryId);
      return;
    }
    if (pl.source == MusicPlatform.qq && pl.id <= 0) {
      showToast('这张 QQ 歌单缺少编号，请重新搜索并收藏');
      return;
    }
    _pushLayer(
      _Layer.playlist,
      payload: pl,
      entityKey: playlistEntry(pl).key,
      fromEntryId: fromEntryId,
    );
  }

  /// 自建歌单留在主壳层栈里：曲目点开的播放页必须压在它上面，
  /// 不能再让 Navigator 的 CupertinoPageRoute 把播放页挡住。
  void _openCustomPlaylistPage(String id, {int? fromEntryId}) {
    HapticFeedback.selectionClick();
    _pushLayer(
      _Layer.customPlaylist,
      payload: id,
      entityKey: id,
      fromEntryId: fromEntryId,
    );
  }

  /// 打开艺术家页：搜索页的歌手行点进来。
  ///
  /// 不走歌单详情那条老路 —— 那一页只有封面、名字和曲目，歌手该有的专辑
  /// 与收藏都没有。取数在 ArtistPage 自己手里（网易云 / 酷狗直取，其余按
  /// 名字去酷狗找同一个人）。
  void _openArtistPage(MusicSearchRow row, {int? fromEntryId}) {
    HapticFeedback.selectionClick();
    _pushLayer(
      _Layer.artist,
      payload: row,
      entityKey: '${row.source.name}:${row.id}',
      fromEntryId: fromEntryId,
    );
  }

  /// 歌单 / 专辑页的「下载全部」：先把整张的曲目灌进本地书目（音频缓存只
  /// 认本地书 id），再逐本交给下载器排队 —— 下载器自己串行，不会开满并发。
  Future<void> _downloadAllSongs(List<MusicSong> songs) async {
    // 咪咕只给元信息、不给试听直链，下载器拿 mg: 标识只会连报失败，先剔掉。
    final downloadable = [
      for (final s in songs)
        if (s.source != MusicPlatform.migu) s,
    ];
    if (downloadable.isEmpty) {
      showToast('咪咕音源暂不支持下载');
      return;
    }
    final books = <BookAudio>[for (final s in downloadable) musicBook(s)];
    _state.adoptMany(books);
    final key = 'batch:${DateTime.now().microsecondsSinceEpoch}';
    final title = books.length == 1
        ? books.first.title
        : '${books.first.title} 等 ${books.length} 首';
    unawaited(_downloads.startBatch(key: key, title: title, books: books));
  }

  /// 专辑页「收藏到网易云账号」：读本机登录 cookie 交给接口；没登录时由
  /// service 回一句「先在设置 → 账号 登录网易云」。
  ///
  /// 三个收藏口与红心口共用 [_finishAccountWrite]：站方回「重新登录试试」
  /// 时顺手在本机给这个平台打一个失效标记，账号页就会提示「可能已失效」，
  /// 用户不用等到某天发现写不进去才反应过来。
  Future<String> _favoriteAlbumToAccount(int albumId, bool subscribe) async {
    final account = await const AccountStore().load();
    final cookie = account.cookieOf(AccountPlatform.netease);
    final msg = await _neteaseActions.albumFavorite(
      albumId: albumId,
      cookie: cookie,
      subscribe: subscribe,
    );
    return _finishAccountWrite(msg);
  }

  Future<String> _favoriteArtistToAccount(int artistId, bool subscribe) async {
    final account = await const AccountStore().load();
    final cookie = account.cookieOf(AccountPlatform.netease);
    final msg = await _neteaseActions.artistFavorite(
      artistId: artistId,
      cookie: cookie,
      subscribe: subscribe,
    );
    return _finishAccountWrite(msg);
  }

  Future<String> _favoritePlaylistToAccount(
    int playlistId,
    bool subscribe,
  ) async {
    final account = await const AccountStore().load();
    final cookie = account.cookieOf(AccountPlatform.netease);
    final msg = await _neteaseActions.playlistFavorite(
      playlistId: playlistId,
      cookie: cookie,
      subscribe: subscribe,
    );
    return _finishAccountWrite(msg);
  }

  /// 播放页「红心到网易云」：同样读本机 cookie，走 weapi/radio/like。
  Future<String> _likeSongToAccount(int trackId, bool like) async {
    final account = await const AccountStore().load();
    final cookie = account.cookieOf(AccountPlatform.netease);
    final msg = await _neteaseActions.songLike(
      trackId: trackId,
      cookie: cookie,
      like: like,
    );
    return _finishAccountWrite(msg);
  }

  /// 写操作统一收尾：返回给界面 toast；如果站方明确拒绝了这个登录态，
  /// 就把该平台标成「可能已失效」。标记失败不影响原提示文案。
  Future<String> _finishAccountWrite(String msg) async {
    if (!msg.contains('重新登录')) return msg;
    try {
      await const AccountStore().markExpired(AccountPlatform.netease);
    } catch (_) {
      // 打标记只是提示，失败不改变这次操作的结果。
    }
    return msg;
  }

  /// 续播目标：本会话已有当前书就用它；冷启动时 App 不带目录、断点书也
  /// 恢复不出来（见 [AppState.loadSettings] 的 autoResume 守卫），回落到
  /// 历史上最近听的那本 —— 标题、封面、演播者、回次全在历史里存着。
  String get _resumeId => _state.bookId.isNotEmpty
      ? _state.bookId
      : (_state.history.isEmpty ? '' : _state.history.first.id);

  /// 播放条上的播放键：纯开关，**不打开播放页**。
  ///
  /// Apple Music（以及 MeiloX 的 MiniPlayer）里这颗键就是播放/暂停，点封面
  /// 才进播放页。之前这里复用「续播」链路，那条链路顺手 `_pushLayer`，
  /// 于是冷启动点一下播放就弹出一整页 —— 看起来像按钮串了功能。
  /// 冷启动时这本书还没进库、也没有音轨，直接把 toggle 打在空 track 上什么
  /// 都不会发生，所以走 [_startBook] 的静默分支：取表 + 开播，不压层。
  void _toggleFromCapsule() {
    final id = _resumeId;
    if (id.isEmpty) return;
    final ready =
        id == _state.bookId && _state.book(id) != null && _state.hasActiveTrack;
    if (!ready) {
      unawaited(_startBook(id, openNowPlaying: false));
      return;
    }
    _player.toggle();
  }

  void _resumeCurrent() {
    final bookId = _resumeId;
    // 冷启动后这本书可能还没进内存库：走完整开书链路（带「正在取回《…》」遮罩），
    // 否则会开出一个标题写着「未在播放」的空播放页。
    if (_state.book(bookId) == null) {
      unawaited(_openBookPaused(bookId));
      return;
    }
    // 只开页面，不替用户按播放：在外面（通知栏/耳机）按过暂停后再进来，
    // 这里自动 play 会把暂停状态顶回去（用户实拍反馈）。
    _pushLayer(_Layer.nowPlaying);
  }

  /// 冷启动点迷你条：补集表 → 压播放页，但**不自动起播**。
  ///
  /// 与 [_openBook] 的差别只有这一处；[_startBook] 的「打开就播」是给列表里
  /// 点书用的，迷你条只是把已经暂停的播放页调出来。
  Future<void> _openBookPaused(String bookId) async {
    if (!await _adoptGate(bookId)) return;
    if (!mounted) return;
    _pushLayer(_Layer.nowPlaying);
    if (bookId == _state.bookId && _state.hasActiveTrack) return;
    // 断点优先级：一次性 pending（通知栏带来的） > 本书断点 > 历史回次 >
    // 集表自己的起播点。只认 pending 时，冷启动点一条多 P B 站 / 多集书的
    // 迷你条会被重置回第 1 回，后面的队列也跟着丢。
    final pending = _state.takePendingResume(bookId);
    final saved = _state.resumeOf(bookId);
    HistoryEntry? heard;
    for (final h in _state.history) {
      if (h.id == bookId) {
        heard = h;
        break;
      }
    }
    final book = _state.book(bookId);
    final targetEp =
        pending?.ep ?? saved?.ep ?? heard?.ep ?? book?.startIndex ?? 1;
    if (book != null && book.episodes.length > 1) {
      // 先整本入队，指针落在断点那一集；`setBook` 看到队列已完整就不会再
      // 把它折成单条。
      enqueueEpisodes(_state, book, startAt: targetEp - 1);
    }
    await _player.switchBook(
      bookId,
      ep: targetEp,
      startAt:
          pending?.pos ??
          (pending == null && saved != null && saved.ep == targetEp
              ? Duration(seconds: saved.seconds)
              : null),
      autoplay: false,
    );
  }

  Future<void> _openEpisode(String bookId, int episodeIndex) async {
    // 历史行 / 书架行点进去时，这本书很可能还没进本次会话的库；先补上集表，
    // 否则播放页拿不到书，用户看到的就是一片黑。
    if (!await _adoptGate(bookId)) return;
    if (!mounted) return;
    _pushLayer(_Layer.nowPlaying);
    if (bookId == _state.bookId) {
      await _player.jumpTo(episodeIndex);
    } else {
      // 历史行的回次就是冷启动断点回（[_openBook] 走的也是同一条 pending），
      // 所以这里同样要把秒数带上，否则从历史点进去会从该回的第 0 秒开始。
      final resume = _state.takePendingResume(bookId);
      final saved = _state.autoResume ? _state.resumeOf(bookId) : null;
      final pos = resume != null && resume.ep == episodeIndex
          ? resume.pos
          : (saved != null && saved.ep == episodeIndex
                ? Duration(seconds: saved.seconds)
                : null);
      await _player.switchBook(bookId, ep: episodeIndex, startAt: pos);
    }
  }

  /// 清掉所有「非播放页」的覆盖层（切 Tab 时用）。播放页独立于 Tab 保留。
  void _clearBrowseLayers() {
    final removedIds = <int>{
      for (final e in _layerStack)
        if (e.layer != _Layer.nowPlaying) e.id,
    };
    if (removedIds.isEmpty) return;
    _closingEntryIds.removeAll(removedIds);
    _layerStack.removeWhere((e) => removedIds.contains(e.id));
    if (removedIds.contains(_animEntryId)) {
      _layerAnimGen++;
      _animEntryId = null;
      _layerEnter.value = 1;
    }
    if (removedIds.contains(_edgeSwipeEntryId)) _edgeSwipeEntryId = null;
    _edgeSwipeProgress.value = 0;
    // 搜索层的检索条件跟着这一层一起丢，下次从底栏进来是干净的一页。
    if (removedIds.isNotEmpty) {
      _searchSeed = null;
      _searchKind = null;
      _searchBookSurface = false;
    }
  }

  void _onTabSelected(int index) {
    if (index != _tabIndex) _state.cancelPendingPlay();
    // 即使点了当前 Tab 也要把底栏展开：紧凑态的那颗圆本身就是「展开」按钮，
    // 只是它走的不是这条路（见 MeiloDock.onExpand）。
    if (index == _tabIndex) {
      // 点自己这一格时，如果上面还压着详情/浏览层，先整条退掉、回到这个 Tab
      // 的根视图（iOS 的标准行为：再点一次高亮 Tab = 回到根）。
      //
      // 以前这里只往下找滚动视图滚回顶部，详情页纹丝不动 —— 用户看着底栏
      // 高亮着自己所在的 Tab，点下去却像没反应，只能一路按返回（P0-2）。
      // 播放页不算「浏览层」，它独立于 Tab 保留。
      if (_layerStack.any((e) => e.layer != _Layer.nowPlaying)) {
        HapticFeedback.selectionClick();
        setState(_clearBrowseLayers);
        _syncNavVisibility();
        // 回到根视图后再按它自己的滚动位置定底栏形态（与切 Tab 同一套）。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            if (!_inSubpage) _syncDockToTab();
            _syncNavVisibility();
          }
        });
        return;
      }
      _reselectCurrentTab();
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      // 标准 UITabBarController：底栏切 Tab 时，当前 Tab 的详情页整条退掉，
      // 落到新 Tab 的根视图；只有播放页不属于任何一个 Tab，保留不关。
      _clearBrowseLayers();
      _tabIndex = index;
      _visitedTabs.add(index);
      // IndexedStack 保留设置子页，切回时同步它的实际导航深度。
      _settingsDeep = _settingsKey.currentState?.hasDeepPage ?? false;
      _dockManuallyExpanded = false;
      _dockExpandDragStartPixels = null;
    });
    _syncNavVisibility();
    // 新 Tab 可能停在中段（切走再切回）：形态按它自己的滚动位置定，不是
    // 无条件摊开 —— 否则「只有滑到顶部才展开」在切 Tab 这一步就破了。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        if (!_inSubpage) _syncDockToTab();
        _syncNavVisibility();
      }
    });
  }

  /// 再点一次当前 Tab 时该发生什么。
  ///
  /// 设置页停在二级板块时退回板块目录（那一层没有「根」可回，滚顶没有意义）；
  /// 其余页把页面自己的纵向滚动视图滚回顶部。底栏在紧凑态下点击本来就走
  /// [MeiloDock.onExpand]，到不了这里。
  void _reselectCurrentTab() {
    if (_tabIndex == 3 && _settingsDeep) {
      HapticFeedback.selectionClick();
      _settingsKey.currentState?.closeDeepPage();
      return;
    }
    final pos = _tabScrollPosition(_tabIndex);
    if (pos == null || pos.pixels <= 0) return;
    HapticFeedback.selectionClick();
    pos.animateTo(
      0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  /// 某个 Tab 根下第一个纵向 Scrollable 的 [ScrollPosition]。
  ///
  /// 页面根上第一个纵向 Scrollable 就是这一页的主滚动视图：横向轮播都在它
  /// 内部（更深的层级），所以先命中垂直那一层，不会被滑轨抢走。找不到就是
  /// 这一页没有纵向滚动（或还没挂起来）。
  ScrollPosition? _tabScrollPosition(int index) {
    final BuildContext? ctx = _tabRootKeys[index]?.currentContext;
    if (ctx == null) return null;
    ScrollableState? target;
    void visit(Element e) {
      if (target != null) return;
      final Object? state = e is StatefulElement ? e.state : null;
      if (state is ScrollableState) {
        final ScrollPosition pos = state.position;
        if (pos.axis == Axis.vertical && pos.hasPixels) {
          target = state;
          return;
        }
      }
      e.visitChildren(visit);
    }

    ctx.visitChildElements(visit);
    return target?.position;
  }

  /// 把底栏形变到 [compact]：目标值 + 同一条弹簧（继承当前速度，反向也顺）。
  void _dockTo(bool compact) {
    _dockCompact = compact;
    final target = compact ? 1.0 : 0.0;
    if (_dockMorph.value == target) {
      if (_dockMorph.isAnimating) _dockMorph.stop();
      return;
    }
    _dockMorph.animateWith(
      _DockSpring(
        _kDockMorphSpring,
        _dockMorph.value,
        target,
        _dockMorph.velocity,
      ),
    );
  }

  /// 切 Tab 后按新页自己的滚动位置定形态（口径与 [_onPageScroll] 一致）。
  void _syncDockToTab() {
    _dockManuallyExpanded = false;
    _dockExpandDragStartPixels = null;
    // 没有迷你条、或用户关掉了「滑动自动收起」时，紧凑态没有意义：那两档
    // 下底栏只该是摊开的满宽四格（见 [_buildBottomDock] 的 morph 口径）。
    if (!_hasPlayedOnce || !(_skinListened?.dockAutoCollapse ?? true)) {
      _dockTo(false);
      return;
    }
    final pos = _tabScrollPosition(_tabIndex);
    final compact =
        pos != null &&
        pos.hasPixels &&
        pos.pixels - pos.minScrollExtent > kDockTopSlop;
    _dockTo(compact);
  }

  /// 页面滚动 → 底栏形变。只看纵向滚动**现在停在哪**，不看这一帧往哪滑。
  ///
  /// 口径（2026-11-17）：停在本页顶部才摊成两行（迷你条独占一行 + 满宽四格），
  /// 其余任何位置都并成一行；向上滑不再等于展开 —— 方向驱动的老逻辑会在
  /// 「内容往上走」时把底栏顶高，手势和形变反着来。
  ///
  /// 为什么要监听通知而不是给每个页面挂 ScrollController：主视图有 4 个 Tab
  /// 各自的滚动视图，还有列表里嵌的横向轮播（发现页的封面滑轨、搜索页的
  /// 分类药丸）。通知能把所有后代滚动统一收上来，而且带 `metrics.axis`，
  /// 横向一票否决；换成控制器就得给每一处插线，还漏掉内部 ListView。
  bool _onPageScroll(ScrollNotification n) {
    if (_has(_Layer.nowPlaying) || _inSubpage) return false;
    final metrics = n.metrics;
    // 横向轮播（发现页封面滑轨、搜索分类药丸）不参与底栏形态。
    if (metrics.axis != Axis.vertical) return false;

    // 手动展开后的跟手锚点：只认真实手指开始拖拽的那一帧，惯性滑行的
    // ScrollStartNotification 没有 dragDetails，不能拿来当锚点。
    if (n is ScrollStartNotification) {
      if (_dockManuallyExpanded && n.dragDetails != null) {
        _dockExpandDragStartPixels = metrics.pixels;
      }
      return false;
    }
    if (n is! ScrollUpdateNotification) return false;
    // 没有迷你条时收/展没有意义：紧凑态的定义就是「迷你条 + 四格」并成
    // 一行（见 [_buildBottomDock]），没有迷你条可并，收起来只剩两枚孤圆。
    // 用户关掉「底栏滑动自动收起」同理：这一档下形变进度被钉死在 0，
    // 再喂它一个收起意图只会让下一次切 Tab 时状态和几何脱节。
    if (!dockScrollAllowed(
      miniPlayerVisible:
          _hasPlayedOnce && (_skinListened?.dockAutoCollapse ?? true),
    )) {
      return false;
    }
    // 问题 #16：手动展开后，列表惯性还在跑，不能按「翻出去了」立刻收回。
    final hold = dockManualHold(
      manuallyExpanded: _dockManuallyExpanded,
      pixels: metrics.pixels,
      min: metrics.minScrollExtent,
      fingerDown: n.dragDetails != null,
      dragStartPixels: _dockExpandDragStartPixels,
    );
    switch (hold) {
      case DockManualHold.reset:
        _dockManuallyExpanded = false;
        _dockExpandDragStartPixels = null;
      case DockManualHold.hold:
        return false;
      case DockManualHold.release:
        _dockManuallyExpanded = false;
        _dockExpandDragStartPixels = null;
      case DockManualHold.none:
        break;
    }
    final intent = dockPosIntent(
      pixels: metrics.pixels,
      min: metrics.minScrollExtent,
      compact: _dockCompact,
    );
    if (intent == DockScrollIntent.none) return false;
    final compact = intent == DockScrollIntent.collapse;
    // 只记目标值，**不** setState：底栏的几何全靠 [_dockMorph] 的
    // AnimatedBuilder 走。以前这里 setState，等于每次收/展都把整个 Shell
    // （含首页那棵列表）重建一遍 —— 形变第一帧实测 raster 113ms 就是这么来的。
    _dockTo(compact);
    return false;
  }

  /// 点题材 → 打开该题材自己的页面。以前是切到书库 Tab 的「分类大库」
  /// 再套一层看不见的筛选，用户点「相声」却读到「分类大库」，意图被
  /// Tab 切换吞掉了；现在是就地推一层题材页，返回即回发现页。
  void _openCategory(String category) {
    HapticFeedback.selectionClick();
    _openSearch(category: category);
  }

  /// 点「名家」→ 打开搜索页并以该演播者为关键词，得到这个人真正的全部作品；
  /// 以前是直接打开他部头最大的那一部，看着像进了聚合页，其实是随机一本。
  void _openArtist(String artist) {
    HapticFeedback.selectionClick();
    _openSearch(seed: artist);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // dispose 期间无条件回到竖屏并退出沉浸，不读 context/state。
    PlayerOrientation.instance.lockPortrait(exitImmersive: true);
    IncomingImportBridge.setHandler(null);
    _state.structuralChanges.removeListener(_onState);
    kCoverSeedChanges.removeListener(_onCoverSeedChange);
    _skinListened?.removeListener(_onSkinChanged);
    _skinListened = null;
    _modeControllerListened?.removeListener(_onModeChanged);
    _modeControllerListened = null;
    _playEnter.removeListener(_syncSheetAnimating);
    _playEnter.removeStatusListener(_onPlayEnterStatus);
    playerSheetAnimating.value = false;
    _playEnter.dispose();
    _layerEnter.dispose();
    _edgeSwipeProgress.dispose();
    _dockMorphNavEntries.removeListener(_syncMiniCompact);
    _miniCompact.dispose();
    _dockMorph.dispose();
    _navHide.removeStatusListener(_onNavHideStatus);
    _navHide.dispose();
    _downloads.dispose();
    _homeWidget.dispose();
    _player.dispose();
    _lxHub.dispose();
    _mfHub.dispose();
    _biliCatalog?.dispose();
    _openingHudTimer?.cancel();
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 屏幕宽度与减弱动效开关每帧只取一次，供所有 AnimatedBuilder 闭包复用；
    // 避免在逐帧回调里反复走 InheritedWidget 查找。
    final screenWidth = MediaQuery.sizeOf(context).width;
    final reducedMotion = Motion.reduced(context);
    // 皮肤开关在 Shell 顶层取一次：底栏的贴底/玻璃/强调色与底部安全区留白
    // 都跟着它变（SkinScope 是 InheritedNotifier，开关一动 Shell 就重建）。
    final skin = _skinOf(context);
    // 封面取色「低调 / 鲜艳」档必须在算 tabDeco / 背景之前同步一次。
    MeiloSkin.vividCover =
        skin.themeSource == ThemeSource.cover &&
        skin.coverMood == CoverMood.vivid;
    // 「封面取色」时，主壳每帧按当前封面种子重建主题，再算 tabDeco / 背景。
    if (skin.themeSource == ThemeSource.cover && kCoverSeed.value != null) {
      MeiloSkin.activePreset = coverPreset(
        kCoverSeed.value!,
        seed2: MeiloSkin.activeCoverSeed2,
      );
    }
    // 每帧把开关同步一次：设置页一改，玻璃质感/呼吸立刻生效。
    kGlassHiTrans = _state.hiTransGlass;
    kAmbientBreath = _state.ambientBreath;
    // 液态玻璃的折射 / 透明度也是同步读口，在这里每帧对齐一次：
    // 外观页一改，底栏与迷你条当场换材质，不必重启。
    kGlassRefraction = skin.glassRefraction;
    kGlassTransparency = skin.glassTransparency;
    // 四个主 Tab 统一同一块纸面（问题 #19）：以前首页/发现用 plainDecoration、
    // 书库/设置用 pageDecoration，切换 Tab 时底栏上方那条留白会换色，视觉上
    // 像多出一条色差带。现在一律走 pageDecoration。
    // 液态主题切换正在跑：此时**所有**读同一份皮肤色的容器都必须瞬时换色，
    // 不能再各自跑 600ms 的 accentMorph —— 否则揭示层（LiquidThemeReveal）
    // 已经把新主题刷到屏幕上，Shell 这两块整屏底色还在慢慢渐变，中途能看到
    // 旧主题的色带 / 边缘发脏。MaterialApp.builder 里那块同理（同一判据）。
    final liquidAnimating =
        LiquidThemeRevealScope.maybeOf(context)?.isAnimating ?? false;
    final BoxDecoration tabDeco = MeiloSkin.pageDecoration(isDark);
    // 只取 viewInsets 一个字段：用 `MediaQuery.of(context)` 会把整页挂到
    // MediaQueryData 的依赖上，键盘每一次像素级动画都重跑整棵 build。
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 50;
    final isCovered = _layerStack.isNotEmpty;
    // 常驻底栏（问题 #7）：播放页盖在最上面，或上层浏览页正在退场回到播放页时
    // 立刻藏起交互与画面，浏览/详情层仍渲染在底栏 + 迷你条之下。
    final showBottomBars = !_returningToNowPlaying && !keyboardOpen;
    // 收起/拖拽/入场期间底栏虽被盖住，玻璃采样器仍须继续抓背景：否则落位
    // 那一刻纹理是旧的，液态玻璃会闪一下。
    final sampleBottomGlass = showBottomBars ||
        (!keyboardOpen &&
            (_closingPlay || _draggingPlay || _playEnter.isAnimating));
    // 播放页形变期间不 offstage 底层那页：容器是从迷你条原位长出来的，
    // 底下必须可见，背景由 sheet 自己的 backdrop 层接走（判据见
    // lib/ui/player_sheet.dart 的 playerHidesUnderlying，那里写了为什么）。
    // 以前是一进层栈就 offstage，中途只剩第一层平色底 —— 浅色一片空白、
    // 深色一片黑，用户两次报的「黑屏 / 先空白」说的都是这个。
    final hideUnder =
        !_closingPlay &&
        !_draggingPlay &&
        !_playEnter.isAnimating &&
        _edgeSwipeProgress.value <= 0 &&
        playerHidesUnderlying(
          isCovered,
          playing: _topLayer == _Layer.nowPlaying,
          progress: _playEnter.value,
        );

    // 底栏的「被播放页完全盖住」判定放在下面那个 AnimatedBuilder 里现算
    // （见 `_buildBottomBars` 附近的 offstage）：主 build 不随弹簧每帧重建，
    // 写死在这里会一直拿到旧值。

    // 播放页归哪一层，只看它在栈里的位置（P0-1）。
    //
    // 只有它压在栈顶时才盖在底栏之上（那是它唯一该盖住底栏的时刻）；一旦有
    // 浏览层压上来（从播放页点「搜索这首歌/这位歌手」、点开歌单…），它就得回到
    // 下面的层栈、按真实栈序渲染 —— 以前它不分青红皂白固定画在底栏之上，
    // 于是搜索页和底栏全被它反盖住，用户点了搜索像没反应。
    //
    // 已知的取舍：从播放页推上去的浏览层**退场那 240ms** 里，播放页作为下层
    // 先露出来，而底栏还压在它上面（底栏属于「栈里的层都该排在它下面」那一档）。
    // 换来的是推入/退场两个方向的层级都正确；比起播放页长期反盖搜索页与底栏，
    // 这 240ms 的一枚胶囊可以接受。
    final int npIdx = _layerStack.lastIndexWhere(
      (e) => e.layer == _Layer.nowPlaying,
    );
    final _LayerEntry? npEntry = npIdx < 0 ? null : _layerStack[npIdx];
    final bool npCoversDock =
        npEntry != null && identical(_layerStack.last, npEntry);

    final content = Stack(
      // 覆盖层的坐标系原点：播放页展开时用它把迷你条胶囊的全局矩形换算回
      // 这里的局部坐标（见 _captureSheetOrigin）。
      key: _rootKey,
      children: [
        // MeiloX 的每个页面底色都是**一块平色**（浅 #F2F2F7 / 深纯黑），
        // 动态色只染控件、不铺全场。此前这里是 LiquidAtmosphere 极光层，
        // 会让设置页透出粉橙光晕 —— 那不是对照 App 的样子，故改平色。
        Positioned.fill(
          child: AnimatedContainer(
            duration: liquidAnimating ? Duration.zero : MeiloSkin.accentMorph,
            curve: Curves.easeInOut,
            decoration: tabDeco,
          ),
        ),

        // 底栏之下的**全部**内容（页面平色底 + 根 Tab 视图 + 浏览/详情层）收进
        // 同一块采样边界（P1-1）。
        //
        // 以前 `_pageBgKey` 只包住根 Tab 视图：底下的详情页（搜索 / 歌单 /
        // 专辑…）在边界**外面**，于是 Skia 上的底栏玻璃每帧抓到的都是被盖住的
        // 那一页 —— 详情页上滚起来能看到背景纹路对不上（折射错页）。
        Positioned.fill(
          child: RepaintBoundary(
            key: _pageBgKey,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                // 页面平色底**复制一份进这条边界**：外面那块只是给层栈兜底，
                // 采样边界里没有它就是一张全透明的图，shader 会判 PATH B 退回
                // 磨砂 —— 折射又没了。
                Positioned.fill(
                  child: AnimatedContainer(
                    duration: liquidAnimating
                        ? Duration.zero
                        : MeiloSkin.accentMorph,
                    curve: Curves.easeInOut,
                    decoration: tabDeco,
                  ),
                ),
                // 常规子页完全盖住 Tab 后才停绘，边缘返回和进退场仍展示下层。
                // 播放页下方保留上一页的合成层，避免收起时集中重画整屏封面。
                // 页面自身的重绘边界放在位移和缩放内侧，切换期间保持挂载。
                Positioned.fill(
                  child: RepaintBoundary(
                    child: IgnorePointer(
                      ignoring: hideUnder,
                      child: AnimatedBuilder(
                        animation: _layerStack.length == 1
                            ? _tabUnderlayEntries
                            : const AlwaysStoppedAnimation<double>(1),
                        builder: (context, child) {
                          final hasPlayer =
                              _has(_Layer.nowPlaying) && !reducedMotion;
                          final width = screenWidth;
                          final p = hasPlayer
                              ? _playEnter.value.clamp(0.0, 1.0)
                              : 0.0;
                          final edgeP = _edgeSwipeProgress.value.clamp(
                            0.0,
                            1.0,
                          );
                          // 这一页只有在「它就是栈顶那层的直接下层」时才做视差：
                          // 栈里还有别的记录，说明中间隔着播放页 / 另一层详情，
                          // 25% 左移和压暗都不该落在 Tab 上。少了这道判断，
                          // 推入详情页后 Tab 会永久停在 -25% + 10% 压暗（P1-2）。
                          final tabIsUnderlay = _layerStack.length == 1;
                          final edgeUnder =
                              edgeP > 0 &&
                              tabIsUnderlay &&
                              _edgeSwipeEntryId == _topEntry?.id;
                          // 非播放层从右侧全宽推入时，最底下的 Tab 页也跟着向左让出
                          // 25%（问题 #17）。这一层平时被详情页完全盖住，只有在推入/
                          // 退场的那几帧露出来。
                          final movingLayer = tabIsUnderlay &&
                              _topLayer != _Layer.nowPlaying &&
                              _animEntryId == _topEntry?.id &&
                              _layerEnter.value < 1 &&
                              !reducedMotion;
                          final layerP = movingLayer ? _layerEnter.value : 0.0;
                          final double scale;
                          final double dim;
                          double edgeShift = 0;
                          if (edgeUnder) {
                            scale = 1.0;
                            dim = 0.14 * (1 - edgeP);
                            edgeShift = edgeSwipeUnderlayShift(edgeP, width);
                          } else if (p > 0.001) {
                            scale = playerUnderlayScale(p);
                            dim = playerUnderlayDim(p);
                          } else {
                            // Cupertino push 的下层视差：随栈顶滑入向左平移 25%。
                            scale = 1.0;
                            dim = 0.10 * layerP;
                            edgeShift = -width * 0.25 * layerP;
                          }
                          // 包装链恒定：Transform + ClipRRect 永远在场，空闲时只是
                          // 参数归零，不再按 p 切换树形导致首页/书库整棵重挂。
                          // 播放页展开时底层页面像 iOS 叠卡一样微微缩小，顶部
                          // 带一道圆角，露出后面的黑色景深。圆角跟 p 单调长出来，
                          // 收起时同路收回去。
                          final double underRadius =
                              18 *
                              Curves.easeOutCubic.transform(
                                p.clamp(0.0, 1.0),
                              );

                          return Offstage(
                            offstage: _layerStack.length > 1 ||
                                (_topLayer != _Layer.nowPlaying &&
                                    hideUnder &&
                                    !movingLayer &&
                                    !edgeUnder),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Transform.scale(
                                  scale: scale,
                                  alignment: Alignment.center,
                                  child: Transform.translate(
                                    offset: Offset(edgeShift, 0),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.vertical(
                                        top: Radius.circular(underRadius),
                                      ),
                                      clipBehavior: underRadius > 0.5
                                          ? Clip.antiAlias
                                          : Clip.none,
                                      child: child!,
                                    ),
                                  ),
                                ),
                                if (dim > 0.001)
                                  IgnorePointer(
                                    child: ColoredBox(
                                      color: Colors.black.withValues(alpha: dim),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                        child: TickerMode(
                          enabled: !hideUnder,
                          // 底部内距不再在这里“缩视口”：各页自己的滚动内容已经用
                          // calculateBottomInset(measured: bottomClusterHeight) 让出了
                          // 底栏高度。这里再缩一次 = 双重预留，视口底部会把内容直角
                          // 切掉，留下一条空带（就是那条“分割线”）。
                          child: NotificationListener<ScrollNotification>(
                            onNotification: _onPageScroll,
                            child: RepaintBoundary(
                              child: _buildCurrentView(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // 浏览 / 详情层：渲染在常驻底栏 + 迷你播放条**之下**（问题 #7），
                // 这样详情页滚动时底栏照样可见，也能接住下滑折叠。
                //
                // 唯一可能混进来的层是播放页：它被浏览层压在下面时（P0-1，
                // 例如从播放页点进搜索）必须回到这里、按真实栈序渲染，否则
                // 它会反盖在搜索页和底栏之上。
                for (final entry in _layerStack)
                  if (entry.layer != _Layer.nowPlaying || !npCoversDock)
                    _layerSlot(
                      context,
                      entry,
                      key: entry.layer == _Layer.nowPlaying ? _npSlotKey : null,
                    ),
              ],
            ),
          ),
        ),
        // 底部悬浮控制台 (Mini播放条 + 水滴Dock)
        // 位置很关键：必须排在所有覆盖层（尤其播放页）**之前**。底栏现在是
        // 「一直画着、只断输入」，若仍排在播放页之后，就会盖在播放页上。
        // 底栏簇（迷你条 + Dock）常驻：以前用 if (showBottomBars) 直接卸载，
        // 收起播放页那一刻三块 GlassContainer、跑马灯、均衡器集体重挂。
        // 但只把「重挂」改掉还不够 —— 见下面为什么连隐藏都不行。

        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: AnimatedBuilder(
            animation: _dockLiftEntries,
            // Search 层把整个底栏簇上抬 58dp，逐帧与搜索转场 / 边缘跟手 / 详情
            // 页进出场同频；用纯 GPU Transform.translate 避免每帧重排 Stack。
          // 胶囊的左右/距底边距由 _buildBottomDock 自己按 MeiloSkin 给，
          // 外层不再叠 Padding，否则边距翻倍。
          // MeasureSize 把「Dock + 迷你播放条 + 安全区」的真实高度回填到
          // AppState，三页的底部留白用实测值算，换分辨率/换机型都不会再遮挡。
          // 同样不能「隐藏」：Visibility 的隐藏等价于 Opacity(0)，照样跳过
          // 子树绘制。底栏那三块玻璃是 BackdropFilter，一旦停画就没有缓存，
          // 收起落地那一帧要重新采样整屏背景做高斯模糊 —— 正是 55–62ms 尖峰
          // 的另一半（与首页无关：换成设置页做底，尖峰一模一样）。
          // 改成只断输入，画面一直画着：层级在播放页之下，被不透明页面盖住。
          // 三块玻璃（迷你条 / 底栏药丸 / 搜索圆钮）共用**一次**背景读取。
          // 库的文档写得很直白：premium 玻璃每个面每帧两次整屏拷贝（模糊 +
          // 折射），三个面就是六次；同一组里模糊与霜层只做一次，只剩折射各算
          // 各的。三者互不重叠（普通态上下两行、紧凑态左右同排），满足
          // 「玻璃看不见玻璃」的前提。Skia（模拟器）下该组是空操作。
          child: AnimatedBuilder(
            // 底栏的显隐/回弹跟着播放页弹簧与上层边缘右滑逐帧算：主 build
            // 不随 `_playEnter` / `_edgeSwipeProgress` 重建，写死在外层会拿到旧值。
            animation: _bottomBarVisibilityAnim,
            child: TickerMode(
              // 被播放页 / 键盘挡住时连 Ticker 一起停：跑马灯、均衡器、
              // 玻璃形变都不该在看不见的地方继续烧帧。
              enabled: showBottomBars,
              child: GlassBackdropGroup(
                child: IgnorePointer(
                  ignoring: !showBottomBars,
                  child: MeasureSize(
                    onChange: (size) {
                      // live 高度：只喂下载胶囊的 `bottom`（它必须跟着真实高度走，
                      // 收折那 320ms 里才不会悬在半空）。
                      _liveBottomClusterPx = size.height;
                      // 形变/子页退场途中只记账不广播，落地由
                      // [_onMorphStatus] / [_onNavHideStatus] 补一次。
                      if (_dockMorph.isAnimating || _navHide.isAnimating) {
                        return;
                      }
                      if (_inSubpage) return;
                      // 收折态量到的是 68dp 的紧凑高度：**不**写回内容页的留白。
                      // 写回去等于「一折叠，三页的底部留白跟着缩 50dp」，内容不足
                      // 一屏的短列表会被弹回顶部（P2-1）。留白恒按展开态预留。
                      if (_dockCompact) return;
                      _bottomClusterPx = size.height;
                      _state.markBottomClusterHeight(size.height);
                    },
                    child: SafeArea(
                      top: false,
                      // 底栏恒为悬浮胶囊，底部安全区一律让开。
                      bottom: true,
                      child: _CachedTree(
                        // 只盯结构变化：底栏的字幕、封面、下载角标、选中态都
                        // 不是「每 200ms 变一次」的量。绑在 _state 上等于每
                        // 200ms 重建一次三块玻璃 + 跑马灯（Issue #9）。
                        listenable: _state.structuralChanges,
                        active: true,
                        // 同为子页的搜索与艺术家之间只移动胶囊，不重建整套玻璃。
                        inputs: (
                          isDark,
                          _tabIndex,
                          _inSubpage,
                          _has(_Layer.nowPlaying),
                          _palBook.isEmpty ? null : _pal,
                          skin.dockAutoCollapse,
                          skin.showDockLabels,
                          skin.letterSpacing,
                        ),
                        builder: () {
                          // 播放条在第一次播放后**常驻**：换集时 setEpisode 会把
                          // position 归零，若直接用它判断，播放条会先塌下去再弹出来
                          // （库的 AnimatedSize 300ms）—— 用户看到的「回缩再出现」。
                          // 播放条只属于「已经加载进库的那本书」：App 不再自带书目，
                          // 冷启动时 bookId 可能指向一本已经不存在的书，那会画出一条
                          // 空标题的幽灵播放条。
                          // 「上次听」常驻在底部播放条上（首屏那张座舱已撤）：
                          // 冷启动时断点书往往还没进内存库，但只要历史里还有它，
                          // 标题与封面就还在，播放条照样先立起来 —— 点它再走取表。
                          final active = _resumeId.isNotEmpty;
                          if (active) _hasPlayedOnce = true;
                          return _buildBottomDock(isDark, _hasPlayedOnce);
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
            builder: (context, child) {
              final p = _playEnter.value.clamp(0.0, 1.0);
              // 完全被播放页盖住（已落位、无拖拽、无动画）时才停止绘制；
              // 上层浏览页（如搜索页）正在退场或边缘右滑回到已落位播放页时，
              // 第一帧也立刻隐藏底栏，避免底栏在播放页上闪几帧。
              final bool npSettled =
                  _topLayer == _Layer.nowPlaying &&
                  !_closingPlay &&
                  !_draggingPlay &&
                  !_playEnter.isAnimating &&
                  _edgeSwipeProgress.value <= 0 &&
                  p >= 1.0;
              final bool returningToSettledNp =
                  _topLayer != _Layer.nowPlaying &&
                  _returningToNowPlaying &&
                  !_closingPlay &&
                  !_draggingPlay &&
                  p >= 0.95;
              final settled = npSettled || returningToSettledNp;
              // 收尾只用 Opacity 在 0.0 / 1.0 两端切换，RenderOpacity 在
              // 两端都短路（零 saveLayer、settled 时跳过绘制），既不会像
              // 半透明 Opacity（0 < alpha < 1）那样压出离屏 OpacityLayer
              // 让 BackdropFilter/GlassContainer 采不到背景，也不会像
              // Offstage 那样把 RenderBox 尺寸压成 0 —— 那会把 _capsuleKey
              // / _miniArtworkKey 挪到屏幕外，破坏下滑/关闭时的起点测量。
              final bool hideDock = settled || keyboardOpen;
              return IgnorePointer(
                ignoring: hideDock,
                child: Opacity(
                  opacity: hideDock ? 0.0 : 1.0,
                  child: child!,
                ),
              );
              },
            ),
            builder: (context, dockChild) {
              final double lift = _miniPlayerSearchBottom();
              // 位移只重绘底栏。为向上移动预留命中范围，不改变实际测量高度。
              return RepaintBoundary(
                child: Padding(
                  padding: const EdgeInsets.only(top: 58),
                  child: Transform.translate(
                    offset: Offset(0, -lift),
                    child: RepaintBoundary(child: dockChild!),
                  ),
                ),
              );
            },
          ),
        ),

        // 下载进度「就近可见」：只要有一个任务在跑，就在底栏上方浮一条细
        // 胶囊（所有 Tab 通用，包括设置页）。位置跟着底栏**实测**高度走，不写死
        // —— 换机型、迷你条紧凑态都不会压住东西；播放页盖上来时随底栏一起
        // 退出视野（showBottomBars）。
        //
        // 这里读的是 Shell 自己的 [_liveBottomClusterPx]，不是
        // [AppState.bottomClusterHeight]：后者现在恒为「展开态」高度（见
        // MeasureSize 里为什么不回填折叠态），拿它定位会让胶囊在收折后悬空
        // 一大截。合并 `_dockMorph` 一起听，形变中途也能逐帧跟上。
        ListenableBuilder(
          listenable: _downloadBadgeTaskEntries,
          builder: (context, _) {
            if (!showBottomBars || _returningToNowPlaying) {
              return const SizedBox.shrink();
            }
            final running = _downloads.tasks
                .where((task) => task.running)
                .toList(growable: false);
            if (running.isEmpty) return const SizedBox.shrink();
            // 只有下载进行中才跟随底栏与搜索抬升移动，动画帧不再反复遍历任务。
            return ListenableBuilder(
              listenable: _downloadBadgePositionEntries,
              child: Center(
                child: DownloadBadge(
                  task: running.first,
                  more: running.length - 1,
                  dark: isDark,
                  onTap: () => showDownloadTasksSheet(
                    context,
                    downloads: _downloads,
                    dark: isDark,
                  ),
                ),
              ),
              builder: (context, child) => Positioned(
                left: 0,
                right: 0,
                bottom:
                    (_liveBottomClusterPx > 0
                        ? _liveBottomClusterPx
                        : _state.bottomClusterHeight) +
                    _miniPlayerSearchBottom() +
                    8,
                child: child!,
              ),
            );
          },
        ),

        // 播放页只在「它压着栈顶」时渲染在底栏**之上**（问题 #7 / P0-1）：
        // 它是唯一该盖住底栏的层。有浏览层压上来时它已经回到下面的层栈里
        // （见上面 `npCoversDock` 那段），这里就只剩一枚空的 Stack。
        // 槽位本身常驻：打开/关闭播放页不会挪动 HUD 的下标。
        Positioned.fill(
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (npEntry != null && npCoversDock)
                _layerSlot(context, npEntry, key: _npSlotKey),
            ],
          ),
        ),

        // 取集表遮罩：闸门亮起、并且真的等过了 [_openingHudDelay] 才出现。
        if (_openingHudShown) _OpeningHud(title: _openingTitle),

        // 全局 Toast 已经搬到 MaterialApp.builder 的顶层（见那里的注释）：
        // 它必须盖在设置页 / 液态预览这类全屏路由和全部底部抽屉之上，
        // 而 Shell 只是 home 这一条路由的内容，挂在这里就永远被它们盖住。
      ],
    );

    // 返回键统一在 Shell 收口：覆盖层全都挂在同一条路由上，若每层自己挂
    // PopScope(canPop:false)，每一个都会收到 onPopInvoked —— 按一次返回会把
    // 两层一起关掉。栈空时 canPop 交回 true，返回键照常退出 App。
    // 退让次序写在 [resolveBackTarget] 里（纯函数，单测钉住）：
    // 覆盖层 → 设置二级板块 → 非首页 Tab 回首页 → 退出 App。
    // 少最后一档之前的任何一档，都会让用户在界面上按返回、App 直接消失。
    final back = resolveBackTarget(
      hasLayer: _layerStack.isNotEmpty,
      // 设置是第 3 个 Tab（首页插到第 0 位后整体 +1）。
      settingsDeep: _tabIndex == 3 && _settingsDeep,
      tabIndex: _tabIndex,
    );
    return PopScope(
      canPop: back == BackTarget.exitApp,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        switch (back) {
          case BackTarget.closeLayer:
            _closeTopLayer();
          case BackTarget.closeSettingsDeep:
            _settingsKey.currentState?.closeDeepPage();
          case BackTarget.backToHome:
            // 首页是第 0 位：从发现/书库/设置按返回先回首页，再按一次才退出。
            // （早先回的是「发现」，但首页插到第 0 位后，停在发现页按返回会
            // 变成对自己 _onTabSelected(1) —— 只是滚回顶部，永远退不出 App。）
            _onTabSelected(0);
          case BackTarget.exitApp:
            break;
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        // 状态栏必须是透明的：默认 overlay style 在浅色下会压一条 25% 黑纱
        // （实拍采样 191,191,191），整屏白底被切掉一条 —— 上游 MeiloX 是
        // enableEdgeToEdge，内容一直顶到状态栏底下。深色下这条纱看不出来，
        // 所以只有在浅色模式才暴露。
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: isDark
              ? Brightness.light
              : Brightness.dark,
        ),
        // 在需要自采样的渲染后端，订阅背景的玻璃面共享同一张纹理。
        child: skiaGlassNeedsSampling
            ? SkiaGlassSampler(
                backgroundKey: _pageBgKey,
                enabled: sampleBottomGlass,
                child: content,
              )
            : content,
      ),
    );
  }

  /// 覆盖层槽位：只让栈顶那层 layout/paint 并接收输入，其余层用 Offstage
  /// 保住 State（搜索结果、滚动位置）但不重绘、不跑动画。
  ///
  /// 外层那个 opaque 的 GestureDetector 是必需的：覆盖层背景透明（好让下层
  /// 极光透上来），不铺这一层吃掉空白处的点击，事件会继续往下命中到发现/
  /// 书库页 —— 「点暂停却重新起播」就是这么来的。
  /// 每个覆盖层对应的页面。抽出来是为了让 build 能按**真实栈序**渲染覆盖层：
  /// 之前写死渲染顺序（allBooks…nowPlaying），栈顶一变绘制顺序不变，做进出场
  /// 过渡时「下面那层」会盖住正在滑入/滑出的那层。按栈序渲染，绘制顺序 = 栈序。
  Widget _overlayChild(BuildContext context, _LayerEntry entry) {
    switch (entry.layer) {
      case _Layer.allBooks:
        return GlassBackdropGroup(
          child: AllBooksView(
            books: HomeFeed.cached?.ranked ?? const [],
            coverOf: (id) =>
                _state.book(id)?.cover ?? HomeFeed.coverOf(id) ?? '',
            totalOf: (book) => book.episodesCount,
            onOpenBook: _openBook,
            activeBookId: _state.bookId,
            playing: _state.playing,
            onClose: () => _closeEntry(entry),
          ),
        );
      case _Layer.customPlaylist:
        final id = entry.payload as String?;
        if (id == null) return const SizedBox.shrink();
        return CustomPlaylistPage(
          key: ValueKey<String>('layer-custom-playlist-$id'),
          playlistId: id,
          state: _state,
          onOpenBook: _openBook,
          onClose: () => _closeEntry(entry),
        );
      case _Layer.playlist:
        final pl = entry.payload as MusicPlaylist?;
        if (pl == null) return const SizedBox.shrink();
        return MusicPlaylistPage(
          key: ValueKey((pl.source, pl.id, pl.mid)),
          playlist: pl,
          state: _state,
          onOpenBook: _openBook,
          onClose: () => _closeEntry(entry),
          onDownloadAll: _downloadAllSongs,
          onAccountFavorite: _favoritePlaylistToAccount,
        );
      case _Layer.album:
        final al = entry.payload as MusicPlaylist?;
        if (al == null) return const SizedBox.shrink();
        return AlbumPage(
          key: ValueKey((al.source, al.id, al.mid)),
          playlist: al,
          state: _state,
          onOpenBook: _openBook,
          onClose: () => _closeEntry(entry),
          onDownloadAll: _downloadAllSongs,
          onAccountFavorite: _favoriteAlbumToAccount,
          onOpenArtist: (row) => _openArtistPage(row, fromEntryId: entry.id),
        );
      case _Layer.artist:
        final ar = entry.payload as MusicSearchRow?;
        if (ar == null) return const SizedBox.shrink();
        return ArtistPage(
          key: ValueKey((ar.source, ar.id)),
          row: ar,
          state: _state,
          onOpenBook: _openBook,
          onOpenPlaylist: (pl) => _openPlaylist(pl, fromEntryId: entry.id),
          onClose: () => _closeEntry(entry),
          onAccountFavorite: _favoriteArtistToAccount,
          onOpenArtist: (row) => _openArtistPage(row, fromEntryId: entry.id),
          onDownloadAll: _downloadAllSongs,
          onSearchArtist: (name) => _openSearch(seed: name),
          onSearchSong: (query) => _openSearch(seed: query),
        );
      case _Layer.musicList:
        final ml = entry.payload as MusicListRequest?;
        if (ml == null) return const SizedBox.shrink();
        return MusicListPage(
          request: ml,
          state: _state,
          onOpenBook: ml.kind == MusicListKind.favoriteBooks
              ? _openBookFromLibrary
              : _openBook,
          onOpenHistory: _openEpisode,
          onOpenPlaylist: (pl) => _openPlaylist(pl, fromEntryId: entry.id),
          onOpenArtist: (row) => _openArtistPage(row, fromEntryId: entry.id),
          onOpenCustomPlaylist: (id) =>
              _openCustomPlaylistPage(id, fromEntryId: entry.id),
          localMusicStore: _localMusic,
          downloadedLibraryStore: _downloadedLibrary,
          onPlayLocalTracks: _playLocalTracks,
          onPlayDownloadedTracks: _playDownloadedTracks,
          onImportLocalFiles: _importLocalFiles,
          onClose: () => _closeEntry(entry),
        );
      case _Layer.search:
        return MusicSearchView(
          key: ValueKey<String>('search-layer-${entry.id}'),
          state: _state,
          onOpenBook: _openBook,
          onOpenPlaylist: (pl) => _openPlaylist(pl, fromEntryId: entry.id),
          onOpenArtist: (row) => _openArtistPage(row, fromEntryId: entry.id),
          initialQuery: _searchSeed,
          initialKind: _searchKind,
          initialBookSurface: _searchBookSurface,
          bookSurface: (ctx, keyword, pickKeyword) => BookSearchSurface(
            key: _bookSearchKey,
            keyword: keyword,
            state: _state,
            onOpenBook: _openBook,
          onPickKeyword: pickKeyword,
          onOpenRemote: _openBiliBook,
          mfHub: _mfHub,
        ),
          onRefreshBookSurface: () =>
              _bookSearchKey.currentState?.refresh() ?? Future<void>.value(),
          biliSearcher: (kw, order) =>
              (_biliCatalog ??= BiliCatalog(HttpClient())).searchVideos(
                kw,
                limit: 120,
                maxPages: 4,
                budget: const Duration(milliseconds: 2500),
                order: order,
              ),
          onOpenRemote: _openBiliBook,
          localMusicStore: _localMusic,
          onOpenCustomPlaylist: (id) =>
              _openCustomPlaylistPage(id, fromEntryId: entry.id),
          onPlayLocalTracks: _playLocalTracks,
          handleSystemBack: false,
          onClose: () => _closeEntry(entry),
        );
      case _Layer.nowPlaying:
        return PlayerSheetTransition(
          progress: _playEnter,
          source: _sheetFrom,
          target: Offset.zero & MediaQuery.sizeOf(context),
          // 松手后的弹簧期间也保持跟手轨迹，落位完成才切回展开轨迹。
          interactiveDrag: _draggingPlay || _playSettleInteractive,
          backdrop: _playerBackdropFor(context),
          background: ModeScope.of(context) == AppMode.music
              ? ListenableBuilder(
                  // 只盯结构变化（切歌/播停/静态开关），不随 200ms 进度流每帧重建底图。
                  listenable: _state.structuralChanges,
                  builder: (context, _) {
                    // 播放页背景只认 skin.playerBackground：与全局主题分开，
                    // 且与 now_playing.dart 里的静止态渲染同一个 widget，
                    // 交接那一帧不会有任何色差或硬切。
                    final bgSkin = SkinScope.maybeOf(context) ?? _fallbackSkin;
                    return NowPlayingBackdrop(
                      mode: bgSkin.playerBackground,
                      coverUrl: _coverUrlFor(_state.bookId),
                      palette: _pal,
                      playing: _state.playing && _has(_Layer.nowPlaying),
                      staticMode: _state.meshStatic,
                      // 音乐模式用取色板算出的深色兜底：加载/展开瞬间不再闪灰幕。
                      fallbackColor: playerBackdropColor(_pal, dark: true),
                    );
                  },
                )
              : null,
          childOwnsContentFade: ModeScope.of(context) == AppMode.music,
          reduced: Motion.reduced(context),
          child: DeferredRebuild(
            // 只盯结构变化：播放页的进度条自己订 positionListenable，
            // 整页树不再随 200ms 上报重建（Issue #9）。
            listenable: _state.structuralChanges,
            defer: playerSheetAnimating,
            builder: (context) => ModeScope.of(context) == AppMode.music
                ? NowPlaying(
                    key: _musicPageKey,
                    state: _state,
                    player: _player,
                    palette: _pal,
                    dark: true,
                    onClose: () => _closeEntry(entry),
                    // 音乐 / B 站复用播放页自己的换源或音质表；听书走
                    // showFailoverSheet 跨源替换（Task 31）。
                    onOpenSourceSheet: _openFailoverForCurrent,
                    onOpenFailover: _openFailoverForCurrent,
                    onDownloadCurrent: _downloadCurrentEpisode,
                    onSearchArtist: (name) =>
                        _openSearch(seed: name, kind: MusicSearchKind.artist),
                    // 多回目（B 站分 P / 有声书）在音乐播放页也能开选集直接跳段，
                    // 不再只能靠「下一首」一个个挪。
                    onOpenEpisodes: () => showEpisodeSheet(
                      context: context,
                      state: _state,
                      onPick: (i) => _player.jumpTo(i),
                      player: _player,
                      downloads: _downloads,
                      dark: MeiloSkin.sheetDark(context),
                    ),
                    sheetProgress: _playEnter,
                    showBackground: false,
                    manageImmersive: false,
                    sheetContainerSource: _sheetFrom,
                    sheetArtworkSource: _sheetArtworkFrom,
                    sheetInteractiveDrag:
                        _draggingPlay || _playSettleInteractive,
                    onSheetDragStart: _onNowPlayingDragStart,
                    onSheetDragUpdate: _onPlayDragUpdate,
                    onSheetDragEnd: (d) => _finishPlayDrag(
                      velocityY: d.velocity.pixelsPerSecond.dy,
                    ),
                    onSheetDragCancel: _cancelPlayDrag,
                  )
                : PlayView(
                    state: _state,
                    player: _player,
                    palette: _pal,
                    downloads: _downloads,
                    onLikeSong: _likeSongToAccount,
                    handleSystemBack: false,
                    onOpenEpisodes: () => showEpisodeSheet(
                      context: context,
                      state: _state,
                      onPick: (i) => _player.jumpTo(i),
                      player: _player,
                      downloads: _downloads,
                      dark: MeiloSkin.sheetDark(context),
                    ),
                    onClose: () => _closeEntry(entry),
                    onSheetDragStart: _onNowPlayingDragStart,
                    onSheetDragUpdate: _onPlayDragUpdate,
                    onSheetDragEnd: (d) => _finishPlayDrag(
                      velocityY: d.velocity.pixelsPerSecond.dy,
                    ),
                    onSheetDragCancel: _cancelPlayDrag,
                  ),
          ),
        );
    }
  }

  /// 当前曲目的「换源」统一入口（播放页音源行 / 错误横幅 / 听书源名胶囊共用）。
  ///
  /// 音乐与 B 站由 NowPlaying 自己开 `_openQualityMenu` / `_openBiliSourceMenu`，
  /// 这里只在听书（非音乐 rid）时弹出 showFailoverSheet 做跨源替换 —— 逻辑与
  /// lib/ui/play.dart 的 `_failoverAction` 一致：先换 rid，再 invalidate 路由，
  /// 最后 retry（showFailoverSheet 内部已收口这三步）。
  Future<void> _openFailoverForCurrent() async {
    if (!mounted) return;
    final epIndex = _state.epIndex;
    final book = _state.book(_state.bookId);
    if (book == null || epIndex < 1 || epIndex > book.episodes.length) {
      showToast('当前没有可换源的书目');
      return;
    }
    // 音乐（含老历史里 rid 为空的单曲）和 B 站都由 NowPlaying 自己开音质/换源
    // 表；落到这里的音乐点击会误弹听书的 showFailoverSheet，必须在宿主侧挡住。
    final ep = book.episodes[epIndex - 1];
    final sourceId = RemoteBook.sourceOfLocalId(book.id);
    final isMusic = MusicPlatform.fromRid(ep.rid) != null ||
        (sourceId != null &&
            MusicPlatform.tryOf(sourceId) != null &&
            (book.total <= 1 || book.episodes.length <= 1));
    final isBili = ep.rid.startsWith('bili:') || sourceId == RemoteBook.bili;
    if (isMusic || isBili) return;
    HapticFeedback.selectionClick();
    await showFailoverSheet(
      context: context,
      state: _state,
      player: _player,
      book: book,
      epIndex: epIndex,
      // 抽屉的深浅跟主题走（P0-4）：早先写死 true，浅色主题下也会弹出一张
      // 全黑的换源表，和播放页/底栏的白玻璃完全不像同一个 App。
      dark: MeiloSkin.sheetDark(context),
    );
  }

  /// 下载当前正在播的这一集（音乐单曲 / 听书单回）。
  ///
  /// 已缓存就只提示，不重复排队；否则交给 [DownloadManager.startSingle]，
  /// 它内部按 `bookId#rid` 作为任务键，不会覆盖整本下载任务的进度。
  Future<void> _downloadCurrentEpisode() async {
    final state = _state;
    final book = state.book(state.bookId);
    final ep = state.episode(state.bookId, state.epIndex);
    if (book == null || ep == null || ep.rid.isEmpty) {
      showToast('当前没有可下载的内容');
      return;
    }
    final rid = ep.rid;
    final title = ep.displayTitle.isEmpty ? book.title : ep.displayTitle;
    if (await _downloads.episodeCached(book.id, rid)) {
      showToast('当前内容已下载');
      return;
    }
    unawaited(_downloads.startSingle(bookId: book.id, rid: rid, title: title));
    showToast('已加入下载队列 · $title');
  }

  /// 一个层在 Stack 里的槽位：套好滚动监听（播放页除外）再交给 [_overlaySlot]。
  ///
  /// 播放页单独一路：它自己管滚动（歌词、曲目表），也不该驱动底栏收折
  /// （[_onPageScroll] 在播放页在场时本来就直接返回）。
  Widget _layerSlot(BuildContext context, _LayerEntry entry, {Key? key}) {
    // 播放页依赖实时手势和窗口，全书页由宿主传入当前播放状态。
    // 其他页面的构造参数在入栈时确定，复用 Widget 并保留它自己的订阅。
    final page = switch (entry.layer) {
      _Layer.nowPlaying || _Layer.allBooks => _overlayChild(context, entry),
      _ => entry.page ??= _overlayChild(context, entry),
    };
    final Widget child = entry.layer == _Layer.nowPlaying
        ? page
        : NotificationListener<ScrollNotification>(
            onNotification: _onPageScroll,
            child: page,
          );
    return _overlaySlot(entry, child, key: key);
  }

  Widget _overlaySlot(_LayerEntry entry, Widget child, {Key? key}) {
    // 屏幕宽度 / 减弱动效在槽位 build 时各取一次，逐帧 AnimatedBuilder 闭包复用；
    // 过去是在每帧的 builder 里反复调用 MediaQuery / InheritedTheme 查找。
    final screenWidth = MediaQuery.sizeOf(context).width;
    final reducedMotion = Motion.reduced(context);
    final layer = entry.layer;
    final int idx = _layerStack.indexWhere((e) => e.id == entry.id);
    final int topIdx = _layerStack.length - 1;
    final bool isTopNow = _topEntry?.id == entry.id;
    final bool isClosing = _closingEntryIds.contains(entry.id);

    // 次级全屏页（播放页除外）套左边缘跟手返回。手势热区只有 24dp 窄条，
    // 页面中部完全交给 AppleSwipeTrackRow / SnapRow 自己的横滑。
    final Widget swipeChild = layer == _Layer.nowPlaying
        ? child
        : IosEdgeSwipeBack(
            enabled: isTopNow && !isClosing && layer != _Layer.nowPlaying,
            onProgressChanged: (p) {
              if (!mounted) return;
              _edgeSwipeEntryId = p > 0 ? entry.id : null;
              _edgeSwipeProgress.value = p;
              // 拖动的是最底层浏览页（下方直接是根 Tab，而非播放页或另一层浏览页）
              // 时，让底栏随左边缘手势进度同步露出，松手后不再滞后起跑。
              final bool revealsRootTab =
                  idx == 0 && !(_tabIndex == 3 && _settingsDeep);
              if (revealsRootTab && !reducedMotion) {
                if (_navHide.isAnimating) _navHide.stop();
                _navHide.value = (1.0 - p).clamp(0.0, 1.0);
              }
            },
            onDismiss: () {
              final bool revealsRootTab =
                  idx == 0 && !(_tabIndex == 3 && _settingsDeep);
              _edgeSwipeEntryId = null;
              _edgeSwipeProgress.value = 0;
              // 不做二次退场动画：拖动跟手已经滑到边缘外，直接摘层。
              _closeEntry(entry, animate: false);
              if (revealsRootTab && !_dockCompact && _bottomClusterPx > 0) {
                _state.markBottomClusterHeight(_bottomClusterPx);
              }
            },
            child: child,
          );

    // 进场/退场只作用在「正在动的那一层」上：与 IosEdgeSwipeBack 同一套
    // Cupertino 全宽推入（问题 #17），不再用 28dp 的淡入滑移。退场反向。
    // 其它层保持 1.0 不动，避免多层同时变形。
    // 包装层保持不变，切换动画目标时不能销毁被覆盖页面的 State。
    //
    // 位移进度由动画局部更新，重绘边界放在位移内侧，复用页面绘制结果。
    final cachedSwipeChild = RepaintBoundary(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: swipeChild,
      ),
    );
    // static const：18dp 左缘线性渐变阴影条，与 IosSubpageStack /
    // IosEdgeSwipeBack 同一观感；零全屏高斯模糊，零每帧对象重建。
    const shadowBoxDecoration = BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: <Color>[Color(0x00000000), Color(0x47000000)],
      ),
    );
    final content = AnimatedBuilder(
      animation: isTopNow && layer != _Layer.nowPlaying
          ? _layerEnter
          : const AlwaysStoppedAnimation<double>(1),
      child: cachedSwipeChild,
      builder: (context, inner) {
        final animate = entry.id == _animEntryId && !reducedMotion;
        final t = animate ? _layerEnter.value : 1.0;
        // 阴影和页面共享平移，避免每帧修改 Positioned.left 触发 Stack 布局。
        return Transform.translate(
          offset: Offset((1 - t) * screenWidth, 0),
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              inner!,
              Positioned(
                left: -kLayerPushShadowBlur,
                top: 0,
                bottom: 0,
                width: kLayerPushShadowBlur,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: 1 - t,
                    child: const DecoratedBox(decoration: shadowBoxDecoration),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    // 视差只改外层的位移和遮罩。焦点与时钟只在切换可见性时更新。
    Widget page({required bool visible}) => ExcludeFocus(
      excluding: !visible || isClosing,
      child: TickerMode(
        enabled: visible && (!isClosing || layer == _Layer.nowPlaying),
        child: IgnorePointer(
          ignoring: !visible || isClosing,
          child: content,
        ),
      ),
    );
    late final visiblePage = page(visible: true);
    late final hiddenPage = page(visible: false);
    // 栈顶在进场/退场时，它**下面那一层**也要一起显示：否则过渡期会先露出
    // 更底下的 Tab 页（例：从歌单进播放页，收起时先闪一下「首页」才跳回歌单）。
    // 边缘跟手返回时同理：紧挨栈顶下面那一层要露出来做视差。
    // 两套进度都要跟：普通层用 _layerEnter，播放页用自己的弹簧 _playEnter；
    // 且必须放进 AnimatedBuilder 里实时算 —— 主 build 不随弹簧每帧重建，
    // 写在 build 顶部会一直拿旧值（下面层就永远不显示）。
    // key 不能省：Stack 的 children 是按位置配对的，从搜索页点开歌单/榜单时
    // 那一层插在搜索层前面，后面的槽位整体位移一格，Element 认成换了 widget
    // → 搜索页 State 重建，搜索词/结果/滚动位置全丢。带 key 后按 key 配对。
    // 播放页额外带一枚 GlobalKey（[_npSlotKey]）：它要在「底栏之上」与
    // 「底栏之下的层栈」两处之间搬迁，靠 GlobalKey 才能保住 State（P0-1）。
    return Positioned.fill(
      key: key ?? ValueKey<int>(entry.id),
      child: AnimatedBuilder(
        // 只有栈顶的直接下层需要跟随视差；深层页保留状态但不监听每帧进度。
        animation: idx == topIdx - 1
            ? _layerParallaxEntries
            : const AlwaysStoppedAnimation<double>(1),
        builder: (context, _) {
          final bool animatingTop =
              (_animEntryId == _topEntry?.id && _layerEnter.value < 1) ||
              (_topLayer == _Layer.nowPlaying &&
                  (_playEnter.isAnimating ||
                      _draggingPlay ||
                      _playEnter.value < 0.999));
          final double edgeP = _edgeSwipeProgress.value.clamp(0.0, 1.0);
          final bool edgeSwiping =
              edgeP > 0 && _edgeSwipeEntryId == _topEntry?.id && !isTopNow;
          final bool show =
              isTopNow || ((animatingTop || edgeSwiping) && idx == topIdx - 1);

          // 下层视差：边缘返回期间按跟手进度右移；普通层推入/退场时，紧挨
          // 栈顶下面那层跟着向左让出 25% 并轻微压暗（Cupertino push 的标准
          // 观感，问题 #17）。
          //
          // 注意：包装链必须**恒定存在**，只切换参数，不能「有视差时套一层
          // Stack、没视差时直接给 inner」—— 那会在层变成下层的瞬间改变树形，
          // 把被盖住的搜索页整棵重挂（搜索词/结果全丢）。
          double underShift = 0;
          double underDim = 0;
          if (show && edgeSwiping && edgeP > 0) {
            underShift = edgeSwipeUnderlayShift(edgeP, screenWidth);
            underDim = 0.14 * (1 - edgeP);
          } else if (show &&
              !isTopNow &&
              _topLayer != _Layer.nowPlaying &&
              _animEntryId == _topEntry?.id &&
              !reducedMotion) {
            final double topT = _layerEnter.value;
            if (topT < 1) {
              underShift = -screenWidth * 0.25 * topT;
              underDim = 0.10 * topT;
            }
          }
          final clipSearch = show &&
              layer == _Layer.search &&
              idx == topIdx - 1 &&
              _topLayer == _Layer.artist &&
              !(edgeSwiping && animatingTop);
          final Widget shown = Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Transform.translate(
                offset: Offset(underShift, 0),
                child: show ? visiblePage : hiddenPage,
              ),
              if (underDim > 0.001)
                IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: underDim),
                  ),
                ),
            ],
          );
          // 视差更新时不把更下层的背景和已覆盖的页面一同标脏。
          return RepaintBoundary(
            child: Offstage(
              offstage: !show &&
                  !(_topLayer == _Layer.nowPlaying && idx == topIdx - 1),
              child: ClipRect(
                clipBehavior: clipSearch ? Clip.hardEdge : Clip.none,
                clipper: clipSearch
                    ? _SearchRevealClipper(
                        edgeSwiping ? edgeP : 1 - _layerEnter.value,
                      )
                    : null,
                child: shown,
              ),
            ),
          );
        },
      ),
    );
  }

  // 底部悬浮控制台：左右各让 dockSide，高度由 _MeiloDock 自己给。
  //
  // 搜索圆钮不再由父级摆出来：MeiloDock 内部把它画成与底栏同材质、同高度的
  // 独立圆钮（源码 GlasmioFloatingSearch 的 NavigationBarSurfaceHeight），
  // 间距由 MeiloDock 自己留，父级只负责整条的定位与两侧留白。
  // 布局：MiniPlayerCapsule（有播放时）→ 8dp 缝 → 这条底栏。
  Widget _buildBottomDock(bool isDark, bool hasPlayed) {
    final skin = _skinOf(context);

    // 底栏恒为悬浮胶囊：左右各让 dockSide、距底 dockBottom。
    final padding = EdgeInsets.only(
      left: MeiloSkin.dockSide,
      right: MeiloSkin.dockSide,
      bottom: MeiloSkin.dockBottom,
    );

    // 没有迷你条时把形变进度钉死在 0：下面 [hasPlayed] 为假会提前返回，
    // 只交出一条底栏 —— 若仍把 live 的 [_dockMorph] 传进去，滚动照样把它
    // 收成一枚圆，一行里只剩「左 home 圆 + 右搜索圆」，中间空一块，两枚
    // 孤圆还压在内容上（2026-11-03 首页实拍）。紧凑态的前提是「有迷你条
    // 可以并进同一行」，没有迷你条时收缩是净损失。
    final morph =
        dockScrollAllowed(miniPlayerVisible: hasPlayed && skin.dockAutoCollapse)
        ? _dockMorph
        : const AlwaysStoppedAnimation<double>(0);
    final dock = _MeiloDock(
      index: _tabIndex,
      dark: isDark,
      fixed: false,
      showLabels: skin.showDockLabels,
      morph: morph,
      onExpand: () {
        HapticFeedback.selectionClick();
        // 记住这次是用户手动摊开的：列表往往还在惯性滑行，后续惯性帧
        // 不允许再把底栏收回去（问题 #16）。
        _dockManuallyExpanded = true;
        _dockExpandDragStartPixels = null;
        _dockTo(false);
      },
      // 底栏 label 是 10dp 小字，字间距按比例缩到 0.8 倍，
      // 拉到 1.4sp 也不会把四个 Tab 的文字挤糊或拉散。
      tracking: skin.letterSpacing * 0.8,
      onSelected: _onTabSelected,
      // 底栏染色只认「当前正在听/看的这本」的调色板：_palBook 为空说明
      // 冷启动还没任何封面，那时保持中性玻璃（否则会拿 fallback 的朱红
      // 给整条底栏染成粉板）。
      palette: _palBook.isEmpty ? null : _pal,
      onSearch: () {
        HapticFeedback.selectionClick();
        // 复用 Shell 现有的搜索入口，不另造路由。
        _openSearch();
      },
      // navHide 过渡中 MeiloDock 被包在分数 Opacity 里：让它按同一进度
      // 把玻璃降档，静止态（h == 0）仍是 premium。
      hide: _navHide,
    );

    if (!hasPlayed) {
      return AnimatedBuilder(
        animation: _navHide,
        child: dock,
        builder: (context, child) {
          final h = _navHide.value.clamp(0.0, 1.0);
          if (h >= 0.999) return const SizedBox.shrink();
          return ClipRect(
            clipBehavior: h <= 0.001 ? Clip.none : Clip.hardEdge,
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: (1.0 - h).clamp(0.0, 1.0),
              child: Padding(
                padding: padding,
                child: Opacity(
                  opacity: (1.0 - h).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(0, 14 * h),
                    child: child,
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    // 迷你条与底栏是同一条控制台的**两态**（照 MeiloX 实机）：
    // 普通态 = 迷你条独占一行 + 满宽四格；下翻到一定程度后四格收成一枚圆，
    // 迷你条滑进同一行居中 —— 「左圆 + 迷你条 + 右搜索圆」一行同中心线，
    // 整簇从 118 矮到 **50**（导航栏自己也从 60 收到 50，见 MeiloDock 里的
    // `dockHeight` 形变；2026-11-23 YG：「合并也变成 50，就是导航栏缩小成和
    // 播放条一样高的」）。
    //
    // 几何上有两件事在动：容器高度、胶囊的左右边界。胶囊恒为 50 高
    // （`dockMiniHeight`）且恒贴容器顶端；合并态行高就是 50，贴顶即与两颗
    // 50 的圆同高；底栏恒贴容器底端 —— 容器一收，两者自然落到同一行。
    //
    // 胶囊提到形变外面：形变只改外壳几何（Positioned 的左右边界与容器高度）。
    // 这棵树里**唯一**跟着进度走的是「下一首」那颗键 —— 它自己挂着
    // `ValueListenableBuilder` 订阅 [_dockMorph]，所以胶囊本身可以是同一个
    // widget 实例（`AnimatedBuilder.child`），Flutter 会整棵跳过它的 update，
    // 320ms 里不会再跑一遍封面解码、玻璃配方和文字排版（2026-10-29 报的
    // 「点展开和缩放都很卡」就是这么消掉的）。
    final capsule = RepaintBoundary(
      // 展开动画的起点：播放页从这颗胶囊「长」出来，边界靠这个 key 量。
      // 顺手把它独立成一层：播放页形变时底下的胶囊不用每帧重栅格化。
      key: _capsuleKey,
      child: MiniPlayerCapsule(
        artworkKey: _miniArtworkKey,
        state: _state,
        bookId: _resumeId,
        // 必须传派生自 `c * (1 - h)` 的 [_miniCompact]（自动收起关闭时钉死 0）：
        // 进出子页与边缘右滑返回时，按钮显隐与胶囊外框宽度严格同步。
        compact:
            dockScrollAllowed(
              miniPlayerVisible: hasPlayed && skin.dockAutoCollapse,
            )
            ? _miniCompact
            : const AlwaysStoppedAnimation<double>(0),
        sheetProgress: _has(_Layer.nowPlaying)
            ? _playEnter
            : const AlwaysStoppedAnimation<double>(0),
        onVerticalDragStart: _onMiniDragStart,
        onVerticalDragUpdate: _onPlayDragUpdate,
        onVerticalDragEnd: (d) =>
            _finishPlayDrag(velocityY: d.velocity.pixelsPerSecond.dy),
        onVerticalDragCancel: _cancelPlayDrag,
        // 比导航栏矮一档（50 vs 60）：同一行里它该是次级控件，不是第二根底栏。
        // 封面 32 = 50 × 0.64，与 44 条上 28 的比例同口径（0.636），上下各留 9dp；
        // 左内距由 `miniCoverInset` 按左端半圆反解（≈11.4dp），四角都在弧内。
        height: MeiloSkin.dockMiniHeight,
        coverSize: 32,
        onOpen: () {
          HapticFeedback.selectionClick();
          // 冷启动时这本书可能还没进库：走续播链路，它会先取回集表。
          _resumeCurrent();
        },
        onToggle: _toggleFromCapsule,
        onNext: _player.next,
        // 迷你条右滑切上一首（与「下一首」同一对回调）。
        onPrev: _player.prev,
      ),
    );

    return AnimatedBuilder(
      animation: _dockMorphNavEntries,
      child: capsule,
      builder: (context, child) {
        // 弹簧会过冲（stiffness 350 / damping 30 大约到 1.02）：不 clamp 的话
        // `lerpDouble` 会算出比紧凑圆还小的高度、胶囊边界也越过紧凑位，
        // 最后一帧能看到整条底栏「弹一下再回来」。Figma 里那两态是硬边界。
        final c = morph.value.clamp(0.0, 1.0);
        final h = _navHide.value.clamp(0.0, 1.0);
        // 高度：播放条恒为 dockMiniHeight(50)；合并态整条导航栏也收到同一高度
        // （kDockCompactDiameter = 50，收的动作在 MeiloDock 自己的形变里）——
        // 2026-11-23 YG：「合并也变成 50 吧，就是导航栏缩小成和播放条一样高的」。
        // 于是合并后的一行三件（选中圆 / 播放条 / 搜索圆）全是 50。
        const double barHeight = MeiloSkin.dockHeight;
        const double miniHeight = MeiloSkin.dockMiniHeight;
        const double compactRow = kDockCompactDiameter; // = miniHeight
        final mainTabHeight = lerpDouble(
          miniHeight + MeiloSkin.gapTight + barHeight,
          compactRow,
          c,
        )!;
        final hostHeight = lerpDouble(mainTabHeight, miniHeight, h)!;
        // 胶囊恒贴顶：展开态它独占上面的那一行；合并态行高就是 50，贴顶即填满。
        final bounds = dockCompactMiniBounds(MeiloSkin.gapTight);
        return Padding(
          padding: padding,
          child: SizedBox(
            height: hostHeight,
            child: Stack(
              children: <Widget>[
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Offstage(
                    offstage: h >= 0.999,
                    child: IgnorePointer(
                      ignoring: _inSubpage || h > 0.01,
                      child: Opacity(
                        opacity: (1.0 - h).clamp(0.0, 1.0),
                        child: Transform.translate(
                          offset: Offset(0, 14 * h),
                          child: dock,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: lerpDouble(0, bounds.left, c * (1.0 - h)),
                  right: lerpDouble(0, bounds.right, c * (1.0 - h)),
                  top: 0,
                  height: miniHeight,
                  child: child!,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 四个主 Tab 的视图树。编号与底栏、返回键策略共用一套：
  /// 0 首页 · 1 发现 · 2 书库 · 3 设置。
  /// 主 Tab 容器：IndexedStack 保留每个已访问 Tab 的 State，只显示当前那个。
  Widget _buildCurrentView() {
    // 淡入只裹一层 FadeTransition：IndexedStack 原样保留，四个 Tab 的 State、
    // 滚动位置与 TickerMode 全不重建，也没有任何空间位移。
    return TabFadeSwitcher(
      index: _tabIndex,
      child: IndexedStack(
        index: _tabIndex,
        children: <Widget>[
          for (var i = 0; i < 4; i++)
            if (_visitedTabs.contains(i))
              TickerMode(
                enabled: i == _tabIndex,
                child: _CachedTree(
                  listenable: _state.structuralChanges,
                  active: i == _tabIndex && _layerStack.isEmpty,
                  inputs: (_pal, widget.rules, _effectiveThemeController),
                  builder: () => _buildTabView(i),
                ),
              )
            else
              const SizedBox.shrink(),
        ],
      ),
    );
  }

  Widget _buildTabView(int index) {
    switch (index) {
      case 1:
        return DiscoverView(
          key: _tabRootKeys[1],
          state: _state,
          onOpenPlaylist: _openPlaylist,
          palette: _pal,
          onOpenBook: _openBook,
          // 快捷入口一律走 [_onTabSelected]：它负责 visited、设置页深度与
          // 切完之后的底栏形态（[_syncDockToTab]）。自己 setState 改
          // _tabIndex 会让底栏停在上一个 Tab 的收/展状态上。
          onOpenLibrary: () => _onTabSelected(2),
          onOpenAll: () {
            HapticFeedback.selectionClick();
            _pushLayer(_Layer.allBooks);
          },
          onOpenCategory: _openCategory,
          onOpenArtist: _openArtist,
        );
      case 2:
        return ShelfView(
          key: _tabRootKeys[2],
          state: _state,
          palette: _pal,
          onOpenBook: _openBookFromLibrary,
          onResumeCurrent: _resumeCurrent,
          onOpenHistory: _openEpisode,
          // 收藏里存的是 bookId，冷启动后库里还没有这本书 —— 交给 Shell 现取。
          onEnsureBook: _ensureAdopted,
          // 库页只留四个入口，列表在二级页里看（点进去才知道有几首）。
          onOpenMusicList: _openMusicList,
          // 「我的歌单」与「我喜欢」走的是与发现页同一个歌单详情页。
          onOpenPlaylist: _openPlaylist,
          // 「已置顶 / 最近添加」里的歌手卡进艺术家页（与搜索页同一个入口）。
          onOpenArtist: _openArtistPage,
          onOpenDiscover: () => _onTabSelected(1),
        );
      case 3:
        return SettingsView(
          key: _settingsKey,
          state: _state,
          palette: _pal,
          player: _player,
          rules: widget.rules,
          lxHub: _lxHub,
          mfHub: _mfHub,
          downloads: _downloads,
          themeController: _effectiveThemeController,
          appUpdateService: _updateService,
          onDeepChanged: (deep) {
            if (!mounted || deep == _settingsDeep) return;
            setState(() => _settingsDeep = deep);
            _syncNavVisibility();
            if (!_inSubpage) _syncDockToTab();
          },
        );
      // 0 = 首页。HomeView 的构造签名是契约（另一条线在填内部），
      // 这里只负责接线：开书 / 去书库 / 开搜索全部复用 Shell 现有入口。
      default:
        return HomeView(
          key: _tabRootKeys[0],
          state: _state,
          onOpenPlaylist: _openPlaylist,
          onOpenDaily: _openDailySongs,
          palette: _pal,
          onOpenBook: _openBook,
          onOpenHistory: _openEpisode,
          // 头像直达账号 / 设置：SettingsView 的账号板块就在第一格，
          // 切到设置 Tab 即可（不另造路由，保持单壳 + 底栏）。
          onOpenAccount: () {
            // 走 [_onTabSelected]：它会同步 visited 与切完之后的底栏形态。
            _onTabSelected(3);
            final settings = _settingsKey.currentState;
            if (settings != null) {
              settings.openGroup(SettingsGroup.account);
            } else {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                _settingsKey.currentState?.openGroup(SettingsGroup.account);
              });
            }
          },
          // 音乐回忆 / Replay：复用音乐库那张 ReplayPage 的压层入口。
          onOpenReplay: () {
            HapticFeedback.selectionClick();
            _openMusicList(const MusicListRequest(MusicListKind.replay));
          },
          onOpenLibrary: () => _onTabSelected(2),
          onOpenSearch: () {
            HapticFeedback.selectionClick();
            _openSearch();
          },
        );
    }
  }
}

/// 复用主 Tab 或底栏，输入或结构状态变化时才更新。被覆盖的 Tab 在恢复时同步。
class _CachedTree extends StatefulWidget {
  final Listenable listenable;
  final bool active;
  final Object inputs;
  final Widget Function() builder;

  const _CachedTree({
    required this.listenable,
    required this.active,
    required this.inputs,
    required this.builder,
  });

  @override
  State<_CachedTree> createState() => _CachedTreeState();
}

class _CachedTreeState extends State<_CachedTree> {
  Widget? _page;
  bool _dirty = true;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_onStateChange);
  }

  @override
  void didUpdateWidget(covariant _CachedTree oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_onStateChange);
      widget.listenable.addListener(_onStateChange);
      _dirty = true;
    }
    if (oldWidget.inputs != widget.inputs) _dirty = true;
  }

  void _onStateChange() {
    if (!mounted || _dirty) return;
    _dirty = true;
    if (widget.active) setState(() {});
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_onStateChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_page == null || (_dirty && widget.active)) {
      _page = widget.builder();
      _dirty = false;
    }
    return _page!;
  }
}

/// 取集表遮罩。
///
/// 只在两条同时成立时出现：书不在内存库（[_ShellState._ensureAdopted] 要真发
/// 一次整本集表请求，冷启动实测 1-3 秒），并且已经等过
/// [_ShellState._openingHudDelay]。到这一步才算「用户确实在等」，这层暗罩也
/// 才值回它的视觉重量。
///
/// 文案一定带书名（借不到时才退回不带书名的那句）：它和播放页回次胶囊的
/// 「载入中…」是两件事 —— 前者是目录还没到手，后者是正在起播。所以这里不再
/// 用「集表」这种内部模型词，对用户说的是「取回哪一本的曲目」。
///
/// AbsorbPointer 顺手挡掉这段时间的连点；第一道闸在 [_ShellState._adoptGate]。
class _OpeningHud extends StatelessWidget {
  const _OpeningHud({required this.title});

  /// 闸门借来的书名；空串时退回不带书名的那句。
  final String title;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 字间距跟外观页走：遮罩上的文案也不能是唯一不听话的那处。
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    return Positioned.fill(
      child: AbsorbPointer(
        // 延迟到这一刻才出现的东西不该再"砸"下来：180ms 淡入，和弹出层的
        // 起手同一量级（见 lib/core/motion.dart）。
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: 1),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          builder: (BuildContext context, double t, Widget? child) =>
              Opacity(opacity: t, child: child),
          child: Container(
            color: Colors.black.withValues(alpha: isDark ? 0.46 : 0.28),
            alignment: Alignment.center,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 260),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
              decoration: BoxDecoration(
                // 与全局 elevated 纸面同源：深色下不再是一块偏蓝的硬编码 0xFF1B1E26。
                color: MeiloSkin.elevated(isDark),
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: _dockAccent(context),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    title.isEmpty ? '正在取回曲目…' : '正在取回《$title》…',
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: MeiloType.subheadline(tracking).copyWith(
                      fontWeight: FontWeight.w600,
                      color: MeiloSkin.sub(isDark),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部悬浮控制台 —— 材质配方在 lib/core/liquid_glass.dart，形态与选中态在
/// lib/ui/meilo_dock.dart（库 GlassTabBar 的薄壳）。
///
/// 这里只做「把 Shell 的状态翻译成参数」：Tab 清单、贴底与否、以及当前播放
/// 内容的封面主色。折射强度直接订阅 `SkinScope.glassRefraction`（见 MeiloDock），
/// 不再从这个薄壳里转一手。底栏的几何与指示块由 MeiloDock 交给库组件决定
/// —— 以前这套参数（barHeight / indicatorColor / iconSize…）散在这里，
/// 一改就是两处漂移。
class _MeiloDock extends StatelessWidget {
  const _MeiloDock({
    required this.index,
    required this.dark,
    required this.fixed,
    required this.tracking,
    required this.onSelected,
    required this.onSearch,
    required this.morph,
    required this.onExpand,
    this.hide,
    this.showLabels = true,
    this.palette,
  });

  final int index;
  final bool dark;

  /// 底栏形改进度（见 [_ShellState._dockMorph]）：0 满宽、1 收成一枚圆。
  final ValueListenable<double> morph;

  /// 紧凑态下点那颗圆 → 展开。
  final VoidCallback onExpand;

  /// 整条底栏被父级淡出的进度（0 = 常驻，1 = 完全隐藏）。
  /// 过渡中 [MeiloDock] 会据此把玻璃降为 standard，避免分数 Opacity 的
  /// saveLayer 里再抓一遍全屏 premium 背景。
  final ValueListenable<double>? hide;

  /// 四格是否显示文字标签（外观页「底栏显示文字」）。
  final bool showLabels;

  /// 当前这本书（或这首歌）的封面调色板。只有它的 accent 会被带进底栏 ——
  /// 而且只带进选中格的图标与文字（源码 GlassBottomBar.kt:1089）。
  /// null = 还没有任何封面（冷启动首屏、纯搜索态），退回主题强调色。
  final CoverPalette? palette;

  /// 贴底长条模式。
  final bool fixed;

  final double tracking;
  final ValueChanged<int> onSelected;
  final VoidCallback onSearch;

  /// 顺序即 Tab 编号，必须与 [_ShellState._tabIndex] 和返回键策略同源。
  ///
  /// 字形按 MeiloX 实机（com.ljyh.mei 底栏）逐格对齐：它用的 SF Symbols
  /// 本身就是「首页 house 描边、发现 safari 实心、媒体库 方框叠音符实心、
  /// 设置 gearshape 描边」这种描边/实心混排，选中只换色不换字形。
  /// 所以这里也混排 —— 首页与设置用描边，发现与书库用实心，别一股脑实心。
  static const List<MeiloDockTab> _tabs = <MeiloDockTab>[
    MeiloDockTab(
      icon: AppIcons.navHome,
      activeIcon: AppIcons.navHomeFilled,
      label: '首页',
    ),
    MeiloDockTab(
      icon: AppIcons.navDiscover,
      activeIcon: AppIcons.navDiscoverFilled,
      label: '发现',
    ),
    MeiloDockTab(
      icon: AppIcons.navLibrary,
      activeIcon: AppIcons.navLibraryFilled,
      label: '书库',
    ),
    MeiloDockTab(
      icon: AppIcons.navSettings,
      activeIcon: AppIcons.navSettingsFilled,
      label: '设置',
    ),
  ];

  /// 音乐模式下第三格叫「音乐库」：那一页里的内容已经换成听过的歌与收藏的
  /// 歌，再挂「书库」两个字就是骗人（内容模式见 lib/app_mode.dart）。
  static const List<MeiloDockTab> _tabsMusic = <MeiloDockTab>[
    MeiloDockTab(
      icon: AppIcons.navHome,
      activeIcon: AppIcons.navHomeFilled,
      label: '首页',
    ),
    MeiloDockTab(
      icon: AppIcons.navDiscover,
      activeIcon: AppIcons.navDiscoverFilled,
      label: '发现',
    ),
    MeiloDockTab(
      icon: AppIcons.navLibrary,
      activeIcon: AppIcons.navLibraryFilled,
      label: '音乐库',
    ),
    MeiloDockTab(
      icon: AppIcons.navSettings,
      activeIcon: AppIcons.navSettingsFilled,
      label: '设置',
    ),
  ];

  MeiloDock _buildDock(BuildContext context, {required bool fading}) => MeiloDock(
    index: index,
    dark: dark,
    accent: palette?.accent,
    tabs: ModeScope.isMusic(context) ? _tabsMusic : _tabs,
    fixed: fixed,
    tracking: tracking,
    morph: morph,
    onExpand: onExpand,
    showLabels: showLabels,
    onSelected: onSelected,
    onSearch: onSearch,
    fading: fading,
  );

  @override
  Widget build(BuildContext context) {
    final ValueListenable<double>? hideProgress = hide;
    final resting = _buildDock(context, fading: false);
    if (hideProgress == null) return resting;
    // 位移与透明度由外层驱动，底栏只在玻璃材质切换时更新。
    final fading = _buildDock(context, fading: true);
    return AnimatedBuilder(
      animation: hideProgress,
      builder: (context, _) {
        final h = hideProgress.value;
        return h > 0.001 && h < 0.999 ? fading : resting;
      },
    );
  }
}
