import io, sys

p = 'lib/ui/sheet.dart'
s = io.open(p, encoding='utf-8').read()

start_marker = """  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,"""
end_marker = "class _SourceSheetContent extends StatelessWidget {"

i = s.index(start_marker)
j = s.index(end_marker)
# 保留 State 类的收尾大括号
new_build = '''  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final isDark = widget.dark;
        final textColor = SheetPlate.textColor(isDark);
        final mutedTextColor = SheetPlate.mutedTextColor(isDark);

        final audio = widget.state.book(widget.state.bookId);
        final meta = widget.state.metaOf(widget.state.bookId);
        final total = audio?.total ?? 320;
        final rawEpisodes = audio?.episodes ?? const [];
        final episodes = _isAsc ? rawEpisodes : rawEpisodes.reversed.toList();
        final player = widget.player;
        final faved = widget.state.isFaved(widget.state.bookId);

        return Column(
          children: [
            _header(audio, meta, total, textColor, mutedTextColor, isDark, faved),
            _titleRow(total, textColor, mutedTextColor, isDark),
            if (player != null)
              _modeSegment(player, textColor, mutedTextColor, isDark),
            const SizedBox(height: 4),
            Expanded(
              child: ListView.builder(
                controller: _scrollController,
                itemExtent: rowHeight,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: listVerticalPadding,
                ),
                itemCount: episodes.length,
                itemBuilder: (context, index) => _episodeCard(
                  context,
                  episodes[index],
                  textColor,
                  mutedTextColor,
                  isDark,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 顶部书级身份：封面 + 书名 + 「播讲人 · 共 N 回」+ 收藏 / 关闭。
  Widget _header(
    BookAudio? audio,
    BookMeta meta,
    int total,
    Color textColor,
    Color mutedTextColor,
    bool isDark,
    bool faved,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 14, 14),
      child: Row(
        children: [
          CoverArt(url: audio?.cover ?? '', size: 54, radius: 14),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  meta.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${audio?.artist ?? meta.artist} · 共 $total 回',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: mutedTextColor),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _roundAction(
            icon: faved ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: faved ? _accent : mutedTextColor,
            background: textColor,
            isDark: isDark,
            semanticLabel: faved ? '取消收藏' : '收藏',
            onTap: () {
              HapticFeedback.selectionClick();
              widget.state.toggleFavOf(widget.state.bookId);
            },
          ),
          const SizedBox(width: 6),
          _roundAction(
            icon: Icons.close_rounded,
            color: mutedTextColor,
            background: textColor,
            isDark: isDark,
            semanticLabel: '关闭选集',
            onTap: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _roundAction({
    required IconData icon,
    required Color color,
    required Color background,
    required bool isDark,
    required String semanticLabel,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 38,
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: background.withValues(alpha: isDark ? 0.09 : 0.05),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }

  /// 「选集 · 400」标题行，右侧是继续播放与正倒序切换。
  Widget _titleRow(
    int total,
    Color textColor,
    Color mutedTextColor,
    bool isDark,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 12, 10),
      child: Row(
        children: [
          Text(
            '选集 · $total',
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              color: textColor,
            ),
          ),
          const Spacer(),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.lightImpact();
              if (widget.onResume != null) {
                widget.onResume!();
              } else {
                widget.onPick(widget.state.epIndex);
              }
              Navigator.of(context).maybePop();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: textColor.withValues(alpha: isDark ? 0.10 : 0.055),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.play_arrow_rounded, size: 15, color: textColor),
                  const SizedBox(width: 2),
                  Text(
                    '继续播放',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: textColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          Semantics(
            button: true,
            label: _isAsc ? '切换为倒序' : '切换为正序',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                final newAsc = !_isAsc;
                setState(() => _isAsc = newAsc);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _scrollToCurrent(isAsc: newAsc);
                });
                showToast(newAsc ? '已切换为正序排列' : '已切换为倒序排列');
              },
              child: Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: textColor.withValues(alpha: isDark ? 0.09 : 0.05),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.swap_vert_rounded,
                  size: 17,
                  color: mutedTextColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 播放模式三选一：点评书是连续长内容，模式比「分享/清空」更值得摆在明面上。
  Widget _modeSegment(
    PlayerService player,
    Color textColor,
    Color mutedTextColor,
    bool isDark,
  ) {
    const modes = <(String, String, IconData)>[
      ('all', '顺序', Icons.repeat_rounded),
      ('shuffle', '随机', Icons.shuffle_rounded),
      ('one', '单曲', Icons.repeat_one_rounded),
    ];
    return Container(
      height: 42,
      margin: const EdgeInsets.fromLTRB(18, 0, 18, 10),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: textColor.withValues(alpha: isDark ? 0.08 : 0.045),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: [
          for (final mode in modes)
            Expanded(
              child: Semantics(
                button: true,
                selected: player.mode == mode.$1,
                label: '播放模式${mode.$2}',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => player.setMode(mode.$1));
                    showToast('播放模式：${player.modeLabel}');
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    decoration: BoxDecoration(
                      color: player.mode == mode.$1
                          ? textColor.withValues(alpha: isDark ? 0.16 : 0.09)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          mode.$3,
                          size: 14,
                          color: player.mode == mode.$1
                              ? textColor
                              : mutedTextColor,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          mode.$2,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: player.mode == mode.$1
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: player.mode == mode.$1
                                ? textColor
                                : mutedTextColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 单回行：整行是一块浅色圆角条，左侧回次方块，正在播放时方块转实白并显示播放/暂停。
  Widget _episodeCard(
    BuildContext context,
    Episode ep,
    Color textColor,
    Color mutedTextColor,
    bool isDark,
  ) {
    final isCurrent = widget.state.epIndex == ep.index;
    final numStr = ep.index < 10 ? '0${ep.index}' : '${ep.index}';
    final durStr = fmtDur(
      Duration(seconds: ep.duration > 0 ? ep.duration : 1611),
    );
    final onChipColor = isDark ? const Color(0xFF14161D) : Colors.white;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            HapticFeedback.lightImpact();
            widget.onPick(ep.index);
            Navigator.of(context).maybePop();
          },
          child: Container(
            height: _cardHeight,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: isCurrent
                  ? _accent.withValues(alpha: isDark ? 0.15 : 0.09)
                  : textColor.withValues(alpha: isDark ? 0.055 : 0.032),
              borderRadius: BorderRadius.circular(14),
              border: isCurrent
                  ? Border.all(
                      color: _accent.withValues(alpha: 0.32),
                      width: 1,
                    )
                  : null,
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isCurrent
                        ? textColor.withValues(alpha: 0.92)
                        : textColor.withValues(alpha: isDark ? 0.09 : 0.05),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: isCurrent
                      ? Icon(
                          widget.state.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 21,
                          color: onChipColor,
                        )
                      : Text(
                          numStr,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: mutedTextColor,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ep.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: isCurrent
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: isCurrent ? _accent : textColor,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '第 ${ep.index} 回 · $durStr',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: mutedTextColor,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                if (isCurrent) ...[
                  const SizedBox(width: 8),
                  EqualizerBars(
                    width: 16,
                    height: 14,
                    active: widget.state.playing,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

'''

s = s[:i] + new_build + s[j:]
io.open(p, 'w', encoding='utf-8', newline='\n').write(s)
print('build replaced')
