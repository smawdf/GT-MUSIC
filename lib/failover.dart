import 'dart:io';

import 'bili_catalog.dart';
import 'kuwo_catalog.dart';
import 'models.dart';
import 'qtfm_catalog.dart';
import 'query.dart';
import 'remote_catalog.dart';
import 't78_catalog.dart';

// ── 跨源兜底（换源试试）────────────────────────────────────────────────────
//
// 同一条 rid 的几条链路全挂之后，用户按下「换源试试」，这里负责去**别的源站**
// 找「同一本书的同一回」，把候选摆出来让他挑。
//
// 只做手动，不做自动：听书放错一回就是十几分钟文不对题，而且人常常在开车、
// 在做家务，未必立刻发现 —— 这个代价比音乐大得多。所以这里只产出候选，
// 换不换由用户在失败态里点头。

/// 一屏最多摆几个候选。
///
/// 三个就够：跨源兜底要回答的是「别的源站有没有这一回」，不是「哪个版本更好」。
/// 摆满一屏反而把用户拖进音质/完整度的比较，而这两件事我们给不出证据。
// 名字沿用任务书里的全大写写法（与 SPlayer 侧同名常量对齐，是跨端约定值），
// 所以就地关掉命名风格检查，而不是再起一个只有 Dart 认得的别名。
// ignore: constant_identifier_names
const int CROSS_PLATFORM_MAX_CANDIDATES = 3;

/// 时长容差（秒）。与 SPlayer 的 DURATION_TOLERANCE_SECONDS 取同一个数。
///
/// 同一回的录音在不同源站会因为片头垫场语、片尾口播长短差几十秒，20 秒以内
/// 仍然是同一回；超过 20 秒基本就是另一回，或者另一个剪接版。听书一集
/// 20~40 分钟，差 20 秒已经能听出内容对不上了。
const int kFailoverDurationToleranceSeconds = 20;

/// 一轮搜索的请求预算与总时限。
///
/// 一次「路径」= 一次搜索 + 一次集表，按 2 次请求记。五家全问正好 10 次；
/// 装不下的一路直接不发起 —— 用户点这个按钮时心里等的是一两秒，不是十秒。
const int kFailoverMaxRequests = 10;
const Duration kFailoverBudget = Duration(seconds: 10);

/// 同分时的固定序：回声集表最全，酷我听书次之，蜻蜓再次，B 站兜底
/// （B 站要先搜索再逐集拉 cid，最慢，只在前面一条都没答上来时才补位）。
const List<String> kFailoverPlatformOrder = [
  'echo',
  'kwts',
  'qtfm',
  't78',
  'bili',
];

/// 一条跨源候选：换过去之后直接写进集表的那个 rid 就装在这里。
class FailoverCandidate {
  const FailoverCandidate({
    required this.platform,
    required this.label,
    required this.rid,
    required this.title,
    this.duration,
    this.score = 0,
  });

  /// 源站 id（[RemoteBook.echo] 等）。
  final String platform;

  /// 给用户看的源站名（回声 / 酷我听书 / 蜻蜓 / B站）。
  final String label;

  /// 换过去要写进集表的 rid —— 各目录集表里原样给出的那个，不做任何拼接。
  final String rid;

  /// 候选回目名（源站原样，可能只是「12」这种壳，界面自己决定怎么显示）。
  final String title;

  /// 源站报的时长；null 表示「没报」或「报了 0」，不是「很短」。
  final Duration? duration;

  /// 匹配分，由 [rankCandidates] 写入。分档见 [scoreCandidate]。
  final int score;

  FailoverCandidate withScore(int value) => FailoverCandidate(
    platform: platform,
    label: label,
    rid: rid,
    title: title,
    duration: duration,
    score: value,
  );

  @override
  String toString() =>
      'FailoverCandidate($platform/$label, $rid, "$title", $duration, $score)';
}

