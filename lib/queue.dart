import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// 队列重复模式。和听书页原来的三档（顺序连播 / 单回循环 / 随机）是同一件事，
/// 只是换成了「队列」的说法：单曲循环是 `one`，列表循环是 `all`，播完就停是 `off`。
enum RepeatMode { off, all, one }

String repeatModeLabel(RepeatMode m) => switch (m) {
  RepeatMode.off => '播完即停',
  RepeatMode.all => '列表循环',
  RepeatMode.one => '单曲循环',
};

/// 队列里的一项。刻意只存「哪本书的第几回」而不是快照整条音轨：
/// 书本信息都在 [AppState.db] 里，快照会在换源/改标题后变味。
@immutable
class QueueItem {
  const QueueItem(this.bookId, this.epIndex);

  final String bookId;
  final int epIndex;

  @override
  bool operator ==(Object other) =>
      other is QueueItem && other.bookId == bookId && other.epIndex == epIndex;

  @override
  int get hashCode => Object.hash(bookId, epIndex);

  @override
  String toString() => 'QueueItem($bookId, $epIndex)';
}

/// 播放队列：音乐模式的「待播清单」后端。
///
/// 为什么要有它：听书时代的「下一首」= 「这本书的下一回」，一个整数就够；唱歌
/// 时代用户点的是「专辑/歌单里的一首」，下一首取决于他点了哪一堆。没有队列，
/// 随机播放和拖拽重排就无处落脚（原来只是在全集里随机挑一回）。
///
/// 三条设计约束（都是为了不碰老路径）：
/// 1. **空队列 == 老行为**。听书模式从不往里塞东西，[next]/[prev] 返回 null，
///    `PlayerService` 照旧走「这本书的下一回」，629 条既有断言不受影响。
/// 2. **纯数据**。不认识 AppState、不认识播放器，只做索引算术，于是能单测。
/// 3. **单曲也是一个队列**（长度 1）。这样「当前在第几项」永远有答案，
///    UI 不必为单曲写分支。
class PlayQueue extends ChangeNotifier {
  PlayQueue();

  final List<QueueItem> _items = <QueueItem>[];
  int _index = 0;

  bool _shuffle = false;
  RepeatMode _repeat = RepeatMode.all;

  /// 无限播放（AutoPlay）：播到队列末尾后自动续播相似曲目。
  /// 默认 false，不破坏既有行为与单测。
  bool _autoPlay = false;

  /// 随机播放的播放顺序（元素是 [_items] 的下标）。只在 shuffle 开启时有效，
  /// 且 [_orderPos] 永远指向当前项在 [_order] 里的位置。
  List<int> _order = <int>[];
  int _orderPos = 0;

  /// 播放顺序用的随机源。测试里注入固定种子就能复现。
  math.Random _random = math.Random();

  /// 只给测试用：换一个确定性的随机源。
  @visibleForTesting
  void seedRandom(math.Random r) => _random = r;

  List<QueueItem> get items => List<QueueItem>.unmodifiable(_items);

  /// 供同步保存队列的调用方只遍历当前窗口，避免逐首复制整个列表。
  Iterable<QueueItem> itemsInRange(int start, int end) => _items.getRange(start, end);

  // 列表内容改变时作废旧歌单的后台续页。仅移动播放指针时仍可继续补歌。
  int _contentRevision = 0;
  int get contentRevision => _contentRevision;
  int get length => _items.length;
  int get index => _index;
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;

  /// 用户手动删空后剩下的那本书（「清空待播」/ 左滑移除到只剩一条）。
  ///
  /// 给 AppState 看的：多回目书被删到只剩当前这一回之后，「下一首」会把
  /// 队列折回单条 —— 那是用户自己的选择，不该被 [AppState] 的整本回目兜底
  /// 又铺回来。记「哪本书」而不是一个布尔：用户换到别的书时兜底照旧生效，
  /// 而任何程序性整表写入（[setList]）都会把这条记忆清掉。
  String? _trimmedBookId;
  String? get trimmedBookId => _trimmedBookId;

  /// 冷启动恢复用：只补回「用户曾删到只剩这一本」的记忆，不发通知。
  void restoreTrimmedBookId(String? id) {
    if (id == null || id.isEmpty) return;
    _trimmedBookId = id;
  }

  /// 队列里不止一项：只有这时「下一首」才该由队列说了算。
  bool get hasMultiple => _items.length > 1;

  QueueItem? get current =>
      _index >= 0 && _index < _items.length ? _items[_index] : null;

