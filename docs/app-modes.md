# 双模式：听音乐 / 听书

> **2026-11-04 更新：内容模式开关已下线。** 用户拍板「取消听书的切换，按照网易、QQ 音乐这种的功能在搜索里
> 加一个胶囊就可以了」——整站按音乐 App 走：`lib/main.dart` 启动时 `await mode.set(AppMode.music)` 把
> 落盘的 `'book'` 就地改回 `music`（同值早返回，不写盘不通知），设置页里「内容模式」那一行删除，
> `ModeSwitch` 不再有入口。**2026-11-09：`lib/ui/mode_switch.dart` 已作为零引用死代码删除**；下文「开关与落盘」「切换控件」两节保留为 **2026-10-27 → 10-29 的历史设计**。
>
> 那颗胶囊的位置：音乐搜索页平台药丸那一排的**第一格**（`lib/ui/music_search_view.dart` 的
> `_bookChip`，label「听书」）。点它不选平台，而是把当前关键词交给 Shell 的 `_openBookSearch`，
> 压一层 `_Layer.bookSearch` 渲染 `SearchView(bookFirst: true)` —— 有声书在前、歌曲折成一行，
> 复用听书页原有的五路聚合检索。返回键退回音乐搜索，关键词还在。带题材进搜索（发现页点
> 「相声」这类）也走这一层，因为分类是听书的概念，音乐五家没有。

界面是照 MeiloX（一个网易云客户端）抄的，但内容原本只有「书」——照着音乐 App 排出来的卡片里装的
还是听书专辑。2026-10-27 用户拍板：

> 我们的可以做成切换，默认是听音乐，然后可以切换成听书。这样可以了

于是 App 有了两个内容面，全局一个开关，默认**音乐**。

## 一、开关与落盘

| 项 | 值 | 出处 |
| --- | --- | --- |
| 枚举 | `enum AppMode { music, book }` | `lib/app_mode.dart` |
| 默认 | `music` | `ModeController([this._mode = AppMode.music])` |
| 落盘键 | `app.mode`，值只有 `'music'` / `'book'` | `ModeController.prefsKey` |
| 脏值 | `AppMode.parse` 只认 `'book'`，其余（含 `null`、`'Book'`）一律回落 `music` | 同上 |
| 分发 | `ModeScope`（`InheritedNotifier<ModeController>`），挂在 `main.dart` 的 `SkinScope` 里层 | `lib/main.dart` `runApp` |

切换不重进 App、不清缓存：两边的数据各留在自己的缓存里，切回来立刻有东西。

取值的三种写法：

```dart
ModeScope.isMusic(context);                       // 只关心布尔
ModeScope.of(context);                            // 要枚举
ModeScope.maybeOf(context)?.isMusic ?? false;     // 页面可能被单独 pump（单测/预览）
```

**最后一种不是「默认音乐」**：树上没有 `ModeScope` 只发生在「这个页面被裸 pump」的场景，
那时按接入双模式之前的行为（听书）渲染，否则 `shelf_tabs_test` / `segmented_motion_test` /
`browse_interaction_test` 里那些「历史 (N)」「我喜欢 (N)」的断言会一起红。真实 App 里
`main.dart` 的 `ModeScope` 一定在，全局默认仍是 `music`。

## 二、切换控件

`lib/ui/mode_switch.dart` 的 `ModeSwitch`：固定 **132×32**，两段「音乐 / 听书」，
轨道与指示胶囊复用设置页那套 `SurfaceSegmented`（轨道 32dp、指示胶囊 28dp、内距 2dp、
滑动 220ms ≈ Glasmio 的 Spring(ζ=1, k=1000)），颜色 `MeiloSkin.segmentTrack`。
宽度写死 132 是因为两段中文各两字，再窄「听书」会被指示胶囊压到换行。

放置：**设置页第一张卡**（`lib/ui/settings.dart` 的 `modeCard()`，行尾 `trailing`，标题「内容模式」、
副标「切完立即生效」）。这条改过两次，都记在这里：

1. 最早挂在首页与发现页的大标题右侧各一枚；用户要求页头回到 MeiloX 那种「只有大标题 + 头像」，收进设置。
2. 2026-10-29 用户问「我怎么只有听书了，音乐没了吗」—— 复查发现那张卡排在分类卡**下面**，720×1280 上
   正好被迷你播放条 + 胶囊底栏压住，只看得见半句「切完立即生效」。现在提到第一张卡：它一改整站内容面
   都跟着换，比「账号」还高一档。

`ModeSwitch` 本身仍是 132×32，没有缩水；改的只是位置。

## 三、各页差异

