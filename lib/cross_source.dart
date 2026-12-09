import 'dart:async';

import 'music_feed.dart';
import 'music_platform.dart';
import 'music_quality.dart';
import 'music_search.dart';
import 'source.dart';
import 'track_group.dart';

/// 曲目级换源：档位在外层，平台在内层。
///
/// 顺序出自用户的原话（2026-11 的讨论）：**先换平台再降级** —— 同一档音质
/// 在所有平台上都问过一遍，全都拿不到才降一档，重走全平台，直到没档可降。
/// 它和单平台播放时的顺序是两件事：
///
/// | 场景 | 谁决定退档 | 顺序 |
/// | --- | --- | --- |
/// | 原平台内部 | 链路自己（[SourceSpec.fetchQuality]） | 链路 A flac → 链路 A 320k → 链路 B flac |
/// | 跨平台兜底 | 这里（[SourceSpec.fetchExact]） | 平台 B flac → 平台 C flac → 平台 B 320k |
///
/// 所以每条候选都必须走 exactQuality：链路若还沿 ladder 往下退，「先换平台」
/// 就会退化成「先在 B 上降到 128k」，跟用户说的相反。
///
/// 代价是请求数：3 个平台 × 4 档 = 12 次，而每一次都可能再叠一层平台内的
/// 链路轮转。所以预算闸是必需项（[maxRequests] / [budget]），不是保险丝。
final class CrossSourceRequest {
  const CrossSourceRequest({
    required this.title,
    required this.artist,
    required this.homeRid,
    required this.wanted,
    this.seconds = 0,
  });

  /// 歌名（音乐的 [BookAudio.title] 那一层）。
  final String title;

  /// 歌手。
  final String artist;

  /// 当前正在播的那条 rid（wy: / qq: / kg:）。原平台不会重试它。
  final String homeRid;

  /// 用户选的档位上限。
  final MusicQuality wanted;

  /// 这首的长度（秒）。0 = 不知道，此时只按歌名 + 歌手认人。
  final int seconds;

  MusicPlatform? get homePlatform => MusicPlatform.fromRid(homeRid);

  /// 搜索关键词：歌名 + 第一位歌手。
  ///
  /// 歌手字段常是「周杰伦 / 杨瑞代」这种合唱串，整串丢给搜索会把结果打到零
  /// （平台按整串匹配歌手），所以只取第一位 —— 同一首照样搜得到。
  String get keyword {
    final first = artist
        .split(RegExp(r'\s*[/、,&]\s*'))
        .map((s) => s.trim())
        .firstWhere((s) => s.isNotEmpty, orElse: () => '');
    final name = title.trim();
    if (first.isEmpty || first == name) return name;
    return '$name $first';
  }
}

/// 一个平台上找回来的同一首歌。
final class CrossCandidate {
  const CrossCandidate({
    required this.platform,
    required this.rid,
    required this.title,
    required this.artist,
    this.seconds = 0,
    this.sameArtist = true,
  });

  final MusicPlatform platform;
  final String rid;
  final String title;
  final String artist;
  final int seconds;

  /// true = 第一轮（同名同艺术家），false = 第二轮（同名其他艺术家）。
  final bool sameArtist;

  @override
  String toString() =>
      'CrossCandidate(${platform.id}/$rid "$title" / "$artist" '
      'sameArtist=$sameArtist)';
}

/// 跨平台搜歌。默认实现是 [MusicSongSearch]；测试注入假实现。
typedef CrossSearch = Future<List<MusicSong>> Function(
  MusicPlatform platform,
  String keyword,
);

/// 换成功了：拿到谁的直链、走的哪一档。
final class CrossSourceHit {
  const CrossSourceHit({
    required this.resolved,
    required this.platform,
    required this.rid,
    required this.tier,
  });

  final Resolved resolved;

  /// 真正给货的平台（不是原来那首）。
  final MusicPlatform platform;

  /// 那一首在该平台上的 rid。
  final String rid;

  /// 实际请求的档位。[Resolved.quality] 才是平台如实回报的那一档。
  final MusicQuality tier;
}

final class CrossSourceResolver {
  CrossSourceResolver({
    required this.router,
    this.search,
    this.maxRequests = 24,
    this.budget = const Duration(seconds: 20),
    this.searchLimit = 5,
    this.toleranceSeconds = 20,
    this.searchTimeout = const Duration(seconds: 6),
    this.earlyReadyGrace = const Duration(milliseconds: 550),
    this.hedgeDelay,
    this.maxRaceConcurrency = 3,
  });

