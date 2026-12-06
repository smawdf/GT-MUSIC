/// 「添加到歌单」弹窗：把当前这首收进任一张自建歌单。
///
/// 版式照 MoreActionsSheet：IosSheetPlate + IosGroupedCard，不铺玻璃。第一行是
/// 「新建歌单」——用户不必先去音乐库建好一张再回来；创建成功立刻把当前曲目放进去。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../custom_playlist_store.dart';
import '../music_feed.dart';
import 'common.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'toast.dart';

/// 打开「添加到歌单」表。关表后是否写入由表自己负责，调用方只管传曲目。
Future<void> showAddToPlaylistSheet({
  required BuildContext context,
  required MusicSong song,
}) {
  final dark = iosIsDark(context);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    isScrollControlled: true,
    useRootNavigator: false,
    builder: (ctx) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: iosSheetHeight(ctx)),
        child: IosSheetPlate(
          dark: dark,
          child: AddToPlaylistSheet(song: song),
        ),
      ),
    ),
  );
}

class AddToPlaylistSheet extends StatefulWidget {
  const AddToPlaylistSheet({super.key, required this.song});

  final MusicSong song;

  @override
  State<AddToPlaylistSheet> createState() => _AddToPlaylistSheetState();
}

class _AddToPlaylistSheetState extends State<AddToPlaylistSheet> {
  bool _creating = false;
  bool _submitting = false;
  List<CustomPlaylist> _playlists = const <CustomPlaylist>[];

  @override
  void initState() {
    super.initState();
    CustomPlaylistStore.revision.addListener(_refresh);
    _load();
  }