/// 书名归一：归一化（复用 [Query.normalize]）之后再剥掉发行说明尾巴。
///
/// 源站的书名普遍带「演播」「全集」「听书」这类后缀，「白眉大侠 单田芳演播」
/// 和「白眉大侠」是同一本书，不剥掉就永远比不上，兜底也就永远找不到候选。
/// 演播者姓名故意不剥：我们不知道用户库里有哪些人名，按名录削字会把
/// 「白眉大侠」这种书名尾巴上的字一起削掉。
String normalizeBookTitle(String raw) {
  var s = Query.normalize(raw);
  if (s.isEmpty) return '';
  // 多轮剥离：「全集 单田芳演播」这类尾巴是一层套一层。
  for (var round = 0; round < 3; round++) {
    final before = s;
    for (final tail in _titleTails) {
      if (s.length > tail.length && s.endsWith(tail)) {
        s = s.substring(0, s.length - tail.length);
        break;
      }
    }
    for (final head in _titleHeads) {
      if (s.length > head.length && s.startsWith(head)) {
        s = s.substring(head.length);
        break;
      }
    }
    if (s == before) break;
  }
  return s;
}

/// 按长度从长到短排：先剥「有声小说」再剥「评书」，否则会剩一个「有声」。
const List<String> _titleTails = [
  '有声小说',
  '有声书',
  '广播剧',
  '长篇评书',
  '评书',
  '演播',
  '播讲',
  '讲述',
  '朗读',
  '全集',
  '全本',
  '完结',
  '听书',
  '精校',
  '校订',
];
const List<String> _titleHeads = ['有声小说', '长篇评书', '评书'];

/// 两个书名是不是同一本书。
///
/// 判定顺序：剥完发行尾巴后相等 → 包含 → 最长公共子串。
/// 单字包含一律否决：「侠」包含在「白眉大侠」里，可它不是一本书；同理
/// 「三国演义」和「三国志」也不该靠两个字就认成一本书，但真到那一步还有
/// 回号与时长两道闸，这里宽松一点只是为了让「白眉大侠续集」这类同源书名
/// 能进候选列表，由用户自己筛。
bool titlesAlike(String a, String b) {
  final na = normalizeBookTitle(a);
  final nb = normalizeBookTitle(b);
  if (na.isEmpty || nb.isEmpty) return false;
  if (na == nb) return true;
  final shorter = na.length <= nb.length ? na : nb;
  final longer = na.length <= nb.length ? nb : na;
  // 至少 2 个字的重合度：单字「包含」毫无信息量。
  if (shorter.length < 2) return false;
  if (longer.contains(shorter)) return true;
  final run = _commonRun(na, nb);
  return run >= 2 && run * 2 >= shorter.length;
}

/// 回号：直接借 [Episode.chapterNo] 的规则，不在这里再写一套正则。
///
/// 两套正则迟早会漂移（那边补了「第 N 讲」，这边就漏一条），而「第几回」
/// 对不上恰恰是换源最危险的错配 —— 宁可多花一次构造，也不要两份规则。
int? episodeNumberOf(String title) =>
    Episode(index: 0, rid: '', name: title, duration: 0).chapterNo;

// 匹配分的档位。三档必须严格拉开，排序才真的等于「时长 > 回号 > 标题」：
// 40 > 24 + 12，即使一条候选回号与标题全中，也压不过时长对得上的那条。
const int _kDurationPoints = 40;
const int _kDurationTight = 6;
const int _kIndexPoints = 24;
const int _kTitleStrong = 12;
const int _kTitleWeak = 6;

/// 「无法核对」的降档惩罚：只压分，不否决（回声的集表本来就不报时长）。
const int _kUnverifiedPenalty = 18;

