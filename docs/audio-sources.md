# 音源

## 核心概念：一个源 = 一条链路

`lib/source.dart` 的定义是：**一个源 = 一条能独立把 `rid` 换成直链的链路**。
所以酷我的多个接口算多条源，而不是「一个酷我源」。这条定义决定了三件事：

- 链路挂了只影响它自己，其余照常排序；
- 统计按源 `id` 记，不按站点记；
- 新增一条链路不需要碰播放器。

## 现在这 21 条链路

写死在 `lib/source.dart` 的默认清单里有 13 条（`SourceSpec`）；
表里另外 7 条由各自的 client 作为 `extraSpecs` 注入：网易云 `wy.ikun`、QQ `qq-direct`，
以及社区脚本的五条 `lx-*`（`lib/lx_source.dart`，平台代号 wy / tx / kg / kw / mg）。
（酷狗 `kugou-direct` 的工厂函数还在，但 2026-11 起匿名口要付费，已从注入清单摘掉 —— 见下面酷狗一节。）
`seed` 只是初始偏好：可用性与实测延迟都相同时才用到它，跑过几次后名次由实测决定。

| id | 平台 | 取法 | seed | 备注 |
| --- | --- | --- | ---: | --- |
| `mekui.signed` | 回声听书 | `m.mekui.com` 签名口 | 200 | 整段母带，标 `trustedMaster` 跳过字节探测 |
| `mekui.mirror` | 回声听书 | `m.shuyinfm.com` 同后端备域名 | 180 | 同上 |
| `qtfm.m4a` | 蜻蜓FM | 官方匿名口，302 到 `vohwod-sign` | 120 | 24kbps，不标 trustedMaster |
| `kuwo.car` | 酷我畅听 | 车机签名口 128k | 100 | 签名约 20 分钟，故缓存 18 分钟 |
| `kuwo.anti.mp3` | 酷我畅听 | `antiserver.kuwo.cn` 防盗链直链 | 80 | |
| `kuwo.anti.aac` | 酷我畅听 | anti aac 极速口 | 60 | |
| `kuwo.mobile` | 酷我畅听 | `kwplayer` 通用口 | 40 | |
| `kuwo.car.320` | 酷我畅听 | 车机签名 320k | 35 | 同一个母带，不是更高音质 |
| `kuwo.car.aac` | 酷我畅听 | 车机 aac | 25 | |
| `kuwo.car.flac` | 酷我畅听 | 车机 flac | 15 | |
| `kuwo.music` | 酷我音乐 | 车机签名口按档取（`br` = `128kmp3` / `320kmp3` / `flac`） | 70 | 只认 `kw:` 前缀。与上面那七条不是一件事：评书口四档回**同一份母带**，音乐口三档是**三份不同的源**，所以这条挂 `fetchQuality`/`fetchExact`，用户选的档位真的生效 |
| `bili.playurl` | 哔哩哔哩 | WBI 签名 `playurl`，取 DASH 音轨 | 90 | 地址绑身份，`headers` 一路带到播放器 |
| `t78.play` | 七八听书 | `ting78.com/play` 播放页里的明文 m4a | 30 | 只认 `t78:` 前缀；48K AAC，搜索走站方 RSS 本地索引，见文末「七八听书」一节 |
| `wy.ikun` | 网易云音乐 | ikun 换链 API（`c.wwwweb.top/music/url`），flac→320k→128k 降级 | 120 | 不在默认清单里，由 `neteaseSourceSpec()` 作为 `extraSpecs` 注入 |
| `kugou-direct` | 酷狗 | `getSongInfo.php?cmd=playInfo` 官方匿名直链 + `trackercdn` 换 hash 分四档 | 60 | 工厂函数保留但**当前不注入**：匿名口 2026-11 起要付费（`playInfo` 回空 `url`、`trackercdn` 回 `status:2`），见酷狗一节 |
| `qq-direct` | QQ音乐 | 官方 vkey 直连：`get_song_detail_yqq` 拿 `media_mid` → `CgiGetVkey` 换 `purl` | 60 | 不借别家平台。匿名只给免费歌的 128K（`M500`），320K/无损与会员歌一律 `result:104003` |
| `lx-wy` | 网易云音乐 | 用户导入的 LX 脚本，在 QuickJS 里跑 | 20 | `priority: 10` 压过学出来的权重；没装脚本时 `accepts` 恒假，永不发请求。设置 → 音源优先级可以把这三条整体翻到兜底位。见「社区脚本：LX 音源」 |
| `lx-tx` | QQ音乐 | 同上（LX 平台代号 `tx`，rid 仍是 `qq:`） | 20 | 同上 |
| `lx-kg` | 酷狗 | 同上 | 20 | 同上 |
| `lx-kw` | 酷我音乐 | 同上（LX 平台代号 `kw`，rid 是 `kw:`） | 20 | 12 份脚本里 11 份声明了 kw；酷我的歌从此也走得到脚本，不再被听书那七条抢走（只拿得到 128K） |
| `lx-mg` | 咪咕音乐 | 同上（LX 平台代号 `mg`，rid 是 `mg:`） | 20 | 10 份声明了 mg。咪咕歌曲现在可播：PC 新口搜索 / 详情都给 `mg:` rid，播放先走 `lx-mg`（实测聆澜能出咪咕真链），脚本拿不到再由跨源换源兜底 |

每条链路带一个 `accepts` 谓词，只有 rid 形如它能认的格式才会上场：
`echoRid`（纯数字复合 `bookId:movieId`）、`kuwoRid`（纯数字）、
`QtfmCatalog.accepts`（`q:` 前缀）、`BiliEndpoints.accepts`（`bili:BV…:cid`）、
`neteaseSourceSpec().accepts`（`wy:` 前缀）、`kugouSourceSpec().accepts`（`kg:` 前缀）、
`qqDirectSpec().accepts`（`qq:` 前缀，见「听歌：QQ 音乐与酷狗」）、
`kwMusicRid`（`kw:` 前缀，音乐侧的酷我，与听书那条 `kuwoRid` 的裸数字严格分开）、
`LxSourceHub` 的五条（前缀之外还要「有启用的脚本、且它自报支持这个平台」）。
不然二十条链路会互相抢同一个 rid，全在网上白跑一遍。

两条不参与权重的解析路：`resolveForCache` 与 `prefetch` 走
`_resolve(countStats: false)` —— 预取是 App 自己的小动作，失败不该让链路在用户面前掉分
（预取成功也从不加分，算进去就是一边倒的偏斜）。

## 排序：可用性加权

```dart
availability = (成功 + 1) / (成功 + 失败 + 2)
```

Laplace 平滑。新源 `(0+1)/(0+0+2) = 0.5`，不会被一次都没试过就排到最后，
也不会被一次成功直接捧到 1.0。排序键依次是（`SourceRouter._compare`）：

1. 明示优先级降序 —— 用户的指令，见下节
2. 有实测数据的排在没测过的前面（未知不该盖过证据）
3. 可用性降序
4. 实测延迟升序
5. 种子权重降序（写在代码里的初始偏好）

统计通过 `SharedPreferences` 持久化，冷启动接着用上次的分布。

### 明示层只有一个开关，其余交给实测

设置 → 音源 →「音源优先级」（`lib/ui/source_priority_page.dart`）摆四块：

- **社区脚本优先**（默认开；落盘键 `set.scriptsFirst`，在备份白名单里）。开：五条
  `lx-*` 链路按 `priority: 10` 排在最前；关：`_priorityOf` 用 `-priority` 把它们
  沉到所有内置链路之后（只认 `kLxSpecPrefix` 前缀，内置的那 15 条不受影响）。
  改完下一次换源即生效 —— `main.dart` 的 `_onState` 会把开关同步进路由器。
- **脚本之间的顺序**：就是 `state.lxScripts` 的列表顺序，也就是 `LxSourceHub.musicUrl`
  遍历 `_enabled` 的顺序；页面上的上下箭头直接重排这张表并落盘，不需要重开沙箱。
- **按体检结果排序**：单位是**音源**，不是平台。成绩按 `sourceId` 一条一条算：
  内置链路一条一个（`wy.ikun` / `kuwo.music` / `qq-direct`…），社区脚本也是一条脚本
  一个（12 个脚本就是 12 条音源，绝不并成「网易云」一行）。排序口径：成功率降序 →
  可用档位数 → 平均耗时。落地分两处：①脚本表按脚本自身成绩重排（`markLxScripts`，
  与「社区脚本」页的上下箭头同一份顺序）；②路由器手排 `src.order.v1` 收的是**调度
  单元**（内置 1 条 = 1 个，LX 在路由器里每个平台只有一条 spec，故为 4 个聚合位），
  聚合位按该平台各脚本的合计成绩排。页面标题下会标「已启用」。旁边「还原」清掉
  手排，退回「明示优先级 → 学来的权重 → 种子」那三层。
- **此刻的前几条链路**（只读）：列出顺序、明示值、种子、可用性、成功次数、冷却状态。
  内置那 15 条不给手调：权重是实测出来的，手拖会和「它刚失败过」打架，也解释不了
  为什么拖完它又自己变回去了。

顺手修掉的两个既有缺陷（截图时才暴露）：深层页（自建库 / 音源链路 / 社区脚本 /
音源优先级）此前套的是 `open == null` 的标题分支，既没有自己的标题也没有返回键，
`closeDeepPage` 是死代码；而且四页共用 `PageStorageKey('view-settings')`，
从滚到一半的目录页点进去会落在半页处。现在按页取 key：`view-settings-<page>`。

## 冷却：权重说长期，冷却说这一分钟

权重解决的是「这条链路长期行不行」，但被 429 挡回来时用户只关心「下一首能不能换个源」。
所以在权重之外还有一层冷却：不进分母、不落盘、只在本进程里生效。

```dart
final cool = switch (kind) {
  SourceErrorKind.riskControl => retryAfter ?? riskCooldown,   // 60s
  SourceErrorKind.network     => retryAfter ?? networkCooldown, // 20s
  _ => null,                                                    // 解析失败/404 不冷却
};
```

| 触发 | 冷却时长 | 理由 |
| --- | --- | --- |
| 响应带 `Retry-After: 30` | 30 秒（源站说了算） | 源站比我们清楚限流窗口 |
| 风控（403/412/429、B 站 -352） | 60 秒 | 一分钟足够让风控计数滚动 |
| 网络抖动（超时、连不上、连接被重置） | 20 秒 | 短到值得再试，长到不会连着失败三次 |
| 解析失败、404/410 | 不冷却 | 字段变了不会自己变回来，交给权重沉底 |

