# Errors

## [ERR-20261120-001] flutter_test_filter

**Priority**: low
**Status**: resolved
**Area**: tests

### Summary
Flutter 3.47.9 does not support --exclude-name.

### Resolution
Read flutter test --help before selecting test filters. Supported options include --name and --plain-name. Confirm selected test names from output: the retry completed all 30 NowPlaying tests, including the previously stalled keyboard test.

## [ERR-20261121-001] dart_fix_directory_arguments

**Priority**: low
**Status**: resolved
**Area**: tests

### Summary
`dart fix --dry-run lib test` exits 64 because this CLI accepts one directory argument.

### Resolution
Preview one directory per call. The corrected `dart fix --dry-run lib` completed; previews did not mutate project files. Integration analysis also briefly reported three unused imports during incomplete storage work; rerun only after all owners finish.

## [ERR-20261121-002] windows_formatter_argument_limit

**Priority**: low
**Status**: resolved
**Area**: tooling

### Summary
Passing hundreds of explicit paths to dart.bat exceeds the Windows batch command-line limit. The formatter exits before writing files.

### Resolution
Pass directories when possible, or batch paths in groups of 30 when concurrently owned files must be excluded. Verify unrelated content against a separately formatted copy of the starting dirty worktree. For this repository's existing CRLF, use `git -c core.whitespace=cr-at-eol diff --check`.

## [ERR-20261121-003] shared_static_future_across_widget_zones

**Priority**: high
**Status**: resolved
**Area**: tests / persistence

### Summary
A static completed/pending Future tail used for all LibraryStore reads made a favorite widget test pass alone but fail after preceding widget tests, and stalled a playlist action. WidgetTester FakeAsync sessions can strand asynchronous work from prior zones.

### Resolution
Keep a nullable idle mutation queue, run the first action synchronously, release the tail by identity on success and failure, and queue only mutations and actual migrations. Ordinary reads wait for in-flight writes but do not acquire the mutation lock. Preserve the original widget assertions and test multiple independent widget sessions. The seven-file favorite/backup integration passed all 68 tests after the correction.

## [ERR-20261121-004] configured_cloud_fetch_endpoint_unavailable

**Priority**: low
**Status**: resolved
**Area**: tooling

### Summary
web_fetch/read_url used the configured api.deepseek.com/v1/tools/fetch endpoint and returned HTTP 404. A direct raw.githubusercontent.com request reset the connection.

### Resolution
For the known public SDK tag, direct GET of GitHub's official refs API succeeded and confirmed Flutter 3.47.9 commit c197ca5199e9ee5661e865596c9c07294dfab51c. Keep the provider configuration unchanged; the operator chooses any endpoint changes.

## [ERR-20261124-001] favorites_vanished_after_catalog_refresh

**Priority**: high
**Status**: resolved
**Area**: persistence / favorites

### Summary
收藏页显示的书来自运行时书库（`AppState.db`），而 `fav.books` 只存 bookId。冷启动后库是空的，补库只有两条路：本次会话首页缓存（`HomeFeed.adopt`）与收听历史 —— 历史只留一天（`AppState.historyTtl`）。收藏过一天、首页又换了推荐位时两条同时落空，收藏格子里什么都没有（`favs` 里的 id 其实还在）。用户报的「收藏过后的书，更新之后就没有了」就是这条链断裂。

### Resolution
收藏点星时同时拍一份书目快照（`lib/fav_store.dart` 的 `FavMeta`，落盘 `fav.books.meta`，一行一条 JSON，坏行跳过），渲染层改用 `AppState.favBookOf` / `favIds`（库里有就用库，没有就退回快照），Shell 的 `_ensureAdopted` 增加快照这一路现取集表，顺序为「本次会话的书 → 收藏快照 → 历史」。备份白名单与结构校验同步加上新键。回归：`test/fav_store_test.dart` 8 例 + `shelf_tabs_test.dart` 新增「库被清空后收藏仍在」一例；全量 1736 例通过。