/// 给一条候选打分；返回 null 表示「这不是这一回」，直接否决。
///
/// [episodeTitle] / [shownIndex] 是**当前正在播**那一回的回名与回号，
/// [duration] 是它的真实时长（未知传 null 或 0）。
int? scoreCandidate(
  FailoverCandidate candidate, {
  required String episodeTitle,
  required int shownIndex,
  required Duration? duration,
}) {
  if (candidate.rid.isEmpty) return null;

  final idx = episodeNumberOf(candidate.title);
  final indexHit = idx != null && shownIndex > 0 && idx == shownIndex;
  final run = _commonRun(
    Query.normalize(candidate.title),
    Query.normalize(episodeTitle),
  );
  final titleHit = run >= 2;

  // 回号和标题两条都对不上，就是「同一本书里的另一回」，不能拿来冒充这一回。
  if (!indexHit && !titleHit) return null;

  var score = 0;
  if (indexHit) score += _kIndexPoints;
  if (titleHit) score += run >= 4 ? _kTitleStrong : _kTitleWeak;

  final mine = duration == null || duration.inSeconds <= 0
      ? 0
      : duration.inSeconds;
  final theirs = candidate.duration?.inSeconds ?? 0;
  if (mine > 0 && theirs > 0) {
    final diff = (theirs - mine).abs();
    // 超过容差就不是同一回：宁可这条不出现，也不能把错的一回塞给用户。
    if (diff > kFailoverDurationToleranceSeconds) return null;
    score += _kDurationPoints;
    if (diff <= 3) score += _kDurationTight;
  } else {
    score -= _kUnverifiedPenalty;
  }
  return score;
}

/// 过滤、打分、排序、截断。这条路是纯函数，测试直接喂候选即可。
List<FailoverCandidate> rankCandidates(
  Iterable<FailoverCandidate> raw, {
  required String episodeTitle,
  required int shownIndex,
  required Duration? duration,
}) {
  // 同一源站只留最像的那一条：两个同名候选挤在一路里，用户挑的其实是白挑
  // （同一张专辑的重复上传，rid 不同、内容一样），却把别的源站挤出了列表。
  final best = <String, FailoverCandidate>{};
  for (final c in raw) {
    final s = scoreCandidate(
      c,
      episodeTitle: episodeTitle,
      shownIndex: shownIndex,
      duration: duration,
    );
    if (s == null) continue;
    final scored = c.withScore(s);
    final prev = best[c.platform];
    if (prev == null || _compareCandidate(scored, prev) < 0) {
      best[c.platform] = scored;
    }
  }
  final list = best.values.toList()..sort(_compareCandidate);
  if (list.length <= CROSS_PLATFORM_MAX_CANDIDATES) return list;
  return list.sublist(0, CROSS_PLATFORM_MAX_CANDIDATES);
}

int _compareCandidate(FailoverCandidate a, FailoverCandidate b) {
  if (a.score != b.score) return b.score.compareTo(a.score);
  final pa = _platformRank(a.platform);
  final pb = _platformRank(b.platform);
  if (pa != pb) return pa.compareTo(pb);
  return a.title.compareTo(b.title);
}

int _platformRank(String platform) {
  final i = kFailoverPlatformOrder.indexOf(platform);
  return i >= 0 ? i : kFailoverPlatformOrder.length;
}

/// 候选行上的「匹配理由」：只写能核对的结论，不写「相似度 87%」这种假精确。
List<String> matchReasons(
  FailoverCandidate candidate, {
  required String episodeTitle,
  required int shownIndex,
  required Duration? duration,
}) {
  final reasons = <String>[];
  final mine = duration?.inSeconds ?? 0;
  final theirs = candidate.duration?.inSeconds ?? 0;
  if (mine > 0 && theirs > 0) {
    final diff = (theirs - mine).abs();
    reasons.add(diff <= 3 ? '时长吻合' : '时长差 $diff 秒');
  } else {
    reasons.add('时长未知，没能核对');
  }
  final idx = episodeNumberOf(candidate.title);
  if (idx != null && shownIndex > 0 && idx == shownIndex) {
    reasons.add('第 $shownIndex 回对上');
  }
  final run = _commonRun(
    Query.normalize(candidate.title),
    Query.normalize(episodeTitle),
  );
  if (run >= 2) reasons.add('标题相近');
  return reasons;
}

