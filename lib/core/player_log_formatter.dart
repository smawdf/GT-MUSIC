/// 把原始播放日志翻成人话。
///
/// 日志本身是给开发者看的（`lx-wy` / `僵死重建（第 1 次）续听 93s` /
/// `SocketException: ...`），用户拿着它去报障时只能整段复制。这一层做三件事：
///
/// 1. **分类**：播放 / 换源 / 音质 / 恢复 / 操作 / 问题，各带一枚语义字形与
///    一种配色（颜色与字形都在这里定，UI 只负责画胶囊，不各写一套）。
/// 2. **翻译**：内部代号、英文异常、HTTP 状态码换成人能读懂的中文。
/// 3. **保留原文**：[summary] 与原文不同时把原文留在 [FormattedPlayerLog.rawDetail]，
///    用户点「技术详情」还能看到技术细节 —— 排障时这半句常常是关键。
///
/// 兼容两种日志：
/// - 新日志：`14:03:21 起播 网易云·扩展音源 · 晴天 (无损)`
/// - 旧日志（已经在 SharedPreferences 里落了盘的）：`14:03:21 起播 1 · 第5回`
///   以及已经被整理过、不含任何代号的普通文案（如 `起播 晴天`）——
///   认不出来的原样留在 [summary] 里，一个字符都不改。
library;

import 'package:flutter/material.dart' show Color, IconData;

import '../ui/ios/app_icons.dart';

/// 日志的六种直观分类。
///
/// 顺序就是界面上滤镜/图例的顺序：先「发生了什么」（播放），最后是「出事了」
/// （问题）。
enum PlayerLogCategory {
  playback('播放', AppIcons.play, Color(0xFF2F9E6E)),
  source('换源', AppIcons.swapVert, Color(0xFF3B82F6)),
  quality('音质', AppIcons.equalizer, Color(0xFF8B5CF6)),
  heal('恢复', AppIcons.sync, Color(0xFF0E9AA7)),
  control('操作', AppIcons.headphones, Color(0xFFE09A18)),
  error('问题', AppIcons.linkOff, Color(0xFFE54848));

  const PlayerLogCategory(this.label, this.icon, this.color);

  /// 胶囊上的两个字。
  final String label;

  /// 语义字形（全部来自 [AppIcons]，测试会核对它登记在角色表里）。
  final IconData icon;

  /// 语义词色。既用于胶囊前景，也用于 14% 透明度的胶囊底色 ——
  /// 明暗两套主题下都能读，不需要为每种主题再出一份色值。
  final Color color;
}

/// 一条已经整理好的播放日志。
class FormattedPlayerLog {
  const FormattedPlayerLog({
    required this.raw,
    required this.time,
    required this.category,
    required this.summary,
    this.rawDetail,
  });

  /// 原始整行（含时间前缀），「复制」用它。
  final String raw;

  /// `14:03:21`；老日志没有时间前缀时是空串。
  final String time;

  final PlayerLogCategory category;

  /// 通俗说明。认不出任何模式时就是原文本身。
  final String summary;

  /// 技术原文（与 [summary] 不同时才非空）。
  final String? rawDetail;

  bool get hasDetail => rawDetail != null && rawDetail!.trim().isNotEmpty;

  static FormattedPlayerLog parse(String rawLine) =>
      PlayerLogFormatter.parse(rawLine);
}

/// 解析器本体。无状态、纯函数，随便单测。
abstract final class PlayerLogFormatter {
  static final RegExp _timePrefix = RegExp(r'^(\d{1,2}:\d{2}:\d{2})\s+(.*)$');

  /// 内部代号 → 人话。代号来自扩展音源注册的来源 id。
  static const Map<String, String> _sourceCodes = <String, String>{
    'lx-wy': '网易云扩展音源',
    'lx-tx': 'QQ音乐扩展音源',
    'lx-qq': 'QQ音乐扩展音源',
    'lx-kg': '酷狗扩展音源',
    'lx-kw': '酷我扩展音源',
    'lx-mg': '咪咕扩展音源',
    'lx-bili': 'B站扩展音源',
    'mekui.signed': '回声听书',
    'mekui.mirror': '回声听书（备用）',
    'qtfm.m4a': '蜻蜓FM',
    'bili.playurl': '哔哩哔哩',
    // 已下线的 t78.play / 重复的 kuwo.car.* 等旧 id 仅保留历史识别，
    // 避免旧日志解析崩溃；活跃的 3 条酷我听书链路也都在此登记。
    't78.play': '七八听书',
    'kuwo.car': '酷我畅听',
    'kuwo.anti.mp3': '酷我畅听',
    'kuwo.mobile': '酷我畅听',
    'kuwo.music': '酷我音乐',
  };

