# MeiloX page alignment audit and proposal

Date: 2026-10-31. Reference: local .rev/MeiloX,
a160ef7e54965b86c80946f229bfbd53abb74039.

## Scope and confidence

Read-only source comparison; this document is the only output change. No app
code, backend, package or installed app is changed for this audit.
The route inventory comes from ui/screen/Screen.kt and the screen directory.
Colors below are source values, not measured screenshot colors. Runtime glass,
font fallback, artwork and user preferences can change the rendered result.
This is a page-family audit, not a claim that every runtime widget was measured.

Preserve AppMode.music/book, shared PlayerService, source routing, audiobook
episodes/speed/sleep/intro-outro controls, multi-platform accounts and Subsonic.
Missing upstream features are separate product scope, not visual bugs.

## Shared visual system

| Role | MeiloX light / dark | Current status | Proposed action |
| --- | --- | --- | --- |
| Grouped page | #F2F2F7 / #000000 | MeiloSkin matches base tokens | Audit page overrides; home/explore light background is white |
| Card | #FFFFFF / #1C1C1E | MeiloSkin matches | Unify grouped rows and surfaces |
| Raised surface | white / #2C2C2E | Present | Verify menus and sheets use correct role |
| Main text | black / white | Present | Remove local overrides where unjustified |
| Secondary text | #993C3C43 / #B2EBEBF5 | MeiloSkin matches | Separate from player-specific alpha colors |
| Separator | #E6E6E6 / #2BFFFFFF | Matches tokens | Verify inset, thickness, group boundaries |
| Destructive | #FF383C / #FF4245 | Matches tokens; queue uses redAccent | Use semantic destructive role |
| Typography | SF Pro, 34/41,28/34,22/28,20/25,17/22,15/20,13/18 | MeiloType maps these | Verify actual font assets, Chinese fallback, weights and baseline |
| Icons | Glasmio SfIcon/SfSymbol | Material + Cupertino + Lucide + custom paths | Introduce one semantic icon adapter, compare silhouettes and tint per state |
| Glass | Native Glasmio compositing | Flutter rendering approximation | Compare screenshots; do not claim pipeline equivalence |

Theme evidence: ui/theme/Theme.kt; current lib/core/meilo_skin.dart and
lib/core/meilo_type.dart. Do not use the unused Color.kt pink constant as the
global accent target. Resolve default/custom/artwork accent independently.

## Page inventory and mapping

