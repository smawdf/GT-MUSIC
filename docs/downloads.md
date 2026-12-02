# 下载与缓存

三层东西经常被混为一谈，先分开：

| 层 | 干什么 | 谁在写 | 生命周期 |
| --- | --- | --- | --- |
| 直链缓存 | `rid` → 一条还有效的 URL | `SourceRouter` | 内存，最长 18 分钟（见 [audio-sources.md](audio-sources.md) 的「直链寿命」） |
| 边听边缓存 | 播放中的那一集落盘 | `LockCachingAudioSource`（`lib/player.dart`） | 磁盘，512 MB 预算按最久未动淘汰 |
| 整本下载 | 一本书剩下没缓存的回目排队下完 | `DownloadManager`（`lib/downloads.dart`） | 磁盘，同上；不下完不算完 |

三者共用一套写入契约（`lib/audio_cache.dart`）：

1. `fileFor(bookId, rid)` 算出正式路径；
2. 先写 `<路径>.part`，写完才 `rename` 成正式名；
3. 体积必须 ≥ `AudioCache.minBytes`，否则当残片删掉；
4. 最后写 `.done` 标记 —— 只有标记在，`ready()` 才认它是整集。

**为什么先写 `.part`**：半截文件永远不会被当成完整一集。断电、被杀进程、播放器半路换源，
都只会留下一个待清理的 `.part`，不会留下一集「看起来有、播起来断」的文件。

## 写权：同一集只能有一个 sink

预加载、边听边缓存、整本下载会同时盯上同一集。两个 sink 各开各的文件句柄写同一个
`.part`，后收工的那个 `rename` 会把先写好的整集盖成半截 —— 现象是「下完了却播不动，
体积还停在中途」。

所以写之前先抢登记：

```dart
if (await AudioCache.isBusy(bookId, rid)) return;      // 别人在写 / 盘上有新鲜 .part
if (!AudioCache.claimWriting(bookId, rid)) return;     // 进程内登记，原子
try {
  // …写 .part、rename、markDone…
} finally {
  AudioCache.releaseWriting(bookId, rid);
}
```

`isBusy` 查两件事：进程内写权，以及**盘上还新鲜的 `.part`**（`stalePartAfter` 之内）。
后者是为了防上一个进程留下的半截文件 —— 它可能还挂在某个没退干净的下载上。
宁可这一轮跳过，也不让两个 sink 叠到同一个文件上。

## 整本下载

```dart
DownloadManager({required AppState state, required SourceRouter sources,
                 DownloadResolve? resolve, DownloadFetch? fetch})
```

- `start(bookId)` 先清点：**已经在盘上的回目不进队列**。整本下载多半是听了一半才点的，
  不清点等于把几百 MB 再下一遍，还把 `total` 撑成假的。
- 同一时刻只跑一本（`_waiting` 队列 + `_drain` 单飞）。下载和播放抢同一条带宽，
  只有一本在跑，正在听的那一集才不会因为另一本书在灌数据而卡。
- 直链走 `resolveForCache`，不参与源站计权：下 300 集把某一家刷成「冠军」毫无意义。
- 连续 `kDownloadAbortAfter = 5` 回失败就 `aborted`：源站整体挂掉时，320 回一集一集地失败
  要跑满五分钟、烧掉一整轮重试，用户只能看着「0/320」发呆。停下来把原因留在界面上更有用。
- 被预加载 / 边播边缓存占着的回目记进 `deferred`，第一遍跑完补一轮；还占着就记 `skipped`
  放过。不循环等 —— 播放中预加载会不停铺新的集，一直等等于和它赛跑。

不变量：清点之后 `done + failed + skipped == total`，`progress == processed / total`。

**整本下载刻意不调 `AudioCache.trim()`**：它按最久未动淘汰，会把刚下好还没播的前几集
删掉，等于边下边删。清理由设置页的缓存管理显式触发。

## 「继续听」抽屉

回目抽屉（`showEpisodeSheet`）在有 `DownloadManager` 时顶部多一块下载动作：

| 状态 | 文案 |
| --- | --- |
| 清点中 | `准备中…` |
| 下载中 | `12/320 · 46 MB` |
| 手动停 | `已停 · 12/320` |
| 连续失败中止 | `已中止 · 12/320` + 最后一集的原因 |
| 全部落盘 | `已全部缓存` |

抽屉不传 `downloads` 就整块不渲染：设置页里那个「纯选集」用法没有下载能力，
画一个点不动的按钮只会骗人。

队列语义除了这块动作，还有两处角标：

- 标题下第一行常驻 `共 N 回` 与 `已听 X 回 · 已下 Y 回`，是「听到哪、下到哪」的锚点；
- 行尾三态：当前回给均衡器，已缓存给「已下」，听过（排在当前回之前）给「已听」。
  听过又已下只留「已下」—— 堆两个小字比信息更吵；「已听」也不标当前回，
  它正在听，不该和听过的混在一起。

## 相关测试

- `test/audio_cache_test.dart` —— 写入契约：`.part`、`minBytes`、`.done`、淘汰
- `test/downloads_test.dart` —— 清点跳过已缓存、串行排队、连续失败中止、取消、
  `skipped` 语义、`statusText`
- `test/episode_sheet_test.dart` —— 抽屉在有/无 `downloads` 时的两种形态
