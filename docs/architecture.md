# 架构

## 一句话

单 `AppState` 持有全部运行时状态，`PlayerService` 用代号防串集，`SourceRouter`
按实测可用性给链路排序；UI 只做「读状态 + 发命令」，不含音源逻辑。

## 分层

```
┌──────────────────────────────────────────────────────────┐
│ lib/ui/*            页面与 UI 原语（无网络、无解析）     │
│   home / discover / search / shelf / play / settings     │
│   appearance（外观与界面）                               │
│   sheet / sleep_sheet / all_books / cache_page           │
│   music_playlist（歌单详情）                              │
│   surface / common / pressable / tap_pop / toast         │
│   back_policy（纯函数，无 BuildContext 依赖）            │
├──────────────────────────────────────────────────────────┤
│ lib/main.dart       Shell：胶囊底栏 + 图层栈 + 返回键    │
├──────────────────────────────────────────────────────────┤
│ lib/state.dart      AppState：书库 / 历史 / 收藏 /       │
│                     断点 / 主题 / 音源偏好，全部持久化   │
│ lib/player.dart     PlayerService：播放、换源、恢复      │
│ lib/source.dart     SourceRouter：链路注册、测速、排序   │
├──────────────────────────────────────────────────────────┤
│ 音源目录（搜索 / 集表）        音源解析（rid → 直链）    │
│   remote_catalog.dart          kuwo.dart                 │
│   echo_home.dart               mekui.dart                │
│   echo_categories.dart         bili.dart                 │
│   kuwo_catalog.dart            subsonic.dart（可选）     │
│   qtfm_catalog.dart            source_rules.dart         │
│   bili_catalog.dart             music_netease.dart       │
│   music_lyrics.dart            lyrics_view.dart          │
│   lyric_fallback.dart （四家兜底取词）                   │
│   lyric_ttml.dart（TTML 逐字解析，无 xml 依赖）          │
│   home_feed.dart  （编排上面几个，做首页榜单）           │
│   music_feed.dart （五平台：推荐 / 歌单 / 榜单 / 详情）  │
│   music_qq.dart（QQ：索引）+ music_qq_direct.dart（vkey） │
│   music_kugou.dart（酷狗：官方匿名直链）                 │
│   now_playing.dart （音乐播放页：主态 / 歌词 / 待播）    │
├──────────────────────────────────────────────────────────┤
│ 支撑：models / query / pinyin_search / palette /         │
│       cover_cache / audio_cache / preload / downloads /  │
│       failover / notif_controls / ui_layer_stack /       │
│       core/meilo_*（skin / type / accent）+ motion +     │
│       theme_* / liquid_glass / miui_island / net_image / │
│       app_mode（音乐 / 听书）                            │
│       （→ MethodChannel → MiuiIsland.kt）                │
└──────────────────────────────────────────────────────────┘
```

## 模块职责