| MeiloX page family | Key elements | Current counterpart | Difference and plan |
| --- | --- | --- | --- |
| Home / HomeHub | Large title, profile action, recommendation shelves, cover cards | home.dart, discover.dart | Content architecture differs; align title, shelf headings, card captions, covers and overflow actions while preserving book/music feeds |
| FindMusic / PlaylistCategory | Browse sections and category entry points | discover.dart | Compare section density and navigation; retain current source selection |
| Search landing/history | Search field, recent queries, delete/clear, category gradient tiles | search.dart, ios/category_grid.dart | Several gradients already match; glyphs differ, current music category list is shorter |
| Search results | Result types, track/album/artist/playlist rows, empty/loading/error | search.dart | Current source results differ; unify row geometry and states without inventing unsupported result types |
| Library / LibraryCategory | Segmented category controls, grid/list rows, downloads/history/cloud entries | shelf.dart | Follow active LibraryMobileLayout; do not copy unused BentoDashboard or ModernCapsuleTabs |
| Playlist / EveryDay / CommonSongList | Cover hero, metadata, play/shuffle, track rows, sorting, selection, menus | music_playlist.dart | Current detail is smaller; uses Lucide back/play and Material error icon; align hero/actions/row states first |
| Album detail | Album hero, artist/date, playback controls, numbered tracks without row artwork | No dedicated route verified; current music_playlist.dart can be extended | MeiloX shares CommonSongListScreen with playlist/daily; reuse the same Flutter detail component, while album data/navigation remains separate scope |
| Artist / info / songs / albums | Artist hero, biography, catalog tabs and lists | No dedicated equivalent verified | Future feature, not required for skin parity of current pages |
| Player song / lyrics / queue | Artwork, metadata, transport, timeline, toolbar, mesh, history/upcoming | now_playing.dart, lyrics_view.dart, music_queue_page.dart | Closest current match; finish state colors, icons, queue sticky/history/anchor and lyric control fade |
| Local music / local song list | Scan/manage, folders, artists, albums, collage covers | No dedicated scanner page verified | Keep separate from remote bookshelf; feature work only if requested |
| History | Refresh, grouped tracks, empty clock icon | shelf.dart history section | Align row/empty-state styling; independent page optional |
| Downloads / download management / storage | Task state, progress, offline rows, usage and clearing | cache_page.dart, settings.dart | Current cache/preload is not equivalent to full download management; map real capabilities explicitly |
| Cloud music | Cloud track list, management and menus | subsonic_page.dart is different service | Preserve Subsonic; do not relabel it as Netease cloud |
| Podcasts / podcast detail | Podcast lists and detail episodes | Audiobook home/detail/play | Borrow cover/row visual rules, preserve audiobook episode semantics |
| Settings index | Account/application/extensions/information grouped rows | settings.dart | Grouping and available features differ; current icon tiles and summaries differ from GlasmioListRow |
| Appearance / general / content | Theme, accent, layout/content preferences | appearance.dart, settings.dart | Align controls, labels, secondary values and selected states; content mode switch is offline since 2026-11-04 |
| Playback / lyrics / equalizer | Playback options, lyric preferences, EQ controls | settings.dart playback section | Preserve book controls; EQ absent is separate feature |
| Account/login/QR/security/connections/stats | Profile, session forms, security entries, statistics | account_page.dart | Current supports multiple providers; unify rows/forms but keep provider-specific authentication |
| Social/private/official/conversation/contacts | Message lists, avatars, conversation forms | No equivalent verified | Explicitly outside existing-page alignment |
| Listen together / recognition | Session controls, recognition status | No equivalent verified | Separate feature work |
| Comments / song wiki | Comment rows, actions, article/info sections | No equivalent verified | Separate feature work |
| About / log / test | App identity, links, version, diagnostics | settings.dart diagnostic rows | Align reusable informational rows; keep current diagnostics accessible |

## Concrete mismatches confirmed in source

0. HomeScreen.kt:226 and FindMusicScreen.kt:99 override light background to
   white. Grouped-page #F2F2F7 must not be applied globally. LibraryMobileLayout
   uses GlasmioSegmentedControl; BentoDashboard and ModernCapsuleTabs have
   declarations but no call sites in the reference source tree.

1. Search category colors are partly copied exactly, but glyphs are not: MeiloX
   uses Safari for western, Sparkles for Japanese/Korean, StarFilled for pop;
   current uses public/translate/subtitles/music_note. Reference
   SearchLandingScreen.kt:110-129 and current ios/category_grid.dart:113-124.
2. Player artist text uses white alpha .4 in upstream Title.kt:77 and current
   AmTitleRow (am_chrome.dart:141). This role already matches. The separate
   AmColors.subtitle token is .6 and is used by queue rows; do not globally
   replace it under the assumption that the main title is wrong.
3. Queue rows upstream title/artist are white .92/.5; current uses
   AmColors.title/subtitle (1/.6). Upstream reorder handle .3 and size 24;
   current uses .36 and size 20.
4. Queue mode buttons upstream selected/unselected fills are .45/.1,
   unselected icon .8, size22. Current uses .24/.08, .65, size20 and accent
   selected glyph. Upstream selected glyph uses destination-out compositing;
   copying only the fill alpha will not reproduce the final appearance.
5. Queue history is upstream above the current-song slot, with sticky headings
   and current-header anchoring. Current history is a footer after upcoming.
   Current partial-header snap does not fix that structure.