冷却上限 15 分钟（`maxCooldown`）：源站偶尔会回一个离谱的 `Retry-After`，
不能让它在整段会话里把一条链路钉死。冷却中的链路在 `_resolveNow` 循环里直接 `continue`，
原因写进错误串（`mekui.signed: 冷却中（37s）`），但**不算失败、不计账** —— 被挡回来
并不等于链路坏了。

冷却只挂在解析链路上。目录搜索（`lib/kuwo_catalog.dart`、`lib/qtfm_catalog.dart`、
`lib/echo_home.dart` 那些）走各自的 client，一个字节都不读这套统计：搜索与解析的
限流窗口不共享，某条链路在冷却不该让整本书搜不出来，反过来搜索被挡回来也不该
把解析链路按进冷却。两边各自超时、各自报错，互不连坐。

**不进分母**是关键：被限流的链路并没有坏，把它算成失败，最后排到队尾的永远是
风控最勤的那几条源。冷却不落盘 —— 重启一次通常也意味着几分钟过去了，
真被钉死再看一次 429 就会重新进冷却。

两个收尾规则，都是为了不让用户替源站的风控买单：

- **一圈全在冷却，就再撞一次**。用户按了播放，空手回去是最差的结果：
  第二轮按原顺序重试冷却中的链路，最坏情况不过是再吃一个 429；
- **解析成功即摘冷却**。刚拿到直链说明这条链路现在没被挡，没有理由下一首还先跳过它。

诊断用 `stat(id).cooling` / `stat(id).cooldownLeft` / `router.cooldownLeft(id)`。

## 直链寿命：缓存记住的是「有效期」，不是「地址」

直链本身会过期：酷我签名约 20 分钟，B 站 `.m4s` 绑定申请时刻。
所以缓存项存的不是「这个 rid 的地址」，而是「这个 rid 在几点之前可用」。

```dart
class _Cached {
  final DateTime expiresAt;
  bool get fresh => DateTime.now().isBefore(expiresAt.subtract(SourceRouter.urlExpiryMargin));
}
```

- 默认 `directLinkTtl = 18 分钟`，给酷我签名留两分钟余量；
- `SourceSpec.lifetime` 可逐条覆盖：自建库（Subsonic）的地址是永久的，
  别让它在 18 分钟后就重解析；B 站该更短；
- `urlExpiryMargin = 30 秒`：被判定 `fresh` 的地址必须还能撑过 Range 探测 + 播放器缓冲；
- `Resolved.expiresAt` / `Resolved.expired` 把这件事摊给调用方 —— 想自己决定何时换源，
  读 `expired` 就行，不必猜。

`hasCached(rid)` 只认 `fresh` 的项，所以预取、缓存命中两条路都不必自己判过期。

## 失败语义：绝不返回假地址

解析失败如实抛 `SourceException`。这条不是洁癖 —— 假地址换来的是
**404 流、时长恒 0、进度条不动**，用户看到「在播」但没声音，排查成本远高于直接报错。

直链拿到后还要用 `ByteProbe` 探前若干字节：

```dart
typedef ByteProbe = Future<int?> Function(String url);
```

探不通就记一次失败、换下一条链路。

但「记一次失败」得分性质。`SourceErrorKind` 把失败分成五类：

| 类别 | 典型来源 | 进分母 |
| --- | --- | --- |
| `parse` | 响应结构变了、字段缺失、地址拼不出来 | 是 |
| `invalidUrl` | 404 / 410 / 试听残片 / 无效直链 | 是 |
| `copyright` | 源站明确只给片头或不给整本 | 是 |
| `riskControl` | 412 / 403 / 429、B 站 `-352` 一类风控码 | 否 |
| `network` | `SocketException`、超时、连接被重置 | 否 |

风控与网络抖动只更新 `lastError`，不动成功率分母。理由很直白：被限流的链路并没有坏，
它在别的时段、别的 IP 上照样能用；把这种一次性挫折算成链路质量，最后排到队尾的
永远是那些风控最勤的源，整套权重就退化成「谁最容易被限流」。

播放阶段的失败走 `classifyPlaybackError`：`just_audio` 只把 HTTP 码塞在异常字符串里，
所以按文本判 412/403/429 → `riskControl`、404/410/416 → `invalidUrl`、
连接中断 → `network`。

## 档位一致性：认得出就较真（2026-11）

`ByteProbe` 只看「有多大」，管不了「是不是那一档」。实测里最常见的病不是假地址，
而是**档位虚标**：请求 FLAC 回 48kbps AAC（1,619,592B，刚好越过
`minMediaBytes = 1500000` 的试听门槛）、请求 320K 回 128kbps mp3、脚本自报
`flac` 实际给 `bitrate$48&format$aac`。这类回包能播，但用户以为自己听的是无损。

所以 `SourceRouter` 在解析时多探一步：Range `bytes=0-16383` 读前 16KB，
`parseMediaHead` 认容器（`fLaC` / mp3 帧头（会跳过 ID3v2）/ `ftyp` = m4a），
`describeTierMismatch(wanted, probe)` 给结论，不符就抛
`SourceException('档位不符：…', kind: invalidUrl)`、继续换下一条链路。
校验放在 `resolve` 里，所以 `lib/player.dart` 一行都不用改。

| 请求档 | 判据 |
| --- | --- |
| `master` | 必须 FLAC，且 `bits ≥ 24`、`sampleRate ≥ 88200` |
| `hires` / `flac24bit` | 必须 FLAC，`bits ≥ 24` |
| `atmos` / `flac` | 必须 FLAC 容器 |
| `320k` | mp3 且 `bitrate ≥ 256`，或 m4a |
| `128k` | mp3 / m4a |
| 认不出容器（`format == null`） | 放行 |

两条边界，都是为了不把好事判成坏事：**给得比要的更好不拦**（要 128K 却回了 FLAC，
直接放行，省一次换源）；**探测本身失败放行**（探不通不等于内容不对，别把网络抖动
当成档位问题）。

同一套判据也用在 LX 脚本的试跑上（`LxSourceHub.testScript` 探 4 秒）：脚本自报的
`type` 只当意图，`LxScriptTest` 里真实的 `bytes / format / mismatch` 才算结论，
`ok` 要求 `mismatch == null`；脚本页据此把坏脚本的标题压暗，并写
「实取 flac：要的是 Master，回包只有 16bit」。

## 音源体检：全平台 × 全档位真跑一遍（2026-11）

调度器平时只回答「此刻用哪一条链路」：它会跳过冷却中的、吃缓存命中、失败就换下一条 ——
用户永远只看到「能放 / 不能放」，看不到「这条链路在这一档上到底行不行」。体检反过来做（报告页还能一键「按体检结果排序」，把成绩直接折成链路顺序）：
**固定链路、固定档位，一条一条问**，把回包容器、字节、耗时、失败原因摊开成一张报告。

实现分三层，全部围绕 `SourceRouter.probeSource`（`lib/source.dart`）：

| 层 | 文件 | 职责 |
| --- | --- | --- |
| 探针 | `lib/source.dart` `probeSource(spec, rid, {quality, exact})` | 照 `resolve` 同一套取链顺序（`fetchExact` → `fetchQuality` → `fetch`）→ http 校验 → `_probeMedia` → 1.5MB 试听门槛 → `describeTierMismatch`。**不写权重 / 不写直链缓存 / 不碰冷却**，所以体检测过之后播放顺序一如既往 |
| 服务 | `lib/source_audit.dart` `SourceAuditService`（单例 ChangeNotifier） | 找样本（每平台 `MusicSongSearch` 搜「晴天」一首；有声书用 `BookSearchService` 搜「三国演义」按 sourceId 各取一本）→ 排计划（内置链路 `spec.accepts != null` 且 `handles(rid)` 才算，LX 逐脚本单独测）→ 逐条跑 → 落盘 `source.audit.report.v1` |
| 页面 | `lib/ui/source_audit_page.dart` | 订阅服务：进度条 / 当前行 / 开始·停止 / 复制报告，按平台分组列每源每档结论 |

几条口径值得钉住：

- **小结按音源列，不按平台**：一条音源一行（`wy.ikun`、`kuwo.music`、每个社区脚本各一行），
  按成功率 → 可用档位数 → 平均耗时排，末行「最稳：…」。网易云那块因此有 13 行
  （1 条内置换链 + 12 个脚本），一眼看出是哪条脚本在拖后腿，而不是被平台平均值抹平。
- **后台跑**：服务是单例，页面只是订阅者。退出页面 App 里照跑，回来还能看进度；跑完落盘，
  下次打开直接看报告。所以「检测」不是一次会话，而是一份可回看的历史。
- **判据与播放一致**：用的是 `_probeMedia` 与 `describeTierMismatch` 同一套代码，
  因此「体检说可用」等价于「播放时这条链路能给出这一档」—— 这就是「音源有效就不会无法播放」
  的可验证版本；反过来，报告里标红的行就是播放时会掉的那条。
- **唯一比播放更严的一处**：播放时「探测本身失败」是放行的（别把网络抖动当档位问题），
  但体检是出结论的地方 —— 只拿到地址、量不到字节的行按**不可用**报
  （`只拿到地址，量不到回包大小（可能死链）`）。否则长青 / 念心那类 146B、31B 的
  死链会在报告里一路绿灯。
- **没写白名单的链路跳过**（`spec.accepts == null`，如自建库 / 无白名单规则源）：它们不知道
  自己要哪种 rid，拿去撞每首歌只会把报告灌满噪音。
- **咪咕能播走音源脚本**：官方匿名不开直链，`parseMiguPcSongs` 现在给每首挂 `mg:<contentId>[:<copyrightId>]`
  的 song；播放先走 `lx-mg`（随包 10 个脚本声明 mg，实测聆澜能出咪咕 CDN 真链），脚本不给再由
  cross_source 按「歌名+歌手」换源兜底。体检里咪咕靠脚本出链，无脚本就记一行 note。
- 已知的「假成功」仍会被这轮体检暴露出来：酷我 `kuwo.music` 请求无损回 48kbps AAC
  （1,619,592B）会被 `describeTierMismatch` 判「档位不符」；QQ 匿名只到 128K，会员曲
  `purl` 为空直接记版权受限。

## 五个目录源 + 三个歌源

