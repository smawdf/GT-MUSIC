import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_catalog.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/source_audit.dart';

String rawScript(String name, String author, String body) {
  return '/*!\n * @name ' +
      name +
      '\n * @author ' +
      author +
      '\n * @version 1\n */\n' +
      body;
}

LxScript script(
  String name,
  String author, {
  bool enabled = true,
  String body = 'x',
}) {
  final s = LxScript.parse(rawScript(name, author, body))!;
  return enabled ? s : s.copyWith(enabled: false);
}

void main() {
  group('parseLxCatalog / 免费判定', () {
    test('支持 sources 对象或裸数组，坏条目跳过', () {
      final obj = {
        'sources': [
          {'key': 'a', 'name': '公益A', 'url': 'u1', 'mirror': 'm1'},
          {'name': '', 'url': 'u2'},
          {'name': '无url'},
        ],
      };
      final list = parseLxCatalog(obj);
      expect(list.length, 1);
      expect(list.first.name, '公益A');
      expect(list.first.mirror, 'm1');
      expect(
        parseLxCatalog([
          {'name': 'x', 'url': 'u'},
        ]).length,
        1,
      );
      expect(parseLxCatalog(null), isEmpty);
    });

    test('内置默认目录可解析、全部非付费、带主链和镜像', () {
      final list = parseLxCatalog(jsonDecode(kDefaultLxCatalogJson));
      expect(list, isNotEmpty);
      for (final e in list) {
        expect(e.isFree, isTrue, reason: e.name + ' 被当付费');
        expect(e.url.startsWith('https://'), isTrue);
        expect(e.mirror.contains('gh-proxy'), isTrue);
      }
    });

    test('付费关键词排除，公益/未标注保留，显式 free:false 排除', () {
      expect(lxTextIsPaid('ikun音源[赞助][永久]', ''), isTrue);
      expect(lxTextIsPaid('聆澜音源(赞助版)', ''), isTrue);
      expect(lxTextIsPaid('HYWmusic_公益版', ''), isFalse);
      expect(lxTextIsPaid('随便一个源', ''), isFalse);
      final paid = LxCatalogEntry(key: 'p', name: '赞助版', url: 'u');
      final free = LxCatalogEntry(key: 'f', name: '公益版', url: 'u');
      final off = LxCatalogEntry(key: 'o', name: '公益版', url: 'u', free: false);
      expect(paid.isFree, isFalse);
      expect(free.isFree, isTrue);
      expect(off.isFree, isFalse);
    });
  });

  group('LxSourceSyncService（只动托管脚本，手动的一律不碰）', () {
    final manifest = {
      'sources': [
        {'key': 'a', 'name': '公益A', 'url': 'urlA'},
        {'key': 'b', 'name': '赞助B', 'url': 'urlB'},
        {'key': 'c', 'name': '镜C', 'url': 'bad', 'mirror': 'mirrorC'},
        {'key': 'd', 'name': '大D', 'url': 'big'},
      ],
    };
    final big = 'y' * 500;

    Future<String> fakeFetch(String url) async {
      switch (url) {
        case 'urlA':
          return rawScript('公益A', 'A', 'NEW');
        case 'bad':
          throw Exception('主链失败');
        case 'mirrorC':
          return rawScript('镜C', 'C', 'ok');
        case 'big':
          return rawScript('大D', 'D', big);
        default:
          throw Exception('不该请求 ' + url);
      }
    }

    test('手动同名脚本不覆盖、付费条目不进、主链失败走镜像、超体积跳过', () async {
      final manualA = script('公益A', 'A', enabled: false, body: 'OLD');
      final svc = LxSourceSyncService(fetchText: fakeFetch, maxBytes: 200);
      final out = await svc.sync(
        manifest: manifest,
        installed: <LxScript>[manualA],
      );

      // 手动同名脚本：跳过、原样保留（内容与开关都不动）。
      expect(out.skipped, contains('公益A'));
      final a = out.scripts.firstWhere((s) => s.name == '公益A');
      expect(a.raw.contains('OLD'), isTrue);
      expect(a.enabled, isFalse);
      expect(out.updated, isEmpty);
      // 付费条目 B 不进。
      expect(out.scripts.any((s) => s.name == '赞助B'), isFalse);
      // 镜C 走镜像加进来；大D 超体积跳过。
      expect(out.added, contains('镜C'));
      expect(out.skipped, contains('大D'));
      // 只有「镜C」是这次新拉进来的，进托管集合。
      expect(out.managedIds.length, 1);
    });

    test('托管脚本才会被更新，且保留开关', () async {
      final managedA = script('公益A', 'A', enabled: false, body: 'OLD');
      final svc = LxSourceSyncService(fetchText: fakeFetch, maxBytes: 200);
      final out = await svc.sync(
        manifest: manifest,
        installed: <LxScript>[managedA],
        managedIds: <String>{managedA.id},
      );
      expect(out.updated, contains('公益A'));
      final a = out.scripts.firstWhere((s) => s.name == '公益A');
      expect(a.raw.contains('NEW'), isTrue);
      expect(a.enabled, isFalse);
      expect(out.managedIds, contains(managedA.id));
    });
  });

  group('SourceAuditReport.sourceSiteSummaries + 清理死链', () {
    SourceAuditRow row(
      String platform,
      String sourceId,
      String sourceName,
      String? tier,
      bool ok,
    ) => SourceAuditRow(
      groupId: platform,
      group: platform,
      sourceId: sourceId,
      sourceName: sourceName,
      tier: tier,
      ok: ok,
    );

    test('每个源能解析哪几个站、每站几个音质', () {
      final rep = SourceAuditReport(
        startedAt: DateTime(2026),
        rows: <SourceAuditRow>[
          row('wy', 'lx-A', 'LX · 源A', 'FLAC', true),
          row('wy', 'lx-A', 'LX · 源A', '320K', true),
          row('wy', 'lx-A', 'LX · 源A', 'Master', false),
          row('qq', 'lx-A', 'LX · 源A', 'FLAC', true),
          row('kg', 'lx-B', 'LX · 源B', 'FLAC', false),
        ],
      );
      final m = rep.sourceSiteSummaries;
      expect(m.length, 2);
      final a = m.first;
      expect(a.sourceId, 'lx-A');
      expect(a.sites, 2);
      expect(a.okTiers, 3);
      final wy = a.platforms.firstWhere((p) => p.platformId == 'wy');
      expect(wy.ok, 2);
      expect(wy.total, 3);
      expect(wy.okTiers, <String>['FLAC', '320K']);
      final b = m.firstWhere((x) => x.sourceId == 'lx-B');
      expect(b.sites, 0);
    });

    test('只清托管脚本里的死链，手动脚本不动', () {
      final managed = script('托管源', 'A');
      final manual = script('手来源', 'B');
      final rep = SourceAuditReport(
        startedAt: DateTime(2026),
        rows: <SourceAuditRow>[
          row('wy', 'lx-' + managed.id, 'LX · 托管源', 'FLAC', false),
          row('wy', 'lx-' + manual.id, 'LX · 手来源', 'FLAC', false),
        ],
      );
      final svc = SourceAuditService();
      final dead = svc.deadLxScripts(
        <LxScript>[managed, manual],
        report: rep,
        managedIds: <String>{managed.id},
      );
      expect(dead.map((s) => s.name), <String>['托管源']);
      final kept = svc.pruneDeadLxScripts(
        <LxScript>[managed, manual],
        report: rep,
        managedIds: <String>{managed.id},
      );
      expect(kept.map((s) => s.name), <String>['手来源']);
    });
  });
}