| 文件 | 行数 | 职责 |
| --- | ---: | --- |
| `lib/main.dart` | 1918 | `Shell`：`LayerStack` 覆盖层、播放页展开锚点（`_captureSheetOrigin` / `_dropLayer`）、`_MeiloDock` 薄壳（字形表 + 封面 accent + 玻璃开关，实体在 `lib/ui/meilo_dock.dart`）、滚动驱动的底栏两态（`_onPageScroll` / `_dockCompact` + 唯一进度源 `_dockMorph`）、返回键分发、迷你播放条；`SourceRouter.extraSpecs` 里注入 `neteaseSourceSpec()` / `qqDirectSpec()`（酷狗匿名口要付费后不再注入） |
| `lib/core/meilo_skin.dart` | 300 | MeiloX 皮肤的唯一数值来源：深浅两套颜色（`page` 浅 0xFFF2F2F7 / 深纯黑、`plainPage` 浅纯白 / 深纯黑，只给首页与发现页）、`card` 0xFF1C1C1E、`fill`/`stroke`/`placeholder`/`sheetGradient`/`toastFill`）、圆角、间距、字阶、底栏 / 迷你条 / 播放页几何；**全站色值的唯一出处**，页面不自造颜色 |
| `lib/core/meilo_type.dart` | 160 | 字体与字阶：SF Pro 四档 + MeiloX 12 档字号/行高/字重；字间距是绝对值 sp |
| `lib/core/lyric_style.dart` | 132 | 歌词排版偏好：`LyricAlign`（center/left）与 `LyricFont`（system/serif/mono），用字符串 id 落盘（`pref.lyricAlign` / `pref.lyricFont`），脏值 `parse` 回落默认档，枚举顺序变了不跳档；校正口径常量（±3s / 100ms 一格）、`lyricOffsetLabel`、行内扫光的 `lyricGlowPosition`，以及打点对齐的纯函数 `alignLyricOffsetMs`（`原校正 + 点击时刻 − 该句显示时间`，夹 ±3s） |
| `lib/core/meilo_accent.dart` | 145 | 强调色管线：HCT 校正 ≥4.5:1、黑/白字翻转、容器色 α0.26/0.16、封面两级派生 |
| `lib/core/skin_controller.dart` | 212 | `SkinController` + `SkinScope`：动态主题 / 强调色 / 字间距 / 固定底栏 / 液态玻璃，持久化 `skin.*` |
| `lib/ui/home.dart` | 2069 | 首页：大标题、问候行、MeiloX 版式主推卡（240×300 竖卡 + 60dp 镜像倒影 + 120dp 压暗）、横滑方卡板块（热播榜 / 单集专辑 / 题材 / 演播者补位）；内容模式开关已下线（听书入口在搜索页「听书」胶囊）。音乐板块按「推荐来源」顺序逐平台出（`_ensureMusic` / `_loadMissing` 单平台失败只记一条），标题多平台时带 `· 平台名`，药丸 `_SourceChip` 打开勾选 + 上下箭头排序的底部表 |
| `lib/ui/appearance.dart` | 615 | 「外观与界面」：主题三态、动态主题、强调色 8 点、字间距滑杆、固定底栏、液态玻璃、恢复默认；控件本体已搬到 `lib/ui/ios/kit.dart`，这里只剩页面与接线（并 `export` 出去给老调用方） |
| `lib/ui/play.dart` | 2265 | 播放页：封面宽度驱动（内缩 26/26/28）、单行标题、44dp 白 α0.10 星标与更多、进度条 7→12dp 弹簧、底部一排 5 图标、洗衣白按下态；点封面切歌词整页（`_lyricsPage`） |
| `lib/ui/player_sheet.dart` | 356 | 播放页展开/收起：弹簧（stiffness 300 / ζ=1）、`playerBackgroundAlpha`(p/0.99)、`playerContentAlpha`((p−0.2)/0.6，easeOutCubic)、容器矩形与圆角插值、背景接管层、`playerHidesUnderlying`（形变期间不许 offstage 底层那页）；内容淡入用底色遮罩（`playerContentVeil`）而非 `Opacity`；页面从 `p=0` 的第一帧就建上（遮罩全不透明盖着），把整页第一次 paint+raster 挪到动画起跑前的静止帧；容器内那层过渡玻璃必须**不透明**（底层那页一直画着，半透明会双重曝光）；两个弹簧都带 `snapToEnd: true`，否则末值停在 0.9999x，「`p>=1` 提前返回」永不生效 |
| `lib/ui/mesh_backdrop.dart` | 431 | 播放页流体背景外壳：`MeshFlowBackdrop` 异步压色浆（`loadAlbumTexture`）→ 建网格（`BhpMesh.build`）→ `Ticker` 推进角度；`_MeshPainter` 黑底 + `ImageShader(mirror)` + `drawVertices` + `buildDitherNoise` 的 1/255 overlay 抖动 + 五档暗角；角度落在**逐顶点纹理坐标**上（Impeller 不认 `ImageShader` 的 local matrix，也别用 `canvas.rotate` —— 会转整块几何露黑角）；没就绪时铺旧光斑兜底；亮度收成唯一常量 `kMeshBrightness = 1.25`，取图瞬时失败时保留屏上旧纹理、不回落 flatGray；细分 `kMeshSubdivision = 50`（源码 `MeshSubdivisionKey`，2026-11-07 由 32 提上来，见 ui-design「流体背景」）；`staticMode`（源码 `MeshStaticModeKey`）为真时 Ticker 不启动，冻在当前角度 |
| `lib/ui/discover.dart` | 1741 | 发现页：静态大标题、题材 chips（18 个分类，点一下换一批，走 `MusicFeed.load(cat:)`）、满宽杂志主推（ratio 1.12、圆角 22、左上百音符、左下 copywriter + 标题 22/28 + `▶ 播放量`，出处 `FindMusicScreen.kt:270`）、2 列网格卡（封面 1:1 圆角 16、右上播放量徽标、7dp 后两行标题、列缝 12 靠不对称内距）、热播榜两列、横滑精选；主推卡与网格卡共用 `_countLabel`（有播放量报播放量，没有才回落「N 首」）；圆角统一 `IosKit.cardRadius`、块间距 `MeiloSkin.gapCard`，空态/失败态是 `IosGroupedCard`+`IosEmpty`；登录网易云后音乐内容换成账号口径，登录喜马拉雅后多一条「为你推荐」 |
| `lib/ui/common.dart` | 1516 | 共享件：`MiniPlayerCapsule`（44dp 胶囊 + `navGlass` + `navGlassShell` 三层，不画进度线；不加水平内边距，留白由父级给，于是与底栏整簇同宽；播放/下一首换成 `am_transport.dart` 的自绘运输键，`canSkipNext` 恒 true —— 音乐模式下一首靠 `state.musicSeed` 兜底）、`calculateBottomInset`、空态与加载态 |
| `lib/ui/marquee_text.dart` | 294 | 跑马灯：`MarqueeText` 只在 `textWidth + edgeWidth > viewportWidth` 时才建 `AnimationController`（放得下就是普通 `Text`，零开销）；两端渐隐用 10 个 stop 的 `ShaderMask(dstIn)`，速度/周期由 `marqueeVelocity`（viewport/13.5）、`marqueeTravel`、`marqueeCycle` 三个纯函数给出（照 MeiloX `AppleMusicMarqueeText.kt`） |
| `lib/ui/deferred_rebuild.dart` | 86 | `DeferredRebuild`：形变期间把 `listenable` 的通知攒住、结束后补一帧重建。包住播放页，避免展开那半秒里被 AppState 每 200ms 的进度通知塞进两三次整页重绘 |
| `lib/ui/surface.dart` | 453 | 纸面系统：`SurfaceTone.paper/ink` 只是一对 `get`，色值全部取自 `MeiloSkin`（旧暖纸 #FCFAF7 / 墨蓝 #1F2329 已废），派生 `SurfaceCard` / `SurfaceChip` / `SurfaceSegmented`（轨道 32dp）等。搜输入框已退役（改用 `IosSearchField`），列表类页面迁 `lib/ui/ios/kit.dart`，这里只留发现页/书库/播放页还在用的纸面件 |
| `lib/ui/settings.dart` | 1519 | 设置页：一级目录照 MeiloX 分四段（账号 / 应用 / 音源 / 诊断与信息），二级页七支（账号 / 播放与歌词 / 外观与界面 / 下载与缓存 / 数据与存储 / 音源 / 服务与支持）+ 五个直进面板（自建库 / 音源链路 / 社区音源脚本 / 音源优先级 / 音源体检）。**整条设置栈是通栏列表**（`IosPlainList`）：背后是主题纸面、封面取色时是双色渐变，卡面会把背景盖死，所以这一段一律不铺卡 —— 契约由 `test/settings_list_test.dart` 钉住（设置栈里出现 `IosGroupedCard` 即红），行内几何仍由 `test/settings_align_test.dart` 钉住。「播放与歌词」两段＝续听 / 切集淡入 / 默认倍速 / 字号 / 对齐 / 字体 / 播放模式 + 跳过片头 / 跳过片尾 / 定时关闭；「数据与存储」三段交给 `lib/ui/data_page.dart`；「服务与支持」末尾是「复制诊断信息」（版本、机型、模式、音源、最近 12 条日志拼成一段文本进剪贴板）。行首一律 `IosGlyph` 裸字形（26dp 盒 + 22dp 字形，文字从 54dp 起排），红字只留给右侧动作 |
| `lib/ui/sheet.dart` | 868 | 选集抽屉：整本下载面板、行尾角标（44dp 纯字形动作）；`SheetPlate`/`SheetGrip` 是 `IosSheetPlate`/`IosSheetGrip` 的兼容壳，并导出三表共用的 `sheetTheme(dark)` |
| `lib/ui/search.dart` | 793 | 听书搜索页：62dp 折叠顶栏 + `IosLargeTitle` + `IosSearchField` + 分类药丸，空态是「历史 / 试试这些」两组 chip + **`SliverCategoryGrid` 两列渐变色块**（照 MeiloX `SearchLandingScreen.kt` 的浏览分类），三个入口都跟着内容模式换（音乐：歌手种子词 + 按曲风；听书：演播者 + 按题材），结果走 `IosListRow`；拆词、拼音扩展、返回键自处理都在这一页。歌与书**分主/次两段**、次要段折成一行，不融合（`Query.rankFuse` 已无调用方）；音乐模式在 Shell 里改挂 `music_search_view.dart` |
| `lib/ui/music_search_view.dart` | 1419 | 音乐模式搜索页：与听书页同构的 62dp 折叠顶栏 + `IosLargeTitle('搜索')` + `IosSearchField` + `IosSegmented(['歌曲','歌单','专辑','艺术家','听书'])`（四个取数类型 + 第五格听书，换面不是过滤器）+ **两行 `Wrap` 的平台药丸**（全部 / 网易云 / QQ音乐 / 酷我音乐 / 酷狗音乐 / 咪咕音乐，选中 `iosAccent`；不做横向滚动，六项固定，藏一半等于把「咪咕只能检索」也藏了），结果 `IosListRow` 带音质牌（无损 = 强调色 α0.14 填充 + α0.55 描边 + 10sp w600，320K/128K = `segmentTrack` 灰）与元信息（时长 / `N 首` / 播放量），副标「歌手 · 平台」（多歌手「 / 」连）；`MusicSearchRow` 有 `song` 才能播（`musicBook` → `adoptRemote` → 整批 `queue.setList` → `onOpenBook`），有 `playlist` 才转 `chevronRight`（`onOpenPlaylist`），咪咕的歌只标「仅检索」并弹一句实话；四类五家全通（歌单 × QQ 走 `musicu` 的 `search_type:3`、歌单 × 咪咕走 PC `search_all.do` 的 `searchSwitch{"songlist":1}`（取不到才退官方歌单广场）），没有「空格」这条分支；听书切过去只换结果面、平台药丸整排收起；320ms 去抖 + `_seq` 防竞态，空态是「热门搜索」的**真榜单**（见下一条 `lib/hot_words.dart`；取不到才退到 8 个写死的种子词）；结果满一屏时表尾摆「加载更多」（`_limit` 每次 +15，重新问同一批源站）；空态另有一组「历史搜索」胶囊（落 `SharedPreferences['search.history.v1']`，15 条上限、新的在前、点一下填回搜索框并重搜、右侧「清空」连落盘一起抹），记词时机只有回车 / 点词 / 点开一条结果三处，不在打字去抖里记（否则「周杰」「周杰伦」会各占一格） |
| `lib/artist_detail.dart` | 484 | 艺术家取数层：`ArtistDetail`（`ArtistProfile` + `List<ArtistAlbum>` + `List<MusicSong>`）。网易云走 `/api/artist/albums/{id}`（`hotAlbums` 首屏取 12 张、其余由艺术家页按 `offset` 自动续接；`publishTime` 格式化成 `YYYY.MM.DD`），酷狗走 `mobilecdn` 的 `singer/info` + `singer/album`；QQ 有 `mid` 时直接走 `musicu`（`GetAlbumList` 取专辑 + `musichall.song_list_server` 的 `GetSingerSongList` 取曲目）；酷我走 `search.kuwo.cn` 的 `artistinfo` + `albumlist` + `artist2music`（`_kuwo()`）；咪咕没有艺术家详情口，按名字去酷狗 `search/singer` 找同名第一位顶替，找不到抛 `ArtistUnavailable`；曲目统一复用 `MusicFeed.songsOf(kind:'artist')`；`more(profile,{offset})` 取下一页曲目（酷狗折成 `singer/album` 的分页、网易云打 `/api/v1/artist/songs?id=&offset=&limit=`，QQ 走 `QqMusicClient.singerSongs` 分页）；`moreAlbums(profile,{offset})` 同理分页取专辑（网易云 `offset/limit`、QQ `GetAlbumList` 的 `begin/num`、酷我 `albumlist` 的 `pn/rn`、酷狗 `singer/album` 的 `page/pagesize`），艺术家页首屏 12 张后自动续接直到某页不满 |
| `lib/ui/artist_page.dart` | 624 | 艺术家页（照 Sollin 形态）：62dp 返回栏「艺术家」+ 头像 104 + 名字 + 档案行（别名 · 来源 · N 首歌曲 · M 张专辑，最多两行）+「播放」强调色胶囊 +「收藏歌手」描边胶囊（走 `library.v1`，key `artist:<sourceId>:<id>`）+「收藏到账号」胶囊（仅网易云歌手，走 `account_actions` 的 weapi）；+「专辑」横滑 118 宽卡片（封面 / 名称 / `日期 · N 首`）+「全部歌曲 · 已加载 N 首」列表 + 尾部「加载更多 · 还剩 N 首」（`songsPage` 分页，按 `playRid` 去重续接）；点播放整张入队，「播放全部」语义同歌单页 |
| `lib/album_detail.dart` | 304 | 专辑取数层：`AlbumDetail`（`AlbumProfile` + `List<MusicSong>`）。曲目先复用 `MusicFeed.songsOf(kind:'album')`，再按来源补元信息：网易云 `/api/album/{id}`（`description` / `publishTime` / `size` / `artist.name`），酷狗 `mobilecdn` 的 `album/info`（`intro` / `publishtime` / `songcount`），酷我 `search.kuwo.cn` 的 `stype=albuminfo`（单引号 JS，`img` / `info` / `songnum`），咪咕 `MIGUM3.0/resource/album/v2.0`（`title` / `imgItems` / `summary` / `totalCount`），其余用列表项字段兜底；`_dateOf` 兼容秒与毫秒时间戳，`trackCount` 为 0 时用曲目数补；**QQ 专辑另走 `_qq()`**（`fcg_v8_album_detail_cp.fcg?albummid=`，`getAlbumInfo.Fsinger_all` / `getAlbumDesc.Falbum_desc`，专辑 id 是 albumMid 字符串） |
| `lib/fav_store.dart` | 177 | 收藏的书目快照：`FavMeta`（id / sourceId / remoteId / title / artist / cover / total / rid / atMillis，`ofBook` 从已入库的书拍快照、`toRemoteBook` 还原成补集表用的 `RemoteBook`）+ `FavStore`（prefs `fav.books.meta`，一行一条 JSON，坏行跳过）；`fav.books` 仍只回答「收没收」，这一层回答「长什么样」—— 冷启动后库里没有这本书，收藏页也画得出来 |
| `lib/library_store.dart` | 153 | 音乐库收藏的读写：`LibraryKind`（album / artist / playlist）、`LibraryEntry`（kind / sourceId / id / name / cover / artist / date / trackCount / aliases / quality，`key` = `kind:sourceId:id`），`LibraryStore.load()` 逐行解析 JSON 并把老版本只存 `src:id` 的两份 prefs 迁进来，`contains` / `toggle` / `remove` / `_save`；专辑页、艺术家页、歌单页都只经它读写，库页从这里取列表 |
| `lib/ui/album_page.dart` | 627 | 专辑页（照 Sollin 形态）：62dp 返回栏（专辑名）+ 大封面 128（自带投影）+ 名称 + 两行档案（歌手 · 来源 / 日期 · N 首）+ 可展开简介（3 行后「展开/收起」）+ 四胶囊（「收藏到音乐库」走 `library.v1`，key `album:<sourceId>:<id>`；「收藏到网易云」只在网易云专辑出现，打 `account_actions` 的 weapi 订阅；「下载全部」把整张曲目交给宿主入下载队列；「刷新」强制重取）+ 两宽键（「播放」/「随机播放」）+「歌曲 N」列表（行尾带 `playlist.quality` 的档位牌，10sp）|
| `lib/book_search.dart` | 257 | 听书检索 + 两块本地榜：`BookSearchService.search(keyword,{dictionary,includeSongs,includeBili})` 五路源站并发（remote / 酷我 / 酷我听书 / 蜻蜓 / B站）；`BookSearchHistory`（prefs `book.search.history.v1`、15 条上限、`ValueNotifier` 供界面同步、`remember` / `clear`）；`BookHotWords`（酷我听书 `tingshu.kuwo.cn/api/v2/search/hotWord`、TTL 30 分钟、`peek` 只读内存/磁盘、`ensure` 单飞补网、`parseHotWords` 取 topData.word + searchData[].word 去重最多 12） |
| `lib/ui/book_search_surface.dart` | 390 | 听书结果面（嵌在音乐搜索页同一页里，不压新层）：空词摆「热门搜索 / 历史搜索（带清空）/ 试试这些」三组胶囊；有词 350ms 去抖 + `_seq` 防竞态，结果「有声书（N）」分组卡；点开按 sourceId 分流（B 站交宿主 `onOpenRemote`，其余 `loadBook` / `loadTingshuBook` → `adoptRemote` → `onOpenBook`） |
| `lib/account/account_actions.dart` | 110 | 网易云账号动作：`NeteaseAccountActions.albumFavorite / artistFavorite / playlistFavorite` 统一走 weapi（`POST music.163.com/weapi/{album|artist|playlist}/{sub|unsub|subscribe|unsubscribe}`，表单 `params` + `encSecKey`），从 cookie 的 `__csrf` 取歌单 token；把 `200 / -462|301|250 / 400|-460 / 其它` 折成人话返回给 toast；没登录直接回「先在设置 → 账号 登录网易云」 |
| `lib/account/netease_weapi.dart` | 67 | 网易云 weapi 签名：`NeteaseWeapi.encrypt(payload)` 做两层 AES-CBC-PKCS7（`0102030405060708` / `0CoJUm6Qyw8W8jud` 预置 key + 随机 16 字符 secret），再用固定公钥做 textbook RSA（`secret` 反转左补零到 128 字节）得 256 位十六进制 `encSecKey` |
| `lib/hot_words.dart` | 415 | 联网热词：空态那排胶囊的文字来源。键与 `MusicSearchSource.id` 对齐（`wy` / `qq` / `kg` / `kw` / `mg`）外加 `bili`；六家各自 8s 超时、各自 try（一家挂只丢一家），结果整体落 `SharedPreferences['search.hotWords.v1']`（带 `at` 时间戳，`ttl` 30 分钟），冷启动先摆磁盘那份再补网；`HotWords.merge` 轮转交错去重截 12 条，避免前八个全来自一家。接口（2026-11-04 实测）：网易云 `/api/search/chart/detail?id=HOT_SEARCH_SONG%23%40%23`（备用 `/api/search/hot?type=1111`）、QQ `u.y.qq.com/cgi-bin/musicu.fcg` 的 `GetHotkeyForQQMusicPC`、酷狗 `gateway.kugou.com/api/v3/search/hot_tab`、咪咕 `jadeite.migu.cn:7090/music_search/v3/search/hotword`、酷我 `hotword.kuwo.cn/hotword.s?...tabid=1`（`status=ok` 取 `tagvalue[].key`）、B 站 `s.search.bilibili.com/main/hotword` |
| `lib/ui/ios/category_grid.dart` | 317 | 题材渐变磁贴：`IosCategoryTile`（label/icon/start/end）+ `kEchoCategoryTiles` 12 个源站顶级栏目 + `kMusicGenreTiles` 12 个曲风（音乐模式用）+ `categoryTileOf` 兜底 + `SliverCategoryGrid`（2 列、ratio 1.55、圆角 14、右上 -8° 白色 α0.22 大图标）。12 块一律 eager 建，不做懒加载 |
| `lib/ui/ios/app_icons.dart` | 318 | role-icon 适配层：`abstract final class AppIcons`，127 个 `static const IconData` 角色常量（全站只从这里取字形，`lib/` 里裸 `Icons.*` 与 `LucideIcons.*` 已归零）+ `structural`（导航 4 + 设置 6，互不相同，测试锁）+ `catalogue`（128 条，供测试枚举，Dart 无反射）。运输键仍是 `am_transport.dart` 的自绘字形 |
| `lib/ui/shelf.dart` | 1153 | 书库：自绘不透明底、折叠顶栏（62→56）、66dp 列表行、1:1 收藏栅格；音乐模式下不再逐首平铺，只留七行入口（最近播放 / 我喜欢 / 我的歌单 / 我的收藏 / 收藏的专辑 / 收藏的歌手 / 收藏的歌单），副标报数量或引导文案，行不通时 `onTap` 为 null |
| `lib/ui/all_books.dart` | 227 | 「查看全部」页：`IosLargeTitle` + `IosListRow`（封面 54、副标「演播者 · N 回」），落在全部书目而非收藏夹。顶栏 delegate 是本页私有实现 —— `IosTopBarDelegate` 会把标题当常量，p=0 时树上就有第二个同名 Text |
| `lib/ui/sleep_sheet.dart` | 281 | 睡眠定时面板：预设七档 + 自定义输入（5–180 分钟夹取，输入区挂在行的 footer 上，收起时不跳高） |
| `lib/ui/back_policy.dart` | 30 | `resolveBackTarget` 纯函数：关层 / 退设置 / 回发现 / 退出 |
| `lib/ui/pressable.dart` | 95 | `Pressable`：只报告按下态 |
| `lib/ui/tap_pop.dart` | 101 | `TapPop`：轻点也有可见位移，减动态时瞬间到位 |
| `lib/ui/toast.dart` | 84 | 提示条：2.1s 自动收起 |
| `lib/state.dart` | 1417 | `AppState`：`metas`（恒空）、历史、收藏、断点、预加载档位、倍速、**歌词字号（`pref.lyricScale`，滑杆 18–40 sp → 系数夹取 `kLyricScaleMin..kLyricScaleMax`）**、**歌词对齐（`pref.lyricAlign`，center/left）与字体（`pref.lyricFont`，system/device/serif/mono，认不出的值回落默认档）**、**逐字高亮速度（`pref.lyricGlowSpeed`，0.5–2.0，步进 0.1）**、**「…」表的行序（`set.moreSort` / `set.moreOrder`）**、`adoptRemote` / `adoptMany`、`clearHistory`、首页推荐来源偏好（`set.homeRecEnabled` / `set.homeRecOrder`，语义交给 `MusicSources.resolve`）、**动态背景静止模式（`meshStatic` / `set.meshStatic`，源码 `MeshStaticModeKey`）**、**「一键对齐」的锚点（`lyricCursorAt` / `markLyricCursor` / `alignLyricToCursor`：歌词页换行时报上当前句显示时间，点一下按「此刻」重算本曲校正，不落盘）**；历史行的源按本地 id 前缀反查 |
| `lib/player.dart` | 1922 | `PlayerService`：`_gen` 代号、`isMusic` 钩子（音乐模式「下一首」到头时用 `_promoteMusicSeed` 拿 `state.musicSeed` 补出整列）、换源重试、`_recoverStall`、外部暂停认账（通知卡片 / 线控把平台层按停时不经过 `pause()`：播放中由 `_stSub` / `onPauseCommand` 当场收尾，装载中先记代号再由 `_loadInternal` 的起播闸门消费，见 `_adoptExternalPause` / `_externalPauseGen`）、**起播也要认账**（平台每次 play 必须有主人：我们的 `play()` / 装载自动起播 / `onPlayCommand` 盖章；三样都没有就 `_refuseForeignPlay` 按回去 —— 否则暂停后播微信语音、语音一结束歌自己就唱起来了）、`_beginPauseInterruption` / `_endPauseInterruption`（中断前的意图、中断后的续播与防自动恢复窗口）、定时关闭、边听边缓存、预加载排程、通知卡片按钮接线 |
| `lib/source.dart` | 1293 | `SourceRouter` / `Source` / `SourceException` / `ByteProbe` / `SourceErrorKind`；`resolveForCache` / `prefetch` 不计统计 |
| `lib/source_rules.dart` | 523 | 声明式规则源：模板替换、点分取值、错误归类；`assets/sources/rules.json` 缺失不拦启动；可远程下发（版本单调 + 域名白名单） |
| `lib/subsonic.dart` | 722 | 自建库：Subsonic v1.16.1 签名、地址归一、专辑 → `BookAudio` 映射、`stream` 直链与 `subsonicSourceSpec` |
| `lib/music_netease.dart` | 641 | 听歌链路：网易云搜歌（`/api/search/get/web`）+ 封面（`/api/song/detail` 要带 `appver=2.0.2&os=pc`）+ ikun 换链（flac→320k→128k）+ 歌词（`/api/song/lyric/v1` 带 `yv/ytv`，有 yrc 走逐字、否则回落整行），`wy:` rid、一首歌 = 单集专辑 |
| `lib/music_platform.dart` | 213 | 平台登记表：`MusicPlatform.netease / qq / kugou / kuwo`（id `wy`/`qq`/`kg`/`kw`、rid 前缀、文案、`feed` 标记）+ `feedPlatforms`（首页只有网易云 / QQ / 酷狗三家 —— 酷我榜单要 `kw_token`）+ `MusicSources`（`resolve` 三条容错、`canTurnOff` 至少留一个、`toggle` 回插原位、`reorder` 补漏、`chipLabel` 三态）。酷我的 `ridPrefix` 是占位：它的歌在播放链路上是**裸数字 rid**，`fromRid` 认不出，只靠 `RemoteBook.sourceId == 'kw'` 认身份 |
| `lib/music_qq.dart` | 730 | QQ 音乐：`fcg_myqq_toplist` 榜单索引 + `fcg_v8_toplist_cp` 榜单歌曲（`GetDetailSongList` 习惯性套 `data.songlist`，停产榜却把 `songlist` 摆在顶层，两种都要认） + `fcg_get_diss_by_tag` 歌单广场 + `musicu.fcg` 的 `uniform_get_Dissinfo` 取歌单歌曲（旧 qzone 口已回 `subcode 4000`）；`qqRid` 把 mid/歌名/歌手/时长 base64url 进 `qq:`；`singerSongs` / `parseSingerSongs` 走 `musichall.song_list_server` 的 `GetSingerSongList` 分页取歌手曲目（`songsPage` 只认 artist 类歌单且 `mid` 非空）；**播放不在这里**：`lib/music_qq_direct.dart` 走官方 vkey 直连（`get_song_detail_yqq` 拿 `media_mid` → `CgiGetVkey` 换 purl），匿名只给免费歌 128K，会员曲如实抛版权 |
| `lib/music_kugou.dart` | 649 | 酷狗：`rank/list` + `rank/song` + `m.kugou.com/plist/index&json=true` + `special/song`（榜单歌与歌单歌同形共用解析），封面按 albumid 把 `{size}` 换 240 并进进程缓存；`kg:<hash>` 走 `getSongInfo.php?cmd=playInfo` 官方匿名直链 |
| `lib/music_book.dart` | 97 | 歌 → 单集专辑：`musicBook(song)`（rid 取 `playRid`）、`musicBookOfRemote(book)`（rid 归一化：酷我音乐裸数字补 `kw:`、网易云现拼 `wy:<id>`；QQ/酷狗/咪咕拼不回时由 `main.dart` 的 `_rescueMusicBook` 按「歌名+歌手」回搜补 rid）、`isMusicBook`；`notifyLineOf` / `notifySubtitleOf` 决定通知三行写谁（音乐：歌手 + 第三行留空；有声书：书名 + 主播。音乐书的 title 字段就是歌名，直接拿它当第二行等于歌名印两遍） |
| `lib/music_lyrics.dart` | 454 | LRC 解析：多时间戳 / `[offset:]` / 内联标记清洗、二分定位当前行、译文按 80ms 容差配对；`parseYrc` 解析逐字行、`glyphsOf` 把词时长按字数均分成字 |
| `lib/app_mode.dart` | 100 | 内容模式已收口音乐：`AppMode` / `ModeController` / `ModeScope` 保留兼容，启动即把 `app.mode` 钉成 music |
| `lib/music_feed.dart` | 663 | 音乐内容源：`MusicClient` 抽象 + `musicClientFor(platform)` 五平台分发（网易云四接口 / QQ / 酷狗 / 酷我详情 / 咪咕详情），`MusicSong` 带 `source` / `rid`（`playRid` 兜底拼前缀）、`MusicPlaylist` 带 `kind` / `playCount`（徽标要播放量不是曲目数）；`playlists({String? cat})` 只有网易云认分类，走 `/api/playlist/list?cat=…&order=hot`（`/api/top/playlist` 已 404），传「全部」或不传仍走 `/api/personalized/playlist`；顶层 `formatPlayCount(int)` 是亿/万文案唯一出口；缓存是 `Map<String, MusicFeed>`，键 `'<平台id>|<cookie>'` —— 换号各留一份，游客口径不串号；`songsOf(playlist)` 取代原来按 id 取；`songsPage(playlist,{offset,limit})` 是艺术家分页的默认空实现，网易云（`/api/v1/artist/songs`）与酷狗（`singer/album` 页码）各自覆写 |
| `lib/music_kuwo.dart` | 284 | 酷我详情取数：`KuwoMusicClient`（`MusicClient` 实现，`kind` 分流：歌单走 `nplserver.kuwo.cn/pl.svc`、专辑走 `search.kuwo.cn stype=albuminfo` 的单引号 JS、歌手走 `stype=artist2music`）；三个解析器 `parseKuwoPlaylistSongs` / `parseKuwoAlbumSongs` / `parseKuwoJsSongs`，`musicrid` / `id` 两种 id 字段、`&nbsp;` 还原、`formats` 推档位（ZPLY 母带 / ALFLAC 无损 / MP3H 320K / MP3128 128K） |
| `lib/music_migu.dart` | 240 | 咪咕详情取数：`MiguMusicClient`（专辑走 `MIGUM2.0/content/queryAlbumSong`、歌单走 `MIGUM3.0/resource/playlist/song/v2.0`）；解析器 `parseMiguAlbumSongs` / `parseMiguPlaylistSongs`，`rid=mg:<contentId>:<copyrightId>`、`singerList` 拼多歌手、`audioFormats` 取最高档（ZPLY/ZQ24/SQ/Z3D/HQ/PQ）。**咪咕官方不给直链；搜索/详情挂 `mg:` rid，播放走 lx-mg 音源（脚本出链，或无脚本时跨源兜底）** |
| `lib/music_search.dart` | 2053 | 两件事，一套解析。①**换源用的「同一首歌」搜索**：`MusicSongSearch.search(platform, keyword, {limit = 3})` 五平台分发（网易云复用 `NeteaseClient.search`；QQ 走 `search_for_qq_cp`，必须带 `Referer: https://y.qq.com/`，缺了 `totalnum=0`；酷狗走 `mobilecdn.kugou.com/api/v3/search/song`；酷我走 `search.kuwo.cn`；咪咕走 PC 新口 `_miguHits`，`parseMiguPcSongs` 交 `mg:` rid），异常一律吞成空列表 —— 搜不到不该把播放页炸掉；解析 `parseNeteaseSongs` / `parseQqSongSearch` / `parseKugouSongSearch`。②**搜索页用的四类型 × 五源**：`rows(kind, keyword, {sources})` `Future.wait` 并发、逐源 catch 回空表；解析函数按源拆开（`parseNeteaseAlbums` / `parseNeteaseArtists` / `parseQqSmartbox` / `parseKugouPlaylists` / `parseKugouAlbums` / `parseKugouArtists` / `parseKuwoSongs` / `parseKuwoPlaylists` / `parseKuwoAlbums` / `parseKuwoArtists` / `parseMiguSongs` / `parseMiguAlbums` / `parseMiguArtists` / `parseMiguPcSongs` / `parseMiguPcAlbums` / `parseMiguPcArtists` / `parseMiguPcPlaylists` / `parseQqPlaylists` / `parseQqAlbumList` / `parseMiguSquarePlaylists`），另有三块合流器 `mergeAlbumRows` / `mergePlaylistRows` / `qqTopSingerMid`；QQ 那几个口是 POST，走可注入的 `poster` 钩子 —— `_postJson` 的 content-type 必须写 `req.headers.contentType = ContentType.json`（用 `headers.set` 会抛，QQ 歌单会静默成空表），酷我那家的响应是**单引号 JS 字面量**不是 JSON，所以另有一个括号配平的 `kuwoItems(body, key)` 逐对象抠字段 |
| `lib/music_search_rows.dart` | 204 | 搜索页的三种值对象：`MusicSearchKind`（歌曲 / 歌单 / 专辑 / 艺术家；听书是 view 里的第五格，不在这个枚举里）、`MusicSearchSource`（五家 + 各自对应的 `MusicPlatform`，咪咕没有独立 platform（歌曲行靠 song 的 `mg:` rid 播，`playable` 由 `song` 判））、`MusicSearchRow`（kind / source / id / mid / title / subtitle / cover / meta / quality / `song?` / `playlist?`，`playable` / `openable` 由后两个字段推），外加 `compactCount`（`1.2 亿` / `3718 万`）；`detailable` 放 QQ 专辑与 QQ 歌手进来（`albumMid` / `singerMid` 塞进 `MusicSearchRow.mid`，再转给 `MusicPlaylist.mid`），`tryOfId` 把 sourceId 反查回 `MusicSearchSource` |
| `lib/ui/tune_sheet.dart` | 557 | 「音质与换源」表：一张 sheet 两半 —— 上半跨平台换源（平台下拉 + 搜索胶囊 + 三行候选，当前那条打勾、其余给播放图标），下半是七档全摆（`MusicQuality.displayOrder`，**`actual ?? wanted` 那档打勾**、每档一句人话副标）。返回 `sealed TunePick`：`TuneSourcePick(song)` / `TuneQualityPick(quality)`；点当前候选返回 `null`；表底不摆说明文字 |
| `lib/account/account_platform.dart` | 239 | 四平台登记表：登录页地址、登录后读哪个 cookie、要不要桌面 UA、酷狗为何标「不可用」；cookie 手写解析（`1&_token` 带 `&`） |
| `lib/account/account_store.dart` | 183 | 会话落盘：`AccountSession` / `AccountBook` / `AccountStore`，单键 `acct.sessions` 明文 |
| `lib/account/login_page.dart` | 262 | 内嵌 WebView 登录页：按平台选 UA、把 1200px 桌面页等比缩回屏幕、`getCookies` 读系统 jar（HttpOnly 也能读） |
| `lib/account/recommend.dart` | 390 | 三平台推荐解析（网易云 `personalized/playlist`、酷狗榜单、喜马拉雅 `/revision/category/v2/albums`） |
| `lib/ui/account_page.dart` | 405 | 账号页：四行登录态（`IosListRow` + 29dp 图标块，"登录" / "不可用" 走行尾文字）+ 「账号推荐」预览，登录态变化回传给设置页 |
| `lib/ui/music_library_page.dart` | 543 | 音乐库的七个二级列表（最近播放 / 我喜欢 / 我的歌单 / 我的收藏 / 收藏的专辑 / 收藏的歌手 / 收藏的歌单）：`MusicListKind` 七档，后三档从 `LibraryStore` 读本地收藏（收藏行的行尾挂删除键，走 `LibraryStore.remove`）（专辑行换出 `kind:'album'` 且带 `mid` 的歌单，歌手行交 `MusicSearchRow` 开艺术家页）、`MusicListRequest` 只带账号那两档的载荷（`MyMusic` 在 ShelfView 手里，不进 AppState），本地三档自己问 state；视觉照 `AllBooksView`（62dp 返回栏 + 大标题折叠 + 从文字左缘起的发丝线）；点歌整份入队（`enqueueSongs`），否则单集专辑放完就没有下一首 |
| `lib/ui/music_playlist.dart` | 522 | 歌单详情页：封面 148 圆角 12 + 播放全部 + 「收藏歌单」/「下载全部」两枚描边胶囊 + 56dp 曲目行（面板行旁带 `playlist.quality` 的档位牌），点行 `musicBookOfRemote` → `adoptRemote` → 走同一条播放链路（QQ / 酷狗的歌同样落这里）；「播放全部」用 `adoptMany` 一次收编整张歌单（不这么做的话待播清单里除当前曲全是「未知曲目」）；行副标优先源站播放量（`45.5 万` / `1.2 亿`，缺了才退回歌手名），行尾是 Cupertino chevron（lucide 的 `chevron_right` 在 18dp 会糊成一条线） |
| `lib/core/am_layout.dart` | 450 | 音乐播放页的全部尺寸：`mainControlsHeight`（= 313，由 `bottomPad 16 + 动作条 48 + transportToActions 40 + 运输行 84 + progressToTransport 19 + 进度块 52 + infoToProgress 8 + 歌名块 46 + coverGap 30` 求和得出，不再写死）、`artworkTopLimit 40`、`timeRowHeight 22`（源码 heightIn min 22，多出的 5dp 从 progressToTransport 让出）、`scrubHeightIdle 7 / scrubHeightActive 12 / scrubPressScale 1.05 / pendingSeekHold 1000ms`、`scrubTrackOpacityIdle 0.6 / scrubTrackOpacityActive 0.8`（乘在未播 0.5 / 已播 1.0 的白 α 上，得 0.30/0.40 与 0.60/0.80）、`scrubTimeAlphaIdle 0.45 / scrubTimeAlphaActive 0.62`（**没有拇指常量了**：源码不画 thumb）、`actionDot 34 / actionGlyphStar 24 / actionIconAlpha 0.8`、`playSize 64 / transportSize 44`、`PlayPlan playPlan(Size)`（按 `k=(w/360).clamp(0.90,1.25)` 等比放大各段，矮屏只缩控制区 `controlsScale`、不压封面；见 ui-design「分辨率自适应」）；页面里不写字面量 |
| `lib/core/am_motion.dart` | 171 | 播放页动效的数值表：一个 spring 主时钟（damping 1.2 / stiffness 800）+ 进度条按下 spring（damping 0.6 / stiffness 200，`scrubSimulation` 同样必须 `snapToEnd`）+ 换歌封面呼吸 250ms（`artworkSwap`）；`lyricSimulation` 必须 `snapToEnd: true` —— `AnimationController.animateWith` 没有这个参数，弹簧停下时 value 停在 0.9999x，页面里所有 `>= 0.999` 的落地判据就永远不成立（飞行标题行不消失、队列槽位不显封面）+ 封面/歌词/清单各段从同一个 p 派生的刻度 |
| `lib/ui/now_playing.dart` | 1573 | 音乐模式播放页：单 Stack 舞台 + 一个 spring 主时钟（七层按同一个 p 各自动、不再 AnimatedSwitcher 硬切）。三态（主态 / 歌词 / 待播），顶部 58×4 抓手（主态点它收页、非主态先回主态），主态封面内缩 26 + 圆角 12 + 18/17sp 标题行（末端星标 + 更多两颗**无底盘图标钮**：命中区 34、图形 24/22、白 α0.8、间距 12）+ 7dp 进度条（**无拇指**：只两段圆角矩形，未播 White α0.5 / 已播纯白再乘 trackOpacity 0.6/0.8；按下由 Listener 的 pointerDown 立刻弹到 12、整块 ×1.05、命中区 28；松手才 seek + heavyImpact + 1000ms pendingSeek；键盘 ←/→ ±5%、HOME/END；`Semantics(slider:)` 百分比 + 增减动作）+ 22 高时间行（左 12 w500 / 右「-剩余」11 w700）中间的音源胶囊 + 84dp 运输行（play/pause 字形盒 64、切歌 44，命中区 64）+ 48dp 动作条（整行 α0.5，次序照源码 LYRICS / PLAY_MODE / QUEUE：歌词 / 播放模式 / 待播；歌词键在歌词态是选中态 = 实心字形 `lyricsFilled` + accent、那颗 α 1.0（其余 0.5）；白圆抠字只留给睡眠定时这类开启态，未启用），歌词态无运输键，待播行 56dp 带拖柄。**歌名块与歌词态小标题行是同一行**（`AmTitleRow` 的内距 26→28.5、字号 18/17→16/15、封面格 0→68 全随 p 插值），不是两块交叉淡入。歌名行末端的「…」弹 `MoreActionsSheet`（七条动作 + 三档行序，见 `lib/ui/more_actions.dart`） |
| `lib/ui/more_actions.dart` | 632 | 「更多操作」表 + 歌曲信息表：`MoreAction` 七条（带 MeiloX 的 frequency/risk 档位）、`MoreSortOrder` 三档、`resolveMoreOrder` 纯函数（同分保持声明序）、`showMoreActionsSheet` / `showSongInfoSheet`；编辑态用 `ReorderableListView` + 拖柄，点完成才落盘 |
| `lib/ui/am_chrome.dart` | 313 | 播放页共用的四块零件：`AmHandle`（抓手）、`AmTitleRow`（歌名行 + 星标 / 更多；`coverSlot` / `coverGap` 让它一路长成歌词态那一行）、`AmRoundAction`（无底盘图标钮：命中外框 34、图形 24/22、白/黑 α0.8、按下无底盘无底色）、`AmSourceChip`（时间行中间的音源胶囊；标签先看 rid 前缀 `wy:`/`qq:`/`kg:`/`kw:`…，认不出再退到书本 id 首字母 `w`/`n`/`g`…，都认不出才写「在线音源」） |
| `lib/ui/am_transport.dart` | 652 | 运输键三件套（照 MeiloX/Apple Music 源码还原）：`AmGlyph` 比例常数 + `amPlayGlyph`/`amRoundedTriangle` 自绘字形 + `AppleMusicPlayPauseIcon`（300ms 缩放相位形变：0–60ms 缩到 0.3、60–280ms 弹回）+ `AppleMusicSkipButton`（13 帧采样、520ms 三连击、上一首整块镜像）+ `AppleMusicTransportButton`（按下 40ms 白色 α0.10 洗色、抬起 300ms 退场、置灰 α0.32 且手势自挡） |
| `lib/song_queue.dart` | 58 | 点一首歌就把整份列表排进队列（`enqueueSongs` / `enqueueBooks`），四个入口共用：歌单详情、搜索结果、首页音乐板块、发现页音乐板块。`_followQueue` 要 `hasMultiple` 才接管，单曲队列会让「下一首」直接 return |
| `lib/ui/now_playing_backdrop.dart` | 159 | 播放页取色背景：封面 45σ 模糊 + 暗色 `darken 0.22` / 浅色 `screen 0.20` + 竖向三段遮罩 + 饱和度 ×1.35（浅色下不提饱和就会把白封面洗成水泥灰）；兜底底色 `playerBackdropBaseColor(palette, dark:)` 分浅/深两档（深 0.30/0.10、浅 0.20/0.58），浅色下拿深档垫会先闪一块近黑 |
| `lib/core/net_image.dart` | 14 | 网络图片请求头：网易云图床按 UA 拦人（`Dart/x.y` 403、浏览器 UA 200），只给 `music.126.net` 加 |
| `lib/lyric_fallback.dart` | 989 | 歌词兜底：网易云没收录就按语种换链（中文 酷狗→lunabeat→lrclib、拉丁 lrclib→lunabeat→酷狗），只收带时间轴的词；**逐字优先**（行级结果先记下继续问，拿到带 `words` 的 TTML 立刻采用）；`TextTransport` 可注入，`LunabeatFetcher` 走 ttml-hub 索引（缓存 6h，**前缀/包含命中必须歌手也对得上**，否则算另一首歌直接弃）；连不上与没收录用 `failed` 分开；`lyricFitsDuration`（**词比音频长出 5s 以上**就丢弃，短了不动）在**收候选时**就生效，出口再兜一次给不经过链的直取路径 —— 否则「逐字错歌顶掉正确行级、出口再把赢家清空」会退化成空态 |
| `lib/lyric_ttml.dart` | 212 | TTML 解析：`<p>` / `<span begin end>` 双层时间（秒为十进制小数，兼容 `0:17.184` / `17184ms`）、`x-translation` 按 1000ms 容差挂到最近正文行、`x-bg` 丢弃、HTML 实体解码、无 span 退成行级；输出 `Lrc`（`Lrc.fromLines`） |
| `lib/ui/lyrics_view.dart` | 1300 | `LyricsPane`：按 rid 取词（听书不联网直接空态）、整屏居中滚动，当前行 28sp w700、其余 20sp 并按距离退透明度（0.44→0.16）与加 `ImageFilter.blur`（双向距离表 0/13/17/22 与 0/8/13/17/22 px，切行 300ms 过渡）、每行最多跟一行译文；**展示时钟**：`position` 是 200ms 一档的上报值，只用来对齐，两次上报之间按 `playing`×`speed` 自己走（对齐只前不退：落后 ≤260ms 当量化滞后不理，更久才硬对齐）；**逐帧只在当前行正扫光时跑**，扫完停表、改由一枚排在下一行边界的 `Timer` 醒来（LX Music `line-player.js` 的 TimeoutTools 口径）；暂停冻住、封面态不转；换行经 `onLine` 把当前句的显示时间报给宿主（「一键对齐」的锚点，没唱到第一句报 null）；`dark` 参数决定墨色；`controlsTop` 同时决定落点与底部渐隐带端点（取**进度条轨道顶**，固定不随控件显隐移动） |
| `lib/failover.dart` | 644 | 跨源换源：候选打分（时长 / 回号 / 标题）、同源只留最像、预算 8 请求 / 10 秒 |
| `lib/kuwo_catalog.dart` | 647 | 酷我音乐站 + 听书站搜索与集表，`decodeLoose` |
| `lib/home_feed.dart` | 416 | 首页榜单编排（`ranked` / `singles`） |
| `lib/models.dart` | 467 | `BookMeta` / `BookAudio` / `Episode`，集序归一、通知标题、`prettyArtist` 分隔符清洗 |
| `lib/remote_catalog.dart` | 358 | `RemoteBook` 与六源标识（含 `wy` 网易云）、`heat` 归一、`localId` 与反向的 `sourceOfLocalId` |
| `lib/echo_home.dart` | 208 | m.mekui.com 首页 flight 数据 → 12 栏目 + 8 区块 |
| `lib/echo_categories.dart` | 138 | 12 个顶级栏目写死表 + `nameOf` 子栏目反查 |
| `lib/qtfm_catalog.dart` | 231 | 蜻蜓 FM 搜索 / 频道翻页 / 单集直链 |
| `lib/bili.dart` | 427 | 哔哩哔哩直链：WBI 签名、游客 `buvid`、DASH 音轨选档 |
| `lib/bili_catalog.dart` | 399 | 哔哩哔哩搜索与详情：听书片四档过滤、合集摊平 |
| `lib/palette.dart` | 233 | `CoverSampler`：封面取色 → 三档明度配方 |
| `lib/mesh/bhp_mesh.dart` | 276 | BHP 网格求解：`_kH` Hermite 基 + `precompute = H_T·(mT·H)`、每 patch 解 x/y 两组系数、`gridW=(cpW−1)·n`、`Uint16` 索引；`pickPreset` 八成取手调预设、两成程序化生成 |
| `lib/mesh/control_points.dart` | 270 | `ControlPoint`（切线构造时算一次）、`ControlPointPreset/Conf`、`generateControlPoints`（内点扰动 + 噪声梯度偏移 + 3×3 高斯多轮平滑） |
| `lib/mesh/control_point_presets.dart` | 297 | 六组手调控制点，直接由 `ControlPoint.kt` 解析生成（5×5 / 4×4 / 4×4 / 5×5 / 5×5 / 5×5），数值原样保留 |
| `lib/mesh/album_texture.dart` | 311 | 封面 → 32×32 色浆：盒式降采样 + 对比 0.4 → 饱和 3.0 → 对比 1.7 → 亮度 0.75（全程 float 不中间 clamp）+ 四趟半径 2 盒式模糊；`sampleArgb` 走 MIRROR 双线性；`loadAlbumTexture` 经 `CoverCache` 读盘解码 |
| `lib/miui_island.dart` | 263 | 通知快照解析 + 超级岛能力探测（Dart 侧）；设置页已无岛入口，只剩「复制诊断信息」借它取品牌 / 机型 / 系统版本 |
| `lib/query.dart` | 137 | 拆词、拼音回译、相关度重排、`rankFuse`（歌与书按倒数排名融合成一张表；**当前无调用方**，搜索页已改成主/次两段，函数与 `test/query_test.dart` 保留） |
| `lib/notif_controls.dart` | 74 | 通知卡片两侧按钮：收藏、播放模式；图标名与 `res/drawable-*` 里的 PNG 一一对应；`shouldAcceptPlayCommand` + `kAutoResumeGuard`（3s）判一条播放命令是「用户按的」还是「中断结束后系统替用户按的」 |
| `lib/cover_cache.dart` | 162 | http 封面 → 本地文件缓存（喂给 Java 侧解码），落盘前中心裁成 512 方图 |
| `lib/audio_cache.dart` | 243 | 边听边缓存：`bookId+rid` → 本地文件，写满才算命中，512 MB 预算按 mtime 淘汰；`usage()` 数占用、`clear()` 连孤儿 `.part` 一起清 |
| `lib/preload.dart` | 154 | `Preloader`：播一集就把其后 0–5 回串行下成整集缓存，`_gen` 作废旧一轮，失败静默 |
| `lib/downloads.dart` | 394 | `DownloadManager`：整本下载串行队列、已缓存回目跳过、与预加载抢写权时让路（`isBusy` / `claimWriting`）；`tasks` 只读快照给设置页下载卡 |
| `lib/ui/failover_sheet.dart` | 381 | 「换源试试」面板：四路目录并行搜候选、按分数列前三条 |
| `lib/ui/subsonic_page.dart` | 712 | 自建库设置页：三格输入、测试连接、保存 / 清除、按 40 本一批浏览与入库 |
| `lib/ui/cache_page.dart` | 206 | 「下载与缓存」界面件：`DownloadTasksCard`（下载任务列表，运行中可停、结束显示已完成/已停止）、`PreloadSlider`（一格内左标题右读数、滑杆挂在 footer）、`CacheUsageRow`（集数 / 大小 / 清空） |
| `lib/ui/data_page.dart` | 179 | 「数据与存储」三张卡：`DataSummaryCard`（历史 / 收藏 / 本次书库）、`BackupCard`（导出进剪贴板 / 从剪贴板恢复，两个按钮共用 busy）、`ClearHistoryRow`（只清历史，空历史时按钮置灰）。三张卡只吃纯数据与回调，所以能单独 pump 出来测 |
| `lib/ui/source_rules_page.dart` | 181 | 「音源链路」面板：规则源版本 / 白名单 + 每条链路此刻的可用性、冷却与来源 |
| `lib/source_audit.dart` | 687 | 音源体检：`SourceAuditService`（单例 ChangeNotifier，报告落 `source.audit.report.v1`）。每平台搜一首样本 × 每条认它的内置链路 × 每档、再叠每份启用脚本 × 每档，走 `SourceRouter.probeSource` 取链（不写权重/缓存/冷却）；报告 `SourceAuditReport` 记每行容器/字节/耗时/失败原因，`start` 已在跑则复用同轮，`cancel` 置位；并提供 `SourceAuditScore` / `scores`（调度单元）/ `sourceScores`（一条音源一行）/ `summaryLines`，供路由器把成绩折成一次手排（`src.order.v1`，成功率优先、失败多的沉底） |
| `lib/ui/source_audit_page.dart` | 350 | 「音源体检」页：订阅 `SourceAuditService`，进度条 + 开始/停止/复制报告，按平台分组列每源每档结论 + 小结（一条音源一行、最稳一条）+「按体检结果排序 / 还原自动排序」；退出页面不影响后台那一轮 |
| `lib/mekui.dart` | 110 | 回声直链：MD5 签名 |
| `lib/kuwo.dart` | 80 | 酷我直链：车机端 / 移动端双接口 |
| `lib/ui/ios/kit.dart` | 879 | iOS 控件库：`IosGroupedCard`(`cardRadius` 26，`dividerInset` 缺省 `rowInset` 16 / `dividerTextInset` 62) / `IosIconTile`(34dp 方片·字形 19·α0.12，行文字左缘的唯一来源) / `IosGlyph`(19/22 两档裸字形) / `IosListRow`(52·副标 68) / `IosRowAction`(行尾纯文字动作) / `IosSectionHeader` / `IosFooterText` / `IosEmpty` / `IosSwitch` / `IosSlider` / `IosSegmented` / `IosPopUpButton` + `iosIsDark` / `iosTracking` / `iosAccent` 三个取数口 |
| `lib/ui/ios/nav.dart` | 231 | `IosTopBar`(62dp，页色随 progress 走到不透明，不叠 BackdropFilter) + `IosTopBarDelegate`(SliverPersistentHeader) + `IosLargeTitle` + `IosCollapseTracker`(56dp 折叠距离) |
| `lib/ui/ios/search_field.dart` | 107 | `IosSearchField`：44dp、轨道色底、Cupertino 输入、光标走强调色 |
| `lib/ui/ios/sheet.dart` | 97 | `IosSheetPlate` / `IosSheetGrip`：三张底表共用的版式与 `0.72 / 620` 高度规则 |
| `lib/core/motion.dart` | 52 | 动效 token：五个时长（press 90 / fast 150 / base 200 / slow 260 / page 320）+ 四条曲线 + `reduced` 判定；减动态时 `of()` 归零 |
| `lib/core/app_colors.dart` | 49 | 只剩三个还活着的语义色：`warn`(#FFB340) / `warnInk`(#FFF0D0) / `danger`(#E54848)。`brand`/`paper`/`ink` 一族已退役 —— 强调色走 `iosAccent(context)`，纸面色走 `MeiloSkin`（琥珀是链路告警色，与皮肤的删除红语义不同，刻意独立） |
| ~~`lib/core/nav_inner_shadow.dart`~~ | ~~160~~ | **已删除**（2026-11-02）：内阴影改由 `LiquidGlassSettings.rimShade` / `rimShadeEnds` 表达；同期删除的还有 `nav_edge_highlight.dart`（→ `rimLight`）与 `glass_fills.dart`（→ `glassColor` + `bodyMode.clear`）。手绘三层在形变期每帧要重抓底图，35–43ms/帧 |
| `lib/core/nav_glass_shell.dart` | 214 | 底栏 / 搜索圆钮 / 迷你播放条共用的导航玻璃壳。非 flat 分支里**只有一颗** `GlassContainer(quality: quality, useOwnLayer: true, settings: settings)` —— 容器色 / 内阴影 / 边高光 / 体色压暗 / 外投影全是 settings 字段，壳自己一层都不画。`navGlassQuality(progress)` 决定档位（形变期 `standard`）、`navGlassFlat(progress)` 决定形变期是否整块换成 `FlatNavSurface`（纯 srcOver：底色 + 渐变**分两层**画 —— 塞进同一个 `BoxDecoration` 时 `gradient` 会把 `color` 整条吃掉，底子凭空消失），两端回 `premium`；（见 ui-design.md） |
| `lib/core/anim_scope.dart` | 17 | 全局 `ValueNotifier<bool> playerSheetAnimating`：播放页展开/收起期间把 σ45 / σ64 的封面模糊收成 0（Skia 对 σ0 走恒等），不让两条大半径模糊在形变子树里逐帧重采样 |
| `lib/core/dock_tint.dart` | 80 | 底栏选中块的颜色：`dockIndicatorColor(dark)` = `kDockIndicatorLight 0x4DFFFFFF`（白 30%）/ `kDockIndicatorDark 0x38FFFFFF`（白 22%），2026-12-03 起由实心白改为半透白让底下的液态玻璃透上来；块子永远中性，歌曲色只上进图标与文字。`dockItemWidth` / `dockIndicatorRect`（`index` 可为小数）/ `kDockItemInset 4` / `kDockTintFade 600ms` 是自绘版留下的几何与缓动，换 `GlassTabBar` 后 lib 内已无调用点 |
| `lib/ui/meilo_dock.dart` | 295 | 库 `GlassTabBar.minimizable` 的薄壳：四格 + `trailingButton` 搜索圆，传 `selectedIndex` / `barHeight` / `barBorderRadius` / `indicatorColor: dockIndicatorColor(dark)` / `pressScale: 1.02` / `groupBackdrop: true`；玻璃只给一份 `navGlass(context, dark:)`，`refract` 关时把 thickness / 折射 / 色散归零。2026-11-17 起 `minimized` **恒为 false**（库一旦由假变真会整棵换玻璃，新面首绘偶发一帧白），紧凑态改画两颗自绘 `navGlassShell` 圆（`dock-compact-tab` / `dock-compact-search`），两态同时常驻、按 `_kDockBarFadeOut`(0.55) 分段做透明度交叉，行高按 morph 从 60 收到 50（与迷你条同高）。尺寸取 `MeiloSkin.dockHeight / dockMiniHeight / radiusDock / dockIcon / dockLabel` 与 `kDockCompactDiameter` |
| `lib/core/dock_compact.dart` | 257 | 底栏两态的几何与缓动常量 + 纯函数：`dockSurfaceWidth/Height`、`dockIndicatorAlpha` / `dockTabAlpha` / `dockTabScale` / `dockLateIconScale` / `dockCompactFadeProgress`、`dockTabRect` / `dockTabCenter`、`dockCompactMiniBounds`（紧凑态胶囊左右内缩 52 / 60）、`dockScrollIntent`（横向与 < 3 的抖动一律 none）、`DockScrollTracker`（累积 20dp 才翻转一次，与帧率解耦）、`dockCompactMiniBounds`（紧凑态胶囊左右内缩）、`dockScrollIntent`、`DockScrollTracker`、`dockScrollInRange` / `dockScrollShouldSample`（只采手指拖动 + 未过冲的帧，回弹不参与判定）、`dockScrollAllowed`。换 `GlassTabBar` 后纯几何/透明度那一批（`dockSurfaceWidth/Height`、`dockIndicatorAlpha`、`dockTabAlpha`、`dockTabScale`、`dockLateIconScale`、`dockCompactFadeProgress`、`dockTabRect` / `dockTabCenter`、`kDockCompactFadeStart/End`、`kDockCompactScaleFloor`、`kDockCompactIcon`、`kDockExpandedHeight`、`kDockScrollThreshold/Distance`、`dockScrollIntent`、`dockScrollInRange`）在 lib 内已无调用点，只剩 `test/dock_compact_test.dart` 还在守；仍在用的是 `kDockCompactSize` / `kDockCompactDuration` / `dockCompactMiniBounds` / `DockScrollTracker` / `dockScrollShouldSample` / `dockScrollAllowed` |
| `lib/core/liquid_glass.dart` | 397 | 只有 token 与配方常量，不含任何自绘玻璃组件。两个出口：`navGlass(context, dark:)`（基线＝库 iOS 27 预设 + 四件光学成分全开：frost 14 / frostOpacity 0.60·0.72 / thickness 44 / n 1.40 / spherical / lightIntensity 0.22·0.20 / fresnel 0.22·0.18 / rimLight 1.6·1.7 / edgeAbsorption 0.06 / 色散 0.02 / 浅色双层 `BoxShadow` + 深色 `shadowElevation` 8，容器色 0x87F7F4F1 与 0x1FFFFFFF）与 `solidGlass()`（「液态玻璃」关 / 系统降低透明度时的实心降级）。另有 `navGlassPress`（按住增密 + Impeller 侧微抬）与 `kGlassHiTrans` 运行期开关，不能缓存进 const |
| `lib/core/theme_controller.dart` | 92 | 明暗三态，持久化 `app.theme_mode` |
| `lib/ui_layer_stack.dart` | 33 | `LayerStack<T>`：push 同层只置顶不叠层 |
| `lib/app_info.dart` | 10 | `kAppName` / `kAppVersion` / `kAppBuild` |
| `lib/pinyin_search.dart` | 32 | `matchesQuery`：中文 / 全拼 / 首字母三路 |

## 一次点击的完整链路

以「搜一个词 → 点一本书 → 播放第 3 回」为例：

1. `lib/ui/search.dart` 收输入 → `lib/query.dart` 拆词（`maxTerms=3`）+
   `normalize`（全角转半角、去标点）→ 逐词发往各源。
2. `lib/remote_catalog.dart` 把各源响应统一成 `RemoteBook`，`heat` 原样搬源站统计值，
   不做跨源归一化（不同源的播放量口径不可比）。
3. 用户点书 → `AppState.adoptRemote` 按源标识 + id 拉整本集表 → `BookAudio`。
   `lib/models.dart` 的 `_normalizeOrder` 把源站倒传的专辑摆正，
   `_resolveShownNumbers` 决定界面上显示第几回。
4. 点第 3 回 → `PlayerService.play` 把 `_gen` 自增，旧的一轮回调全部作废
   （`_gen` 就是防串集的代号）。
5. `SourceRouter` 按「可用性降序 → 实测延迟升序 → 种子权重降序」挑链路，
   调 `kuwo.dart` / `mekui.dart` 把 `rid` 换成直链。
6. 拿到直链后用 `ByteProbe` 探前若干字节确认不是 404 页，再交给 `just_audio`。
   探不通就记一次失败、换下一条链路；全挂就抛 `SourceException`。
   失败按 `SourceErrorKind` 分五类，风控与网络抖动不进权重分母；风控还会给这条链路
   上冷却（默认 60 秒），冷却中的链路排在最后，但一圈全在冷却时仍会兜底再撞一次
   （见[音源](audio-sources.md)）。
7. `PlayerService._setSource` 先查 `AudioCache`：这一集完整缓存过就直接 `AudioSource.file`
   本地播放；没缓存则交 `LockCachingAudioSource` 边听边写盘，进度到 1.0 才写 `.done`
   标记（半截文件不算命中）。缓存层任何异常都回落裸 `AudioSource.uri` ——
   它只是加速层，不承担可用性。
8. 封面：`lib/cover_cache.dart` 先把 http 封面落成缓存文件，再把路径塞进
   `extras['artCacheFile']` —— Java 侧只认 `file://` 与 `content://`。

## 状态与持久化

`AppState` 是唯一的可变状态，通过 `ChangeNotifier` 向下广播。持久化统一走
`SharedPreferences`：

| key | 内容 |
| --- | --- |
| `app.theme_mode` | `system` / `light` / `dark`（`lib/core/theme_controller.dart`） |
| `set.autoResume` / `set.crossFade` / `set.breath` / `set.hiTrans` | 四个开关：断点续听、切集淡入、封面环境光、液态玻璃（总闸，底栏「折射与色散」挂在它下面） |
| `set.preloadAhead` | 预加载档位 0–5（`kMaxPreloadAhead` 定义在 `lib/preload.dart:9`），默认 2 |
| `pref.speed` / `pref.skipIntro` / `pref.skipOutro` | 倍速、跳过片头、跳过片尾 |
| `pb.book` / `pb.ep` / `pb.pos` | 断点：书目 id、回次、秒数 |
| `fav.books` | 收藏 `bookId` 列表（只回答「收没收」） |
| `fav.books.meta` | 收藏的书目快照：一条 JSON 一行（id / 源 / 源站 id / 书名 / 封面 / 回数 / 播放标识 / 收藏时间），见 `lib/fav_store.dart` |
| `listen.history` | 历史：`bookId` + 回次 + 时间戳 |
| `data.epSeconds` | 播放器测到的每集真实秒数（`rid:secs`；< 120 秒当提示片不收），未知回显示时回落 `kEpisodeEstimateSeconds` |
| `debug.eventLog` | 播放事件日志（排查用） |
| `src.<id>.ok` / `.fail` / `.ms` / `.err` | 音源统计与最近一次错误（`lib/source.dart`） |

冷启动后内存库是空的，收藏又只有 `bookId` 时，若直接按库过滤会出现「数字有、网格空」。
现在分两层兜：

- **画**：`AppState.favBookOf` 库里有就用库里的，库里没有就退回 `fav.books.meta`
  的快照（书名/封面/回数/源站 id）。收藏页与「我的书库」都读它，所以补集表失败
  不再等于「收藏没了」。
- **补**：`lib/ui/shelf.dart` 的 `onEnsureBook` 交给 Shell 的 `_ensureAdopted`，
  按「本次会话抓回来的书 → 收藏快照 → 收听历史」的顺序现取整本集表。

快照是必须的：历史只留一天（`AppState.historyTtl`），而收藏是长期的 —— 以前补库
只有「首页缓存 + 历史」两条路，收藏过一天、首页又换了推荐位，两者同时落空，
用户看到的就是「收藏过后的书，更新之后没有了」。

## 缓存：边听边写 + 预加载

缓存目录里就是一批 `.audio`（`lib/audio_cache.dart`）。文件名的身份是
`bookId + rid` 的 md5，不是 URL —— 直链带签名、二十分钟换一版，按 URL 命名等于每播一次存一份。

写入有两条路：

- **边听边写**：`PlayerService._setSource` 用 `LockCachingAudioSource`，进度到 1.0 才 `markDone()`。
- **预加载**：`lib/preload.dart` 的 `Preloader` 在开播后把其后 N 回（设置里滑块 0–5）串行下成整集。

预加载的落盘顺序是「写 `<file>.part` → 校验 ≥ `minBytes` → 改名成正式文件 → `markDone()`」。
半截文件过不了 `ready()` 的两道判断（完成章 + 体积），进程被杀最多剩一个 `.part`。
换集、换书、关到 0 档都会 `stop()`（`_gen` 自增），在途那一集下完当前块就退。
解析走 `SourceRouter.resolveForCache` —— 与首页 `prefetch` 同一个道理：预加载失败
不该让链路掉分，所以 `countStats: false`。

占用统计是 `AudioCache.usage()`：只数「有 `.done` 且 ≥ `minBytes`」的文件，累加集数与字节 ——
口径与 `ready()` 完全一致，数出来的每一集都能离线直接播。设置页的板块摘要与二级页共用它，
入口是 `SettingsView.loadCacheUsage`（默认 `AudioCache.usage`）。抽成可注入只为测试：
widget 测试的假时钟等不到真实 `dart:io` Future，界面接线用假数据测，真实扫描由
`test/audio_cache_test.dart` 覆盖。

清空是 `AudioCache.clear()`：正式文件走 `drop()`（连完成章、`.mime`、`.part` 一起删），
另外按岁数收孤儿 `.part` —— 正在预加载的那一集也是 `.part`，所以门槛是
`stalePartAfter`（1 小时），刚摸过的那个不动。`trim()` 每轮预加载结束都会顺手扫一遍。

## 整本下载与换源

两个都挂在播放页上，但都不是「播放」本身：

- **整本下载**（`lib/downloads.dart`）是串行队列：一次只跑一本，先清点已缓存回目，
  再逐回「解析 → 下载 → `.part` 改名」，连续失败 5 回判中止。它和预加载会抢同一个
  `.part`，所以两边都走 `AudioCache.claimWriting` 的写权，抢不到就登记为 `busy`
  留到第二轮。见[下载与缓存](downloads.md)。
- **换源**（`lib/failover.dart`）只在用户点「换源试试」时工作：四路目录并行搜，
  按「时长 / 回号 / 标题」打分，同源只留最像的一条，最多列三条给用户挑。
  它**不自动换** —— 自动换等于替用户决定「第 12 回该听谁讲的」。见[换源](failover.md)。

## 图层与返回键

`LayerStack<T>`（`lib/ui_layer_stack.dart`）管覆盖层：搜索页、全部书目、播放页。
`push` 同一层只移到栈顶，不叠层 —— 连点两次登录不会得到两层。

返回键的判定抽成纯函数 `resolveBackTarget`（`lib/ui/back_policy.dart`），
返回四种 `BackTarget`：

- `closeLayer` —— 覆盖层栈顶还在，先关它