| 源标识 | 目录 | 集表 | 备注 |
| --- | --- | --- | --- |
| `echo` | 回声（m.mekui.com） | `/ecmsapi/index.php?mod=movie&act=movielist` | 给整段母带，单回 20–28MB |
| `kuwo` | 酷我音乐站 | `ft=music` 按 ALBUMID 过滤拼 | 第三方发行专辑只放 181521 字节试听片 |
| `kwts` | 酷我听书站 | tingshu `Search` | 返回单引号 JSON，需 `decodeLoose` |
| `qtfm` | 蜻蜓 FM | `/api/mobile/player/channels/{cid}/pages/{n}` | m4a，约 24kbps |
| `bili` | 哔哩哔哩 | `/x/web-interface/view` 的 `pages` / `ugc_season` | 分 P 即回目；音轨必须带 Referer + 桌面 UA |
| `wy` | 网易云音乐 | `/api/search/get/web` | 一首歌 = 单集专辑，见「听歌：网易云单曲」 |
| `qq` | QQ 音乐 | `musicu.fcg` 的 `uniform_get_Dissinfo` | `dissid` 是字符串；播放走官方 vkey 直连（匿名只给免费歌 128K） |
| `kg` | 酷狗 | `/api/v3/rank/song`、`/api/v3/special/song` | `filename` 是「歌手 - 歌名」、`timelen` 是毫秒；官方匿名直链可得 |

`lib/remote_catalog.dart` 把它们统一成 `RemoteBook`。`heat` 字段原样搬源站统计
（回声 `onclick`、酷我听书 `playCnt`），**不做跨源归一化** —— 口径不可比，归一化只会
制造假的排序。酷我音乐站的 `PLAYCNT` 直接不采信（只报两位数）。

`isSingle => episodeCount == 1`。单集专辑被 `minRankEpisodes` 门槛挡在榜单外，
单独进 `singles` 一档 —— 例如《郭德纲于谦超清相声伴眠专享》1 回 66 分 49 秒、
5796 万播放。

## 回声（echo）

- 搜索：`/api/search/ecms?page=1&pageSize=20&keyword=KW`
- 集表：`/ecmsapi/index.php?mod=movie&act=movielist&id=BOOK&page=1&pagesize=100`
  （返回字段名是 `moielist`，**少一个 v**，不是笔误，源站就这样）
- 首页：`lib/echo_home.dart` 抓 Next.js flight 的 `initialData`，得到 12 个顶级栏目 +
  八个区块（swiperList / stickyList / friendList / hotList / commentList / todayList /
  latestFinishedList / newtList）
- 栏目：`lib/echo_categories.dart` 写死 12 个（28 有声小说 / 29 广播剧 / 30 评书 /
  31 百家讲坛 / 34 养生 / 35 娱乐 / 59 粤语 / 66 车载专区 / 81 戏曲 …）。
  搜索结果里的 `classid` 是**子栏目**号，需要 `nameOf` 反查；
  把 `classid` 当请求参数传过去会被忽略，`/api/list/ecms` 与 `/api/class/ecms` 都是 404
- 直链：`lib/mekui.dart`。hosts `['https://m.mekui.com','https://m.shuyinfm.com']`，
  参数按 key 字母序拼 `act=wapseries&id=..&mod=movie&movieId=..&t=..` 再拼密钥段取 MD5
  作 `token`。`t` 是秒级时间戳，所以签名不落盘。`_timeout = 4s`

## 酷我（kuwo / kwts）

`lib/kuwo.dart` 两条解析链路：

- 车机端 `_carBase = https://mobi.kuwo.cn/mobi.s?f=web&user=0&source=kwplayercar_ar_6.0.0.9_B_jiakong_vh.apk&type=convert_url_with_sign`
- 移动端 `_mobileBase`，带 `br=128kmp3`

`carSign(String rid, {String br = '128kmp3'})`。签名链约 20 分钟有效，所以 `SourceRouter`
把结果缓存 **18 分钟**（`directLinkTtl`）—— 留两分钟余量，避免刚好在过期边界上拿到 403。
接口源头是飞鸟的 `XiaoKuService.java:401`。`_timeout = 3s`。

`lib/kuwo_catalog.dart` 是目录侧：

- `base = 'http://search.kuwo.cn'`
- `_tingshuSearch = 'http://tingshu.kuwo.cn/tingshu/api/search/Search'`，`_tsVersion = '9.1.0.0'`
- 响应是**单引号 JSON**，标准 `jsonDecode` 会炸，所以自带宽松解码器 `decodeLoose`
- 专辑详情接口要 CSRF 拿不到，整本集表改用 `ft=music` 按 ALBUMID 过滤拼
- `_timeout = 8s`

## 社区脚本：LX 音源（一个脚本，五个平台）

`lib/lx_source.dart` 把用户导入的 LX 脚本挂成 `SourceSpec`：`id = lx-<代号>`，
`priority: 10`（默认排在所有内置链路之前，见上面「明示层」），`accepts` 除了前缀之外
还要求「有启用的脚本、且脚本自己声明支持这个平台」（`hub.declares`）。

**平台对位**（`kLxPlatforms`，`:33`）：

| LX 代号 | GT 平台 | rid 前缀 | 12 份脚本里声明了几份 |
| --- | --- | --- | ---: |
| `wy` | 网易云音乐 | `wy:` | 12 |
| `tx` | QQ 音乐 | `qq:` | 12 |
| `kg` | 酷狗 | `kg:` | 12 |
| `kw` | 酷我音乐 | `kw:` | 11 |
| `mg` | 咪咕音乐 | `mg:` | 10 |

`git` / `local` 不是曲库平台，不接。

**「脚本内部的多源」在 GT 这边是什么**：脚本的 `init` 会报一整张 `sources` 能力表
（`lib/lx_sandbox.dart` 全量收下，键可以是任意平台代号），但**一份 spec 只代表一个平台**
—— 取链时一次只传一个 `source`。所以真正起作用的「多源」是两层：

1. **同一个平台的多个脚本**：`LxSourceHub.musicUrl` 按 `state.lxScripts` 的顺序逐份试，
   每份每档一次请求（`attemptTimeout` 默认 6 秒），都拿不到才轮到下一份；
2. **同一首歌的多个平台**：rid 前缀决定问哪个平台的脚本，脚本答不出来就回落该平台的
   内置链路（`wy.ikun` / `qq-direct` / `kuwo.music`），最后才是跨平台换源。

脚本内部那十几个源（kw / mg / bd …）GT 不能逐个指挥 —— 脚本也没有 `musicSearch` 动作
（`assets/lx/lx-preload.js` 的 `SUPPORT_ACTIONS` 只有 `musicUrl`，本地那条另加 lyric/pic）。
**跨源 id 翻译只能由 GT 自己做**：用 `MusicSongSearch` 在目标平台搜到 id，再按该平台的
字段形状喂给 `musicUrl`。

**id 翻译**（`_infoOf`，`:500`）：脚本读的是 `musicInfo`，绝大多数只认
`hash ?? songmid`（例如 ikun 那类直接把它拼进 body 的 `musicId`），所以三个字段填同一个值：

- `wy` → `neteaseIdOf`（`musicId` / `songmid`），`tx` → `qqTrackOf`（`songmid` + 歌名歌手时长），
  `kg` → `kugouHashOf`（`hash` / `songmid`）；
- `kw` → `kuwoIdOf`（去 `kw:` 前缀取数字，`songmid` / `musicId` / `hash` 同值）；
- `mg` → 解 `mg:<contentId>[:<copyrightId>]`，取 contentId（同上三字段）。

> 酷我那一格是这次的根：听书的书号与酷我音乐的曲库 id **都是裸数字**，听书七条链路按
> `^\d+$` 收，音乐侧不加前缀必然串味（实测：音乐 id 走评书口只拿得到 128K，评书号走
> 音乐口 404）。所以 `MusicSong.playRid` 给酷我曲目补 `kw:`，听书侧保持裸数字。

**回包契约（2026-11 修）**：`lx.request` 递给脚本的回包里，`body` 在**看着像 JSON** 时
（去 BOM / trim 后首字符是 `{` 或 `[`）已经 `JSON.parse` 成对象，另附一份 `raw`（原始
字符串）；裸数字、裸字符串保持原样。LX 官方示例就是 `resolve(resp.body)` 之后读 `.code` /
`.url`，`assets/lx/scripts/ikun-music-source.js` 正是这种写法（`const {body} = request;
if (!body || isNaN(Number(body.code))) throw new Error('unknow error')`）。以前把 body 一律
当字符串递过去，ikun 这类脚本每条链路都报 `unknow error`（而宿主侧实测接口 200 / 159ms
一切正常），不是源不通，是契约不对。自带 `typeof body === 'string' ? JSON.parse(body) : body`
守卫的脚本（kulao-svip-v3 / lx-music-source-paid / helloworld / anni）两种都兼容，改后不受影响。

**音质白名单（2026-11 修）**：脚本在 `init` 里自报的 `qualitys` 会先过 preload 的
`SUPPORT_QUALITYS`（`assets/lx/lx-preload.js:741`）再进 `LxSourceCapability.qualitys`，
白名单里没写的档位等于脚本没声明。以前这张表**没有 `flac24bit`**，于是 GT 的「24Bit」
档在**任何** LX 脚本上都不可能取到 —— `_maybeSupports` 判不过，`exact: true` 时直接抛
「没有启用的脚本支持 wy」。ikun 是真声明 `flac24bit` 的（wy/kw/tx/kg 四平台都有），
现在 kw/kg/tx/wy 四行都补上了它。

ikun 在《晴天》（`wy:2668397359`, 269s）上逐档实测（`exact: true` + HEAD/首 64KB 探字节
并按 FLAC STREAMINFO 解出规格）：

| 档位 | 字节 | 实际规格 | 耗时 |
| --- | ---: | --- | ---: |
| Master | 118,834,452（113.3MB） | FLAC **192kHz / 24bit / 2ch** | 1006ms |
| Atmos | 50,379,209（48.0MB） | FLAC 44.1kHz / 16bit / **6ch**（MIME 误标 octet-stream） | 44ms |
| Hi-Res | 47,185,529（45.0MB） | FLAC 48kHz / 24bit / 2ch | 74ms |
| 24Bit | 47,185,529（45.0MB） | 与 Hi-Res **同一份对象**（48kHz / 24bit） | 57ms |
| FLAC | 21,882,106（20.9MB） | FLAC 48kHz / 16bit / 2ch | 59ms |
| 320K | 10,831,725（10.3MB） | mp3 | 101ms |
| 128K | 4,332,717（4.1MB） | mp3 | 87ms |

同一脚本在酷我（`kw:51685512`）上只有 320K / 128K 是真的（10,797,030 / 4,318,872B mp3）；
Master / Atmos / Hi-Res / 24Bit / FLAC 五档全部回落成 **1,619,592B 的 48k AAC**（服务端对该曲
没有无损母带，脚本声明的档位是空头支票）。所以档位是「请求意图」，真实档位要看字节与格式 ——
这正是 `_probeBytes` 与 `minMediaBytes` 存在的理由。