  final SourceRouter router;

  /// 跨平台搜歌。null = 用真的 [MusicSongSearch]（见 [_searcher]）。
  ///
  /// 可变只为一件事：播放器的集成测试要在服务建好之后把它换成假搜索
  /// （见 test/player_service_test.dart 的跨平台那条）。运行期没人改它。
  CrossSearch? search;

  /// 一共允许多少次取链。
  ///
  /// 旧值是 8：5 个平台 × 4 档最多 20 次，8 次还没走到 320K/128K 就先把预算
  /// 用光，表现就是「母带失败之后连 128K 都放不出来」。现在给足 24 次；
  /// 智能换源自己还有更细的分配（见 lib/smart_failover.dart 的预留机制）。
  final int maxRequests;

  /// 总时长闸。单条链路超时是 6s、探活又一轮，光靠次数挡不住最坏情况。
  final Duration budget;

  /// 每个平台搜几首候选。
  final int searchLimit;

  /// 时长容差（秒）。同名不同版本（Live / 重制）靠它挑，超出就不认。
  final int toleranceSeconds;

  /// 单平台搜索超时：一个平台卡住不该拖住其余四个。
  final Duration searchTimeout;

  /// 找到一个同艺术家匹配后，再给其余平台这么长的收尾窗口。
  /// 全部平台更早完成就立即收口，单个卡住的平台不会拖到 6s 超时。
  final Duration earlyReadyGrace;

  /// 同一档内相邻候选的错峰起跑间隔：第一个候选太快命中时，
  /// 后面的候选根本不会发起（取链请求省下来）。
  ///
  /// null = 档内严格串行（第 i 个失败后才发起第 i+1 个），适合 DNS 探测
  /// 有真实超时的 fake `.test` 域名测试：不会因并行的后台探测把后续
  /// 候选拖进不确定时序。传具体时长（如播放器用的 600ms）则启用错峰
  /// hedge racing。
  final Duration? hedgeDelay;

  /// 同一档内最多同时发起几个取链。
  final int maxRaceConcurrency;

  MusicSongSearch? _songs;

  /// 候选缓存：TTL 10 分钟、LRU 上限 128 条。
  static const int _cacheMaxEntries = 128;
  static const Duration _cacheTtl = Duration(minutes: 10);
  final Map<String, ({List<CrossCandidate> value, DateTime at})> _cache =
      <String, ({List<CrossCandidate> value, DateTime at})>{};
  final Map<String, Future<List<CrossCandidate>>> _inFlight =
      <String, Future<List<CrossCandidate>>>{};

  /// 清空候选缓存与在途表（测试/手动刷新用）。
  void clearCache() {
    _cache.clear();
    _inFlight.clear();
  }