  /// 音质档位 → 日常叫法。
  static const Map<String, String> _tiers = <String, String>{
    '128k': '标准音质',
    '320k': '高品质',
    'flac': '无损',
    'flac24bit': '母带无损',
  };

  static FormattedPlayerLog parse(String rawLine) {
    final raw = rawLine.trim();
    final match = _timePrefix.firstMatch(raw);
    final time = match?.group(1) ?? '';
    final body = (match?.group(2) ?? raw).trim();

    if (body.isEmpty) {
      return FormattedPlayerLog(
        raw: raw,
        time: time,
        category: PlayerLogCategory.playback,
        summary: '（空日志）',
      );
    }

    final special = _special(body);
    if (special != null) {
      return FormattedPlayerLog(
        raw: raw,
        time: time,
        category: special.category,
        summary: special.summary,
        rawDetail: special.summary == body ? null : body,
      );
    }

    final humanized = _humanize(body);
    return FormattedPlayerLog(
      raw: raw,
      time: time,
      category: _infer(body),
      summary: humanized,
      rawDetail: humanized == body ? null : body,
    );
  }

  /// 一次翻译一条日志：返回 null 表示「没有专门规则，走通用清洗」。
  static _Draft? _special(String body) {
    // ── 操作：起播闸 / 播放入口 ──────────────────────────────────────────
    if (RegExp(r'^外来起播已拦').hasMatch(body)) {
      return const _Draft(PlayerLogCategory.control, '已阻止其他应用自动播放');
    }
    if (body.startsWith('系统自动恢复')) {
      return const _Draft(PlayerLogCategory.control, '已忽略系统自动续播请求');
    }
    if (body.startsWith('装载中被外部暂停')) {
      return const _Draft(
        PlayerLogCategory.control,
        '加载时被其他应用暂停，已保持暂停',
      );
    }
    if (body == '点播放（沿用现有通道）') {
      return const _Draft(PlayerLogCategory.control, '继续播放');
    }
    if (body.startsWith('点播放（')) {
      return const _Draft(PlayerLogCategory.control, '重新加载这一首并播放');
    }
    if (body == '点暂停' || body == '点暂停（外部）') {
      return const _Draft(PlayerLogCategory.control, '暂停播放');
    }
    if (body.startsWith('外部暂停')) {
      return const _Draft(PlayerLogCategory.control, '已从通知栏或耳机键暂停');
    }
    if (body == '通知/线控播放') {
      return const _Draft(PlayerLogCategory.control, '已从通知栏或耳机键开始播放');
    }

    // ── 恢复：卡顿后自动续听 ────────────────────────────────────────────
    final rebuild = RegExp(r'^僵死重建（第\s*(\d+)\s*次）续听\s*(\d+)s$')
        .firstMatch(body);
    if (rebuild != null) {
      final seconds = int.tryParse(rebuild.group(2) ?? '') ?? 0;
      return _Draft(
        PlayerLogCategory.heal,
        '播放器卡顿，已自动恢复并从 ${_clock(seconds)} 继续播放',
      );
    }
    if (body.startsWith('重建：')) {
      return const _Draft(PlayerLogCategory.heal, '播放器卡顿后已自动恢复');
    }

    // ── 换源 ────────────────────────────────────────────────────────────
    final reload = RegExp(r'^换源重载（第\s*(\d+)\s*次）').firstMatch(body);
    if (reload != null) {
      final nth = int.tryParse(reload.group(1) ?? '') ?? 1;
      final reason = _humanize(body.replaceFirst(RegExp(r'^[^）]*）'), '')).trim();
      final base = nth <= 1
          ? '当前音源无法播放，已切换到备用音源'
          : '当前音源无法播放，已切换到备用音源（第 $nth 次）';
      return _Draft(
        PlayerLogCategory.source,
        reason.isEmpty ? base : '$base：$reason',
      );
    }
    if (body.startsWith('跨平台换源：')) {
      return _Draft(
        PlayerLogCategory.source,
        '已自动换到其他平台：${_humanize(body.substring('跨平台换源：'.length))}',
      );
    }
    final smart = RegExp(r'^智能换源：([^/\s]+)/([^/\s]+)\s*(.*)$').firstMatch(body);
    if (smart != null) {
      final platform = _humanize(smart.group(1)!);
      final sourceName = _humanize(smart.group(2)!);
      final tier = _humanize(smart.group(3) ?? '').trim();
      return _Draft(
        PlayerLogCategory.source,
        '已自动切换到 $platform（$sourceName${tier.isEmpty ? '' : ' · $tier'}）',
      );
    }
    if (body.startsWith('切源 ')) {
      return _Draft(
        PlayerLogCategory.source,
        '切换音源：${_humanize(body.substring(3).trim())}',
      );
    }

    // ── 播放：起播 / 平滑过渡 ────────────────────────────────────────────
    final crossfade = RegExp(r'^双轨交叉淡化\s*(\d+)s\s*→\s*(.+)$').firstMatch(body);
    if (crossfade != null) {
      final seconds = int.tryParse(crossfade.group(1) ?? '') ?? 0;
      return _Draft(
        PlayerLogCategory.playback,
        '正在平滑过渡到下一首：${_humanize(crossfade.group(2)!.trim())}（$seconds 秒）',
      );
    }
    final start = RegExp(r'^起播\s+(.+?)\s+·\s+(.+)$').firstMatch(body);
    if (start != null) {
      final cleanSource = _humanize(start.group(1)!.trim());
      final title = _humanize(start.group(2)!.trim());
      return _Draft(
        PlayerLogCategory.playback,
        '开始播放 $title（来源：$cleanSource）',
      );
    }

    // ── 问题：断流 / 放弃 / 设置失败 ─────────────────────────────────────
    final broken = RegExp(r'^断流\s*(.*)$').firstMatch(body);
    if (broken != null) {
      final detail = _humanize(broken.group(1) ?? '').trim();
      return _Draft(
        PlayerLogCategory.error,
        detail.isEmpty ? '播放突然中断' : '播放中断：$detail',
      );
    }
    if (body.startsWith('放弃：')) {
      final detail = _humanize(body.substring(3)).trim();
      return _Draft(
        PlayerLogCategory.error,
        detail.isEmpty ? '多次重试仍无法播放' : '多次重试仍无法播放：$detail',
      );
    }
    if (body.startsWith('音频设置应用失败')) {
      final detail = _humanize(
        body.replaceFirst(RegExp(r'^音频设置应用失败[:：]?\s*'), ''),
      ).trim();
      return _Draft(
        PlayerLogCategory.error,
        detail.isEmpty ? '音频设置没有生效' : '音频设置没有生效：$detail',
      );
    }
    if (body.startsWith('历史载入失败')) {
      return _Draft(
        PlayerLogCategory.error,
        '收听历史读取失败：${_humanize(body.replaceFirst(RegExp(r'^历史载入失败[:：]?\s*'), '')).trim()}',
      );
    }

    return null;
  }

