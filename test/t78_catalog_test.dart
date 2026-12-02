import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/t78_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('T78Catalog.parseRid', () {
    test('解出 bookId/page/ep', () {
      final p = T78Catalog.parseRid('t78:21033:0:92')!;
      expect(p.bookId, '21033');
      expect(p.page, 0);
      expect(p.ep, 92);
    });

    test('前缀不对或段数不对返回 null', () {
      expect(T78Catalog.parseRid('21033:0:92'), isNull);
      expect(T78Catalog.parseRid('t78:21033:0'), isNull);
      expect(T78Catalog.parseRid('t78:abc:0:1'), isNull);
    });
  });

  group('T78Catalog.parseRssItems', () {
    const xml = '''
<rss><channel>
<item>
  <title><![CDATA[三国演义]]></title>
  <link>https://www.ting78.com/mp3/15199.html</link>
  <author><![CDATA[单田芳]]></author>
</item>
<item>
  <title><![CDATA[白眉大侠]]></title>
  <link>https://www.ting78.com/mp3/5466.html</link>
  <author><![CDATA[单田芳]]></author>
</item>
</channel></rss>
''';

    test('抽出书名/播音/bookId', () {
      final rows = T78Catalog.parseRssItems(xml);
      expect(rows.length, 2);
      expect(rows[0].id, '15199');
      expect(rows[0].title, '三国演义');
      expect(rows[0].author, '单田芳');
      expect(rows[1].id, '5466');
    });

    test('作者名解码十进制和十六进制字符实体，不显示编码', () {
      for (final sample in const {
        '凤一&#160;&#160;': '凤一',
        '凤一&#xA0;&#XA0;': '凤一',
        '随缘&#8226;珍重': '随缘•珍重',
        '&#x5355;&#x7530;&#x82B3;': '单田芳',
        '凤一&amp;#160;': '凤一',
      }.entries) {
        final rows = T78Catalog.parseRssItems(
          xml.replaceAll('单田芳', sample.key),
        );
        expect(rows.first.author, sample.value, reason: sample.key);
      }
    });
  });

  test('随包听书索引中的作者编码在搜索前解码', () async {
    await T78Catalog.loadBundledIndex();
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final catalog = T78Catalog(client);
    for (final sample in const [
      (id: '21007', title: '大相师', artist: '凤一'),
      (id: '20999', title: '天师出山', artist: '凤洋'),
      (id: '13926', title: '天阿降临', artist: '夜小诗'),
      (id: '20978', title: '王者荣耀之无敌逆天外挂', artist: '佚名'),
      (id: '1400', title: '仙武帝尊', artist: '文滔'),
      (id: '20933', title: '吞天至尊', artist: '最爱克制'),
      (id: '6426', title: '都市逍遥客', artist: '随缘•珍重'),
    ]) {
      final rows = await catalog.search(sample.title);
      final book = rows.singleWhere((book) => book.id == sample.id);
      expect(book.artist, sample.artist, reason: sample.title);
    }
  });

  group('T78Catalog.parseDetail', () {
    const html = '''
<html><body>
<h1 class="style-title">最狂战神</h1>
<p class="f-gray">最狂战神作者：<a href="/author/1">竟然先生</a>&nbsp;，由<a href="/boyin/2">我本王少</a>&nbsp;播音。</p>
<img src="/uploads/allimg/230115/13913a96b3f3af95.jpg" alt="最狂战神">
<ul>
<li><a href="/play/21033-0-0.html" class="style-btn">开始收听</a></li>
<li><a title="001 战王归来，只为复仇！" href="/play/21033-0-0.html" target="_self">001 战王归来，只为复仇！</a></li>
<li><a title="002 一月之后，都来下跪！" href="/play/21033-0-1.html" target="_self">002 一月之后，都来下跪！</a></li>
<li><a title="003 英雄迟来，负卿三年！" href="/play/21033-0-2.html" target="_self">003 英雄迟来，负卿三年！</a></li>
</ul>
</body></html>
''';

    test('标题/播音/封面/集表', () {
      final d = T78Catalog.parseDetail(html, '21033');
      expect(d.title, '最狂战神');
      expect(d.artist, '我本王少');
      expect(
        d.cover,
        'https://www.ting78.com/uploads/allimg/230115/13913a96b3f3af95.jpg',
      );
      expect(d.episodes.length, 3);
      expect(d.episodes.first['rid'], 't78:21033:0:0');
      expect(d.episodes.first['name'], '001 战王归来，只为复仇！');
      expect(d.episodes[2]['rid'], 't78:21033:0:2');
    });

    test('详情页的播音者同样解码，不把编码重新带回作者行', () {
      final detail = T78Catalog.parseDetail(
        html.replaceAll('我本王少', '我本王少&#160;&#xA0;'),
        '21033',
      );
      expect(detail.artist, '我本王少');
    });
  });

  group('RemoteBook.t78 映射', () {
    test('localId 用 x 前缀，界面标七八听书', () {
      const b = RemoteBook(
        id: '16907',
        title: '三国演义',
        artist: '某主播',
        author: '',
        cover: '',
        desc: '',
        categoryId: '',
        sourceId: RemoteBook.t78,
      );
      expect(b.localId, 'x16907');
      expect(b.sourceLabel, '七八听书');
      expect(RemoteBook.sourceOfLocalId('x16907'), RemoteBook.t78);
    });
  });

  group('T78Catalog.mediaUrlOf', () {
    test('抓第一条 m4a', () {
      const page = '''
<div id="jp_audio_0"></div>
<script>var url = "https://aod.cos.tx.xmcdn.com/storages/d3d7-audiofreehighqps/92/E0/CKwRIJIEi65IAH1LQACzgfSo-aacv2-48K.m4a";</script>
''';
      expect(
        T78Catalog.mediaUrlOf(page),
        'https://aod.cos.tx.xmcdn.com/storages/d3d7-audiofreehighqps/92/E0/CKwRIJIEi65IAH1LQACzgfSo-aacv2-48K.m4a',
      );
    });

    test('没有音频返回 null', () {
      expect(T78Catalog.mediaUrlOf('<html>nothing</html>'), isNull);
    });
  });
}