  // Track equality describes content. The queue owns a distinct instance per
  // occurrence, even if callers insert the same const item more than once.
  QueueItem _newEntry(QueueItem item) => QueueItem(item.bookId, item.epIndex);

  int _entryIndex(QueueItem item) {
    final exact = _items.indexWhere((entry) => identical(entry, item));
    return exact >= 0 ? exact : _items.indexOf(item);
  }

  /// 播放顺序视图（随机播放时是打乱后的顺序），给「待播清单」直接渲染。
  List<QueueItem> get playOrder {
    if (!_shuffle) return items;
    return <QueueItem>[
      for (final i in _order)
        if (i >= 0 && i < _items.length) _items[i],
    ];
  }

  bool get shuffle => _shuffle;
  RepeatMode get repeat => _repeat;
  bool get autoPlay => _autoPlay;

  /// 当前曲目在 [playOrder] 中的位置（随机模式下即播放顺序下标）。
  /// 给 UI 渲染「接下来播放」用，避免直接拿 [_index] 在乱序里切片。
  int get orderPosition => _shuffle ? _orderPos : _index;

  /// 把一整个列表塞进队列（点专辑/歌单/搜索结果时用）。
  ///
  /// [startAt] 是列表里的位置；越界就夹回合法区间，不抛异常 —— 搜索结果的
  /// 长度随时会变，UI 不该为此崩一次。
  void setList(
    List<QueueItem> items, {
    int startAt = 0,
    bool? shuffle,
    RepeatMode? repeat,
  }) {
    final entries = items.map(_newEntry).toList();
    _items
      ..clear()
      ..addAll(entries);
    // 程序给了一整张新表：用户上一次「删到只剩一条」的记忆作废。
    _trimmedBookId = null;
    if (shuffle != null) _shuffle = shuffle;
    if (repeat != null) _repeat = repeat;
    _index = _items.isEmpty ? 0 : startAt.clamp(0, _items.length - 1);
    _rebuildOrder();
    _contentRevision++;
    notifyListeners();
  }

  /// 只放一首（听书模式、或者「单曲播放」）。
  void setSingle(String bookId, int epIndex) {
    _items
      ..clear()
      ..add(QueueItem(bookId, epIndex));
    _index = 0;
    _rebuildOrder();
    _contentRevision++;
    notifyListeners();
  }

  /// 把一首插到「正在播的下一首」：Apple 的「下一首播放」。
  ///
  /// 队列为空时退化成单曲（否则会留下一个「有下一首但没当前」的怪状态）。
  /// 随机模式下不打乱整段播放顺序，只把新项塞到当前项后面。
  void insertNext(QueueItem item) {
    if (_items.isEmpty) {
      setSingle(item.bookId, item.epIndex);
      return;
    }
    final at = (_index + 1).clamp(0, _items.length);
    _items.insert(at, _newEntry(item));
    if (_shuffle) {
      // 下标整体后移，播放顺序里的旧下标也得跟着挪，新的排在当前项之后。
      for (var i = 0; i < _order.length; i++) {
        if (_order[i] >= at) {
          _order[i] += 1;
        }
      }
      _order.insert((_orderPos + 1).clamp(0, _order.length), at);
    }
    _contentRevision++;
    notifyListeners();
  }

  /// 把一首接到队尾：「加入播放队列」。
  void append(QueueItem item) {
    if (_items.isEmpty) {
      setSingle(item.bookId, item.epIndex);
      return;
    }
    _items.add(_newEntry(item));
    if (_shuffle) _order.add(_items.length - 1);
    _contentRevision++;
    notifyListeners();
  }

  /// 把一批新曲目追加到队列尾部（无限播放自动续播用）。
  ///
  /// 随机模式下只把新增下标追加到 [_order] 末尾，不打乱已播和当前项的顺序；
  /// 同时清掉「用户手动删到只剩一条」的记忆（程序性整表写入的既有口径）。
  void appendItems(List<QueueItem> more) {
    if (more.isEmpty) return;
    if (_items.isEmpty) {
      setList(more);
      return;
    }
    final start = _items.length;
    for (final item in more) {
      _items.add(_newEntry(item));
    }
    if (_shuffle) {
      for (var i = start; i < _items.length; i++) {
        _order.add(i);
      }
    }
    _trimmedBookId = null;
    _contentRevision++;
    notifyListeners();
  }