### 脚本页与试跑：看清「实取」

设置 →「社区音源脚本」页的每一行现在带一句实取结论（`LxScriptTest`）：
成功时写「实取 flac · 45.0MB」；探到档位不符时写「实取 flac：要的是 Master，回包只有 16bit」，
并且把脚本标题压暗 —— 脚本自报的能力表只反映 `init`，不代表这条链真的给得出那档。
「测试音源」表里同一行也按 `bytes / format / mismatch` 摆在状态位（`成功 · 母带 · 45.0MB · 640ms`
或 `档位不符 · …` / `失败 · …`）。

## 蜻蜓 FM（qtfm）

`lib/qtfm_catalog.dart`：

- `base = 'https://webapi.qtfm.cn'`，`ridTag = 'q:'`
- 三个匿名接口：`/api/mobile/search/keyword/{kw}`、
  `/api/mobile/player/channels/{cid}/pages/{n}`、`/api/mobile/channels/{cid}/programs/{pid}`
- `pageSize = 30`（源站写死，传别的没用），`maxEpisodes = 5000`，`_timeout = 8s`
- `audioUrl` 302 到 `vohwod-sign.qtfm.cn/*.m4a`，约 24kbps
- **翻页只认 `pages/{n}`**，用 `programs/{pid}` 翻页会原地打转

## 哔哩哔哩（bili）

`lib/bili_catalog.dart` 管目录，`lib/bili.dart` 管直链。

- 搜索走 `/x/web-interface/wbi/search/type?search_type=video&page=1&page_size=50`。
  搜到的不都是书，`isAudiobook` 四档放行：标题带「有声小说 / 评书 / 相声 / 广播剧 …」
  且 ≥300 秒；`typeid == 195`（动态漫·广播剧）且 ≥600 秒；简介或标签带特征词且
  ≥1800 秒；搜索词本身是题材（评书 / 相声 / 连播 …）且 ≥1800 秒。命中「一口气看完 /
  解说 / 鬼畜 / 混剪 / 速看」这类噪音词一票否决 —— 一次否决优先于四档放行。
- 集表：`ugc_season.sections[].episodes[].pages[]` 摊平成回目，没有合集才退 `data.pages[]`；
  **一个分 P 就是一回**，`rid = bili:BV号:cid`，待播清单画的就是这份集表；
  一条可取的分 P 都没有时报错，不返回空书。
- 起播点是**用户点的那条**：摊平时记下 view 的 `bvid + cid` 落在第几回，写进
  `BookAudio.startIndex`，没有断点时从它开播。「晴天」那条实测在 104 集的合集里排第 56 ——
  不记这一个位置，点第 56 集播出来就是第 1 集（98 条多回目结果里 63 条如此）。
- 曲名同理：起播那一回用视频标题，不拿分 P 的 `part` 顶替 —— 单 P 视频的 part 常是上传
  文件名（`lv_0_…`、`studio_video_….mp4`），与卡面对不上。
- 取流打 `x/player/wbi/playurl`，`qn=80&fnval=4048&fnver=0&fourk=1&try_look=1` 要 DASH；
  `dash.audio` 按 `bandwidth` 降序取最大，没有普通音轨才退 flac → dolby → `durl[0]`。
- **WBI 签名**：`imgKey` + `subKey` 按 64 项混排表取 32 位得 `mixinKey`；参数按 key 排序、
  值剔 `!'()*`、URL 编码后拼上 `wts`，`w_rid = md5(query + mixinKey)`。签名随 `wts` 变，
  所以**不能落盘缓存**；密钥 6 小时一换，从 `x/web-interface/nav` 的 `wbi_img` 取。
- 游客身份：本地生成 `buvid3` / `buvid4` 种进 Cookie。`-412 / -352 / -509` 这类风控码
  与 HTTP 412 / 403 一视同仁，清掉密钥重试一次。
- **`.m4s` 绑身份**：按桌面网页身份申请到的地址，换安卓 UA 去放会 403 —— 连播放前的
  Range 字节探测都得带同一套头。所以 `Resolved` 多了 `headers`，`lib/player.dart` 把它
  交给 `AudioSource.uri(headers: ...)`，其余源默认空表、行为不变。

## 听歌：网易云单曲（wy.ikun）

听书是「一本书 = 多回」，听歌是「一首歌 = 一回」。两者靠 rid 前缀分开：
`remote_catalog.dart` 里 `RemoteBook.netease = 'wy'`，rid 一律 `wy:<歌曲数字 id>`；
`neteaseSourceSpec()` 的 `accepts` 只认 `wy:`，听书的数字 rid 它一概不接。

**一首歌就是一张单集专辑**（`lib/music_netease.dart` 的 `neteaseBook`）：`total: 1`、
`episodes` 只有一条，所以播放页 / 队列 / 历史 / 整本下载都不用为「歌」开分支。
播放页在 `total == 1` 时不摆回次胶囊 —— 点开只有一行的选集表没有任何信息。

### 历史回填：认本地 id 前缀，不信落盘字段

冷启动后点「历史」里的书，库里没有这本书，只能按历史行记的「哪一家 + 源站 id」
现场取回集表。历史行的 `sourceId` 是落盘值，旧版本的前缀表里没有 `w`
（网易云本地 id 是 `w<歌曲id>`），所有歌都被记成了回声，点开必然报
「源站没有可取的回目」。

现在两边都改成先读本地 id 前缀：`RemoteBook.sourceOfLocalId(id)` 认
`e/k/t/q/v/s/w` 七种前缀，读不出来（内建 `b1..b15`）才回落落盘字段。
理由很简单 —— id 是开书那一刻由源站 id 拼的，改不了；落盘字段是会写错的历史。
歌走 `neteaseBook` 本地拼单集表，不联网；真正的换链等到按播放才发生。

**歌的 rid 归一化与回搜**（2026-11-17）：`musicBookOfRemote` 会把老记录补成规范形态 —— 酷我音乐的裸数字补 `kw:`（`kw:` 是后来才加的前缀，裸数字会被听书那几条纯数字链路抢走），网易云空 rid 现拼 `wy:<id>`。QQ（打包 base64）/ 酷狗（hash）/ 咪咕（`contentId:copyrightId`）这三种从源站 id 反推不出来，于是 `main.dart` 的 `_rescueMusicBook` 按「歌名 + 歌手」回搜一次、只认歌名完全一致的那条，借它的 `playRid` 重拼单集表；搜不到就照旧如实报错，绝不拿第一条硬套。咪咕那条回搜依赖 `MusicSongSearch.hits` 的 `_miguHits`（PC 新口裸数组 → `mg:` rid）。

### 搜索页按内容模式分家：听书页两种结果分层，音乐页只搜歌

听书模式那页（`lib/ui/search.dart`）把歌与书**分层**，不融合：当前模式的主类在上，
另一类折成一行（「还有 N 首歌曲」/「还有 N 部有声书」），点开才展开。两段各自按
`Query.score` 排序，名次只在段内比。为什么不合成一张表：书的分数里有源站热度
（`heat`）和回数，歌两样都没有 —— 实测搜「周杰伦」时 10 首歌会被 16 部有声书整段
压到列表末尾，用户第一屏全是书，会以为「歌没搜到」。`Query.rankFuse`（RRF，`k = 60`）
当年就是为融合写的，代码与 `test/query_test.dart` 都还在，但**已经没有调用方**；
分层比 RRF 更直接 —— 一屏之内两类都露头，谁也不淹没谁。

音乐模式在 Shell 里改挂独立页 `lib/ui/music_search_view.dart`（见下节），一页只搜音乐
（歌 / 歌单 / 专辑 / 艺术家四个类型，第五格是「听书」），不与书同屏。`SearchView` 里那套音乐分支
（歌手种子词 + 按曲风 12 格）仍在，`test/search_mode_test.dart` 直接构造它锁版式。

行内靠副标题区分：歌写「单曲 3:59」，有声书写「单集 3:07」或「49 集」。

### 音乐搜索页：四个类型 × 五家源站，不跨源去重

`MusicSongSearch.rows(kind, keyword, {sources})`（`lib/music_search.dart`，每源
`kMusicSearchLimit = 15`）按类型问源并发。**四类五家全通** —— 歌单那两格见下，界面上
已经没有「空格」这条分支了。

| 类型 | 网易云 | QQ音乐 | 酷我音乐 | 酷狗音乐 | 咪咕音乐 |
| --- | --- | --- | --- | --- | --- |
| 歌曲 | `/api/search/get/web` `type=1` | `search_for_qq_cp` | `r.s` `ft=music` | `/api/v3/search/song` | `pc/resource/song/item/search/v1.0` |
| 歌单 | `type=1000` | `musicu.fcg` `search_type:3` | `ft=playlist` | `/api/v3/search/special` | `pc/v1.0/content/search_all.do` `searchSwitch{"songlist":1}`（不足退广场） |
| 专辑 | `type=10` | `smartbox_new.fcg` `data.album` | `ft=album` | `/api/v3/search/album` | `pc/bmw/album/search/v1.0` |
| 歌手 | `type=100` | `smartbox_new.fcg` `data.singer` | `ft=artist` | `/api/v3/search/singer` | `pc/resource/search/singer/v1.0` |

**MV 整个下掉了**（只有网易云 / QQ / 酷狗有，酷我还要 `kw_token`，留着等于在分段上摆一个半残的格子）。剩下两格是这么补上的（不是一个都没试）：

- **QQ 歌单（已接通）**：`musicu.fcg` 的 `DoSearchForQQMusicDesktop` 要 `comm{ct:'19',cv:'1859'}`
  并且 **`search_type:3`** 才是歌单（`0` 歌 / `1` 专辑恒空 / `4` MV），回
  `req.data.body.songlist.list[]`，每条带 `dissid`（字符串）、`dissname`、`imgurl`、
  `creator.name`、`song_count`。
- **咪咕四类关键词（已接通）**：旧 `MIGUM2.0/.../search_all.do` 不按关键词命中（只回推荐），
  改用 v5 网页的 PC 新口（2026-11-04 实测，四类都返回正确命中）：歌曲
  `app.u.nf.migu.cn/pc/resource/song/item/search/v1.0`、专辑
  `app.u.nf.migu.cn/pc/bmw/album/search/v1.0`、歌手
  `app.u.nf.migu.cn/pc/resource/search/singer/v1.0`、歌单
  `app.u.nf.migu.cn/pc/v1.0/content/search_all.do?searchSwitch={"songlist":1}`。歌单一条都没命中时
  再退官方歌单广场 `pc/bmw/page-data/playlist-square-recommend/v1.0`（`data.contents[]` 递归找
  `view:"ZJ-SongList-Item"` 的叶子卡片，id 从 `action: mgmusic://song-list-info?id=<resId>` 抠，
  `txt` 名字、`img` 封面），行尾标「推荐」。