/// 最长公共子串长度。用子串而不是编辑距离：书名/回目名的差异是「多几个字、
/// 少几个字」，不是错字，子串能直接回答「重合了几个字」。
int _commonRun(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  final w = b.length + 1;
  var prev = List<int>.filled(w, 0);
  var cur = List<int>.filled(w, 0);
  var best = 0;
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      if (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1)) {
        final v = prev[j - 1] + 1;
        cur[j] = v;
        if (v > best) best = v;
      }
    }
    final swap = prev;
    prev = cur;
    cur = swap;
    cur.fillRange(0, w, 0);
  }
  return best;
}

/// 一路目录的搜索器：给书名/回名/回号，交回该源站上的候选（未打分、未排序）。
///
/// 真实实现负责「搜书 → 挑书 → 拉集表 → 定位那一回」；出错直接抛，
/// 由 [FailoverService] 吞掉 —— 兜底本来就是「哪家能答上算哪家」。
typedef CatalogSearch = Future<List<FailoverCandidate>> Function(
  String bookTitle,
  String episodeTitle,
  int shownIndex,
);

/// 界面侧的唯一入口形态：给「现在这一回」的四个事实，交回排好序的候选。
typedef FailoverSearch = Future<List<FailoverCandidate>> Function(
  String bookTitle,
  String episodeTitle,
  int shownIndex,
  Duration? duration,
);

/// 一条链路：某个源站 + 它的搜索器 + 它大概要花几次请求。
class FailoverPath {
  const FailoverPath({
    required this.platform,
    required this.label,
    required this.search,
    this.requests = 2,
    this.dispose,
  });

  final String platform;
  final String label;
  final CatalogSearch search;

  /// 这一路大概要打几次请求（搜索 1 + 集表 1）。计入 [kFailoverMaxRequests]。
  final int requests;

  /// 这一路自己持有的 HttpClient 的关闭钩子。
  final void Function()? dispose;
}

/// 跨源兜底调度器。
///
/// 搜索器可注入，测试塞假实现就能把「某一路抛错」「某一路超时」「预算不够」
/// 这些分支跑到，不用联网。
class FailoverService {
  FailoverService({
    required List<FailoverPath> paths,
    this.perPathTimeout = const Duration(seconds: 6),
    this.budget = kFailoverBudget,
    this.maxRequests = kFailoverMaxRequests,
    DateTime Function()? clock,
  }) : _paths = List<FailoverPath>.unmodifiable(paths),
       _clock = clock ?? DateTime.now;

  /// 真实目录：回声 / 酷我听书 / 蜻蜓 / B站，各自持有 HttpClient，
  /// 由本服务统一关闭（每次开面板建一套、关面板关一套，和搜索页同一套用法）。
  factory FailoverService.live() => FailoverService(paths: livePaths());

  final List<FailoverPath> _paths;
  final DateTime Function() _clock;

  /// 单路超时：到点直接放弃这一路，不拖住已经在跑的其他路。
  final Duration perPathTimeout;

  /// 整轮预算：超过这个时刻还没发起的一路，直接不发起。
  final Duration budget;

  final int maxRequests;

  /// [FailoverSearch] 的实现体（位置参数版），方便直接塞给界面。
  Future<List<FailoverCandidate>> search(
    String bookTitle,
    String episodeTitle,
    int shownIndex,
    Duration? duration,
  ) => findAlternatives(
    bookTitle: bookTitle,
    episodeTitle: episodeTitle,
    shownIndex: shownIndex,
    duration: duration,
  );