  /// 外部（用户从书架/搜索点开一首）把当前曲目改了之后对齐索引。
  ///
  /// 命中已有序列表只挪指针（顺序播放整张专辑全靠这条）；没命中就当用户换了
  /// 目标，队列退化成单曲 —— 否则「点了新歌却还在放上一条队列」是很怪的错。
  void syncExternal(String bookId, int epIndex) {
    final item = QueueItem(bookId, epIndex);
    if (current == item) return;
    final at = _items.indexOf(item);
    if (at >= 0) {
      _index = at;
      _realignOrderPos();
      return;
    }
    if (_items.isEmpty && _index == 0) {
      // 冷启动还没有任何队列：补一条回去，「当前在第几项」始终有话可说。
      _items.add(item);
      _contentRevision++;
      _rebuildOrder();
      return;
    }
    setSingle(bookId, epIndex);
  }

  /// 播放器已经把音源切到 [item]：只挪指针，不再通过 [syncExternal] 绕一圈
  /// （那条路在找不到时会重置队列，而这里正是队列自己选的下一首）。
  void commitTo(QueueItem item) {
    final at = _entryIndex(item);
    if (at < 0) {
      setSingle(item.bookId, item.epIndex);
      return;
    }
    if (at == _index) return;
    _index = at;
    _realignOrderPos();
    notifyListeners();
  }

  /// 下一首要放什么。返回 null 表示「队列没意见」（长度 ≤ 1），
  /// 交给播放器走老逻辑（这本书的下一回）。
  ///
  /// [auto] 为 true 表示是自然播完推进的：单曲循环在这种场景下要重播同一首，
  /// 而用户手动按「下一首」时仍应真的换歌 —— AM 也是这个行为。
  QueueItem? peekNext({bool auto = false}) {
    if (_items.isEmpty) return null;
    if (_repeat == RepeatMode.one && auto) return current;
    if (!hasMultiple) return null;

    if (_shuffle) {
      if (_orderPos + 1 < _order.length) {
        return _items[_order[_orderPos + 1]];
      }
      if (_repeat == RepeatMode.all) {
        return _items[_order.isEmpty ? _index : _order.first];
      }
      return null;
    }
    if (_index + 1 < _items.length) return _items[_index + 1];
    if (_repeat == RepeatMode.all) return _items.first;
    return null;
  }

  QueueItem? peekPrev() {
    if (_items.isEmpty || !hasMultiple) return null;
    if (_shuffle) {
      if (_orderPos > 0) return _items[_order[_orderPos - 1]];
      return _repeat == RepeatMode.all
          ? _items[_order.isEmpty ? _index : _order.last]
          : null;
    }
    if (_index > 0) return _items[_index - 1];
    if (_repeat == RepeatMode.all) return _items.last;
    return null;
  }

  /// 手动「上一首」在播到 3 秒以后应当重播当前曲目 —— 这是 AM 的既有行为，
  /// 也是所有人的肌肉记忆。返回 true 表示「别换歌，从头再来」。
  bool shouldRestartOnPrev(Duration position) =>
      position > const Duration(seconds: 3);

  void jumpTo(int at) {
    if (_items.isEmpty) return;
    _index = at.clamp(0, _items.length - 1);
    if (_shuffle) _rebuildOrder();
    notifyListeners();
  }

  /// 拖拽重排。正在播的那首被拖动后，指针对准它，别让它「跟着位置走」变成换歌。
  ///
  /// 随机模式下保留既有 [_order]/[_orderPos]：只把 [_order] 里记录的 raw 下标
  /// 按 (from -> target) 做映射，播放顺序本身不重新洗牌，已播进度也不丢。
  void move(int from, int to) {
    if (_items.isEmpty) return;
    if (from < 0 || from >= _items.length) return;
    final target = to.clamp(0, _items.length - 1);
    if (from == target) return;
    final current = this.current;
    final item = _items.removeAt(from);
    _items.insert(target, item);

    if (_shuffle) {
      // 元素从 from 移到 target：raw 下标的映射规则与 List.insert/removeAt 一致。
      int remap(int i) {
        if (i == from) return target;
        if (from < target) {
          if (i > from && i <= target) return i - 1;
        } else {
          if (i >= target && i < from) return i + 1;
        }
        return i;
      }
      for (var i = 0; i < _order.length; i++) {
        _order[i] = remap(_order[i]);
      }
    }

    _index = current == null ? 0 : _entryIndex(current);
    if (!_shuffle) _rebuildOrder();
    _contentRevision++;
    notifyListeners();
  }