各家解析的坑（都写进了 `test/music_search_test.dart` 的夹具）：

- **酷我的响应不是 JSON**：`search.kuwo.cn/r.s` 回的是**单引号 JS 字面量**（键全大写、值里带
  `&nbsp;` / `'` 转义），`jsonDecode` 直接炸。所以走 `kuwoItems(body, key)` 做括号配平逐对象抠字段，
  再按字典取值；`MUSICRID:"MUSIC_474678847"` 去前缀当 rid（播放链路只认裸数字）。
- **QQ 专辑 = smartbox + 歌手专辑列表**：`smartbox_new.fcg` 的建议级接口每条只 2–4 条，
  不够一屏；拿 `data.singer.itemlist[0].mid` 再打 `musicu.fcg` 的
  `music.musichallAlbum.AlbumListServer/GetAlbumList`（`comm{ct:'20',cv:'1602'}`）一次回 15 张，
  两张表按标题去重合并。`GetAlbumList` 带 `keyword` 参数回 `104400` 空，所以关键词只认 smartbox。
- **QQ 歌手只有 smartbox**：建议级接口，每条 `itemlist` 只 2–4 条，够垫列表、不够翻页。
- **咪咕 PC 新口的响应形状不统一**：歌曲是**裸数组**；专辑 / 歌单是 `data.result[]`；歌手是 `data[]`。
- **咪咕官方不给直链，靠音源脚本播**：`listen-url` 只回 `songItem` 元信息、`listenSong.do` 回 `200002`；但 LX 音源有
  `mg` 通道（脚本把 contentId 当 songmid），搜索行挂 `mg:` 的 song 走 `lx-mg` —— 实测聆澜返回 `freetyst.nf.migu.cn`
  的 320k 真链（200 / audio/mpeg）。脚本没有时由跨源换源兜底；专辑 / 歌单曲目另走 `MIGUM2.0/content/queryAlbumSong`
  与 `MIGUM3.0/resource/playlist/song/v2.0`，详情页照常能开。

**不跨源去重**：同一首歌在每家各有一条、各自标来源，回答的是「哪家有什么」；按
`Query.bookKey` 去重是听书那边的语义（一条结果 = 一本书），歌这边一条结果 = 一家供货方。
一家抛异常只退空表，另外几家照常出结果（换源是「多问一家」，不是「必须答」）；
关键词为空直接返回空表，一个请求都不发。

歌单五家都能点开：网易云的 `type=1000` 走 `/api/playlist/detail`，酷狗走
`/api/v3/special/song`（`MusicPlaylist.kind = 'special'`），QQ 用 `dissid` 走
`uniform_get_Dissinfo`（`MusicPlaylist.kind = 'playlist'`），酷我走
`nplserver.kuwo.cn/pl.svc?op=getlistinfo&pid=`，咪咕走 `MIGUM3.0/resource/playlist/song/v2.0`。
咪咕的**关键词**检索仍搜不到歌单（只有官方广场推荐），广场卡片只有 `resId`，所以广场那 15 条
不挂 `playlist`，只当结果看。

专辑五家都能点开（`MusicSearchRow.detailable` 认数字 id、QQ 的 `albumMid`、咪咕的 18 位 albumId）：网易云走 `/api/album/<id>`，酷狗走 `album/info`，QQ 走 `fcg_v8_album_detail_cp.fcg?albummid=`，酷我走 `search.kuwo.cn stype=albuminfo`，咪咕走 `MIGUM2.0/content/queryAlbumSong` + `MIGUM3.0/resource/album/v2.0`。

### 搜歌与封面：两段，各打各的

| 用途 | 接口 | 关键参数 |
| --- | --- | --- |
| 搜歌 | `http://music.163.com/api/search/get/web` | `s=…&type=1&offset=0&limit=N` |
| 封面 | `http://music.163.com/api/song/detail/` | `ids=[…]&appver=2.0.2&os=pc` |

搜索响应里只有 `album.picId`（一个哈希），拼不出图片域名；封面只能从详情接口的
`album.picUrl` 拿。而详情接口**对任何 id 都回 `{"songs":[]}`**（HTTP 仍是 200），
除非请求同时带 `appver=2.0.2&os=pc` 这两个 query 和 Cookie `appver=2.0.2; os=pc` ——
这是旧版 web 接口按客户端标识分流，不是鉴权失败。Cookie 进 `_getJson` 的默认头，
`covers()` 再单独补那两个 query；`test/music_netease_test.dart` 的假源站照抄了
「不带就回空表」，把这条口径锁住。

取不到封面就不给封面：界面走占位图，比塞一条 404 地址诚实。

### 换链：ikun API + 音质阶梯

`POST https://c.wwwweb.top/music/url`，头 `X-Api-Key`（脚本里的明文 key）+ JSON 体
`{"source":"wy","musicId":"<id>","quality":"flac"}`。返回的 `code` 决定语义：

| code | 含义 | 处理 |
| --- | --- | --- |
| `200` | 带 `url` | 直接用 |
| `403` / `429` | 鉴权失败 / 请求过速 | `riskControl`，**立刻抛不降级**；429 带 `retryAfter: 30s` |
| `404` | 版权下架 | `copyright`，进权重分母 |
| 其它（`500` 取链失败最常见） | 这一档拿不到 | `parse`，沿阶梯往下退一档 |

阶梯就是该平台的档位表（`MusicQuality.ladderFor`，网易云是 `master → flac → 320k →
128k`，见「音质档位：每个平台各取自己的上限」）。风控不降级的理由和听书那边一致：
换一档音质解决不了「这一轮请求不像真人」，继续打只会加重风控。实测大量老歌只有
128k，所以阶梯必须存在。

### 直链寿命

`lifetime: 30 分钟`。ikun 返回的是网易云 `m*.music.126.net` 直链，带签发时间戳，
比酷我约 20 分钟的签名宽一点，但仍不是永久地址 —— 缓存过期就重换，不做「续期」
这种假动作。
### 歌词：单独问网易云，LX 源里根本没有

先试过「照抄 GT Music 的源」这条路，结论是没有东西可抄：`/d/kaifa/音乐/tools/sources/`
下六个音源脚本（长青 / fish / ikun / paid / 墨澜 / 念心）用假 `globalThis.lx` 跑起来后，
**六个全部只声明 `actions: ["musicUrl"]`，零个声明 `lyric`**。洛雪的歌词从来不是源脚本给的，
是客户端自己按 `musicId` 找。所以歌词必须与换链解耦，单独问一次：

| 入口 | 结果 |
| --- | --- |
| `GET https://music.163.com/api/song/lyric/v1?id=ID&os=pc&lv=-1&kv=-1&tv=-1&rv=-1&yv=-1&ytv=-1&yrv=-1&cp=false`（主力） | 一次拿全四样：`lrc.lyric` 整行、`tlyric.lyric` 行级译文、**`yrc.lyric` 逐字**、`ytlrc.lyric` 逐字配套译文 |
| `GET http://music.163.com/api/song/lyric?os=pc&id=ID&lv=-1…`（旧） | 也认 `yv`/`ytv`，但同一首内容更少（实测 lrc 2386 vs 2471 字节、yrc 6630 vs 6693）；已由上面那条取代 |
| `POST https://c.wwwweb.top/music/lyric`（ikun） | `{code:200,data:{lyric,trans,roma,chase}}`；`chase` 是逐字标记，但 `lyric` 对部分歌回的是逐字 JSON `{"t":3000,"c":[…]}` 而不是 LRC |

主力用第一条：LRC 是稳定格式，ikun 那条在两种格式间摇摆。解析在 `lib/music_lyrics.dart`
（多时间戳、`[offset:]` 平移、`<00:01.00>` 内联标记清洗、二分定位当前行、译文按 80ms
容差配对），取词在 `neteaseLyric(id)`（128 条内存缓存，切歌不重复请求），渲染在
`lib/ui/lyrics_view.dart` 的 `LyricsPane`（当前行 28sp 高亮 + 自动居中 + 上下淡出）。

听书五源给的是整段 mp3/m4a，响应里没有词条，所以有声书永远落「暂无歌词」空态 ——
这不是没做，是源站就没给；不按音频时长猜时间轴，那是伪造。

### 逐字：yrc 是网易云自己给的，不用解密

酷狗 KRC 要 16 字节 XOR+zlib、QQ QRC 要 3DES-ECB，都得先抠密钥；网易云的 yrc 是明文
HTTP 直接回的，所以逐字只做这一家。

```
[行起始ms,行时长ms](词起始ms,词时长ms,0)词文本(词起始ms,词时长ms,0)词文本…
[23450,4820](23450,780,0)Got (24230,620,0)a (24850,900,0)long …
```

词时间是**绝对毫秒**，不是相对偏移；`ytlrc` 只到行级（`[mm:ss.mmm]译文`），按 80ms 就近
配给对应行。解析是 `LyricParser.parseYrc(raw, translation:, offsetMs:)`，取「本标记之后到
下一标记之前」的字符当词文本（空词丢弃，同一行起点重复只留一条）。

**覆盖率实测 16/32**（周杰伦 / 林俊杰 / 陈奕迅 / 邓紫棋 / Taylor Swift / 五月天 / 薛之谦 /
毛不易 各 4 首）：屋顶、富士山下、演员、Blank Space、十年 等有 yrc；晴天、布拉格广场、
Always Online、消愁、天外来物、倔强 等没有。所以逐字必须留整行兜底 —— `yrc` 为空就
`LyricParser.parse(lrc, translation: tlyric)`，同一条链路两种粒度，UI 不区分调用方。

字级切分在 `LyricParser.glyphsOf`：yrc 只给到**词**，一个英文词里几个字母要自己摊 ——
按字数均分词的时长（`base + total*i~/n` 到 `base + total*(i+1)~/n`），拼回整行时字符
顺序不变，所以 `hasWords` 的行可以用 `Text.rich` 逐字上色、不复读文本。

