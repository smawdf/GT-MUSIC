/// 歌单内查找 + 排序条。
///
/// 深色主色面上的一枚半透明胶囊：左边搜索框（歌名 / 歌手，支持拼音），右边
/// 排序按钮在「默认顺序 / 按标题 / 按歌手 / 按时长」四档之间轮转。纯函数
/// [visibleSongs] 负责过滤与稳定排序，Widget 只管画，方便单测。
library;

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:lpinyin/lpinyin.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../music_feed.dart';
import '../pinyin_search.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'pressable.dart';

/// 歌单内排序档位，点一次按钮进下一档。
enum PlaylistSortMode {
  defaultOrder('默认顺序'),
  title('按标题'),
  artist('按歌手'),
  duration('按时长');

  const PlaylistSortMode(this.label);

  final String label;

  PlaylistSortMode get next =>
      values[(index + 1) % values.length];
}

/// 拼音排序键：把中文压成小写全拼，非中文保持原文。
///
/// 用全拼而非首字母，是因为首字母撞车太厉害（「zs」能匹配一堆歌）；全拼的
/// 字典序更接近用户在中文通讯录里看到的顺序。空串排到最后。
/// ASCII 判定固定不变，提到顶层只编译一次（_sortKey 对每首歌都会跑）。
final RegExp _kAsciiSortRe = RegExp(r'^[A-Za-z0-9\s\-_]+$');

String _sortKey(String text) {
  final s = text.trim();
  if (s.isEmpty) return '\u{FFFF}';
  final ascii = _kAsciiSortRe.hasMatch(s);
  String key;
  if (ascii) {
    key = s.toLowerCase();
  } else {
    try {
      key = PinyinHelper.getPinyin(s, separator: '').toLowerCase();
    } catch (_) {
      key = s.toLowerCase();
    }
  }
  return key.isEmpty ? '\u{FFFF}' : key;
}

/// 按当前筛选条件算出要画的曲目。
///
/// 搜索走 [matchesQuery]（原文 / 全拼 / 首字母三路），歌名和歌手任一命中即可；
/// 排序保持原顺序作为同键时的第二关键字（List.sort 不稳定，手动补下标）。
List<MusicSong> visibleSongs(
  List<MusicSong> songs,
  String query,
  PlaylistSortMode mode,
) {
  final q = query.trim();
  final indexed = <(int, MusicSong)>[
    for (var i = 0; i < songs.length; i++)
      if (q.isEmpty ||
          matchesQuery(songs[i].name, q) ||
          matchesQuery(songs[i].artist, q))
        (i, songs[i]),
  ];
  switch (mode) {
    case PlaylistSortMode.defaultOrder:
      return [for (final e in indexed) e.$2];
    case PlaylistSortMode.title:
    case PlaylistSortMode.artist:
      // Schwartzian transform：按键转换从 O(N log N) 次降到每首歌一次。
      // 元组第三位是原下标，排序键相同时刻意按原顺序打破平局，行为与旧版一致。
      final keyed = <(int index, MusicSong song, String key)>[
        for (final e in indexed)
          (
            e.$1,
            e.$2,
            _sortKey(mode == PlaylistSortMode.title ? e.$2.name : e.$2.artist),
          ),
      ];
      keyed.sort((a, b) {
        final cmp = a.$3.compareTo(b.$3);
        return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
      });
      return [for (final e in keyed) e.$2];
    case PlaylistSortMode.duration:
      indexed.sort((a, b) {
        final cmp = a.$2.seconds.compareTo(b.$2.seconds);
        return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
      });
  }
  return [for (final e in indexed) e.$2];
}

/// 紧凑的查找 + 排序胶囊条。
class PlaylistFilterBar extends StatefulWidget {
  const PlaylistFilterBar({
    super.key,
    required this.searchKey,
    required this.sortKey,
    required this.query,
    required this.mode,
    required this.onQueryChanged,
    required this.onModeChanged,
  });

  final Key searchKey;
  final Key sortKey;
  final String query;
  final PlaylistSortMode mode;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<PlaylistSortMode> onModeChanged;

  @override
  State<PlaylistFilterBar> createState() => _PlaylistFilterBarState();
}

class _PlaylistFilterBarState extends State<PlaylistFilterBar> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.query);
  final FocusNode _focus = FocusNode();

  @override
  void didUpdateWidget(covariant PlaylistFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部清空筛选时把输入框也清掉；正常输入时外部值等于框里的值，不重写。
    if (widget.query != _controller.text) {
      _controller.text = widget.query;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
      // 页面可能直接坐在 MaterialApp.home 而没有 Scaffold（单测/嵌入式页），
      // TextField 必须有 Material 祖先，这里补一层透明的，颜色交给外层胶囊。
      child: Material(
        type: MaterialType.transparency,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(21),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: Container(
              height: 42,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.24),
                borderRadius: BorderRadius.circular(21),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.16),
                  width: 0.5,
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _focus.requestFocus();
                      },
                child: SizedBox(
                  height: double.infinity,
                  child: Row(
                    children: [
                      const SizedBox(width: 12),
                      Icon(
                        AppIcons.search,
                        size: 18,
                        color: Colors.white.withValues(alpha: 0.62),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        // 用 EditableText 而不是 TextField：歌单页常被裸 pump 在没有
                        // Scaffold 的宿主里，而「重命名歌单」测试按 byType(TextField)
                        // 找对话框那唯一一个输入框；这里再多一个 TextField 会撞车。
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            if (_controller.text.isEmpty)
                              Text(
                                '在歌单中查找',
                                style: MeiloType.footnote(tracking).copyWith(
                                  color: Colors.white.withValues(alpha: 0.42),
                                ),
                              ),
                            EditableText(
                              key: widget.searchKey,
                              controller: _controller,
                              focusNode: _focus,
                              style: MeiloType.footnote(tracking)
                                  .copyWith(color: Colors.white),
                              cursorColor: Colors.white,
                              backgroundCursorColor: Colors.transparent,
                              onChanged: widget.onQueryChanged,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Semantics(
              button: true,
              label: '排序：${widget.mode.label}',
              child: Pressable(
                key: widget.sortKey,
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.onModeChanged(widget.mode.next);
                },
                builder: (context, pressed) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        AppIcons.swapVert,
                        size: 18,
                        color: Colors.white.withValues(alpha: pressed ? 1 : 0.72),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        widget.mode.label,
                        style: MeiloType.caption1(tracking).copyWith(
                          color: Colors.white.withValues(alpha: pressed ? 1 : 0.72),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  ),
      ),
    );
  }

}