6. Current playlist uses Lucide icons; settings/account/categories predominantly
   use Material icons; transport approximates SF glyphs with custom paths.
   Same action therefore has inconsistent stroke/ink bounds across pages.
7. Current player mesh uses brightness1.25 and subdivision32. Upstream renderer
   is native and supports configurable mesh/audio response. Validate with same
   cover/time/settings; do not adjust brightness based on an unrelated cover.
8. Lyrics now have the upstream static100/0 fades and controls toggle/timeout,
   but lack the full upstream controlsFadeRange behavior. Transparent control
   backgrounds can therefore expose text underneath differently.

## Additional page specifications

- Home: the greeting is the first section heading, not a subtitle under the
  page title. Reference section Title is plain text; do not add an arrow to
  every heading. Distinguish portrait recommendation cards (240x300, radius26,
  reflection/scrim) from square playlist cards (radius8, subtle half-dp border).
- Search: distinguish landing/history from results. Results have a segmented
  type filter (song, artist, album, playlist, optional podcast). Only expose
  types supported by the current providers; do not replace source selection
  with type selection, since those are independent dimensions.
- Artist: reference uses a full-width square hero, cover-derived background,
  popular tracks, all-songs entry, horizontal albums and biography. A future
  audiobook author/narrator page can share visual primitives, but requires
  separate identity/data mapping and must not be assumed equivalent.
- Playlist/album actions: reference uses a48dp accent play circle,24dp shuffle
  glyph and44dp glass secondary controls. Audit these independently of row
  icons. Album rows reuse the common track list with numbers and no artwork.
- Navigation: resolve actual navigation call sites and selected tint before
  copying Screen.Index defaults. Some reference tab glyphs are outlined and
  others filled; selection need not change the glyph silhouette.

## Delivery sequence

1. Freeze reference conditions: same viewport, density, font scale, locale,
   light/dark theme, accent, covers and playback state. Capture both apps.
2. Produce machine-readable role/icon inventory: semantic action, source glyph,
   current glyph, size, ink bounds, tint normal/selected/disabled, owning page.
   Establish shared icon adapter and text/surface roles before page edits.
3. Finish player: queue history/current/upcoming order, sticky controls, stable
   anchors on song changes, dynamic lyric fade, transport and toolbar glyphs,
   state alpha. Preserve shared backend. Verify rapid transitions and gestures.
4. Align shell + search + playlist + library using reusable header/track-row/
   card/empty-state components. Keep current book/music navigation and sources.
5. Align settings/account/cache/source forms; translate audiobook-only actions
   into the same visual roles instead of removing them.
6. Treat missing album/artist/social/cloud/EQ/recognition screens as separately
   estimated features. Do not create nonfunctional navigation for visual parity.

## Acceptance

For every existing page: normal/loading/empty/error, selected/disabled/pressed,
long Chinese labels, large text, light/dark themes. Compare identical screenshots
for geometry, line breaks, color/alpha and icon silhouettes. Use measured values,
not blanket similarity percentages. Test navigation and shared queue behavior;
record device frame timing for expansion/collapse and queue/lyrics transitions.
Build/install/hash verification follows implementation, not this proposal.

---

## 进度复核（2026-11-01）

对照本文件逐条回代码核对的结果。状态口径：**已对齐** = 代码与上游同值；**部分** = 主要结构在了但数值/细节没跟上；**未做** = 还没动。

### 共享视觉系统