渲染侧的时间轴：歌词进度与 `positionStream` 的上报频率**不对齐** —— 播放器按
`clamp(duration/800, 16ms, 200ms)` 一报，三分半以上的歌恒为 200ms 一档，而且一条上报
到达界面时，真实进度已经又走了 0–200ms。所以 `LyricsPane` 里跑一口**展示时钟**：
上报只负责对齐，两次上报之间 `Ticker` 让时钟自己往前走（按 `playing` / `speed` 缩放），
「该亮第几行」也读这口时钟 —— 换行落在真正的时刻上，不再等下一档上报。
对齐规则是**只前不退**：上报落后一道量化（≤260ms，`_resyncSlack`）时保持原速前进，
落后更多才硬对齐（seek 回去、缓冲结束回来）。逐帧只在当前行**正扫光**时跑：扫完就停表，
改成排一枚「到下一行边界」的 `Timer`（LX Music `line-player.js` 的 TimeoutTools 那一套），
到点把时钟钉到边界上再重新起表 —— 间奏、唱完之后不用按 60fps 重绘同一屏字。
每个字按
`litAt(pos)` 取值：1 全白，0 白 α0.42（`_dimAlpha`），中间线性插值。时钟只在
「在放 + 这一层看得见」时转：暂停立即冻住，封面态（`_lyric.value == 0`）不转 —— 否则
逐字上色白烧帧，测试里 `pumpAndSettle` 也永远 settle 不了。伪逐字的「语速」不写死 220ms/字：
`Lrc.sweepCharMs` 按本曲「到下一句的间隔 ÷ 字数」取中位（剔除间奏），慢歌的整行才会
落在真实演唱时长里，字不会冲到人声前面。

### 兜底：网易云没收录的歌，去 lrclib / 酷狗找词

网易云曲库有洞（老歌、翻唱、小众单曲都可能缺词）。缺了就照实说没收录是一句老实话，但
用户手里这歌明明有词，只是不在网易云 —— 所以再问三家（lrclib / 酷狗 / lunabeat ttml-hub）。实现在 `lib/lyric_fallback.dart`
（`findLyrics` 是唯一入口，`LyricsPane` 只负责把线索递进来）。

链路按语种分流（`defaultLyricChain`）：中文歌 酷狗 → lunabeat → lrclib，拉丁歌 lrclib →
lunabeat → 酷狗 —— 酷狗的中文库投稿最全，lrclib 的英文库有社区校对，lunabeat 夹在中间
补「有逐字 TTML 但没有行级 LRC」的那一批；三家都查不到才算没有。

| 站点 | 接口 | 要点 |
| --- | --- | --- |
| lrclib.net | `GET /api/get?track_name=&artist_name=&album_name=&duration=` | 时长差 2 秒就 404，所以先精确查，不中再 `/api/search` 拿候选按 `\|时长差\|` 打分 |
| lrclib.net | `GET /api/search` | 只收 `syncedLyrics`；`instrumental: true` 的占位条目跳过 |
| 酷狗歌词站 | `GET /search?ver=1&man=yes&client=pc&keyword=歌名 歌手` | **只能传 keyword**，多带 duration/hash 会回空表；候选带 `id`+`accesskey`+`duration`+`product_from` |
| 酷狗歌词站 | `GET /download?ver=1&client=pc&id=&accesskey=&fmt=lrc&charset=utf8` | `content` 是 **base64 编码的明文 LRC** —— 不是 KRC，绕开了 16 字节 XOR+zlib 那套解密 |
| lunabeat ttml-hub | `GET https://2755337087.github.io/ttml-hub/api/v1/songs.json` | 静态索引（约 1.66MB，`songs[]` 每项含 `title`/`artists[]`/`path`/`sourceIds.appleMusicId[]`，**没有时长**）；进程内缓存 6h，标题归一化后按「完全相等 0 / 前缀 2 / 包含 4 + 歌手命中 -1」挑歌；**标题只对上一半时（前缀 / 包含）必须歌手也对得上，否则直接弃** |
| lunabeat ttml-hub | `GET https://2755337087.github.io/ttml-hub/lyrics/<xx>/<id>.ttml` | Apple Music 风格 TTML：`<p begin end>` 里一串 `<span begin end>` 就是**真逐字时间**（秒为十进制小数）；`ttm:role="x-translation"` 是译文行，`x-bg` 是背景和声跳过 |

三条筛选口径（都是实测逼出来的）：候选时长差 **> 3 秒（lrclib）/ > 5 秒（酷狗）** 直接丢弃，
同名异版全靠这一刀；酷狗优先 `product_from` 含「官方」的候选；只有 `plainLyrics`（无时间轴）
的条目一律不用 —— 把没有时间的词铺上去就是伪造同步，跟「有声书不猜时间轴」同一条底线。

**「同一首」和「标题沾边」是两件事**（2026-11-23 实测《万里长城永不倒》）：咪咕搜「万里长城
永不倒」第一条是叶振棠 Live 版，ttml-hub 索引里唯一能对上的却是 GAI《万里长城》（专辑《光宗
耀祖》）—— 标题正好是前缀、歌手完全两个人、正文是另一首歌（只在副歌借了两句）。它带逐字
时间轴、跑得比酷狗快，于是抢在正确行级之前上屏。所以 `pickSong` 的线是：**完全同名可以不看
歌手**（索引里常只有原唱，我们手里是翻唱），**前缀 / 包含命中则必须歌手也对得上**，否则弃。
抬头判断的歌手比对同样按「整串或任一位」来（`香港中乐团、叶振棠` vs 抬头里的 `香港中乐团/
叶振棠`），顿号也在归一化表里 —— 否则 0 秒那行抬头会留在轴上，一进歌词页还没开唱就先亮着它。

**时长闸要放在「收候选」的时候，不是「交卷」的时候**：以前出口才 `lyricFitsDuration`，顺序
变成「逐字错歌顶掉正确行级 → 出口把赢家清空 → 行级早被丢弃」，那一份取到了的酷狗真词被扔掉，
页面只剩「暂无歌词」（同一首的 15 个版本里 13 个落到这一步）。现在 `consider()` 收候选时就
按音符时长筛，逐字也不例外；出口那道留给不经过链的直取路径（网易云按 id、QQ 按 mid）。

**逐字兜底只走 TTML**：lrclib 的 `hasWordSync` 实测 10 组全为 false；酷狗的明文 LRC 只有
行级；QQ QRC（3DES-ECB）与酷狗 KRC（XOR+zlib）要抠密钥再逆向格式，不做。lunabeat 的
TTML 是干净的公开文本，解析器 `lib/lyric_ttml.dart` 只用正则（不加 xml 依赖）。因此
`findLyrics` 采用**逐字优先**：行级结果先记下但继续往后问，哪家给到带 `words` 的 TTML
就立刻采用并停；一家都没有才回退最早那份行级结果 —— 能逐字就逐字，不能就老实整行滚动。
逐字优先的前提是「这份逐字真的是这首歌的词」：它同样要过时长闸与歌手判据，过不了就当这家
没有，绝不拿它顶掉手里那份正确的行级。

环境实测（2026-10-27 宿主机 curl）：lrclib 与酷狗都通；QQ 的 `fcgi_query_lyric_new.fcg`
带 `Referer: https://y.qq.com/` 能取到 LRC，但搜索接口 `soso/fcgi-bin/client_search_cp`
一直 HTTP 500，**没有 songmid 就没有入口**，放弃；咪咕 `music.migu.cn` 的歌词接口 curl
直接 `000` 不可达。

**空态必须分两种**（`LyricsFound.failed`）：一家都没连上（超时、断网、接口挂了）说「歌词
没取到，再进一次重试」；四家都查通了但确实没有，才说「网易云、lrclib、酷狗、lunabeat 都没收录」。
混成一句就是在骗人 —— 前者是我们没做到，后者是世上真没有。听书的 rid 不是 `wy:` 开头，
根本不联网，文案是「有声书没有配套歌词」。

没歌名（`title` 为空）时链路整段跳过：拿空串去别人家搜，只会搜回一堆不相干的词然后被
时长筛掉，纯粹浪费一次请求。

## 听歌：QQ 音乐与酷狗

两个平台各有一条链路，都按「一首歌 = 一张单集专辑」接进同一套播放器
（`lib/music_book.dart` 的 `musicBook` / `musicBookOfRemote`）。

### QQ 音乐（`qq` 目录 → `qq:` rid，实现 `lib/music_qq.dart` + `lib/music_qq_direct.dart`）：官方 vkey 直连

- 榜单索引：`https://c.y.qq.com/v8/fcg-bin/fcg_myqq_toplist.fcg?format=json&platform=yqq.json`
  → `data.topList[]`（`id` / `topTitle` / `picUrl`）。**别写死 topid**（4 是流行指数、26 是热歌），
  列表本身会变，用索引接口现取。
- 榜单歌曲：`fcg_v8_toplist_cp.fcg?topid=26&…&song_num=N` → `songlist[].data`
  （`songmid` / `songname` / `singer[]` / `interval` / `albummid`）。
- 歌单广场：`fcg_get_diss_by_tag.fcg?categoryId=10000000&sortId=5&sin=0&ein=N`
  → `data.list[]`，`dissid` 是**字符串**（如 `'7707261125'`），别当 int 解。
- 歌单歌曲：旧 qzone 口 `fcg_ucc_getcdinfo_byids_cp.fcg` 现在一律回
  `{"code":0,"subcode":4000,"msg":"check privacy error!"}`，**走不通**。改用
  `POST https://u.y.qq.com/cgi-bin/musicu.fcg`，body 走
  `music.srfDissInfo.aiDissInfo` / `uniform_get_Dissinfo`（`disstid` / `song_begin` / `song_num`），
  结果在 `req_1.data.dirinfo` 与 `req_1.data.songlist`。
- 封面：`https://y.gtimg.cn/music/photo_new/T002R300x300M000<albummid>.jpg`。榜单卡图 `picUrl` 原样搬（http 升 https）。
- **播放（官方直连，不借别家平台）**：两步，都在 `POST https://u.y.qq.com/cgi-bin/musicu.fcg`：
  1. `music.pf_song_detail_svr` / `get_song_detail_yqq`（`song_type:0, song_mid:<mid>`）
     → `req_0.data.track_info.file.media_mid`。**vkey 的 filename 用的是 media_mid，
     不是 songmid** —— 拿 songmid 拼出来一律 `{"errorcode":-46628,"errormsg":"file not exist"}`。
  2. `vkey.GetVkeyServer` / `CgiGetVkey`（`filename: ['M500<media_mid>.mp3']`）
     → `req_0.data.midurlinfo[0].purl` + `req_0.data.sip[0]`，拼起来就是直链。
- **档位 = filename 前缀**：`M500` = 128K mp3、`M800` = 320K mp3、`F000` = FLAC。
  2026-11-06 实测：匿名只对**免费歌**给 `M500` 的 purl（《城南花已开》206 + ID3 真 mp3）；
  `M800` / `F000` 与所有会员歌一律 `result: 104003` + purl 空串（《晴天》《海阔天空》全档皆空）。
