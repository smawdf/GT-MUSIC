# 自建库（Subsonic / Navidrome）

公开源都是别人家的目录：接口一变、盾一升、试听片一插，能播什么就不由自己决定。
[Navidrome](https://www.navidrome.org/)、Airsonic、Gonic 这类软件跑在自己 NAS 上，
把整个有声书库当成「专辑」暴露出来，协议是 Subsonic v1.16.1 —— 于是这一源既不需要
爬接口，也不需要签名链：**直链就是一条带认证参数的 GET**。

边界先说清：**只有用户在设置里配过地址、用户名、密码，这一源才存在**。没配过时它
不参与任何排序、不出现在任何列表里。

代码在 `lib/subsonic.dart`（协议 / 客户端 / 调度描述）与 `lib/ui/subsonic_page.dart`
（设置页里那一屏）。

## 握手：六个公共参数与一次 `md5`

每个请求都带 `u / s / t / v / c / f`：

| 参数 | 值 | 说明 |
| --- | --- | --- |
| `u` | 用户名 | 原样，只在首尾去空白 |
| `s` | salt | 每次请求现取，16 位小写 hex |
| `t` | token | `md5(utf8(password + salt))` 的 32 位小写 hex |
| `v` | `1.16.1` | `kSubsonicApiVersion`：Navidrome 与 Airsonic 的公共子集 |
| `c` | `GTListen` | `kSubsonicClientName`，服务端「已授权应用」列表里显示这个名字 |
| `f` | `json` | 只要 JSON，不要 XML |

salt 每次重取的代价是零，收益是不让 token 变成密码的确定性函数 —— 固定 salt 等于
把口令写进了任何一份 URL 缓存里。

`SubsonicAuth` 全是纯函数（`salt` / `token` / `params`，salt 可注入）：
token 算错的表现是「账号密码明明是对的却一直 401」，这种错只能靠带固定向量的单元
测试钉死，等真机上手点等于没测。

## 地址归一：用户填什么都能用

面板和文档给出的形态至少四种，用户会原样粘过来：`192.168.1.10:4533`、
`http://nas.local:4533/`、`https://music.example.com/navidrome/`、以及带
`/rest/ping.view?u=...` 的整条链接。`SubsonicConfig.normalizeBase` 一次收拾干净：

1. 切掉 `?` / `#` 之后的整段（整条链接粘进来时 query 会粘在 base 尾巴上，拼出来必然 404）；
2. 没有 `http(s)://` 就补 `http://`（局域网 Navidrome 绝大多数没上证书，补 https 只换来一次握手指绝）；
3. 去掉末尾斜杠；
4. 剥掉 `/rest`、`/rest/`、`/rest/ping.view` —— `/rest/` 是代码自己拼的。

三样（地址 / 用户名 / 密码）缺一样 `usable` 就是 false。密码为空也算不可用：
token 认证没有密码一个字节都签不出来，放它过去只会在开播那一刻才炸。

## 拼串：按参数名排序，`Uri.encodeComponent`

`SubsonicUrl.build` 把 `...` 展开成 `base + /rest/ + view + ? + 按 key 排序的 k=v`，
每个值走 `Uri.encodeComponent`（不是 `encodeQueryComponent`）：前者把空格编成 `%20`、
把 `+` 编成 `%2B`，Go 的 `url.ParseQuery` 和 Java 的 `getParameter` 两边都按字面还原，
不会出现「密码里有个 `+` 就只在部分服务器上登不上」这种鬼。

认证参数在合并时**盖过**同名的业务参数，调用方改不掉 `u` / `v` 这类协议级字段。

## 三种「连不上」，分开说

`ping()` 不抛异常，返回 `SubsonicPingKind` 三态，因为三种情况下用户该做的事完全不同：

| 结果 | 触发 | 页面上的话 |
| --- | --- | --- |
| `ok` | HTTP 200 且 `subsonic-response.status != failed` | 带服务端报的协议版本 |
| `denied` | HTTP 401 / 403，或协议错误码 40 / 41 | 服务器拒绝了这个账号 |
| `offline` | 超时、握手失败、非 JSON、缺 `subsonic-response` | 见下面三条人话 |

`_networkText` 把 IO 异常翻成用户能动手的建议，每条都必须含一个可执行动作：

- 超时 → 「NAS 没开机，或端口不通」；
- `HandshakeException` → 「证书不被信任，自签名的 https 换成 http 试试」；
- `SocketException` 且 host 是 `127.0.0.1` / `localhost` / `0.0.0.0` → 「这个地址在手机上
  指的是手机自己，要填 NAS 的局域网 IP」（用户填「本机」是最常见的错法）。

## 浏览与入库

| 动作 | 端点 | 要点 |
| --- | --- | --- |
| 书库列表 | `getAlbumList2.view` | `type=alphabeticalByArtist`，顺序由服务端定，客户端不排序 |
| 搜索 | `search3.view` | 只要专辑；`artistCount` / `songCount` 显式写 0，否则 Navidrome 白传几十 KB |
| 读一本 | `getAlbum.view` | `album` 节点 → `bookFromAlbum` |
| 直链 | `stream.view` | 签名在 URL 里，不需要先请求换一次跳转 |
| 封面 | `getCoverArt.view` | 默认 `size=500`，与酷我封面对齐，取色结果才一致 |

`getAlbumList2` 协议上限 `size=500`，客户端默认 100，设置页按 `kSubsonicPageSize = 40`
一批取 —— 那一屏在 `CustomScrollView` 里，没有自己的滚动容器，一次铺 100 行会让 100 张
封面同时走网络解码。

`bookFromAlbum` 是纯函数（能离线钉死映射），规则：

- 专辑名当书名、`artist` 过 `prettyArtist` 当播讲；
- 每首歌一回，`duration` 缺失记 0（界面显示「时长未知」，不是「很短」）；
- 没有 `id` 的条目直接丢 —— 放进去会拼出 `id=` 的空 query，播到那一回必然 404；
- 封面优先专辑自己的 `coverArt`，退回第一首的（Navidrome 对整张不一致的封面会挂在 song 上）；
- 映射走 `BookAudio.fromJson` 而不是直接 new：模型层的「倒序上传摆正」和「回次自洽才
  印第 N 回」对 NAS 上的书同样适用，没必要另写一套。

**两个 id 约定**：

- 回目 rid = `sub:` + 服务端 songId（`kSubsonicRidTag`）。加前缀的理由和蜻蜓的 `q:` 一样：
  调度器靠 rid 找链路，而源统计是全局的，不区分就会把别人的失败记到自己账上。
  正则只允许 `[A-Za-z0-9_-]`：rid 会原样进 query，允许 `& = #` 混进来就是自制的注入洞。
- 书 id = `s` + 专辑 id（`SubsonicClient.localBookId`）。一位字母前缀是整个库的约定
  （k 酷我 / t 酷我TS / q 蜻蜓 / v B 站 / e 回声），`AppState` 的历史记录靠首字母反推
  `sourceId`。`BookAudio.albumId` 填 0 而不是编一个假 id：真有人拿它去拼酷我接口，
  0 会当场失败，而不是悄悄查错专辑。

## 直链：不请求就能给出

`subsonicSourceSpec()` 的 `fetch` 只拼串、不发请求，所以它在调度器里几乎是瞬时的。

- `trustedMaster: true` 关掉 1.5 MB 的 `ByteProbe`。理由不只是省一次请求：有声书里
  三十秒的片头、番外小段会被 `minMediaBytes` 判成试听残片直接拒掉，那是纯粹的误伤 ——
  用户自己的文件不存在「试听片」这回事。
- `seed: 130`，夹在蜻蜓（120）与酷我（140+）之间。seed 只是源之间的固定次序，自建库
  不该抢在内置源前面：用户没配过它时，让它先试听只会白等一次超时。
- 未配置时抛 `SourceException('未配置自建库', kind: parse)`。

配置从哪来：`config` 闭包（可选）→ `activeSubsonicConfig`（进程级）→ 磁盘。三段回退
的原因在下一节。

## 配置存在哪，以及那个进程级变量

| 键 | 内容 |
| --- | --- |
| `sub.base` | 用户原样填的地址（不存归一后的形态，归一每次现算） |
| `sub.user` | 用户名 |
| `sub.pass` | 密码，明文 |

`activeSubsonicConfig` 是 `SharedPreferences` 与 `SourceSpec.fetch` 之间的桥：
`fetch` 必须同步给出直链，而 prefs 只能异步读。写入在 `SubsonicStore.save` 里，冷启动时
由 `load()` 填空；`fetch` 发现缓存还是空就补读一次磁盘 —— 否则「刚填完地址就点播放」
会报一个莫名其妙的未配置。

密码明文存的取舍：这是应用私有目录里的一个键，要防的对手是「别人拿到手机」，那种情况下
Keystore 也只能多拖几分钟；为一个听书场景引入 Keystore 依赖（及其在国产 ROM 上的各种
兼容问题）不划算。介意的话用 Subsonic 的「只读专用账号」，别用主账号。

## 与调度器的关系

	写死链路（11 条） → 外部注入（extraSpecs，自建库走这条） → 规则源

`lib/main.dart` 里只建**一个** `SourceRouter` 实例，播放、整本下载、换源失效三处共用；
各建一套等于三份直链缓存、三份权重统计。接法：

```dart
late final _sources = SourceRouter(
  extraRules: widget.extraRules,
  extraSpecs: [subsonicSourceSpec()],
);
```

因为 rid 自带 `sub:` 前缀、`accepts` 只放行这种 rid，自建库失败（比如 NAS 关机）只会
把 `subsonic` 这一条链路压到队尾，不会牵连公开源。

## 设置页那一行说实话

`subsonicStatusLabel` 只报本地能确定的事实：

| 状态 | 文案 |
| --- | --- |
| 没配过 | `未配置 · 接你家 NAS 的书` |
| 配过、库里 0 本 | `已配置 · 还没入库` |
| 配过、库里有 N 本 | `已配置 · N 本在库` |

不说「已连接」—— 那一行不联网，说了就是骗人。真的通没通，只有进页面点「测试连接」才回答。
「N 本」按回目 rid 前缀数（`subsonicBookCount`），不是按书 id 首字母：首字母那套是历史记录
按源归档的约定，以后别的源也可能用到 `s` 开头，而 `sub:` 是协议事实。

## 已知的坑

- **短音频会被播放侧拒掉**。`trustedMaster` 只跳过解析阶段的 1.5 MB 探测；
  `lib/player.dart` 的「假源」判定是「播放时长 < 120 秒」，短于两分钟的单曲（片头、
  单个段子、番外）仍会被判成假源并自动换下一条链路。要放宽属于 player 的改动。
- **直链缓存沿用 18 分钟**。`SourceSpec.lifetime` 未设，用 `SourceRouter.directLinkTtl`；
  改了 NAS 端口后，最多要等 18 分钟才生效（或者直接杀进程重开）。
- **局域网 http 依赖明文放行**。`AndroidManifest.xml` 里有 `android:usesCleartextTraffic="true"`，
  所以填 `http://192.168.x.x:4533` 能直接用；换成 https 自签证书则会走 `HandshakeException` 分支。
- **密码是明文**（见上一节），用只读账号。
- **登录状态变了要重配**。服务端删号 / 改密后，`denied` 会在下一次点播放时以
  `SourceException` 形式出现，状态行不会自己变红 —— 那行不联网。

## 测试

`test/subsonic_test.dart`（32 例）覆盖：`normalizeBase` 四种输入形态、token 固定向量、
`encodeSorted` 对 `+ / 空格` 的处理、`SubsonicRid` 正则与往返、`bookFromAlbum` 的
回次 / 时长 / 封面回退 / 空 id 丢弃、`SubsonicPing.classify` 的三态与错误码、
`subsonicSourceSpec` 的 rid 解析与未配置异常、`subsonicStatusLabel` 三态文案、
`subsonicBookCount` 的计数口径。全部离线，不碰网络。