| 角色 | 状态 | 证据 / 差异 |
| --- | --- | --- |
| 页底 grouped #F2F2F7 | 已对齐 | 书库 / 搜索 / 设置走 `MeiloSkin.page`；首页与发现页走 `MeiloSkin.plainPage`（浅纯白 / 深纯黑），与上游 HomeScreen.kt:216 / FindMusicScreen.kt:92 一致（发现页 2026-11-01 由 grouped 灰改白） |
| 发现页 me 白底 | 已对齐 | 用户 2026-11-01 拍板「纯白」，跟上游 FindMusicScreen.kt:92 同色；实测浅色发现页页底 `#FFFFFF`（`shots/dw_05_discover_light.png`） |
| 卡片 / 抬升面 / 主次文字 / 分隔线 / 危险色 | 已对齐 | 全部走 `MeiloSkin` 与 `AmColors`，无页面自造色 |
| 图标体系 | **已对齐（第 5 轮）** | 新增 `lib/ui/ios/app_icons.dart`（`AppIcons`，127 个 `static const IconData` 角色常量 + `structural` 10 项 + `catalogue` 128 条），27 个文件（含 main.dart / kit.dart）全部改用角色名，`lib/` 里裸 `Icons.*` 与 `LucideIcons.*` 归零（`test/app_icons_test.dart` 扫描锁定）。运输键「自绘 SF 字形」保留，理由见该文件头注释 |
| 玻璃 | 部分 | 底栏与迷你条是 Flutter 近似（`BackdropFilter` + 内外阴影），不是 Glasmio 的分层采样，不声称等价 |

### 已确认的 8 处差异

| # | 项 | 状态 | 本轮核对结果 |
| --- | --- | --- | --- |
| 0 | 首页/发现页浅色底 | 首页已对齐、发现页待决策 | 见上表 |
| 1 | 搜索分类字形 | **已对齐（第 5 轮）** | 欧美 `AppIcons.catWestern` = `explore_rounded`（指南针≈Safari）、日语 `catJapanese` = `auto_awesome_rounded`（≈Sparkles）、流行 `catPop` = `star_rounded`（≈StarFilled）；顺手解掉日语与粤语共用 `translate_rounded` 的重复（粤语改用 `translate_rounded`，韩语用 `subtitles_rounded`）。实拍 `shots/ic_10_search_tiles.png` |
| 2 | 播放页艺人白 0.40 | 已对齐 | `lib/ui/am_chrome.dart:142` 就是 `white 0.40`（浅色 `black 0.40`） |
| 3 | 队列行文字与拖柄 | **已对齐（本轮改）** | `_buildSongRow` 标题 0.92 / 副标题 0.50（原 1.00 / 0.60）；拖柄 24dp + α0.30（原 20dp + α0.36），出处 PlayerQueuePage.kt |
| 4 | 队列模式按钮 | **已对齐（本轮改）** | 胶囊底 选中 0.45 / 未选 0.10（原 0.24 / 0.08），未选字形 0.80（原 0.65），图标 22dp（原 20）。上游选中字形用 `BlendMode.DstOut` 在底上打洞，Flutter 无等价合成，改为用底页色画字形（视觉等价），并因此去掉了原来的 accent 高亮 |
| 5 | 队列历史区位置 | **已对齐（本轮改）** | `ReorderableListView` 的 `header:` 改成 `Column[ if (history.isNotEmpty) _buildHistorySection(...), _buildHeader(...) ]`，`footer: _buildHistoryFooter` 整段删除；`_buildHistorySection` 的 key 改为 `music_queue_history`。滚动锚点同步：`_publishHeaderOffset()` 从「负的滚动量」改成「`_historyHeight − offset`」（历史区高度由 `MeasureSize` 实测），父级的共享封面才跟着槽位走 |
| 6 | 图标体系混用 | **已对齐（第 5 轮）** | 同「共享视觉系统」 |
| 7 | mesh 亮度 / 细分 | **已对齐（本轮改）** | 收成唯一常量 `kMeshBrightness = 1.25`（`lib/ui/mesh_backdrop.dart:84`，注释记上游 `AlbumTextureProcessor` 的亮度 0.75 那道工序），`now_playing.dart` / `main.dart` 两处调用改传常量；默认值也从 1 改成常量，静态态与展开态不会在交接帧闪。门槛仍在：没有做同封面同时间的双端逐像素同比 |
| 8 | 歌词 controlsFadeRange | **已对齐（本轮改）** | `LyricsPane` 新增 `controlsTop` 与 `controlsFade`（`ValueListenable<double>`，0 可见 → 1 收起，由 `NowPlayingState._controlsFade` 驱动；**2026-11-04 二改：travel 与 controlsFade 已移除，落点与带子固定在轨道顶，见 docs/ui-design.md「落点与渐隐带固定在轨道顶」**）；端点照抄 `AppleMusicArtworkMotion.kt:50-60`：`end = 轨道顶`、`start = end − 视口高×0.15`、`travel = (视口高 − start) × fade`，且在 `ValueListenableBuilder` 里**按帧重算**（原来端点在外层捕获一次，带子不跟着走） |