| 页面 | 音乐模式 | 听书模式 |
| --- | --- | --- |
| 首页 `lib/ui/home.dart` | 问候 + 切换键；「继续聆听」（历史里的歌，前 5）·「每日推荐」（每日推荐前 5 首）·「热门歌单」（横滑） | 原样：今日主推、热门检索、热播榜 |
| 发现 `lib/ui/discover.dart` | 大标题 + 切换键；每日推荐（横滑卡）· 推荐歌单（2 列网格）· 榜单（横滑 8 个） | 原样 |
| 书库 `lib/ui/shelf.dart` | 大标题「**音乐库**」，不分档：最近播放 · 我喜欢 · 我的歌单 · 我的收藏（四段平铺单曲行） | 大标题「书库」+ 历史/收藏两档胶囊 |
| 搜索 `lib/ui/search.dart` | 只铺「歌曲（N）」；书折成一行「还有 N 部有声书」，点开原地追加 | 反过来：只铺「有声书（N）」，歌折成「还有 N 首歌」 |
| 底栏 `lib/main.dart` | 第三格标签「**音乐库**」（图标不变） | 「书库」 |
| 播放页 | **`NowPlaying` 三态页**（`lib/ui/now_playing.dart`）：主态 / 歌词 / 待播，封面取色背景 | 原样：`lib/ui/play.dart` 的听书播放页（封面宽度驱动、5 图标底栏） |
| 迷你条 | 右下键是「下一首」、药丸底部多一条 1.5dp 细进度线、副标题只写歌手（歌没有回目） | 右下键「下一集」、无细线、副标题 `歌手 · 第N回` |
| 超级岛 / 通知 | 完全不受模式影响 | 同左 |

**收藏是「书级」的，分两个入口摆**：播放页那颗星存的是 bookId（`AppState.favs`），
对有声书是整本、对单曲是那一首。书库是运行时抓的，所以点星时同时拍一份书目快照
（`fav.books.meta`，见 `lib/fav_store.dart`）：冷启动后库里还没有这本书，收藏页与
「我的书库」照样画得出书名与回数，点开时再由 Shell 现取集表。音乐库里 —— 「我的书库」= 收藏过的有声书 / B 站合集
（副标「艺人 · 共 N 回」，按最后听到倒序，点开按历史断点续播，计数论「本」）；
「我的收藏」= 收藏的歌（副标歌手，计数论「首」）。以前「我的收藏」只筛歌，
书的收藏没有任何入口，用户点了星却哪儿都找不到。

音乐库那四段的分工：前两段与「我的歌单」来自登录账号（`lib/account/my_music.dart`）
打网易云 `/api/nuser/account/get` → `/api/user/playlist` → `/api/v6/playlist/detail`，
进程内缓存 5 分钟，失败那行可点重试），「我的收藏」才是 App 内点过 ❤️ 的歌。
未登录 / 正在同步 / 账号里没有内容时各留一行灰字，不挡本地两段 —— 没登录的人
看到的东西不该比之前少。听书模式的第二档同时也从「我喜欢」改名为「收藏」，
免得同一个词在两种模式里指两件事。

搜索的补充口径：本模式那段一条都没有时不挂「歌曲（0）」空头，直接把另一段铺出来并把
段头换成它的名字 —— 否则音乐模式搜「单田芳」会得到一屏空白加一行折叠。关键词一变，
折叠状态折回。

**空态的三个入口也跟着模式换**（`lib/ui/search.dart` 的 `_preStateSlivers`）：

| 入口 | 音乐模式 | 听书模式 |
| --- | --- | --- |
| 「试试这些」种子词 | 歌手：周杰伦 / 李荣浩 / 邓紫棋 / 五月天 / 林俊杰 / 陈奕迅 / 薛之谦 / 毛不易 | 演播者与名段：单田芳 / 郭德纲 / 白眉大侠 / 岳飞传 / 隋唐演义 / 三侠五义 / 三国演义 / 西游记 |
| 段头 | 「按**曲风**」 | 「按**题材**」 |
| 12 格磁贴 | `kMusicGenreTiles`：华语 / 欧美 / 日语 / 韩语 / 粤语 / 流行 / 摇滚 / 民谣 / 电子 / 说唱 / 古典 / 影视原声 | `kEchoCategoryTiles`：有声小说 / 广播剧 / 评书 / 百家讲坛 / 养生 / 娱乐 / 粤语 / 车载专区 / 戏曲 / 相声小品 / 音乐 / 儿童 |

两套磁贴的渐变对都抄自 MeiloX `SearchLandingScreen.kt:109-128`。`粤语` 是唯一重叠项，
两表给的色值必须一致（`test/search_mode_test.dart` 锁了这一条），否则切模式会跳色。
格里的词点一下仍是「拿这个词再搜一次」—— 源站没开放按曲风/栏目列内容的接口。
音乐模式沿用听书栏目就是「音乐是不是没了」的观感来源：点哪一格都只出书。

## 四、音乐内容源