  /// 找「同一本书的同一回」在其他源站上的候选（已过滤、已排序、最多 3 条）。
  Future<List<FailoverCandidate>> findAlternatives({
    required String bookTitle,
    required String episodeTitle,
    required int shownIndex,
    required Duration? duration,
  }) async {
    final title = bookTitle.trim();
    if (title.isEmpty || _paths.isEmpty) return const [];
    final deadline = _clock().add(budget);

    // 预算按路径先算清楚再发：并发执行时再扣额度会变成竞态，同一轮两次点击
    // 拿到的候选列表还不一样。装不下的一路直接不发起。
    final batch = <FailoverPath>[];
    var spent = 0;
    for (final p in _paths) {
      if (spent + p.requests > maxRequests) break;
      batch.add(p);
      spent += p.requests;
    }
    if (batch.isEmpty) return const [];

    final answers = <String, List<FailoverCandidate>>{};

    Future<void> ask(FailoverPath path) async {
      if (!_clock().isBefore(deadline)) return;
      try {
        final hits = await path
            .search(title, episodeTitle, shownIndex)
            .timeout(perPathTimeout);
        if (hits.isNotEmpty) answers[path.platform] = hits;
      } catch (_) {
        // 一路挂了不影响别的路，也不弹错误：失败态本来就已经在屏幕上了。
      }
    }

    // 前三家并发问。用户点「换源试试」时等的是「有没有」，不是「谁最快」。
    final head = batch.take(3).toList(growable: false);
    await Future.wait(head.map(ask));
    // 剩下的一路（B 站）只在前面一条都没答上来时补位。
    if (answers.isEmpty) {
      await Future.wait(batch.skip(3).map(ask));
    }

    return rankCandidates(
      answers.values.expand((e) => e),
      episodeTitle: episodeTitle,
      shownIndex: shownIndex,
      duration: duration,
    );
  }

  void dispose() {
    for (final p in _paths) {
      p.dispose?.call();
    }
  }
}

/// 线上用的五条链路。顺序即 [kFailoverPlatformOrder]。
List<FailoverPath> livePaths() {
  final echo = RemoteCatalog(HttpClient());
  final kuwo = KuwoCatalog(HttpClient());
  final qtfm = QtfmCatalog(HttpClient());
  final t78 = T78Catalog(HttpClient());
  final bili = BiliCatalog(HttpClient());
  return [
    FailoverPath(
      platform: RemoteBook.echo,
      label: '回声',
      search: (t, e, i) => _echoSearch(echo, t, e, i),
      dispose: echo.dispose,
    ),
    // 听书用酷我的「听书」目录（kwts）而不是音乐站：同一本书在音乐站往往
    // 只有试听片段，集数也不全，拿它当兜底会把用户送到更差的一路上。
    FailoverPath(
      platform: RemoteBook.kuwoTs,
      label: '酷我听书',
      search: (t, e, i) => _kuwoSearch(kuwo, t, e, i),
      dispose: kuwo.dispose,
    ),
    FailoverPath(
      platform: RemoteBook.qtfm,
      label: '蜻蜓',
      search: (t, e, i) => _qtfmSearch(qtfm, t, e, i),
      dispose: qtfm.dispose,
    ),
    FailoverPath(
      platform: RemoteBook.t78,
      label: '七八听书',
      search: (t, e, i) => _t78Search(t78, t, e, i),
      dispose: t78.dispose,
    ),
    FailoverPath(
      platform: RemoteBook.bili,
      label: 'B站',
      search: (t, e, i) => _biliSearch(bili, t, e, i),
      dispose: bili.dispose,
    ),
  ];
}

Future<List<FailoverCandidate>> _echoSearch(
  RemoteCatalog catalog,
  String bookTitle,
  String episodeTitle,
  int shownIndex,
) async {
  final hits = await catalog.search(bookTitle);
  final book = pickRemoteBook(hits, bookTitle);
  if (book == null) return const [];
  final audio = await catalog.loadBook(book);
  return episodeCandidates(
    audio,
    platform: RemoteBook.echo,
    label: '回声',
    shownIndex: shownIndex,
    episodeTitle: episodeTitle,
  );
}

Future<List<FailoverCandidate>> _kuwoSearch(
  KuwoCatalog catalog,
  String bookTitle,
  String episodeTitle,
  int shownIndex,
) async {
  final hits = await catalog.searchTingshu(bookTitle);
  final book = pickRemoteBook(hits, bookTitle);
  if (book == null) return const [];
  final audio = await catalog.loadTingshuBook(book);
  return episodeCandidates(
    audio,
    platform: RemoteBook.kuwoTs,
    label: '酷我听书',
    shownIndex: shownIndex,
    episodeTitle: episodeTitle,
  );
}

