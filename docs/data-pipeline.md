# 离线书目管线（legacy）

## 先说结论：这条管线当前不参与发版

`assets/audio_db.json`（约 300KB）**不随包**：

- `pubspec.yaml` 的 `assets:` 只声明了 `assets/sources/`（音源规则），没把它打进去；
- `lib/state.dart:593` 的注释写明「不再读内置目录」；
- `AppState.metas` 恒为空：`static const metas = <BookMeta>[]`。

界面上每一本书都是运行时经 `adoptRemote` 从源站现取的。所以这份 json 与下面这套
脚本现在只是**数据勘察与回归比对的工具**，改它不会改变 App 的行为。

留着它的理由：换源、核对集数、批量体检源站可用性时，它是一份可复现的取样集。

## 文件关系

```
tools/data/_book_<id>.json   单本取样（源站抓下来的一本书的完整集表）
        |
        v  tools/apply_book.py --book <id>
assets/audio_db.json          总库（只替换指定书的数据块，不动其他书）
        |
        v  tools/verify_catalog.py
体检报告：抽样取直链，报不可播的书 / 回
```

## 脚本清单

生产侧（`tools/`）：

| 脚本 | 作用 |
| --- | --- |
| `tools/apply_book.py` | 把 `tools/data/_book_<id>.json` 合入 `assets/audio_db.json`，只替换指定书，注释里明确「palette 由 `tools/regen_palette.dart` 重算后回填，先沿用旧值以免出现空档」 |
| `tools/rebuild_book.py` | `--album <id> --book <b5> [--artist 名字]`，写 `tools/data/_book_<id>.json`，不改总库 |
| `tools/expand_book.py` | 与 `rebuild_book.py` 同构，输出可交给 `apply_book.py` |
| `tools/verify_catalog.py` | 全量体检，默认抽样 5 回/书，`--samples 20` 加大，`--book b3` 单本 |
| `tools/regen_palette.dart` | 重算 palette |
| `tools/palette_py.py` | 同一套取色公式的 Python 版，给离线批处理用 |
| `tools/find_album.py` | 按关键词找候选专辑，写 `tools/data/_album_candidates.json` |
| `tools/collect_albums.py` | 只读探测，写 `tools/data/_expand_candidates.json` |
| `tools/collect_ty.py` | 写 `tools/data/_ty_pool.json` |
| `tools/batch_mekui.py` | 批量抓回声，写 `tools/data/_mekui_all.json` |
| `tools/fetch_xiangsheng.py` | 抓相声类，写 `tools/data/_book_<key>.json` |
| `tools/mekui.py` / `tools/qtfm.py` / `tools/ty_client.py` | 各源客户端，可单独跑 |
| `tools/audit_artists.py` | 名家字段体检 |
| `tools/cover_fix.py` / `tools/fix_b6_b7.py` | 封面补图，走 `tools/data/_cover_cache/` |

单次勘察（`tools/archive/`）：`probe_*.py` 一族 + `_diff*.py` / `_find_red.py` /
`_dock_probe.py` / `_patch_metas.py` / `_patch_sheet.py` / `_probe_t.mjs`。
它们是历史某次排查的一次性脚本，**保留原样、不再维护**。

## 路径约定：全部相对仓库根

这批脚本统一用 `tools/data/_xxx.json` 这种**相对仓库根**的路径，所以必须：

```bash
cd <repo root>
python tools/apply_book.py --book b5
```

在 `tools/` 目录里直接跑会找不到文件。同理 `sys.path.insert(0, 'tools')` 也是相对
仓库根写的。归档到 `tools/archive/` 的脚本同样按仓库根解析，移动脚本本身不影响。

## 数据流里的三个坑

1. **不要手改 `assets/audio_db.json`**。它是 `apply_book.py` 的产物，手改的内容下次
   合入就被覆盖。要改就改 `tools/data/_book_<id>.json` 再 apply。
2. **palette 可能滞后**。`apply_book.py` 沿用旧 palette，需要跑 `regen_palette.dart` 回填。
3. **体检会打真网络**。`verify_catalog.py` 抽样取直链，源站限速时会把「慢」报成「不可播」，
   必要时降 `--samples`。
