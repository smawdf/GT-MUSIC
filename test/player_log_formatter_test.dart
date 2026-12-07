import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/player_log_formatter.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';

/// 播放日志可读化的契约。
///
/// 三条底线：
/// 1. 六个分类都真的能被命中（否则界面上那几个胶囊形同虚设）；
/// 2. 内部代号 / 英文异常 / HTTP 状态码必须翻成人话，且原文留在 rawDetail；
/// 3. **认不出来的普通文案一个字都不许改** —— 历史日志与新日志共用这一层，
///    改写了会把「起播 晴天」这种已经可读的行也弄丢。
void main() {
  test('六个分类各有语义字形，且全部登记在 AppIcons 角色表里', () {
    expect(PlayerLogCategory.values.length, 6);
    final known = AppIcons.catalogue.values.toSet();
    for (final category in PlayerLogCategory.values) {
      expect(
        known,
        contains(category.icon),
        reason: '${category.label} 用了表外字形',
      );
      expect(category.label.isNotEmpty, isTrue);
    }
    expect(PlayerLogCategory.heal.label, '恢复');
    expect(PlayerLogCategory.control.label, '操作');
    expect(PlayerLogCategory.error.label, '问题');
  });

  test('时间前缀被拆出来，正文里不再带时分秒', () {
    final log = FormattedPlayerLog.parse('14:03:21 起播 晴天');
    expect(log.time, '14:03:21');
    expect(log.summary, '起播 晴天');
  });

  test('新日志：起播行翻成人话并保留原文', () {
    final log = FormattedPlayerLog.parse(
      '14:03:21 起播 网易云·扩展音源 · 晴天 (无损)',
    );
    expect(log.category, PlayerLogCategory.playback);
    expect(log.summary, '开始播放 晴天（无损）（来源：网易云·扩展音源）');
    expect(log.rawDetail, '起播 网易云·扩展音源 · 晴天 (无损)');
    expect(log.hasDetail, isTrue);
  });

  test('旧日志里残留的「社区脚本」也被洗成「扩展音源」', () {
    final log = FormattedPlayerLog.parse('起播 网易云·社区脚本 · 晴天 (无损)');
    expect(log.summary, contains('扩展音源'));
    expect(log.summary, isNot(contains('社区脚本')));
  });

  test('旧日志兼容：认不出的普通文案原样保留（不产生原文详情）', () {
    for (final line in <String>['起播 晴天', '某条以后才加的新日志']) {
      final log = FormattedPlayerLog.parse(line);
      expect(log.summary, line);
      expect(log.rawDetail, isNull);
    }
    final switched = FormattedPlayerLog.parse('切源 网易云');
    expect(switched.summary, '切换音源：网易云');
    expect(switched.category, PlayerLogCategory.source);
  });

  // ── 六个分类各来一条 ────────────────────────────────────────────────────

  group('分类命中', () {
    test('播放：双轨交叉淡化', () {
      final log = FormattedPlayerLog.parse('双轨交叉淡化 6s → 白眉大侠 · 第2回');
      expect(log.category, PlayerLogCategory.playback);
      expect(log.summary, '正在平滑过渡到下一首：白眉大侠 · 第2回（6 秒）');
      expect(log.rawDetail, '双轨交叉淡化 6s → 白眉大侠 · 第2回');
    });

    test('换源：换源重载 / 跨平台 / 智能换源', () {
      final reload = FormattedPlayerLog.parse('换源重载（第 2 次）lx-wy 403');
      expect(reload.category, PlayerLogCategory.source);
      expect(reload.summary, contains('备用音源'));
      expect(reload.summary, contains('第 2 次'));
      expect(reload.summary, contains('网易云扩展音源'));
      expect(reload.summary, contains('当前音源暂时无法访问'));
      expect(reload.summary, isNot(contains('403')));
      expect(reload.rawDetail, contains('403'));

      final first = FormattedPlayerLog.parse('换源重载（第 1 次）失败');
      expect(first.summary, startsWith('当前音源无法播放，已切换到备用音源'));
      expect(first.summary, isNot(contains('第 1 次')));

      final cross = FormattedPlayerLog.parse('跨平台换源：网易云 320k');
      expect(cross.category, PlayerLogCategory.source);
      expect(cross.summary, '已自动换到其他平台：网易云 高品质');

      final smart = FormattedPlayerLog.parse('智能换源：网易云/社区脚本 无损');
      expect(smart.category, PlayerLogCategory.source);
      expect(smart.summary, '已自动切换到 网易云（扩展音源 · 无损）');
      expect(smart.summary, isNot(contains('社区脚本')));
    });

    test('音质档位翻成日常说法', () {
      expect(
        FormattedPlayerLog.parse('请求 320k 实得 128k').summary,
        '请求 高品质 实得 标准音质',
      );
      expect(
        FormattedPlayerLog.parse('档位 flac24bit').summary,
        '档位 母带无损',
      );
      expect(
        FormattedPlayerLog.parse('请求 无损 实得 320k').summary,
        '请求 无损 实得 高品质',
      );
    });

    test('恢复：僵死重建续听翻成人话', () {
      final log = FormattedPlayerLog.parse('僵死重建（第 1 次）续听 93s');
      expect(log.category, PlayerLogCategory.heal);
      expect(log.summary, '播放器卡顿，已自动恢复并从 01:33 继续播放');
      expect(log.rawDetail, '僵死重建（第 1 次）续听 93s');

      expect(
        FormattedPlayerLog.parse('重建：取消订阅超时').summary,
        '播放器卡顿后已自动恢复',
      );
      expect(
        FormattedPlayerLog.parse('重建：释放旧实例超时').summary,
        '播放器卡顿后已自动恢复',
      );
    });

    test('操作：外来起播 / 点播放 / 点暂停 / 系统自动恢复', () {
      expect(
        FormattedPlayerLog.parse('外来起播已拦（第 2 次）').summary,
        '已阻止其他应用自动播放',
      );
      expect(
        FormattedPlayerLog.parse('外来起播已拦（第 2 次）').category,
        PlayerLogCategory.control,
      );
      expect(FormattedPlayerLog.parse('点播放（沿用现有通道）').summary, '继续播放');
      expect(FormattedPlayerLog.parse('点播放（重新装载）').summary, '重新加载这一首并播放');
      expect(FormattedPlayerLog.parse('点暂停').summary, '暂停播放');
      expect(FormattedPlayerLog.parse('外部暂停（通知/线控）').summary, '已从通知栏或耳机键暂停');
      expect(
        FormattedPlayerLog.parse('系统自动恢复的播放命令（不认）').summary,
        contains('自动续播'),
      );
      expect(
        FormattedPlayerLog.parse('装载中被外部暂停').summary,
        '加载时被其他应用暂停，已保持暂停',
      );
    });

    test('问题：断流 / 放弃 / 音频设置失败', () {
      final socket = FormattedPlayerLog.parse(
        '断流 SocketException: Failed host lookup: cdn.example.com',
      );
      expect(socket.category, PlayerLogCategory.error);
      expect(socket.summary, '播放中断：网络连接失败');
      expect(socket.rawDetail, contains('SocketException'));

      final forbidden = FormattedPlayerLog.parse('放弃：HTTP 403');
      expect(forbidden.category, PlayerLogCategory.error);
      expect(forbidden.summary, '多次重试仍无法播放：当前音源暂时无法访问');
      expect(forbidden.summary, isNot(contains('403')));

      final gone = FormattedPlayerLog.parse('放弃：404');
      expect(gone.summary, '多次重试仍无法播放：音频链接已失效');

      final limited = FormattedPlayerLog.parse('断流 429');
      expect(limited.summary, '播放中断：请求过于频繁，请稍后再试');
      expect(limited.summary, isNot(contains('429')));

      final timeout = FormattedPlayerLog.parse('断流 TimeoutException: 12s');
      expect(timeout.summary, '播放中断：请求超时');

      expect(
        FormattedPlayerLog.parse('音频设置应用失败: equalizer unavailable').category,
        PlayerLogCategory.error,
      );
      expect(FormattedPlayerLog.parse('断流').summary, '播放突然中断');
    });
  });

  // ── 代号与英文报错的通用翻译 ─────────────────────────────────────────────

  group('代号翻译', () {
    test('lx-* 代号 → 扩展音源名', () {
      expect(
        FormattedPlayerLog.parse('脚本 lx-wy 取链失败').summary,
        '脚本 网易云扩展音源 取链失败',
      );
      expect(
        FormattedPlayerLog.parse('脚本 lx-tx 取链失败').summary,
        contains('QQ音乐扩展音源'),
      );
      expect(
        FormattedPlayerLog.parse('脚本 lx-kg 取链失败').summary,
        contains('酷狗扩展音源'),
      );
    });

    test('内置音源代号 → 日常名字', () {
      expect(
        FormattedPlayerLog.parse('起播 mekui.signed · 三体').summary,
        contains('回声听书'),
      );
      expect(
        FormattedPlayerLog.parse('起播 bili.playurl · 测试').summary,
        contains('哔哩哔哩'),
      );
      expect(
        FormattedPlayerLog.parse('起播 kuwo.car · 测试').summary,
        contains('酷我畅听'),
      );
      expect(
        FormattedPlayerLog.parse('起播 kuwo.anti.mp3 · 测试').summary,
        contains('酷我畅听'),
      );
    });

    test('SocketException 的多种写法都归到「网络连接失败」', () {
      expect(
        FormattedPlayerLog.parse('断流 Failed host lookup: api.example.com')
            .summary,
        contains('网络连接失败'),
      );
      expect(
        FormattedPlayerLog.parse('断流 Connection refused').summary,
        contains('连接被拒绝'),
      );
    });

    test('原文与通俗说明相同时不产生多余的「技术详情」按钮', () {
      final log = FormattedPlayerLog.parse('播放日志已复制');
      expect(log.summary, '播放日志已复制');
      expect(log.hasDetail, isFalse);
    });

    test('空行不会把列表撑坏', () {
      final log = FormattedPlayerLog.parse('   ');
      expect(log.summary, '（空日志）');
      expect(log.time, isEmpty);
    });
  });
}