  /// 换个平台找同一首歌，按「档位外层、平台内层」的顺序试。
  ///
  /// [platforms] 缺省为五个平台全开；调用方应传用户开的那些 —— 关掉的平台
  /// 不该被悄悄拉起来干活。原平台永远跳过（调用方已经把它撞完了）。
  ///
  /// 失败抛 [SourceException]，消息里带每一档每个平台的失败原因：这条消息会
  /// 原样进「播放失败」那一屏，用户要能看出是平台都没有，还是搜索就挂了。
  Future<CrossSourceHit> resolve(
    CrossSourceRequest request, {
    List<MusicPlatform>? platforms,
    bool Function()? isCancelled,
  }) async {
    bool cancelled() => isCancelled?.call() ?? false;
    if (cancelled()) {
      throw const SourceException('已取消换源', kind: SourceErrorKind.network);
    }
    final home = request.homePlatform;
    if (home == null) {
      throw const SourceException(
        '这条标识不是音乐平台的，换源无从下手',
        kind: SourceErrorKind.invalidUrl,
      );
    }

    // 原平台不再试：调用方已经把它的链路挨个撞完了（而且内部还退过档）。
    final order = <MusicPlatform>[
      for (final p in (platforms ?? MusicPlatform.values))
        if (p != home) p,
    ];
    if (order.isEmpty) {
      throw const SourceException('没有别的平台可换', kind: SourceErrorKind.parse);
    }

    final errors = <String>[];
    // 预算从搜索阶段就开始算：四个平台并发搜也可能拖到几秒。
    final clock = Stopwatch()..start();
    // 并发搜所有候选平台，单平台超时；结果按平台顺序 + 匹配轮次排好。
    final candidates = await findCandidates(
      request,
      platforms: order,
      isCancelled: isCancelled,
      errors: errors,
    );

    if (candidates.isEmpty) {
      throw SourceException(
        '别的平台都没有这一首：${_brief(errors)}',
        kind: SourceErrorKind.parse,
      );
    }

    var requests = 0;
    // 档位外层：先在高档上把所有候选问一遍，全都不给才降一档重走。
    // 档内错峰起跑（hedge racing）：候选 0 立刻开跑，若它在 hedgeDelay 内
    // 成功命中，后面的候选根本不会发起；若它卡住，其余候选按间隔依次补上，
    // 最多同时 maxRaceConcurrency 条，预算/总闸/取消都照旧逐条检查。
    for (final tier in MusicQuality.ladderFor(home, request.wanted)) {
      final eligible = <CrossCandidate>[
        for (final c in candidates)
          // 这个平台没有这一档（咪咕没有母带、酷我没有 Hi-Res）：
          // 问也是白问，跳过它，等降档那一轮再说。
          if (MusicQuality.supports(c.platform, tier)) c,
      ];
      if (eligible.isEmpty) continue;

      var nextIndex = 0;
      var active = 0;
      CrossSourceHit? winner;
      Object? fatal;
      // 每次 launch 领一张"完成票"：它只在这条取链回来时才兑现。
      // 这样错峰等待不会被上一条已经结束的请求提前唤醒（快速 mock 不会
      // 把后续候选一起放出去）。
      final ticket = <Completer<void>>[];
      void fillFatal(Object value) {
        fatal ??= value;
      }

      void launch() {
        if (winner != null || fatal != null || nextIndex >= eligible.length) {
          return;
        }
        if (cancelled()) {
          fillFatal(const SourceException(
            '已取消换源',
            kind: SourceErrorKind.network,
          ));
          return;
        }
        if (requests >= maxRequests) {
          fillFatal(SourceException(
            '换源预算用完（$maxRequests 次）：${_brief(errors)}',
            kind: SourceErrorKind.parse,
          ));
          return;
        }
        if (clock.elapsed > budget) {
          fillFatal(SourceException(
            '换源超时（${budget.inSeconds}s）：${_brief(errors)}',
            kind: SourceErrorKind.parse,
          ));
          return;
        }
        final index = nextIndex++;
        final c = eligible[index];
        final done = Completer<void>();
        ticket.add(done);
        requests++;
        active++;
        () async {
          try {
            final resolved = await router.resolve(
              c.rid,
              quality: tier,
              exactQuality: true,
              isCancelled: isCancelled,
            );
            if (cancelled()) {
              throw const SourceException(
                '已取消换源',
                kind: SourceErrorKind.network,
              );
            }
            winner ??= CrossSourceHit(
              resolved: resolved,
              platform: c.platform,
              rid: c.rid,
              tier: tier,
            );
          } on Object catch (error) {
            if (cancelled()) {
              fillFatal(const SourceException(
                '已取消换源',
                kind: SourceErrorKind.network,
              ));
            } else {
              errors.add('${c.platform.label} ${tier.label}: ${_plain(error)}');
            }
          } finally {
            active--;
            if (!done.isCompleted) done.complete();
          }
        }();
      }

      if (hedgeDelay == null) {
        // 严格串行：一个候选彻底回来之后才发下一个。取消/预算/总闸仍由
        // launch() 每次调用时统一检查，失败的候选继续走下一条。
        while (winner == null &&
            fatal == null &&
            nextIndex < eligible.length) {
          final before = nextIndex;
          launch();
          if (fatal != null || nextIndex == before) break;
          await ticket.last.future;
        }
      } else {
        // 第一个候选立即起跑；之后每隔 hedgeDelay 观察一次，命中即收手。
        launch();
        while (winner == null &&
            fatal == null &&
            nextIndex < eligible.length) {
          final observation = ticket[nextIndex - 1];
          await Future.any<void>(<Future<void>>[
            observation.future,
            Future<void>.delayed(hedgeDelay!),
          ]);
          if (winner != null || fatal != null) break;
          if (active < maxRaceConcurrency) launch();
        }
      }
      // 已有候选在飞：等它们全部收敛（赢家或全部失败）再决定降档。
      while (winner == null && fatal == null && active > 0) {
        final pending = <Future<void>>[
          for (final t in ticket)
            if (!t.isCompleted) t.future,
        ];
        if (pending.isEmpty) break;
        await Future.any<void>(pending);
      }
      if (fatal != null) throw fatal!;
      if (winner != null) return winner!;
    }

    throw SourceException(
      '换源也没拿到：${_brief(errors)}',
      kind: SourceErrorKind.parse,
    );
  }

