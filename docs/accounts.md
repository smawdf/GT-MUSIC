# 账号与个性化推荐

四个平台可以登录：网易云音乐、QQ 音乐、酷狗音乐（音乐模式），喜马拉雅（听书模式）。
登录之后首页就是「你自己」的内容 —— 音乐模式的每日推荐、推荐歌单换成账号口径，
听书模式多出一条「喜马拉雅 · 为你推荐」。

## 为什么是 WebView + cookie，而不是逆向登录

四家的登录签名各是一套独立协议：网易云 weapi 要 AES + RSA 两段加密、QQ 音乐要 zzc 签名 +
`g_tk`、酷狗要 md5 签名链、喜马拉雅要 WAF 放行的 `1&_token`。四份逆向 = 四份维护成本，
任一家改版就全部作废。

改用内嵌 WebView 打开对方的网页版登录页，登录成功后从**系统 cookie jar** 把 cookie 读回来：
扫码 / 短信 / 密码 / 人机验证全部由对方页面自己处理，我们一根手指都不用动。密码也不经过本 App。

读 cookie 走的是 `webview_flutter 4.14.1` 的 `WebViewCookieManager().getCookies(domain:)`
（`webview_flutter-4.14.1/lib/src/webview_cookie_manager.dart:92` →
`webview_flutter_android-4.14.1/lib/src/android_webview_cookie_manager.dart:87` → pigeon
`getCookies(String url)`）。它读的是系统 jar，所以**HttpOnly 的 `MUSIC_U` 也能读到** ——
而 `document.cookie` 里根本看不到它。这一条是整套方案成立的前提。

## 四个平台的登录凭证

| 平台 | id | 判定「已登录」的 cookie | 登录页（实探能打开的那个） | UA | 页内方式 |
| --- | --- | --- | --- | --- | --- |
| 网易云音乐 | `netease` | `MUSIC_U` | `https://y.music.163.com/m/login` | 移动 | 手机号 + 第三方账号 |
| QQ 音乐 | `qq` | `qqmusic_key` 或 `qm_keyst`（任一） | `https://xui.ptlogin2.qq.com/cgi-bin/xlogin?appid=716027609&…&s_url=https%3A%2F%2Fy.qq.com%2F` | 桌面 | 账号 / 密码 |
| 酷狗音乐 | `kugou` | `token` **且** `userid` | 无（站方 WAF 拦死，界面显示「不可用」） | — | — |
| 喜马拉雅 | `ximalaya` | `1&_token` | `https://www.ximalaya.com/passport/login` | 移动 | 二维码 + 第三方账号 |

### 登录页为什么要按平台改 UA（2026-10-28 实机逐个验过）

移动 UA 不是万能钥匙，这一条踩过坑：

| 平台 | 移动 UA 的结果 | 结论 |
| --- | --- | --- |
| 网易云 | `music.163.com/#/login` 会在 WebView 里整页空白（主文档 200、进度到 100、什么都不画）；`y.music.163.com/m/login` 移动 UA 直接出「手机号登录」 | 用移动站地址 + 移动 UA |
| QQ 音乐 | `i2.y.qq.com` 移动站整页只有「下载APP」，**一个登录入口都没有**；`y.qq.com/n/ryqq/login` 是站内弹层，开进去只有音乐馆导航，登录按钮被挤出 720px 视口 | 只能走 ptlogin2 的 xlogin，桌面 UA |
| 酷狗 | `m.kugou.com` 首页只有「下载酷狗 / 成为会员」；桌面首页能开，但登录按钮在 1200px 头部的右端，滚不到 | 无解，标记不可用 |
| 喜马拉雅 | 移动 UA 正常出二维码 + 第三方账号登录 | 移动 UA |

实现是 `AccountPlatform.desktopUa` 一个开关，配合 `login_page.dart` 的 `_fitDesktopPage()`：
桌面站按 1200px 排版，量一次 `scrollWidth` 比视口宽就整页 `zoom` 等比缩回屏幕（QQ 的
ptlogin 是窄页，不缩），再按文字找「登录」并 `scrollIntoView`，免得用户以为页面打不开。

**酷狗为什么标「不可用」**：`/newuc/login/`、`/newuc/login/index`、`/yy/login/` 在桌面 UA
下也一律返回 27 / 15 字节的 `Access Deny ! No Actions !` —— 不是 UA 问题，是 WAF 按环境指纹
拒（同一台机器上，酷狗的 `user/recommand`、`plist/index` 接口也回同一句话）。它的个性化
推荐本来就要真 token，所以这一行给「不可用」而不是给一个必然失败的入口：
`AccountPlatform.webLoginBlocked`，点击弹「网页登录被站方风控拦截」。

判定只看「键名在不在、值非空」，不校验格式：各家的 token 长度、字符集、是不是 JWT 都可能
悄悄改，多校验一次只会在某天把正常登录判成没登录。酷狗的 `requiresAllKeys` 是例外 ——
只有 `token` 没有 `userid` 时取不到「我的」任何东西，等于没登录。

`1&_token` 的键名里真的带 `&`，`Cookie.fromSetCookieValue` 那套按 RFC 名字符集解析会把它
切坏，所以 `cookieValue` / `mergeCookie` 都是手写解析（`lib/account/account_platform.dart`）。