  @override
  void dispose() {
    CustomPlaylistStore.revision.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) unawaited(_load());
  }

  Future<void> _load() async {
    final list = await CustomPlaylistStore.load();
    if (!mounted) return;
    setState(() => _playlists = list);
  }

  Future<void> _create(String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty || _creating || _submitting) {
      if (name.isEmpty) showToast('先给歌单起个名字');
      return;
    }
    setState(() => _creating = true);
    var popped = false;
    try {
      final pl = await CustomPlaylistStore.create(
        name,
        initialSongs: <MusicSong>[widget.song],
      );
      if (!mounted) return;
      popped = true;
      Navigator.of(context).pop();
      showToast('已添加到「${pl.name}」');
    } catch (_) {
      if (mounted) showToast('歌单没建成，稍后再试');
    } finally {
      if (!popped && mounted) setState(() => _creating = false);
    }
  }

  Future<void> _addTo(CustomPlaylist playlist) async {
    if (_submitting || _creating) return;
    setState(() => _submitting = true);
    var popped = false;
    try {
      final added = await CustomPlaylistStore.addSong(playlist.id, widget.song);
      if (!mounted) return;
      popped = true;
      Navigator.of(context).pop();
      showToast(
        added
            ? '已添加到「${playlist.name}」'
            : '已在「${playlist.name}」中',
      );
    } catch (_) {
      if (mounted) showToast('没写进去，稍后再试');
    } finally {
      if (!popped && mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final ink = MeiloSkin.text(dark);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        IosSheetGrip(dark: dark),
        SizedBox(
          height: 44,
          child: Center(
            child: Text(
              '添加到歌单',
              style: MeiloType.style(
                size: 17,
                weight: FontWeight.w600,
                color: ink,
              ),
            ),
          ),
        ),
        // 歌单列表可能很长（用户有几十张自建歌单）。 grip + 标题钉在顶上，
        // 剩下这一整块交给可滚动的 Flexible，避免 Column 在有限高度里溢出。
        Flexible(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: IosKit.rowInset,
                  ),
                  child: IosGroupedCard(
                    dark: dark,
                    children: <Widget>[
                      IosListRow(
                        key: const ValueKey<String>('add-new-playlist'),
                        leading: IosIconTile(icon: AppIcons.playlistAdd, color: ink),
                        title: '新建歌单',
                        subtitle: '把「${widget.song.name}」收进去',
                        onTap: () => _showCreateDialog(dark),
                      ),
                      if (_creating)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: SizedBox(
                            height: 20,
                            child: Center(
                              child: CupertinoActivityIndicator(
                                radius: 8,
                                color: MeiloSkin.accent(context, null),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (_playlists.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
                    child: IosGroupedCard(
                      dark: dark,
                      children: <Widget>[
                        for (final pl in _playlists) _playlistRow(pl, dark),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _playlistRow(CustomPlaylist playlist, bool dark) {
    // 同一首歌的判据跟 [CustomPlaylistStore] 一致：能用 playRid 比就用它
    // （歌单里存的是入单时的 playRid），两边都没有 playRid 才退回三元组。
    //
    // 只比 `s.rid == widget.song.rid` 会漏掉酷我那批「裸数字」曲目：歌单里存
    // 的是 `kw:12345`，而列表点进来的歌 rid 是 `12345`，已经被加过的歌会
    // 显示成没加过、还能再加一遍。
    final song = widget.song;
    bool contains(MusicSong s) => s.playRid.isNotEmpty &&
            song.playRid.isNotEmpty
        ? s.playRid == song.playRid
        : s.name == song.name &&
              s.artist == song.artist &&
              s.source == song.source;
    final already = playlist.songs.any(contains);
    return IosListRow(
      key: ValueKey<String>('add-to-${playlist.id}'),
      leading: SizedBox(
        width: 44,
        height: 44,
        child: CoverArt(
          url: playlist.cover,
          size: 44,
          radius: MeiloSkin.radiusRowCover,
        ),
      ),
      title: playlist.name.isEmpty ? '未命名歌单' : playlist.name,
      subtitle: '${playlist.trackCount} 首',
      trailing: already
          ? Icon(
              AppIcons.check,
              size: 20,
              color: MeiloSkin.accent(context, null),
            )
          : null,
      onTap: () => _addTo(playlist),
    );
  }

  /// 输入名称的 iOS 风格对话框。取消/返回键都不写盘。
  Future<void> _showCreateDialog(bool dark) async {
    if (_creating || _submitting) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _CreatePlaylistNameDialog(dark: dark),
    );
    if (name != null && name.isNotEmpty && mounted) {
      await _create(name);
    }
  }
}

/// 独立持有 [TextEditingController] 生命周期的新建歌单对话框：
/// 外层弹窗在创建成功后会立刻 `pop()` 并 dispose，若共用外层 controller，
/// 对话框退场动画期间会触发 `used after being disposed`。
class _CreatePlaylistNameDialog extends StatefulWidget {
  const _CreatePlaylistNameDialog({required this.dark});

  final bool dark;

  @override
  State<_CreatePlaylistNameDialog> createState() =>
      _CreatePlaylistNameDialogState();
}

class _CreatePlaylistNameDialogState extends State<_CreatePlaylistNameDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    return AlertDialog(
      backgroundColor: MeiloSkin.card(dark),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
      ),
      title: Text(
        '新建歌单',
        style: MeiloType.title3(iosTracking(context))
            .copyWith(color: MeiloSkin.text(dark)),
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLines: 1,
        textInputAction: TextInputAction.done,
        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
        cursorColor: MeiloSkin.text(dark),
        style: MeiloType.body(iosTracking(context))
            .copyWith(color: MeiloSkin.text(dark)),
        decoration: InputDecoration(
          hintText: '歌单名称',
          hintStyle: MeiloType.body(iosTracking(context))
              .copyWith(color: MeiloSkin.faint(dark)),
          border: UnderlineInputBorder(
            borderSide: BorderSide(color: MeiloSkin.hairline(dark)),
          ),
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: MeiloSkin.accent(context, null)),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: MeiloSkin.sub(dark))),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(
            '创建',
            style: TextStyle(color: MeiloSkin.accent(context, null)),
          ),
        ),
      ],
    );
  }
}
