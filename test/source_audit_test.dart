import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/source_audit.dart';

SourceAuditRow _row({
  String groupId = 'wy',
  String group = '网易云',
  String sourceId = 'fake.wy',
  String sourceName = '网易云·假链路',
  String? tier = 'FLAC',
  bool ok = true,
  String? format = 'flac',
  int? bytes = 22020096,
  int? ms = 132,
  String? error,
}) => SourceAuditRow(
  groupId: groupId,
  group: group,
  sourceId: sourceId,
  sourceName: sourceName,
  tier: tier,
  ok: ok,
  format: format,
  bytes: bytes,
  ms: ms,
  error: error,
  sample: '晴天 · 周杰伦 · 269s',
  url: ok ? 'http://fake/1.flac' : null,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('体检报告的行', () {
    test('成功行给「容器 · 体积 · 耗时」，听书行档位是破折号', () {
      final r = _row();
      expect(r.tierText, 'FLAC');
      expect(r.sizeText, '21.0MB');
      expect(r.detailText, 'flac · 21.0MB · 132ms');

      final book = _row(
        tier: null,
        ok: false,
        format: null,
        bytes: null,
        ms: 900,
        error: '试听残片 181KB',
      );
      expect(book.tierText, '—');
      expect(book.sizeText, '');
      expect(book.detailText, '试听残片 181KB');
    });

    test('小文件用 KB，没字节就留空', () {
      expect(_row(bytes: 146000).sizeText, '143KB');
      expect(_row(bytes: null).sizeText, '');
      expect(_row(ok: false, error: null).detailText, '失败');
    });
  });

  group('体检报告', () {
    test('结论计数 / 分组 / 分组成员都按行算', () {
      final rep = SourceAuditReport(
        startedAt: DateTime(2026, 11, 6, 11),
        rows: <SourceAuditRow>[
          _row(),
          _row(
            tier: '320K',
            format: 'mp3',
            bytes: 10831725,
            ok: false,
            error: '档位不符：要的是 320K，回包是 flac',
          ),
          _row(
            groupId: 'echo',
            group: '回声',
            sourceId: 'mekui.signed',
            sourceName: '回声听书·签名口',
            tier: null,
          ),
        ],
        notes: <String>['QQ音乐：搜不到「晴天」的样本曲目'],
      );
      expect(rep.okCount, 2);
      expect(rep.failCount, 1);
      expect(rep.summary, '3 项 · 2 可用 · 1 不可用');
      expect(rep.groups, <String>['wy', 'echo']);
      expect(rep.groupLabel('echo'), '回声');
      expect(rep.rowsOf('wy').length, 2);
      expect(rep.notes.single, contains('QQ音乐'));
    });

    test('JSON 往返不丢字段，也不把空值算成成功', () {
      final rep = SourceAuditReport(
        startedAt: DateTime(2026, 11, 6, 11, 2, 3),
        finishedAt: DateTime(2026, 11, 6, 11, 9, 30),
        complete: true,
        cancelled: false,
        rows: <SourceAuditRow>[
          _row(),
          _row(
            tier: null,
            ok: false,
            format: null,
            bytes: null,
            ms: 2100,
            error: 'LxScriptError(script): unknow error',
          ),
        ],
        notes: <String>['咪咕音乐：搜不到「晴天」的样本曲目（咪咕只有检索结果，没有可播链路）'],
      );

      final back = SourceAuditReport.fromJson(rep.toJson());
      expect(back.complete, isTrue);
      expect(back.cancelled, isFalse);
      expect(back.startedAt, rep.startedAt);
      expect(back.finishedAt, rep.finishedAt);
      expect(back.rows.length, 2);
      expect(back.rows.first.format, 'flac');
      expect(back.rows.first.bytes, 22020096);
      expect(back.rows.first.ms, 132);
      expect(back.rows.first.url, 'http://fake/1.flac');
      expect(back.rows.last.ok, isFalse);
      expect(back.rows.last.tier, isNull);
      expect(back.rows.last.error, contains('unknow error'));
      expect(back.summary, rep.summary);
      expect(back.notes.single, contains('咪咕'));
    });

    test('坏 JSON 也能读成一份空报告，不会抛', () {
      final back = SourceAuditReport.fromJson(<String, dynamic>{
        'rows': null,
        'notes': null,
      });
      expect(back.rows, isEmpty);
      expect(back.summary, '0 项 · 0 可用 · 0 不可用');
      expect(back.startedAt.millisecondsSinceEpoch, 0);
    });
  });

  group('体检服务', () {
    test('每个平台的样本 × 每条认它的链路 × 每档都跑一遍，结果写进报告', () async {
      final router = SourceRouter(
        customSpecs: <SourceSpec>[
          SourceSpec(
            id: 'fake.wy',
            platform: '网易云',
            name: '假链路',
            desc: '假链路',
            seed: 1,
            accepts: (rid) => rid.startsWith('wy:'),
            fetch: (rid) async => 'http://fake/fallback.mp3',
            // 无损系档位回 flac，320K/128K 回 mp3 —— 与探针判据对齐。
            fetchExact: (rid, q) async => SourceLink(
              'http://fake/${q.code}.'
              '${q == MusicQuality.k320 || q == MusicQuality.k128 ? 'mp3' : 'flac'}',
            ),
          ),
        ],
        mediaProbe: (url, headers) async => url.contains('.flac')
            ? const MediaProbe(
                bytes: 22020096,
                format: 'flac',
                sampleRate: 96000,
                bits: 24,
                channels: 2,
              )
            : const MediaProbe(bytes: 10831725, format: 'mp3', bitrate: 320),
      );

      final svc = SourceAuditService(
        musicSearch: (platform, keyword) async =>
            platform == MusicPlatform.netease
            ? <MusicSong>[
                MusicSong(id: 1, name: '晴天', artist: '周杰伦', seconds: 269),
              ]
            : <MusicSong>[],
        bookSearch: (keyword) async => <RemoteBook>[],
      );

      await svc.start(router: router);

      expect(svc.running, isFalse);
      expect(svc.stage, '体检完成');
      expect(svc.progress, 1.0);

      final rep = svc.report!;
      expect(rep.complete, isTrue);
      expect(rep.cancelled, isFalse);
      expect(rep.finishedAt, isNotNull);

      // 网易云五档全跑，且都判定可用（探针按请求档位回对应容器）。
      final wy = rep.rowsOf('wy');
      expect(wy.length, MusicQuality.tiersOf(MusicPlatform.netease).length);
      expect(
        wy.every((r) => r.ok),
        isTrue,
        reason: wy.map((r) => r.detailText).join(' / '),
      );
      expect(
        wy.map((r) => r.tier).toSet(),
        containsAll(<String>['Master', 'Atmos', 'FLAC', '320K', '128K']),
      );

      // 其它平台搜不到样本 → 进 notes，不进 rows。
      expect(rep.notes.any((n) => n.contains('QQ音乐')), isTrue);
      expect(rep.notes.any((n) => n.contains('咪咕音乐')), isTrue);
    });

    test('探针说不行时，报告如实记失败原因', () async {
      final router = SourceRouter(
        customSpecs: <SourceSpec>[
          SourceSpec(
            id: 'fake.tiny',
            platform: '网易云',
            name: '提示片链路',
            desc: 'only 181521 bytes',
            seed: 1,
            accepts: (rid) => rid.startsWith('wy:'),
            fetch: (rid) async => 'http://fake/tiny.mp3',
          ),
        ],
        mediaProbe: (url, headers) async =>
            const MediaProbe(bytes: 181521, format: 'mp3', bitrate: 128),
      );

      final svc = SourceAuditService(
        musicSearch: (platform, keyword) async =>
            platform == MusicPlatform.netease
            ? <MusicSong>[
                MusicSong(id: 1, name: '晴天', artist: '周杰伦', seconds: 269),
              ]
            : <MusicSong>[],
        bookSearch: (keyword) async => <RemoteBook>[],
      );

      await svc.start(router: router);
      final wy = svc.report!.rowsOf('wy');
      expect(wy, isNotEmpty);
      expect(wy.every((r) => !r.ok), isTrue);
      expect(wy.first.detailText, contains('试听残片'));
    });

    test('只拿到地址、量不到字节的行按不可用报（死链不能绿灯）', () async {
      final router = SourceRouter(
        customSpecs: <SourceSpec>[
          SourceSpec(
            id: 'fake.dead',
            platform: '网易云',
            name: '死链',
            desc: '146B html',
            seed: 1,
            accepts: (rid) => rid.startsWith('wy:'),
            fetch: (rid) async => 'http://fake/dead.mp3',
          ),
        ],
        // 探测本身失败（回 null）：播放路径放行，体检必须判「没验证过」。
        mediaProbe: (url, headers) async => null,
      );

      final svc = SourceAuditService(
        musicSearch: (platform, keyword) async =>
            platform == MusicPlatform.netease
            ? <MusicSong>[
                MusicSong(id: 1, name: '晴天', artist: '周杰伦', seconds: 269),
              ]
            : <MusicSong>[],
        bookSearch: (keyword) async => <RemoteBook>[],
      );

      await svc.start(router: router);
      final wy = svc.report!.rowsOf('wy');
      expect(wy, isNotEmpty);
      expect(wy.every((r) => !r.ok), isTrue);
      expect(wy.first.detailText, kUnverifiedReason);
    });

    test('跑同一轮不会叠加第二轮；落盘的报告能再读回来', () async {
      final router = SourceRouter(
        customSpecs: <SourceSpec>[
          SourceSpec(
            id: 'fake.wy',
            platform: '网易云',
            name: '假链路',
            desc: '假链路',
            seed: 1,
            accepts: (rid) => rid.startsWith('wy:'),
            fetch: (rid) async => 'http://fake/a.mp3',
          ),
        ],
        mediaProbe: (url, headers) async =>
            const MediaProbe(bytes: 9000000, format: 'mp3', bitrate: 320),
      );
      Future<List<MusicSong>> one(MusicPlatform p, String k) async =>
          p == MusicPlatform.netease
          ? <MusicSong>[
              MusicSong(id: 1, name: '晴天', artist: '周杰伦', seconds: 269),
            ]
          : <MusicSong>[];

      final svc = SourceAuditService(
        musicSearch: one,
        bookSearch: (k) async => <RemoteBook>[],
      );
      // 连点两次只跑一轮：第二次拿回的是同一个任务句柄。
      final f1 = svc.start(router: router);
      final f2 = svc.start(router: router);
      expect(identical(f1, f2), isTrue);
      await f1;
      final first = svc.report!;

      final again = SourceAuditService(
        musicSearch: one,
        bookSearch: (k) async => <RemoteBook>[],
      );
      await again.load();
      expect(again.report, isNotNull);
      expect(again.report!.summary, first.summary);
      expect(again.hasReport, isTrue);
    });
  });

  group('按体检结果排序', () {
    SourceAuditReport sample() => SourceAuditReport(
      startedAt: DateTime(2026, 11, 6, 12),
      complete: true,
      rows: <SourceAuditRow>[
        // 网易云：内置 A 三档全通、内置 B 只通一档。
        _row(sourceId: 'wy.a', sourceName: '网易云·A', ms: 120),
        _row(sourceId: 'wy.a', sourceName: '网易云·A', tier: '320K', ms: 140),
        _row(sourceId: 'wy.a', sourceName: '网易云·A', tier: '128K', ms: 100),
        _row(sourceId: 'wy.b', sourceName: '网易云·B', ms: 300),
        _row(
          sourceId: 'wy.b',
          sourceName: '网易云·B',
          tier: '320K',
          ok: false,
          error: '档位不符',
        ),
        // 社区脚本：ikun 三档全通，长青一档。
        _row(sourceId: 'lx-ikun', sourceName: 'LX · ikun', ms: 200),
        _row(
          sourceId: 'lx-ikun',
          sourceName: 'LX · ikun',
          tier: '320K',
          ms: 210,
        ),
        _row(
          sourceId: 'lx-ikun',
          sourceName: 'LX · ikun',
          tier: '128K',
          ms: 190,
        ),
        _row(
          sourceId: 'lx-changqing',
          sourceName: 'LX · 长青',
          tier: '128K',
          ms: 800,
        ),
        _row(
          sourceId: 'lx-changqing',
          sourceName: 'LX · 长青',
          ok: false,
          error: '死链',
        ),
      ],
    );

    test('调度单元按成绩排序：LX 在路由器里按平台聚成一条', () {
      final rep = sample();
      final scores = rep.scores;
      final a = scores.firstWhere((s) => s.id == 'wy.a');
      expect(a.ok, 3);
      expect(a.fail, 0);
      expect(a.text, '3/3 可用');
      expect(a.avgMs, 120);
      // 三档全通的排在只通一档的前面。
      final ids = rep.specRanking;
      expect(ids.indexOf('wy.a'), lessThan(ids.indexOf('wy.b')));
      // LX 的平台行只出一条 lx-wy，不会混进脚本自己的 id。
      expect(ids, contains('lx-wy'));
      expect(ids, isNot(contains('lx-changqing')));
      // LX 的散行收敛成 lx-wy 一条（3+1 可用 / 5 行）。
      final lx = scores.firstWhere((s) => s.id == 'lx-wy');
      expect(lx.ok, 4);
      expect(lx.total, 5);
    });

    test('音源成绩一条脚本一行，不并成平台', () {
      final scores = sample().sourceScores;
      expect(
        scores.map((s) => s.id),
        containsAll(<String>['wy.a', 'wy.b', 'lx-ikun', 'lx-changqing']),
      );
      expect(scores.map((s) => s.id), isNot(contains('lx-wy')));
      final ikun = scores.firstWhere((s) => s.id == 'lx-ikun');
      expect(ikun.name, 'ikun');
      expect(ikun.text, '3/3 可用');
      expect(scores.first.id, 'wy.a');
    });

    test('脚本排名剥掉 lx- 前缀，丢掉的脚本排最后', () {
      final rep = sample();
      expect(rep.scriptRanking.first, 'ikun');
      expect(rep.scriptRanking, containsAll(<String>['ikun', 'changqing']));
      expect(rep.scriptRanking.length, 2);
    });

    test('小结一条音源一行，并点出最稳那条', () {
      final rep = sample();
      final lines = rep.summaryLines;
      expect(lines.first, '网易云·A 3/3 可用 · 最快 100 ms');
      expect(lines, contains('ikun 3/3 可用 · 最快 190 ms'));
      expect(lines, contains('长青 1/2 可用 · 最快 800 ms'));
      expect(lines.any((l) => l.startsWith('网易云 ')), isFalse);
      expect(lines.last, '最稳：网易云·A（3/3 可用）');
    });

    test('路由器照体检结果排序，还原后回自动权重', () async {
      SourceSpec spec(String id, int seed) => SourceSpec(
        id: id,
        platform: '网易云',
        name: id,
        desc: id,
        seed: seed,
        accepts: (rid) => rid.startsWith('wy:'),
        fetch: (rid) async => 'http://fake/$id.mp3',
      );
      final router = SourceRouter(
        customSpecs: <SourceSpec>[spec('a', 9), spec('b', 1)],
      );
      // 先按种子：a 在前。
      expect(router.order().first.id, 'a');
      await router.setManualOrder(<String>['b', 'a']);
      expect(router.order().first.id, 'b');
      await router.clearManualOrder();
      expect(router.order().first.id, 'a');
    });
  });
}
