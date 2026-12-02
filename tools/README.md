# tools/ 脚本索引

**所有脚本都按「相对仓库根」的路径读写**，必须先在仓库根 `cd` 再执行：

```bash
cd <repo root>
python tools/apply_book.py --book b5
```

## 一、构建与发布（这两个是主线）

| 脚本 | 作用 |
| --- | --- |
| `tools/build_apk.sh` | **唯一打包入口**。`flutter build apk --release --split-per-abi` → 按 `ABI` 复制成正式包 `dist/GTMusic-<版本>-<abi>-release.apk`（默认 arm64 单 ABI，26.9MB；arm64 另存 `gt_music-latest.apk` 别名；`ABI=x86_64 / armeabi-v7a / universal` 可换目标） → 打印 size/sha1 → 默认调 `ld14.sh` 装机。`SKIP_INSTALL=1` 只打包 |
| `tools/ld14.sh` | 装进雷电模拟器 14。会自动 launch 模拟器、处理 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`（卸载重装）、装完启动并截图、检查 `topResumedActivity` |
| `tools/dsh_build.bat` | Windows 下起一次构建的批处理壳 |
| `tools/build_launcher_icons.py` | 从 `assets/icon/app_icon_master.png` 重生成启动图标（legacy 48–192 圆角位图 + 自适应前景 108–432）。仓库里现有位图是从 GT Music 1.0.0 的 mipmap 原样拷来的，只在改图标时才跑 |
| `tools/gen_notif_icons.py` | 生成通知卡片的自定义按钮图标（收藏 / 循环三态 / 随机），五档密度写进 `android/app/src/main/res/drawable-*`；末尾在 `shots/_notif_icons_preview.png` 出一张预览条 |
| `tools/check_apk_res.py` | 查 release 包的 `resources.arsc`，确认六个「只在运行时按名字查」的 drawable 没被资源收缩删掉（默认查 `dist/gt_music-latest.apk`，缺一个就退出码 1） |

细节见 [`docs/build-release.md`](../docs/build-release.md)。

## 二、数据管线（当前不参与发版）

`assets/audio_db.json` 不随包，`AppState.metas` 恒空。这套脚本现在是数据勘察工具。

| 脚本 | 作用 |
| --- | --- |
| `tools/apply_book.py` | `tools/data/_book_<id>.json` 合入 `assets/audio_db.json`，只替换指定书 |
| `tools/rebuild_book.py` | `--album <id> --book <b5>` 抓一本书的完整集表 |
| `tools/expand_book.py` | 同构的扩展抓取 |
| `tools/verify_catalog.py` | 全量体检，抽样取直链报不可播 |
| `tools/regen_palette.dart` / `tools/palette_py.py` | 取色公式的 Dart / Python 两份实现 |
| `tools/find_album.py` | 关键词找候选专辑 |
| `tools/collect_albums.py` / `tools/collect_ty.py` | 候选池采集 |
| `tools/batch_mekui.py` / `tools/fetch_xiangsheng.py` | 批量抓回声 / 抓相声类 |
| `tools/cover_fix.py` / `tools/fix_b6_b7.py` | 补封面 |
| `tools/audit_artists.py` | 名家字段体检 |

各源客户端，可单独跑：`tools/mekui.py`（回声）、`tools/qtfm.py`（蜻蜓）、
`tools/ty_client.py`、`tools/dump_api.py`。

细节见 [`docs/data-pipeline.md`](../docs/data-pipeline.md)。

## 三、性能台（`tools/bench/`）

跑真网络计时，不进 CI。

| 文件 | 作用 |
| --- | --- |
| `bench_source.dart` | 冷解析 / 缓存命中 / 逐链路 / 字节探测耗时分开打 |
| `bench_kuwo.dart` | 酷我端到端三跳 |
| `bench_tingshu.dart` | 酷我听书端到端 |
| `bench_tingshu_ids.dart` | 听书站 albumId 能否直接整本取到 |
| `bench_album_rows.dart` | 打印「第几行 → 印的集数 / 回目 / rid」核对错位 |

```bash
/d/flutter_sdk/bin/flutter.bat test tools/bench/bench_source.dart -r expanded
dart run tools/bench/bench_album_rows.dart
```

## 四、归档（`tools/archive/`）

历史某次排查用的一次性脚本，**保留原样、不再维护**：

- `tools/archive/probe_*.py` —— 各源接口探针（回声顺序、酷我详情、飞鸟矩阵、计数不符…）
- `tools/archive/_diff*.py` / `_find_red.py` / `_dock_probe.py` —— 像素比对这类临时分析
- `tools/archive/_patch_*.py` —— 曾经的一次性批量改码脚本
- `tools/archive/_probe_t.mjs` —— Node 侧的协议试探
- `tools/archive/shots/` —— 截图自动化（`_ocr.ps1`、`run_shots.ps1`、`_verify_apk.py` 等 30 个）

## 五、数据快照（`tools/data/`）

不是代码，是上面脚本的输入 / 输出样本：

| 路径 | 内容 |
| --- | --- |
| `tools/data/_book_<id>.json` | 单本完整集表取样（`b5` `b13` `b14` `b15` `101176` 等） |
| `tools/data/_mekui_all.json` | 回声批量采样（626KB） |
| `tools/data/_ty_pool.json` | 候选池（1.5MB） |
| `tools/data/_qtfm_456275.json` / `_mekui_14989.json` | 单条接口原始响应，留作解析回归的对照样本 |
| `tools/data/_expand_*.json` / `_album_candidates.json` | 候选池中间产物 |
| `tools/data/_cover_cache/` | 封面下载缓存 |
| `tools/data/_s1..4.png` | 取色调试用的输入图 |