全部是网易云公开 web 接口，不登录、不签名、不加密（`lib/music_feed.dart`）。
登录网易云之后同一条链路换成账号口径：`Cookie` 在 `os=pc` 后面追加 `MUSIC_U`，缓存按账号分槽
（`MusicFeed.cachedFor(cookie)`），所以退出登录不会看到上一个账号的推荐内容。听书模式同理，
登录喜马拉雅后首页多一条「喜马拉雅 · 为你推荐」（`/revision/category/v2/albums`，需要
`Cookie: 1&_token=`，没登录直接不发请求）。详见 [账号与推荐](accounts.md)。

| 区块 | 接口 | 请求头 | 实测（2026-10-27 23:05 宿主机） |
| --- | --- | --- | --- |
| 每日推荐 | `/api/personalized/newsong?type=recommend` | `Referer: https://music.163.com/` + `Cookie: os=pc` | 200，`result[]`，外层 `picUrl`、内层 `song` |
| 推荐歌单 | `/api/personalized/playlist?limit=12` | 同上 | 200，12 条，`picUrl/trackCount/copywriter` |
| 榜单 | `/api/toplist/detail` | 同上 | 200，**65 个**，只取前 8（横滑一排） |
| 歌单详情 | `/api/playlist/detail?id=` | 同上 | 200，`playlist.tracks` 一次给全（含 `album.picUrl`） |

`Cookie: os=pc` 不是登录态，是公开 web 接口的口径；不带它部分接口回 `code 400`。

三段各取各的：新歌接口挂了不该让榜单一起空，所以 `MusicFeed.load` 逐段 try/catch，
失败的接口只记进 `errors`（打日志用，不往界面上写接口名）。整份为空才不写缓存，
不会用「三块全空」顶掉上一份好数据。

曲目本身**不在**这里取直链：播放仍走 `wy:` 那条 `neteaseSourceSpec` 链路，与搜索出来的歌
完全同路（见 [audio-sources.md](audio-sources.md)）。

### 封面会 403 —— 图床按 User-Agent 拦人

`p1.music.126.net` 的图片对 `Dart/x.y (dart:io)` 这种 UA 直接回 **403**（`HttpException:
Invalid statusCode: 403`），换浏览器 UA 就 **200**；试过补 `Referer: https://music.163.com/`，
**无效** —— 判的就是 UA。所以 `lib/core/net_image.dart` 只在 host 命中 `music.126.net` 时挂一个
浏览器 UA（`imageHeadersFor(url)`），别家图源一概不加，免得替别人改请求指纹。

四处都在用：发现页 `_cover`、首页 `_netImage`、歌单详情 `Image.network(headers:)`，
以及 `lib/ui/common.dart` 的 `CoverArt`（书封面不需要，歌封面不加就白块）。
顺带：`MusicFeed` 里所有封面统一升到 `https://`，但**升协议救不了 403**，两件事要一起做。

### 副标题去重

网易云的歌常把专辑名写成歌手名（`Wangzihui · Wangzihui`）。`MusicSong.subtitle` 的口径：
专辑名与歌手名大小写不敏感地相同就只留歌手；歌手为空就只留专辑；否则 `歌手 · 专辑`。

## 五、id 契约（最容易搞错的一处）

| 名称 | 形状 | 谁认 |
| --- | --- | --- |
| 本地书 id | `w` + 数字，如 `w7` / `w3451003254` | `AppState.db`、收藏 `favs`、历史 `history`、`onOpenBook(bookId)` |
| 单集 rid | `wy:` + 数字，如 `wy:7` | 音源调度器（`SourceRouter`） |
| 网易云 songId | 纯数字 | 歌词接口、`MusicFeed` 的 `MusicSong.id` |

**筛「这首歌是不是网易云的歌」不要写 `id.startsWith('wy:')`** —— 那永远匹配不到。
用 `RemoteBook.sourceOfLocalId(id) == RemoteBook.netease`（`lib/remote_catalog.dart`）。

点一首歌的统一链路（与搜索页同一条）：

```dart
final book = neteaseBook(song.toRemote());   // BookAudio，单集，trackSeconds 有时长
state.adoptRemote(book);                     // 运行时入库，App 不预置任何内容
await onOpenBook(book.id);                   // 交给主壳开播
```

## 六、歌单 / 榜单详情页

`lib/ui/music_playlist.dart` 的 `MusicPlaylistPage`：封面 148 圆角 12、标题 22/28 w700、
副标 13/18、下面「播放全部」胶囊，再往下 56dp 的行（序号 / 标题+歌手 / 时长）。
版式照 MeiloX 歌单详情，规格见 [meilox-src/03b-library.md](meilox-src/03b-library.md)。