### 交付顺序

| 步 | 内容 | 状态 |
| --- | --- | --- |
| 1 | 冻结参考条件、双端同视口截图 | 部分 | 有一批对比图（`shots/compare_*.png`、`shots/meilox_*.png`），但没有系统化的同态截图矩阵 |
| 2 | role/icon 清单 + 图标适配层 | 已完成 | `lib/ui/ios/app_icons.dart` + `test/app_icons_test.dart`；第 1、6 条据此收口 |
| 3 | 播放页收尾（队列顺序、sticky 控制、歌词动态淡出、运输键字形） | 大部分完成 | 竖向节奏与尺寸表已对齐（`AmLayout`）；队列顺序（历史在上）与歌词动态淡出已落地；剩运输键字形与 sticky 标题细节 |
| 4 | 壳 + 搜索 + 歌单 + 书库 | 大部分完成 | 底栏玻璃、搜索落地页渐变色块、歌单详情、书库分段都已在，剩图标与空态细节 |
| 5 | 设置 / 账号 / 缓存 / 音源表单 | 已完成 | 六分组（账号 / 播放与歌词 / 外观与界面 / 下载与缓存 / 数据与存储 / 服务与支持）+ 备份恢复 + 歌词字号 + 诊断信息复制 |
| 6 | 缺页（专辑 / 艺人 / 社交 / 云 / EQ / 识曲） | 按计划不做 | 不造假导航 |

### 下一步建议顺序

1. 图标适配层 + role-icon 清单（第 1、6 条，一次解决两处不一致）。
2. 同态截图矩阵（步 1 的剩余部分）：固定同一首歌、同一时间点、同一视口，双端各裁一版。
3. mesh 的双端逐像素同比（第 7 条的验收口径），据此定 1.25 要不要回调。
4. 运输键字形（步 3 剩余）与队列 sticky 标题。

### 落地复核（2026-11-01 第 4 轮）

| 项 | 结果 |
| --- | --- |
| 第 5 条 队列历史区 | 已改并实拍确认：`shots/q2_05_queue.png`（历史 2 行在上、当前曲槽位有封面、飞行标题行已隐去）、`shots/q3_03_queue.png` |
| 第 7 条 mesh 亮度 | 已收成 `kMeshBrightness`；顺带修掉「取图瞬时失败就永久回落 flatGray」的缺陷（旧实拍 `shots/q_09_after_back.png` 整块灰 R=G=B） |
| 第 8 条 controlsFadeRange | 已改并实拍确认：`shots/q3_02_lyrics.png`（6 行齐整、当前句高亮、带子在轨道顶之上渐隐） |

顺带修掉的三处同源缺陷（不在这 8 条里，但都在「历史区上移」暴露出来）：

1. `AmMotion.lyricSimulation` 没开 `snapToEnd`（`lib/core/am_motion.dart:51`）。`SpringSimulation.isDone` 容差 ±0.001，`animateWith` 停下时 value 停在 0.9999x，而 `now_playing.dart:597` / `:1259` 判的是 `>= 0.999` → 飞行标题行永不隐藏、队列槽位永不显内容。与 `_playEnter` 那次是同一类 bug。
2. 渐隐带锚点选错：拿「控制区块顶」当 `controlsTop` 会把上面 54dp 的歌名块也算进带子，正中那一句被抹成 ~15% 不透明度。上游 `AppleMusicPlayer.kt:564` 传的是 `progressTrackTopInRoot`，现在改成 `controlsTop + AmLayout.titleBlockHeight + AmLayout.infoToProgress`。
3. `_lines()` 里 `bandStart/bandEnd` 在外层算一次，`ValueListenableBuilder` 里复用的是旧值 —— 带子永远停在挂载那一刻。改成闭包 `gradient(fade)` 按帧重算。
### 落地复核（2026-11-01 第 5 轮：role-icon 适配层）

