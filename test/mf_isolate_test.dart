import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/mf_isolate.dart';

void main() {
  final hasQuickJs = Platform.isWindows && File('quickjs_c_bridge.dll').existsSync();

  test('MfIsolateWorker 在独立后台 Isolate 跑通 QuickJS validate / search / collection / media', () async {
    final preload = File('assets/mf/mf-preload.js').readAsStringSync();
    final worker = MfIsolateWorker(
      maxActiveSandboxes: 2,
      preload: preload,
    );
    addTearDown(worker.dispose);

    const js = r'''
module.exports = {
  platform: 'isolate-book',
  version: '1.0.0',
  author: 'tester',
  supportedSearchType: ['album'],
  async search(query, page, type) {
    return {
      isEnd: true,
      data: [{ id: 'a1', title: '凡人-' + query, artist: '大灰狼', worksNum: 2 }]
    };
  },
  async getAlbumInfo(album, page) {
    return {
      isEnd: true,
      musicList: [{ id: 't1', title: '第1集', duration: 120 }]
    };
  },
  async getMediaSource(item, quality) {
    return {
      url: 'https://cdn.example.com/' + item.id + '.mp3',
      headers: { Referer: 'https://example.com/' }
    };
  }
};
''';

    final meta = await worker.validatePlugin(js);
    expect(meta.platform, 'isolate-book');
    expect(meta.version, '1.0.0');

    final searched = await worker.search(
      pluginId: 'p1',
      code: js,
      userVariables: const <String, String>{},
      keyword: '修仙',
    );
    expect(searched.searchType, 'album');
    expect(searched.page.data.single['title'], '凡人-修仙');

    final col = await worker.loadCollection(
      pluginId: 'p1',
      code: js,
      userVariables: const <String, String>{},
      kind: 'a',
      item: searched.page.data.single,
    );
    expect(col.musicList.single['title'], '第1集');

    final src = await worker.getMediaSource(
      pluginId: 'p1',
      code: js,
      userVariables: const <String, String>{},
      item: col.musicList.single,
    );
    expect(src.url, 'https://cdn.example.com/t1.mp3');
    expect(src.effectiveHeaders['Referer'], 'https://example.com/');

    // 并发搜 4 个插件超过 maxActiveSandboxes=2 时，在途沙箱绝不被中途杀掉。
    final results = await Future.wait(
      List<Future<Object>>.generate(4, (i) {
        return worker.search(
          pluginId: 'bulk-$i',
          code: js,
          userVariables: const <String, String>{},
          keyword: 'k$i',
        );
      }),
    );
    expect(results, hasLength(4));
  }, skip: hasQuickJs ? false : 'quickjs_c_bridge.dll 不可用');
}