  /// 左滑删除。删掉正在播的那首时指针留在原位（指向原位的下一首），
  /// 交给 UI 决定要不要立刻切歌 —— 队列本身不替播放器做决定。
  ///
  /// 随机模式下保留既有 [_order]/[_orderPos]：从顺序里摘掉被删的 raw 下标，
  /// 其余下标整体前移，当前位置按被删项是否在它之前调整。
  void removeAt(int at) {
    if (at < 0 || at >= _items.length) return;
    final current = this.current;
    _items.removeAt(at);
    if (current != null) {
      final i = _items.indexWhere((entry) => identical(entry, current));
      _index = i >= 0 ? i : _index.clamp(0, math.max(0, _items.length - 1));
    } else {
      _index = 0;
    }
    if (_items.length <= 1) {
      _trimmedBookId = _items.isEmpty ? null : _items.first.bookId;
    }
    if (_shuffle) {
      final removedPos = _order.indexOf(at);
      if (removedPos >= 0) {
        _order.removeAt(removedPos);
      }
      for (var i = 0; i < _order.length; i++) {
        if (_order[i] > at) _order[i] -= 1;
      }
      // 被删项在播放顺序中的位置在当前 _orderPos 之前时，_orderPos 要跟着退一格，
      // 绝不能拿 raw 下标 at 与 _index 比较（乱序里两者毫无大小关系）。
      if (removedPos >= 0 && removedPos < _orderPos) {
        _orderPos = (_orderPos - 1).clamp(0, math.max(0, _order.length - 1));
      } else {
        _orderPos = _orderPos.clamp(0, math.max(0, _order.length - 1));
      }
      if (_order.isNotEmpty) {
        _index = _order[_orderPos];
      } else {
        _index = 0;
      }
    } else {
      _rebuildOrder();
    }
    _contentRevision++;
    notifyListeners();
  }

  /// 「全部清空」只清待播的，不打断正在放的这一首（AM 的「清除」也是这个口径）。
  void clearUpcoming() {
    final cur = current;
    if (cur == null) return;
    _trimmedBookId = cur.bookId;
    _items
      ..clear()
      ..add(cur);
    _index = 0;
    _rebuildOrder();
    _contentRevision++;
    notifyListeners();
  }

  void toggleShuffle() {
    _shuffle = !_shuffle;
    _rebuildOrder();
    notifyListeners();
  }

  void setShuffle(bool v) {
    if (_shuffle == v) return;
    _shuffle = v;
    _rebuildOrder();
    notifyListeners();
  }

  void cycleRepeat() {
    _repeat = switch (_repeat) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    notifyListeners();
  }

  void setRepeat(RepeatMode m) {
    if (_repeat == m) return;
    _repeat = m;
    notifyListeners();
  }

  void toggleAutoPlay() => setAutoPlay(!_autoPlay);

  void setAutoPlay(bool value) {
    if (_autoPlay == value) return;
    _autoPlay = value;
    notifyListeners();
  }

  /// 听书页那套字符串模式（`all`/`one`/`shuffle`）与队列双向对齐：
  /// 老界面切了模式，新界面要立刻看到同一个状态，反之亦然。
  void applyLegacyMode(String mode) {
    final repeat = mode == 'one'
        ? RepeatMode.one
        : mode == 'off'
        ? RepeatMode.off
        : RepeatMode.all;
    final shuffle = mode == 'shuffle';
    setPlaybackMode(repeat: repeat, shuffle: shuffle);
  }

  void setPlaybackMode({required RepeatMode repeat, required bool shuffle}) {
    if (_repeat == repeat && _shuffle == shuffle) return;
    _repeat = repeat;
    _shuffle = shuffle;
    _rebuildOrder();
    notifyListeners();
  }

  /// 队列当前状态折算成老界面的字符串模式。
  String get legacyMode => _repeat == RepeatMode.one
      ? 'one'
      : _shuffle
      ? 'shuffle'
      : (_repeat == RepeatMode.off ? 'off' : 'all');

  void _realignOrderPos() {
    if (!_shuffle) return;
    final at = _order.indexOf(_index);
    _orderPos = at >= 0 ? at : 0;
  }

  /// 重建播放顺序：当前项排第一，其余打乱。这样「随机」一开就是从当前这首
  /// 往下随机，而不是从列表头重新开始（AM 的行为）。
  void _rebuildOrder() {
    if (!_shuffle) {
      _order = <int>[];
      _orderPos = 0;
      return;
    }
    final rest = <int>[
      for (var i = 0; i < _items.length; i++)
        if (i != _index) i,
    ]..shuffle(_random);
    _order = <int>[_index, ...rest];
    _orderPos = 0;
  }
}