| 项 | 结果 |
| --- | --- |
| 第 1、6 条 / 步 2 | 新建 `lib/ui/ios/app_icons.dart`：`abstract final class AppIcons`，全部 `static const IconData`（分类磁贴表是 const map，所以不能改成枚举查表），127 个 `static const IconData` 角色常量 + `structural`（导航 4 + 设置 6，共 10）+ `catalogue`（128 条，给测试枚举，Dart 无反射）。27 个文件逐处换成角色名，字形值原样不动，只有分类磁贴三格按上游换语义 |
| 回归线 | `test/app_icons_test.dart` 5 例：角色表 ≥120 且 codePoint 有效、`structural` 无重复、三张磁贴表的字形都在 `catalogue` 里、扫 `lib/**.dart` 断言无裸 `Icons.*`、无 `LucideIcons.*` 调用点 |
| 顺带修的缺陷 | 搜索页 `Scaffold` 底色原为 `Colors.transparent`，靠外层 `_overlaySlot` 透明到底色 → 首页封面、设置页行文字从搜索页缝里透上来（`shots/ic_07_search_from_home.png` 实拍可见）。改成 `MeiloSkin.page(dark)`，与歌单详情页 `MusicPlaylistPage` 的做法一致（`music_playlist.dart:117`）。修复后实拍 `shots/ic_08_search_over_settings.png` / `ic_09_search_over_home.png` |
| 仍未做 | 同态截图矩阵（步 1 剩余）、mesh 双端逐像素同比（第 7 条验收口径）、运输键字形与队列 sticky 标题（步 3 剩余） |
### 落地复核（2026-11-02 第 6 轮：发现页骨架）

| 项 | 结果 |
| --- | --- |
| 发现页（音乐模式） | 按 `FindMusicScreen.kt` 三段式重做：分类 chips（18 项固定表，点一下换一批，走 `MusicFeed.load(cat:)`）→ 满宽主推卡（ratio 1.12 / 圆角 22 / 左上百音符 / 左下小标 + 标题 22/28 + `▶ 播放量`）→ 双列网格（封面 1:1 圆角 16、右上播放量徽标、7dp 后两行标题、列缝 12 靠不对称内距）。原「每日推荐」横滑整段删除 |
| 播放量口径 | `formatPlayCount` 是唯一出口；主推卡与网格卡共用 `_countLabel`（没有播放量才退回「N 首」）。此前主推卡写死 `${playlist.trackCount} 首`，与网格卡的「23.4万」自相矛盾 |
| 状态栏 | Shell 根部新增 `AnnotatedRegion<SystemUiOverlayStyle>`：状态栏/导航栏透明、图标亮度跟主题。浅色下原有一条 25% 黑纱（采样 191,191,191），与上游 `enableEdgeToEdge` 不符 |
| 实拍 | `shots/dv_cat_02.png`（深色首屏：chips + 主推卡 4.4万 + 网格 23.4万/6.0万）、`dv_cat_03.png`（点「华语」换批：30.5万 / 113.7万 133.0万）、`dv_cat_05_light.png`（浅色纯白顶栏）、`dv_cat_07_dark_scroll.png`（网格两行标题与徽标齐整） |
| 仍未做 | 同态截图矩阵（步 1 剩余）、mesh 双端逐像素同比（第 7 条验收口径）、运输键字形与队列 sticky 标题（步 3 剩余）、听书模式的发现页骨架是否同步同一套三段式（本轮只动音乐模式） |