## 代码分层

| 文件 | 行数 | 职责 |
| --- | --- | --- |
| `lib/account/account_platform.dart` | 236 | 平台登记表 + cookie 解析（纯 Dart，不 import Flutter，可直接单测） |
| `lib/account/account_store.dart` | 183 | 会话落盘：`AccountSession` / `AccountBook` / `AccountStore` |
| `lib/account/login_page.dart` | 258 | 内嵌 WebView 登录页：按平台选 UA、缩桌面页、读 cookie 回传 |
| `lib/account/recommend.dart` | 367 | 三个平台的推荐接口解析（网易云 / 酷狗 / 喜马拉雅） |
| `lib/ui/account_page.dart` | 378 | 账号页：四行登录态 + 「账号推荐」预览 |

`AccountBook` 是内存里的账号表（`byPlatform` → `AccountSession`），`cookieOf(platform)` 是
唯一取 cookie 的入口，未登录返回 null。落盘只用一条 SharedPreferences 键 `acct.sessions`，
**明文**：Android 上 prefs 在本应用私有目录，跟 App 自己缓存的音频同级；真要加密得引
EncryptedSharedPreferences 与 keystore，收益是防「拿到未解锁设备的人」，代价是每次冷启动一次
keystore 往返 —— 这一版选择不加密，写在这里是为了不让人误以为它加密过。

## 个性化接在哪

### 音乐模式（`lib/music_feed.dart`）

网易云的 `/api/personalized/playlist` 与 `/api/personalized/newsong` **匿名也 200**：匿名时回
「游客热门」，带上 `MUSIC_U` 之后同一个地址回的就是「推荐给当前账号」。所以首页的个性化
不需要新接口，只是 cookie 有无的区别。

```dart
// HttpMusicClient 只做一件事：把登录 cookie 追加在 os=pc 后面。
// os=pc 是公开 web 接口的口径，不是登录态，替换掉会连游客口径一起丢。
final String acct = cookie == null || cookie.isEmpty ? '' : '; $cookie';
req.headers.set(HttpHeaders.cookieHeader, 'os=pc$acct');
```

进程内缓存跟着账号走：`MusicFeed.cachedFor(cookie)` 只在账号一致时交出缓存，换号就重取。
「换了账号还看着上一个人的推荐」是这类个性化缓存最典型的串号 bug。

### 听书模式（`lib/ui/discover.dart`）

喜马拉雅 `/revision/` 系列**没有 cookie 一律 nginx 400**，带上 cookie 头才放行到业务逻辑。
所以未登录时不发请求，首页也就没有空壳：

```
categoryId=3（有声书） & pageNum=1 & pageSize=6 & sort=1
```

登录后发现的第二块（主推之下）会出现「喜马拉雅 · 为你推荐」横滑行，版式与书目卡一致
（方形封面 + 两行标题 + 一行副标）。专辑封面直接吃源站的 `https://imagev2.xmcdn.com/...`。

## 边界（写清楚，免得当成 bug 查）

- **QQ 首页推荐按「登录态」取，匿名 app 专属模块仍要 zzc**。登录后走 musicu 的公开
  模块：每日30首 = `music.recommend.RecommendFeed/get_recommend_feed` 找「每日30首」
  卡（disstid）→ `music.srfDissInfo.aiDissInfo/uniform_get_Dissinfo` 拉 30 首；猜你想听 =
  `music.radioProxy.MbTrackRadioSvr/get_radio_track`（id=99，要登录）；大家都在听 = 热歌榜
  （topid 26，匿名可取）。未登录时 `news()` 仍回落热歌榜。app 私有的猜你喜欢/雷达模块
  （`music.guesslike.*`、`GetRadarSong` 之外）匿名打回 `code:500003`，那是 zzc 签名的边界。
- **酷狗只有榜单，没有「为你推荐」**。`mobilecdn.kugou.com/api/v3/rank/list` 匿名可用；
  `user/recommand`、`plist/index` 回 `Access Deny !!!`，要真 token 才有内容。
- **喜马拉雅专辑详情点不进去**。集表要 `/revision/album/v1/getTracksList` + 真 token，
  现在点推荐卡只弹一句提示，不摆「点了没反应」的交互。
- **退出登录只清本地**。不会通知平台下线，也不会吊销 cookie —— 平台侧的会话仍然有效。
- **cookie 会过期**。任一平台改密码或踢下线，本地 cookie 变成废票：表现为推荐变回游客口径。
  退出再登一次即可，本 App 无法提前感知。
- **账号页没有「多设备同步」**。GT Music 里那套 `solius_auth_*` 账号体系是它自己的后端，
  与本 App 无关。

## 验证

```bash
flutter test test/account_test.dart test/account_page_test.dart test/music_feed_test.dart
```

`test/account_test.dart` 钉 cookie 解析与判定口径；`test/account_page_test.dart` 钉账号页的
登录 / 退出交互（`get` 出口注入，不联网）；`test/music_feed_test.dart` 钉「登录 cookie 追加在
`os=pc` 之后」与「缓存按账号区分」两条。

实机验证登录要真账号：装机 → 设置 → 账号 → 点某平台 → WebView 里完成登录 → 返回，账号行
变成已登录，首页当场换内容。没有账号时能验的只有「WebView 能打开对方登录页」。