Future<List<FailoverCandidate>> _qtfmSearch(
  QtfmCatalog catalog,
  String bookTitle,
  String episodeTitle,
  int shownIndex,
) async {
  final hits = await catalog.search(bookTitle);
  final book = pickRemoteBook(hits, bookTitle);
  if (book == null) return const [];
  final audio = await catalog.loadBook(book);
  return episodeCandidates(
    audio,
    platform: RemoteBook.qtfm,
    label: '蜻蜓',
    shownIndex: shownIndex,
    episodeTitle: episodeTitle,
  );
}

Future<List<FailoverCandidate>> _t78Search(
  T78Catalog catalog,
  String bookTitle,
  String episodeTitle,
  int shownIndex,
) async {
  final hits = await catalog.search(bookTitle, limit: 5);
  final book = pickRemoteBook(hits, bookTitle);
  if (book == null) return const [];
  final audio = await catalog.loadBook(book);
  return episodeCandidates(
    audio,
    platform: RemoteBook.t78,
    label: '七八听书',
    shownIndex: shownIndex,
    episodeTitle: episodeTitle,
  );
}

Future<List<FailoverCandidate>> _biliSearch(
  BiliCatalog catalog,
  String bookTitle,
  String episodeTitle,
  int shownIndex,
) async {
  final hits = await catalog.search(bookTitle);
  final book = pickRemoteBook(hits, bookTitle);
  if (book == null) return const [];
  final audio = await catalog.loadBook(book);
  return episodeCandidates(
    audio,
    platform: RemoteBook.bili,
    label: 'B站',
    shownIndex: shownIndex,
    episodeTitle: episodeTitle,
  );
}

/// 从搜索结果里挑出真正是这本书的那一条。
///
/// 源站对「白眉大侠」会连「白眉大侠续集」「新版白眉大侠」一起返回，挑错一条
/// 就等于拿别的书的第 12 回顶上。先按书名相似度分档（相等 3 / 包含 2），
/// 同档取集数多的 —— 集数多的一般是全集本，回号才对得上。
RemoteBook? pickRemoteBook(List<RemoteBook> hits, String bookTitle) {
  RemoteBook? best;
  var bestScore = 0;
  for (final hit in hits) {
    final s = _bookScore(hit.title, bookTitle);
    if (s == 0) continue;
    final better =
        s > bestScore ||
        (s == bestScore &&
            best != null &&
            hit.episodeCount > best.episodeCount);
    if (better) {
      best = hit;
      bestScore = s;
    }
  }
  return best;
}

int _bookScore(String candidate, String wanted) {
  final a = normalizeBookTitle(candidate);
  final b = normalizeBookTitle(wanted);
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 3;
  return titlesAlike(candidate, wanted) ? 2 : 0;
}

/// 把一本书的集表映射成这一回的候选（最多一条）。
///
/// 先按回号定位；对不上再退回标题比 —— 另一家的集表可能多一集片头或少一集
/// 花絮，整册错开一位，纯按位置取会稳定地错一整回。
List<FailoverCandidate> episodeCandidates(
  BookAudio audio, {
  required String platform,
  required String label,
  required int shownIndex,
  required String episodeTitle,
}) {
  if (audio.episodes.isEmpty) return const [];
  Episode? hit;
  for (final ep in audio.episodes) {
    if (ep.shownIndex == shownIndex) {
      hit = ep;
      break;
    }
  }
  if (hit == null) {
    var bestRun = 0;
    for (final ep in audio.episodes) {
      final cleaned = ep.cleanTitle(audio.title);
      final probe = cleaned.isEmpty ? ep.name : cleaned;
      final run = _commonRun(
        Query.normalize(probe),
        Query.normalize(episodeTitle),
      );
      if (run > bestRun) {
        bestRun = run;
        hit = ep;
      }
    }
    if (bestRun < 2) return const [];
  }
  final chosen = hit;
  if (chosen == null || chosen.rid.isEmpty) return const [];
  return [
    FailoverCandidate(
      platform: platform,
      label: label,
      rid: chosen.rid,
      title: chosen.displayTitle,
      duration: chosen.duration > 0 ? Duration(seconds: chosen.duration) : null,
    ),
  ];
}