  /// 并发搜索所有候选平台，返回排好序的候选（同一平台最多两条：先同艺术家，
  /// 再其他艺术家）。供 [resolve] 与 `SmartMusicResolver` 共用。
  ///
  /// - 单平台 [searchTimeout]：一个平台卡住不拖累其他四个；
  /// - [isCancelled] 在每个平台发起前与结果回来时各问一次；
  /// - 两轮匹配：**先同名同艺术家，再同名其他艺术家**；时长差超过
  ///   [toleranceSeconds] 的不认（宁可换不到，也不拿另一首顶上去）。
  Future<List<CrossCandidate>> findCandidates(
    CrossSourceRequest request, {
    List<MusicPlatform>? platforms,
    bool Function()? isCancelled,
    List<String>? errors,
    Duration? perPlatformTimeout,
  }) async {
    bool cancelled() => isCancelled?.call() ?? false;
    final home = request.homePlatform;
    if (home == null) return const <CrossCandidate>[];
    final order = <MusicPlatform>[
      for (final p in (platforms ?? MusicPlatform.values))
        if (p != home) p,
    ];
    if (order.isEmpty || cancelled()) return const <CrossCandidate>[];

    final effectiveTimeout = perPlatformTimeout ?? searchTimeout;
    final key = <String>[
      home.id,
      request.keyword.trim().toLowerCase(),
      '${request.seconds}',
      for (final p in order) p.id,
    ].join('|');
    final now = DateTime.now();
    final cached = _cache[key];
    if (cached != null &&
        now.difference(cached.at) < _cacheTtl &&
        !cancelled()) {
      // LRU：命中后挪到队尾（Dart 的 Map 保留插入顺序）。
      _cache.remove(key);
      _cache[key] = cached;
      return cached.value;
    }
    final inFlight = _inFlight[key];
    if (inFlight != null) {
      // 同一首歌的并发调用共享一次底层搜索；彼此的取消状态互不污染。
      return await inFlight;
    }

    final completion = Completer<List<CrossCandidate>>();
    final future = completion.future;
    _inFlight[key] = future;
    try {
      final result = await _findCandidatesUncached(
        request,
        order,
        cancelled,
        errors,
        effectiveTimeout,
      );
      // 只缓存正常完成的结果；被取消的那一路不写缓存（不毒化其他等待者）。
      if (!cancelled()) {
        _cache[key] = (value: result, at: DateTime.now());
        while (_cache.length > _cacheMaxEntries) {
          _cache.remove(_cache.keys.first);
        }
      }
      completion.complete(result);
      return result;
    } on Object catch (error, stack) {
      completion.completeError(error, stack);
      rethrow;
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<List<CrossCandidate>> _findCandidatesUncached(
    CrossSourceRequest request,
    List<MusicPlatform> order,
    bool Function() cancelled,
    List<String>? errors,
    Duration effectiveTimeout,
  ) async {
    // 每个平台只搜一次：同一平台会被问好几档，按档重搜等于把源站打一遍。
    // 并发发起（用户等的是「有没有」，不是「谁先答」），失败/超时各自吞掉。
    // 结果按平台顺序落位，与 Future.wait 完全一致；但一旦有同艺术家命中，
    // 只给剩余平台一个很短的 grace 窗口，避免被单个卡死平台拖到 6s 超时。
    final searchResults = List<List<MusicSong>>.generate(
      order.length,
      (_) => const <MusicSong>[],
    );
    var remaining = order.length;
    if (remaining == 0) return const <CrossCandidate>[];
    var graceStarted = false;
    final allDone = Completer<void>();
    Timer? graceTimer;

    void note() {
      // 第一个平台一回来就开一个短窗：窗内完成的平台按平台顺序全部收进来，
      // 所以全部快速返回时与 Future.wait 的结果逐条一致。
      if (!graceStarted) {
        graceStarted = true;
        graceTimer = Timer(earlyReadyGrace, () {
          if (!allDone.isCompleted) allDone.complete();
        });
      }
      remaining--;
      if (remaining == 0 && !allDone.isCompleted) allDone.complete();
    }

    for (var i = 0; i < order.length; i++) {
      () async {
        final songs = await _searchPlatform(
          order[i],
          request,
          cancelled,
          errors,
          effectiveTimeout,
        );
        searchResults[i] = songs;
        note();
      }();
    }
    if (remaining == 0) {
      graceTimer?.cancel();
      if (!allDone.isCompleted) allDone.complete();
    }
    await allDone.future;
    graceTimer?.cancel();

    if (cancelled()) return const <CrossCandidate>[];

    final out = <CrossCandidate>[];
    // 第一轮：同名 + 同艺术家；第二轮：同名、其他艺术家。
    for (final sameArtist in const <bool>[true, false]) {
      for (var i = 0; i < order.length; i++) {
        final p = order[i];
        final c = _bestMatch(
          p,
          searchResults[i],
          request,
          sameArtist: sameArtist,
        );
        if (c != null) out.add(c);
      }
    }
    return List<CrossCandidate>.unmodifiable(out);
  }

  /// 搜一个平台。任何失败都吞成 [errors] 里的一条，绝不拖垮其他平台。
  Future<List<MusicSong>> _searchPlatform(
    MusicPlatform platform,
    CrossSourceRequest request,
    bool Function() cancelled,
    List<String>? errors, [
    Duration? timeout,
  ]) async {
    final effectiveTimeout = timeout ?? searchTimeout;
    if (cancelled()) return const <MusicSong>[];
    try {
      final songs = await _searcher(
        platform,
        request.keyword,
      ).timeout(effectiveTimeout);
      if (cancelled()) return const <MusicSong>[];
      if (songs.isEmpty) {
        errors?.add('${platform.label} 没搜到');
      }
      return songs;
    } on TimeoutException {
      errors?.add(
        '${platform.label} 搜索超时（${effectiveTimeout.inSeconds}s）',
      );
      return const <MusicSong>[];
    } on Object catch (error) {
      errors?.add('${platform.label} 搜索失败：${_plain(error)}');
      return const <MusicSong>[];
    }
  }

  /// 在这个平台的结果里挑「最像这一首」的一条。
  ///
  /// 判定用 [trackKeyOf]：剥掉括号补注、去标点、全角转半角再比，所以
  /// 「七里香 (Live)」与「七里香」算同一首，「七里香」与「七里香2」不算。
  CrossCandidate? _bestMatch(
    MusicPlatform platform,
    List<MusicSong> songs,
    CrossSourceRequest request, {
    required bool sameArtist,
  }) {
    if (songs.isEmpty) return null;
    final wantName = trackKeyOf(request.title, '');
    final wantArtist = trackKeyOf('', request.artist);
    final known = request.seconds > 0;
    CrossCandidate? best;
    var bestDiff = 1 << 30;
    for (final song in songs) {
      if (song.source != platform) continue;
      if (trackKeyOf(song.name, '') != wantName) continue;
      final artistKey = trackKeyOf('', song.artist);
      final artistMatches =
          artistKey.isEmpty || wantArtist.isEmpty || artistKey == wantArtist;
      if (artistMatches != sameArtist) continue;
      final hasLength = known && song.seconds > 0;
      final diff = hasLength ? (song.seconds - request.seconds).abs() : 0;
      if (hasLength && diff > toleranceSeconds) continue;
      if (diff < bestDiff) {
        bestDiff = diff;
        best = CrossCandidate(
          platform: platform,
          rid: song.playRid,
          title: song.name,
          artist: song.artist,
          seconds: song.seconds,
          sameArtist: sameArtist,
        );
      }
    }
    return best;
  }

  Future<List<MusicSong>> _searcher(MusicPlatform platform, String keyword) {
    final fake = search;
    if (fake != null) return fake(platform, keyword);
    return (_songs ??= MusicSongSearch()).search(
      platform,
      keyword,
      limit: searchLimit,
      // 换源只需要歌名/歌手/时长/rid：酷我不再逐首打封面接口。
      fetchCovers: false,
    );
  }

  void dispose() {
    _songs?.dispose();
    _songs = null;
  }

  static String _plain(Object error) =>
      error is SourceException ? error.message : '$error';

  /// 错误清单太长会变成一屏噪音，前四条足够定性。
  static String _brief(List<String> errors) {
    if (errors.isEmpty) return '所有候选都没试';
    if (errors.length <= 4) return errors.join('；');
    return '${errors.take(4).join('；')}…（共 ${errors.length} 条）';
  }
}