  /// 通用清洗：旧文案、代号、档位、英文异常、HTTP 状态码。
  ///
  /// 只做「替换已知片段」，绝不改写读不懂的部分 —— 认不出来的句子原样返回，
  /// 上层据此把 [FormattedPlayerLog.rawDetail] 留空。
  static String _humanize(String input) {
    var text = input.trim();
    // 老日志里残留的旧叫法，统一成现在的说法。
    text = text.replaceAll('社区音源脚本', '扩展音源');
    text = text.replaceAll('社区脚本', '扩展音源');
    for (final entry in _sourceCodes.entries) {
      text = text.replaceAll(entry.key, entry.value);
    }
    // 档位换成日常叫法（先长后短，避免 flac 抢掉 flac24bit）。
    text = text.replaceAllMapped(
      RegExp(r'\b(flac24bit|flac|320k|128k)\b', caseSensitive: false),
      (m) => _tiers[m.group(1)!.toLowerCase()] ?? m.group(0)!,
    );
    // 起播标题里的音质档位常用半角括号（如 `晴天 (无损)`）；中文说明统一
    // 用全角括号，避免出现 `晴天（无损）（来源：…）` 旁边夹半角括号的混排。
    text = text.replaceAllMapped(
      RegExp(r'\s*\(\s*(无损|标准音质|高品质|母带无损)\s*\)'),
      (m) => '（${m.group(1)}）',
    );
    // 整句就是一条异常：后面的报文多是主机名、端口与栈顶，用户读不懂，
    // 整段换成一句人话。
    final whole = RegExp(
      r'^(SocketException|ClientException|HandshakeException|TimeoutException|HttpException|OSError)\b[\s\S]*$',
    ).firstMatch(text);
    if (whole != null) return _exceptionLabel(whole.group(1)!);
    // 异常夹在句子中间：从类名吃到行尾（异常报文里不会再出现更有用的东西）。
    text = text.replaceAllMapped(
      RegExp(
        r'(SocketException|ClientException|HandshakeException|TimeoutException|HttpException|OSError)\b[\s\S]*$',
      ),
      (m) => _exceptionLabel(m.group(1)!),
    );
    // `Failed host lookup` 是 SocketException 的常见报文，单独出现也要认。
    text = text.replaceAll(RegExp(r'Failed host lookup[\s\S]*$'), '网络连接失败');
    text = text.replaceAll('Connection refused', '连接被拒绝');
    text = text.replaceAll('Connection reset', '连接被重置');
    text = text.replaceAll('Connection closed', '连接被断开');
    text = text.replaceAll('socket closed', '音频连接被断开');
    // 状态码只换主文案，原始报文留在 rawDetail。先去掉 `HTTP ` 前缀。
    text = text.replaceAll(RegExp(r'\bHTTP\s+(?=\d{3})'), '');
    text = text.replaceAll(RegExp(r'\b403\b'), '当前音源暂时无法访问');
    text = text.replaceAll(RegExp(r'\b429\b'), '请求过于频繁，请稍后再试');
    text = text.replaceAll(RegExp(r'\b(?:404|410)\b'), '音频链接已失效');
    text = text.replaceAll(RegExp(r'^SourceException[:：]\s*'), '');
    // 收尾：多个空格压成一个，去掉替换后可能留下的空括号与行首冒号。
    text = text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    text = text.replaceAll(RegExp(r'[（(]\s*[)）]'), '').trim();
    text = text.replaceFirst(RegExp(r'^[:：]\s*'), '').trim();
    return text;
  }