- rid 只装身份（`qqRid(mid, name, artist, seconds)`，base64url 进 `qq:`）：直连换链只用 mid，
  歌名/歌手/时长是留给 LX 的 `tx` 脚本的。链路 id `qq-direct`、名字「QQ 直连」，
  **匿名口径默认 128K**（`MusicQualityPrefs.defaults` 里 QQ = `k128`）。
  会员曲在 128K 也拿不到，抛 `SourceException(copyright)` 交给跨平台换源，
  绝不拿别家平台的地址冒充。账号页登录 QQ 后（cookie 的 `qqmusic_key` + `uin` 喂进
  `comm.authst` / `comm.uin`）再按会员身份问一次，320K / 无损才可能出 purl。

### 酷狗（`kg` 目录 → `kg:` rid，实现 `lib/music_kugou.dart`）：官方匿名直链拿得到

- 榜单列表：`http://mobilecdn.kugou.com/api/v3/rank/list?page=1&pagesize=12`
  → `data.info[]`（`rankid` / `rankname` / `imgurl` / `play_times`）；8888 = TOP500、6666 = 飙升榜。
- 榜单歌曲：`/api/v3/rank/song?rankid=8888&page=1&pagesize=N` → `data.info[]`
  （`hash` / `filename`（「歌手 - 歌名」）/ `authors[]` / `timelen`（**毫秒**）/ `album_id`）。
  带 `with_res_tag=1` 会把结果裹进 `<!--KG_TAG_RES_START-->` 注释里，别带。
- 精选歌单：`http://m.kugou.com/plist/index&json=true`（路径本身带 `&`，换写法就 404）
  → `plist.list.info[]`；歌单歌曲走 `/api/v3/special/song?specialid=…`，字段与榜单歌曲同形。
- 封面：`/api/v3/album/info?albumid=…` 的 `imgurl` 带 `{size}` 占位，换成 `240`。
  `_withCovers` 逐张问、最多 `coverLimit` 张、失败静默，结果按 albumid 进进程内缓存。
- **播放**：`https://m.kugou.com/app/i/getSongInfo.php?cmd=playInfo&hash=<HASH>`
  匿名就回 `url`（`sharefs.kugou.com` 的 mp3），所以 rid 只装 `kg:<hash>`，
  链路 id 是 `kugou-direct`。`url` 非 http（空串或 `0`）时按版权受限抛
  `SourceException(copyright)`，不给假地址。

  > **这条匿名口 2026-11 起要付费了**：`playInfo` 对起风了 / 海阔天空 / 稻香 / 晴天
  > 一律 `status:0` + `url:""`（`fail_process:12`），但 `extra` 里 128/320/sq/high hash 齐全；
  > 拿 hash 去打 `trackercdn` v2 一律 `status:2`，v1 `cmd=4` 回 `The Resource Needs to be Paid`，
  > 换 `pid` / 去 `pid` / 加 `album_id` / 加 `area_code` 全一样 —— 签名补不回来。
  > 所以 `kugouSourceSpec()` 已从 `lib/main.dart` 的 `extraSpecs` 里摘掉（工厂函数与单测保留，
  > 接口若恢复，加回一行即可）。酷狗的歌现在靠 LX 的 `kg` 链路与跨平台换源。

#### 分档：换 hash，不是换 br

榜单 / 歌单 / 搜索返回的每条曲目只带 **128k 的 `hash`**，其余三档的 hash 藏在
playInfo 响应的 `extra` 里，一次就给全：`128hash` / `320hash` / `sqhash` / `highhash`
（配 `128filesize` 4075014、`320filesize` 10187040、`sqfilesize` 31804973、
`highfilesize` 58072645）。所以 **rid 不用改格式**，128k 那条路仍然一次请求搞定。

| 档 | hash 字段 | 拿法 | 实测 |
| --- | --- | --- | --- |
| 128k | `128hash` | playInfo 的 `url` 直接给 | 128023bps mp3 |
| 320k | `320hash` | trackercdn v2 | 320043bps mp3 |
| 无损 | `sqhash` | trackercdn v2 | 999391bps flac |
| 24Bit / Hi-Res | `highhash` | trackercdn v2 | 1824787bps flac（24bit） |

`http://trackercdn.kugou.com/i/v2/?key=<md5(hash + 'kgcloudv2')>&hash=<档位 hash>
&br=flac&appid=1005&pid=2&cmd=25&behavior=play` —— `br` 参数被服务端忽略，
**换 hash 才是换档**。响应 `status=1` 才有地址（`url` 数组，退到 `backupUrl`），
`status=2` 是无权限 / 要付费。两个单位坑：playInfo 的 `bitRate` 是 kbps（128 / 1825），
trackercdn 的是 bps（128023 / 1824787），`_actualQuality` 按量级判断后再定档。

实测主流版权曲（周杰伦 发如雪 / 晴天 / 青花瓷）匿名全拿不到：playInfo `status=0`、
tracker 对 sq/high 一律 `status=2`。**档位是上限不是保证** —— `resolveKugouRidLink`
沿阶梯逐档往下退，全挂才抛 `copyright` 去走换源，并如实回报实际拿到的档。

### 音质档位：每个平台各取自己的上限

`lib/music_quality.dart` 的 `MusicQuality` 是七档闭集（`master` / `hires` / `flac24bit` /
`atmos` / `flac` / `320k` / `128k`，rank 7→1）。**五个音乐平台统一登记这七档**
（`MusicQuality.appTiers`），选到哪档、拿不拿得到由链路自己降级并如实回报：

| 平台 | 可选档位（低 → 高） |
| --- | --- |
| 网易云 `wy` / QQ `qq` / 酷狗 `kg` / 酷我音乐 `kw` / 咪咕音乐 `mg` | 128k / 320k / 无损 / 全景声 / 24Bit / Hi-Res / 母带 |

- `MusicQuality.byPlatform` 对五个平台都指向同一份 `appTiers`；`selectable` 五个全在列。
  这是**选择面**，不是“每家都能原样拿到”：例如 QQ 匿名只到 128k，选母带会沿
  `ladderFor` 一路退到 128k 并显示实际档；酷我三档、酷狗五档、咪咕走 `lx-mg` 同理。
- 默认档：网易云 `flac`、QQ `flac`、酷狗 `320k`、酷我音乐 `320k`、咪咕音乐 `320k`。
- 落盘键 `set.musicQuality`，值形如 `wy:flac,qq:320k` —— **只写与默认不同的项**；
  解出来的档只要在七档闭集内就保留（不再按平台裁剪），超出闭集的键值丢弃。
- 解析侧一律用 `ladderFor(platform, wanted)`：从 wanted 往下退，绝不往上试；全景声
  只有用户自己选了才会被请求，母带取不到时跳过全景声直接退无损（理由见下）。
- **半途降级要如实报**：`Resolved.quality` 是**实际**拿到的档，播放页胶囊显示它，
  用户在 128k 那档看不到「无损」两个字；接口拒绝时才往下退，风控（`riskControl`）
  仍然立刻抛、不降级。
- **档位牌不止一处**：专辑页的曲目行右侧也照 `MusicPlaylist.quality` 摆同一张档位牌（QQ / 酷狗 / 酷我能给出档位时才有），与列表页报的是同一档。
- **切档要丢掉本地缓存**：边听边缓存按 `bookId|rid` 存、不看档位，
  `PlayerService.reloadForQuality` 先 `SourceRouter.invalidate` 再
  `AudioCache.drop`，否则新档永远被旧档的本地文件顶掉 —— 「设置了却没生效」比不做更糟。
  只丢收听缓存，不动离线下载目录。

#### 母带是真的，全景声可选但默认关

ikun 的 `quality` 参数实测有三个高阶值：`master`（母带）、`atmos`（全景声）、
`dolby`（回包 `quality` 写成 `vivid`，`mp4` 封装）。用 `Range: bytes=0-8191` 取回
FLAC 的 STREAMINFO 头解出来看：

| 请求 `quality` | 回包 `quality` | 实测格式 | 一首 5:26 的歌 |
| --- | --- | --- | --- |
| `flac` | `flac` | 44100Hz / 2ch / 16bit flac | 13.8MB |
| `master` | `master` | **192000Hz / 2ch / 24bit** flac | 213.6MB |
| `hires` | `flac` | 与 `flac` 同字节 —— 上游没有这一档，参数被吃掉 | 13.8MB |
| `atmos` | `atmos` | 44100Hz / **6ch** / 16bit flac（5.1，无 Atmos 元数据，MIME 错标 octet-stream） | 98.8MB |
| `dolby` | `vivid` | `mp4` 封装（E-AC-3 系） | 17.0MB |

`master` 与 `atmos` 都进了档位表，`dolby` 没有：

- `master` 是 192kHz/24bit 立体声 flac，播放端能一路吃下去，它就是网易云那一侧的顶点。
- `atmos` 是 6 声道，原先的顾虑是「手机上只能下混」。实测把它交给整条真实播放链路
  （Android 14 模拟器、`just_audio` 0.10.6 → media3 1.4.1 ExoPlayer）走了一遍：平台解码器
  `c2.android.flac.decoder` 按 `44100 Hz, 6 channels` 正常配置，播放位置稳步走完 2:43，
  `dumpsys media.audio_flinger` 里活跃 track 是 `Format 00000001 / Chn mask 00000003`
  （PCM 16bit 立体声）—— **ExoPlayer 在写 AudioTrack 之前就把 6ch 折成 2ch，全程不报错**。
  所以「能不能播」不是问题；问题是体积：同一首 2:43 就有 30.0MB（实测 1.50 Mbps），
  5:26 的曲子 98.8MB，比无损大三倍上下。于是它进表、默认不选（默认仍是无损），
  也**不当退档候选** —— 母带取不到就拿它垫背，换回来的是一份更大、还得下混的文件。
  rank 上它排在 24Bit 与无损之间（低于 Hi-Res/24Bit、高于无损），`ladderFor` 里那条例外确保它只在自己被选中时才出现。
- `dolby` 仍是 `mp4` 容器、回包 `quality` 写成 `vivid`，`just_audio` 交给平台解码器不保证
  能开，也不在 `MusicQuality` 里 —— 想试的话得先给它一个档位 id 与实测证据。

`standard` / `higher` / `exhigh` / `lossless` / `jymaster` / `sky` 这些名字传过去一律
`code=500`：ikun 只认 `128k` / `320k` / `flac` / `master` / `atmos` / `dolby`。

另一条同样要紧的实测：**回包的 `quality` 字段才是真话**。畅听曲「雨声」请求
`flac` / `master` / `atmos` 三种，服务端一律回 `quality: "320k"`、同一份 29.1MB 文件。
所以 `_resolveOne` 返回 `({url, served})`，`_kServedQuality` 把回包字段映射回
`MusicQuality`，`SourceLink.quality` 报**服务端真给的档**。拿请求档当结果档就是谎报，
胶囊会写「母带」而耳朵听到 320k。回包里没有这个字段（老接口）才回落到请求档。

