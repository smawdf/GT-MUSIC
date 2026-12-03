import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/player_log_formatter.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';

/// 播放日志可读化的契约。
///
/// 三条底线：
/// 1. 六个分类都真的能被命中（否则界面上那几个胶囊形同虚设）；
/// 2. 内部代号 / 英文异常 / HTTP 状态码必须翻成中文，且原文留在 rawDetail；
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
  });

  test('时间前缀被拆出来，正文里不再带时分秒', () {
    final log = FormattedPlayerLog.parse('14:03:21 起播 晴天');
    expect(log.time, '14:03:21');
    expect(log.summary, '起播 晴天');
  });

  test('新日志：起播行翻成人话并保留原文', () {
    final log = FormattedPlayerLog.parse('14:03:21 起播 网易云·社区脚本 · 晴天 (无损)');
    expect(log.category, PlayerLogCategory.playback);
    expect(log.summary, '从 网易云·社区脚本 开始播放 晴天 (无损)');
    expect(log.rawDetail, '起播 网易云·社区脚本 · 晴天 (无损)');
    expect(log.hasDetail, isTrue);
  });

  test('旧日志兼容：认不出的普通文案原样保留（不产生原文详情）', () {
    for (final line in <String>['起播 晴天', '某条以后才加的新日志']) {
      final log = FormattedPlayerLog.parse(line);
      expect(log.summary, line);
      expect(log.rawDetail, isNull);
    }
    // 「切源 网易云」认得出是换源，也只补一个动词，不碰平台名。
    final switched = FormattedPlayerLog.parse('切源 网易云');
    expect(switched.summary, '切换音源：网易云');
    expect(switched.category, PlayerLogCategory.source);
  });

  // ── 六个分类各来一条 ────────────────────────────────────────────────────

  group('分类命中', () {
    test('播放：双轨交叉淡化', () {
      final log = FormattedPlayerLog.parse('双轨交叉淡化 6s → 白眉大侠 · 第2回');
      expect(log.category, PlayerLogCategory.playback);
      expect(log.summary, '交叉淡化 6 秒，正在接上下一首：白眉大侠 · 第2回');
      expect(log.rawDetail, '双轨交叉淡化 6s → 白眉大侠 · 第2回');
    });

    test('换源：换源重载 / 跨平台 / 智能换源', () {
      final reload = FormattedPlayerLog.parse('换源重载（第 2 次）lx-wy 403');
      expect(reload.category, PlayerLogCategory.source);
      expect(reload.summary, contains('备用音源'));
      expect(reload.summary, contains('第 2 次'));
      expect(reload.summary, contains('网易云脚本'));
      expect(reload.summary, contains('源站拒绝访问 (403)'));

      final cross = FormattedPlayerLog.parse('跨平台换源：网易云 320k');
      expect(cross.category, PlayerLogCategory.source);
      expect(cross.summary, '已跨平台换到网易云 320k');

      final smart = FormattedPlayerLog.parse('智能换源：网易云/社区脚本 无损');
      expect(smart.category, PlayerLogCategory.source);
      expect(smart.summary, '智能换源：网易云 · 社区脚本 · 无损');
    });

    test('音质：请求档位与实得档位（原文已可读，只做分类）', () {
      final log = FormattedPlayerLog.parse('请求 无损 实得 320k');
      expect(log.category, PlayerLogCategory.quality);
      expect(log.summary, '请求 无损 实得 320k');
    });

    test('自愈：僵死重建续听翻成「自动重启并从 01:33 续播」', () {
      final log = FormattedPlayerLog.parse('僵死重建（第 1 次）续听 93s');
      expect(log.category, PlayerLogCategory.heal);
      expect(log.summary, '播放器无响应，已自动重启并从 01:33 续播');
      expect(log.rawDetail, '僵死重建（第 1 次）续听 93s');

      expect(
        FormattedPlayerLog.parse('重建：取消订阅超时').category,
        PlayerLogCategory.heal,
      );
      expect(
        FormattedPlayerLog.parse('重建：释放旧实例超时').summary,
        contains('释放旧实例超时'),
      );
    });

    test('控制：外来起播 / 点播放 / 点暂停 / 系统自动恢复', () {
      expect(
        FormattedPlayerLog.parse('外来起播已拦（第 2 次）').summary,
        '已拦截其他应用触发的自动播放',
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
        contains('自动恢复'),
      );
    });

    test('异常：断流 / 放弃 / 音频设置失败', () {
      final socket = FormattedPlayerLog.parse(
        '断流 SocketException: Failed host lookup: cdn.example.com',
      );
      expect(socket.category, PlayerLogCategory.error);
      expect(socket.summary, '播放中断：网络连接失败');
      expect(socket.rawDetail, contains('SocketException'));

      final forbidden = FormattedPlayerLog.parse('放弃：HTTP 403');
      expect(forbidden.category, PlayerLogCategory.error);
      expect(forbidden.summary, '已停止重试：源站拒绝访问 (403)');

      final gone = FormattedPlayerLog.parse('放弃：404');
      expect(gone.summary, '已停止重试：音频链接已失效');

      final timeout = FormattedPlayerLog.parse('断流 TimeoutException: 12s');
      expect(timeout.summary, '播放中断：请求超时');

      expect(
        FormattedPlayerLog.parse('音频设置应用失败: equalizer unavailable').category,
        PlayerLogCategory.error,
      );
    });
  });

  // ── 代号与英文报错的通用翻译 ─────────────────────────────────────────────

  group('代号翻译', () {
    test('lx-* 脚本代号 → 平台脚本', () {
      expect(
        FormattedPlayerLog.parse('脚本 lx-wy 取链失败').summary,
        '脚本 网易云脚本 取链失败',
      );
      expect(
        FormattedPlayerLog.parse('脚本 lx-tx 取链失败').summary,
        contains('QQ音乐脚本'),
      );
      expect(
        FormattedPlayerLog.parse('脚本 lx-kg 取链失败').summary,
        contains('酷狗脚本'),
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

    test('原文与通俗说明相同时不产生多余的「原文」按钮', () {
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