  static String _exceptionLabel(String type) => switch (type) {
    'SocketException' || 'ClientException' => '网络连接失败',
    'HandshakeException' => '安全连接失败',
    'TimeoutException' => '请求超时',
    'HttpException' => '网络请求失败',
    _ => '系统调用失败',
  };

  /// 没有专门规则时按关键字猜一个分类。猜不准就归「播放」——
  /// 它是最常见的一类，不会把一条正常日志吓成红字。
  static PlayerLogCategory _infer(String body) {
    final lower = body.toLowerCase();
    if (RegExp(r'失败|错误|异常|超时|拒绝|失效|中断|error|exception|fail').hasMatch(lower)) {
      return PlayerLogCategory.error;
    }
    if (RegExp(r'重建|续听|恢复|重启|卡顿').hasMatch(body)) {
      return PlayerLogCategory.heal;
    }
    if (RegExp(r'换源|切源|链路|脚本|回退|降级到其它').hasMatch(body)) {
      return PlayerLogCategory.source;
    }
    if (RegExp(r'音质|母带|无损|320|128|flac|档位|码率').hasMatch(lower)) {
      return PlayerLogCategory.quality;
    }
    if (RegExp(r'暂停|播放命令|拦截|线控|通知').hasMatch(body)) {
      return PlayerLogCategory.control;
    }
    return PlayerLogCategory.playback;
  }

  /// 秒 → `mm:ss`（`93` → `01:33`）。
  static String _clock(int seconds) {
    final safe = seconds < 0 ? 0 : seconds;
    final m = (safe ~/ 60).toString().padLeft(2, '0');
    final s = (safe % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// 供测试与文档用：六类一个不少。
  static const List<PlayerLogCategory> categories = PlayerLogCategory.values;
}

/// 内部用的中间结果。
class _Draft {
  const _Draft(this.category, this.summary);

  final PlayerLogCategory category;
  final String summary;
}