酷狗与 QQ 都没有更高的匿名出口：酷狗 `playInfo.extra` 与 `search/song` 的
`trans_param` 里只有 `128hash` / `320hash` / `sqhash` / `highhash` 四个 hash，官方的
「蝰蛇母带」不在这两个接口出现；QQ 的匿名直连只有 128K（`M800` / `F000` 一律
`result:104003`），要更高档只能登录后按会员身份再问。

## 跨平台换源：档位在外层、平台在内层

前面几节讲的都是**同一条链路、同一个平台**里的事：档位沿 `ladderFor` 往下退、链路按
冷却跳过、失败如实抛。用户按「换源试试」走的是另一套（`docs/failover.md`：3 个候选、
20 秒容差、8 请求 10 秒预算）。剩下第三种情况是**谁都没管**的：这个平台的所有链路都挂了，
而这首在别的平台还有一份。`lib/cross_source.dart` 处理的就是这一段。

### 顺序不是重点，谁决定退档才是

用户原话是「先换平台，平台不行就降一档，然后再重走全平台」。落到代码里就是两层循环，
**档位在外、平台在内**：

```
for (tier in ladderFor(原平台, 想要的档))     // 母带 → 无损 → 320k → 128k
  for (platform in 别的已启用平台)            // 例如 QQ → 酷狗
    if (!supports(platform, tier)) continue   // QQ 没有母带，直接跳过
    命中就返回
```

真正的难点不在顺序，在**谁有权退档**。`ladderFor` 给的是「≤ 想要档的全部档」，
而各平台自己的 `fetchQuality` 里也在退（网易云沿 `ladderFor` 逐档下退、LX 脚本对
tiers 做双重循环）。两处都退，外层这一圈就白转了 —— 请求母带，链路自己悄悄换成 320k，
跨平台那层永远学不到「母带没有」。

所以 `SourceSpec` 多了一条 `fetchExact`：**给了它就只许给这一档，拿不到就抛**。
`SourceRouter.resolve(..., exactQuality: true)` 优先用它；没实现 `fetchExact` 的链路
回落 `fetchQuality`（老链路不会因此挂掉，只是退档权又回到链路自己手上）。四个平台都补了：
`lib/music_netease.dart` / `lib/music_qq.dart` / `lib/music_kugou.dart` 的
`resolve*RidLink(..., exact: true)`，以及 `lib/lx_source.dart` 的 `musicUrl(..., exact: true)`。

### 别的平台怎么认「同一首」

`CrossSourceResolver.resolve` 先让每个平台各搜一次（`MusicSongSearch.search`，
`limit: 5`，关键词 = 歌名 + **第一位**歌手），再逐条判：

- `trackKeyOf(名, 歌手)` 必须相等 —— 宁可换不到，也不放一首同名的别的歌过去；
- 时长差超过 `toleranceSeconds`（20 秒）就跳过，防翻唱与剪辑版；
- 都合格时取时长差最小的那份，作为这个平台的候选。

候选一个都没有就抛「别的平台都没有这一首」。**原平台不参与搜索**：它的链路刚被调用方
撞完、内部也退过档了，再搜一遍只是白花预算。

### 预算与失败说法

| 参数 | 值 | 含义 |
| --- | --- | --- |
| `maxRequests` | 8 | 最多撞几次直链（搜索不计入） |
| `budget` | 12 秒 | 整轮墙钟上限 |
| `searchLimit` | 5 | 每个平台最多看几条搜索结果 |
| `toleranceSeconds` | 20 | 判「同一首」的时长容差 |

超了抛「换源预算用完（8 次）」/「换源超时（12s）」，并把每个平台每一档的失败原因拼在后面
（超过 4 条只列前 4 条 + 总数）。全挂时抛 `SourceException(kind: parse)`，播放页照常落
`lastError`。

### 什么时候不该换

`PlayerService.crossRequestFor` 先看 rid：不是音乐平台的（评书那些酷我数字 id、回声的
`bookId:movieId`）一律不换 —— 拿书名的字面去音乐平台搜，搜回来的多半是同名的相声或
另一本书。没有平台前缀的试听、电台同样不换。开关是 `PlayerService.crossSourceEnabled`
（默认开），只在这一层判，链路层不知情。

### 拿到的音频还算原来那首的

跨过去之后 `_setSource` 仍然用**原** `ep.rid` 当缓存键与通知 `MediaItem` 的标识：
边听边缓存按 `bookId|rid` 存文件，用新平台的 rid 会把同一首的音频写成两本书的；
通知栏、锁屏、下一条「下一首」也都还该指着用户点的那一首。代价是缓存文件名不再
说明音频来自哪家 —— 想查只能看事件日志里那条「跨平台换源：QQ音乐 无损」。

和 LX 的差别也在这：LX 是**单次请求失败就跨平台**，跨过去之后按新平台的 `_qualitys`
重算一次档位（`src/core/music/utils.ts` 的 `getPlayQuality` + `getOnlineOtherSourceMusicUrl`）。
我们是档位先定、平台轮转，所以「母带有没有」在跨平台之前就问遍所有平台了 ——
代价是池子变成「档位数 × 平台数」，靠上面那组预算参数兜住。

### 手动换源：播放页那张「音质与换源」表

上面两节（「换源试试」与自动跨平台）都是**替用户挑**；用户自己点名换的时候走播放页音源胶囊：
`lib/ui/now_playing.dart` 的 `_middleChip` → `_openQualityMenu` → `showTuneSheet`
（`lib/ui/tune_sheet.dart`）。一张 sheet 两半，返回 `sealed TunePick`：

| 半区 | 内容 | 点了之后 |
| --- | --- | --- |
| 换源 | 平台下拉（默认当前播放平台，可改）+ 关键词胶囊（预填「歌名 歌手」）+ `MusicSongSearch.search` 的**前 3 条**；当前那条打勾、其余给播放图标 | 当前那条 → 返回 `null`（等于取消）；别的 → `TuneSourcePick` → `swapEpisodeRid` → `sources.invalidate(rid)` → `logEvent` → `player.retry()` |
| 音质 | 七档全摆（`MusicQuality.displayOrder`：Master → Atmos → Hi-Res → 24Bit → FLAC → 320K → 128K，招牌序而非 `rank` 高低序），每行左侧一枚 `MusicQuality.code` 小牌；**`actual ?? wanted` 那档打勾**（实际在放的档，与胶囊同源；解析出来前退回 `wanted`）、其余六档给箭头，**七档全可点**（不压暗、不写平台上限）；偏好原样落盘（`MusicQualityPrefs.decode` 不再按平台过滤档位），拿不到的那档由 `MusicQuality.ladderFor` 在该平台档位表里自然降级，toast 报回实际档位 | `TuneQualityPick` → `markMusicQuality(prefs.withQuality(...).encode())` → `player.reloadForQuality(rid)` |

三条容易踩的点：

1. **先换 rid 再 retry**。`retry()` 会重新读 state 里这一集的 rid，反过来就是拿旧 rid 白重试一次 ——
   和 `showFailoverSheet` 的顺序一致。
2. **platform 是两个**。音质半区的主语是「正在播的这首属于哪个平台」
   （`_playing = MusicPlatform.fromRid(currentRid) ?? netease`），搜索半区的主语是用户选的下拉项（`_platform`）。
   两件事可以同时成立：在 QQ 的歌上按「酷狗」搜，再把档位改成 QQ 的无损。
3. **表底不摆解释**。平台给的档常低于点的那档（会员 / 版权），实情由播放页/通知的
   「已切到 X，平台只给到 Y」一句带过；sheet 里只留档位表，不写长句说明。

和自动跨源的区别：这张表是**用户点名**，不做 `trackKeyOf` 匹配、不管 20 秒容差、也不吃 8 请求 / 12 秒预算 ——
搜出来的第几条就换第几条，换错了是用户自己的选择，比「静默换成另一首歌」安全。

### 首页推荐：三个平台可多选、可排序

`lib/music_platform.dart` 是登记表：`MusicPlatform.netease / qq / kugou`（id `wy` / `qq` / `kg`）。
`MusicSources.resolve` 负责容错 —— 认不出的 id 丢掉、`order` 里漏的平台补末尾、
开着的平台全为空时一律全开（首页不能白板）。开关与顺序存 `set.homeRecEnabled` /
`set.homeRecOrder`，跟着设置备份一起走。


## 七八听书（t78）：RSS 本地索引 + 播放页直链

2026-11-13 实测结论：这一站的**播放页**是最省事的——`/play/{bookId}-{page}-{ep}.html`
的 HTML 里直接写着 `https://aod.cos.tx.xmcdn.com/...*.m4a`，无签名、无防盗链，
不带 Referer 也 `200 audio/mp4`；单集约 6.17MB，`Range` 206 正常。短板在**搜索**：
站内 `search.php` 一律回「系统安全验证」图片码（`include/vdimgck.php` + `validate`），
带 Cookie 也过不去，解析器没法直接打关键词。

所以接法分两截：

| 环节 | 做法 |
| --- | --- |
| 搜索 | 随包带一份站方 `xml/rss.xml` 的快照（21k 条，`assets/sources/t78_index.tsv`，约 760KB）；启动时读进内存，不联网。资产缺失才回退到联网下 RSS，缓存到 `Directory.systemTemp/gt_t78/index.tsv` |
| 集表 | `GET /mp3/{bookId}.html`，一页铺全部回目（实测 770 条），正则抓 `<a title="回名" href="/play/{id}-{page}-{ep}.html">` |
| 直链 | `GET /play/{bookId}-{page}-{ep}.html`，取第一条 `m4a/mp3` 绝对地址 |

代码在 `lib/t78_catalog.dart`，调度 id `t78.play`，rid 形如 `t78:<bookId>:<page>:<ep>`。
种子 `30`，`lifetime` 12 小时（CDN 地址无过期参数）；音质是 48K AAC，比回声母带低一档，
只当补充源。启动时加载随包索引（本地 760KB），第一次搜索就能命中七八听书；
只有资产缺失时才在后台下 RSS，不影响回声 / 酷我 / 蜻蜓 / B站四家。

注意：同批套壳的还有 `qmtsw.com`、`22ting.com`、`tingsm.com`、`leting8.com`，
它们与 ting78 共用同一套 CMS 模板、音频同落 xmcdn，实测同一本书同一集的 m4a URL 完全相同，
所以没有重复接；要接第二家，照这个 catalog 换 URL 模板即可。