它**不由页面自己 push 路由**：主壳的层栈里多了一层 `_Layer.playlist`，`Shell._openPlaylist`
压层、`onClose` 关层 —— 返回键策略与其它覆盖层同源（见 [ui-design.md](ui-design.md)）。

不确定的事不编：歌单详情拿不到就说「这个歌单没有取到曲目」，接口挂了说「取曲目失败，
稍后再试」并给「重试」。

## 七、边界与未做

- 音乐模式的歌库是平铺两段，**不是** MeiloX 那种胶囊 tab（那套 44dp 分段被
  `segmented_motion_test` 钉死了），也没有专辑/艺术家聚合 —— 数据源只给了歌单与每日推荐。
- 歌单详情不缓存，进一次取一次（列表页只需要一次，交给页面自己持有）。
- 没有长按菜单、没有本地音乐、没有下载队列入口（下载队列仍只服务书）。
- 两个模式共用同一套皮肤令牌与玻璃纪律，切模式不改任何视觉参数。

## 八、音乐播放页（三态）

音乐模式点开迷你条进的是 `NowPlaying`（`lib/ui/now_playing.dart`，807 行），听书模式仍是
`play.dart`。三态共用一个 header（下箭头 / 正在播放·网易云音乐 / 心）与一个 transport：

| 态 | 进入 | 版式 |
| --- | --- | --- |
| 主态 `main` | 默认 | 封面内缩 24 圆角 8 → 22sp 标题 + 15sp 歌手 → 4dp 进度条（圆拇指）与 `-mm:ss` → 56dp 播放键 → 底部三键：词 / 音源 / 待播 |
| 歌词态 `lyrics` | 点底部「词」或点封面 | `LyricsPane` 铺满：当前行 28sp 粗体居中、其余 15sp α0.5、上下 ShaderMask 淡出；点正文回主态；transport 保留但不带底部三键 |
| 待播态 `queue` | 点底部「待播」 | 「即将播放 · N 首」+ 洗牌 / 循环两键，列表行 56dp（封面 40 + 标题/歌手 + 拖柄），当前曲标题走强调色 |

三处实机修正（都在这一页上）：

1. **歌词在浅色主题下看不见**：`LyricsPane` 的文字原本写死 `Colors.white`（它最早只服务听书页
   那个 308×308 的深色方块）。加了 `bool dark` 参数（默认 `true`，听书页行为不变），
   墨色由 `_ink` 给，歌词态传 `widget.dark`。
2. **浅色背景洗成水泥灰**：`now_playing_backdrop.dart` 的 `screen` 从 0.28 降到 0.20、
   浅色竖向遮罩系数 0.34 → 0.24，并串了一层饱和度 ×1.35 的彩度矩阵（只动彩度不动亮度）。
3. **待播清单里除当前曲全是「未知曲目」**：待播行查的是 `state.metaOf(bookId)`，而
   `MusicPlaylistPage._play` 原来只收编被点的那一首。改成先
   `state.adoptMany([for (final s in songs) neteaseBook(s.toRemote())])`，再
   `queue.setList([...], startAt: ...)` —— `adoptMany` 一次 `notifyListeners`，
   否则 329 首会喊 329 次重建。

> 待播清单是「整张歌单」，不是「单曲循环」：点歌单任意一首都会把整张列表入队、指针落在
> 被点的那首，否则单集专辑放完就停在那里（听书模式的「下一回」对歌没有意义）。

**多回目书（有声书 / B 站合集）走同一张清单**：`Shell._startBook` 在真正切书前调
`enqueueEpisodes`，把整本回目排进队列，指针落在断点那一回。于是

- 待播清单画的就是这本书的整本回目（「即将播放 · N 回」，副标是回目名），版式与歌单一致；
- 「上一首 / 下一首」由队列接管（`PlayerService._followQueue`），不再因为队列被
  `AppState.setBook` 折成单条而按不动；
- 底行动作条和听歌完全一致（歌词 / 模式 / 待播），**不再多一颗「选集」**；
  选集（下载整本 / 已缓存 / 正倒序）挪到待播清单的标题行，一步可达。

> 顺序不能反：`setBook` 会 `syncExternal`，队列里没有这一条时会被折成单曲 ——
> 先入队、后 `switchBook`，这条由 `test/song_queue_episodes_test.dart` 钉住。

四个入口共用 `lib/song_queue.dart`：歌单详情（`music_playlist.dart`）、搜索结果
（`search.dart`）、首页音乐板块（`ui/home.dart`）、发现页音乐板块（`ui/discover.dart`）。
发现页是最后补上的一处 —— 它自己有一份 `_openSong(song)`，只 `adoptRemote` 不排列表，
于是从「每日推荐」点进去的队列只有 1 首，「下一首」画成灰的点不动（单集专辑 `total == 1`，
`next()` 直接 return）。现在两边都写成 `_openSong(song, from)` → `enqueueSongs`。
