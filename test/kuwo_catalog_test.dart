import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/kuwo_catalog.dart';
import 'package:gt_listen/remote_catalog.dart';

/// 酷我 r.s 返回的是单引号 JSON，标准 jsonDecode 会炸。
/// 这里用真实响应片段当样本，验证宽松解码 + 按专辑聚合集表。
const _albumBody = r"""{'SHOW':'3','TOTAL':'3','PN':'0','RN':'3',
'albumlist':[{'albumid':'105284833','name':'白眉大侠&nbsp;|&nbsp;单田芳经典',
'musiccnt':'320','artist':'单田芳','pic':'http://img.example/a.jpg',
'info':'单田芳经典评书'},
{'albumid':'22138514','name':'《三侠剑》','musiccnt':'120','artist':'时代文化',
'pic':'http://img.example/b.jpg','info':''},
{'albumid':'0','name':'','musiccnt':'0','artist':'','pic':'','info':''}]}""";

const _songBody = r"""{'TOTAL':'4','abslist':[
{'MUSICRID':'MUSIC_659558439','SONGNAME':'白眉大侠-107&nbsp;(口白)',
'ALBUM':'白眉大侠&nbsp;|&nbsp;单田芳经典','ALBUMID':'105284833','DURATION':'1783'},
{'MUSICRID':'MUSIC_659560932','SONGNAME':'白眉大侠-073&nbsp;(口白)',
'ALBUM':'白眉大侠&nbsp;|&nbsp;单田芳经典','ALBUMID':'105284833','DURATION':'1415'},
{'MUSICRID':'MUSIC_659560932','SONGNAME':'白眉大侠-073&nbsp;(口白)',
'ALBUM':'白眉大侠&nbsp;|&nbsp;单田芳经典','ALBUMID':'105284833','DURATION':'1415'},
{'MUSICRID':'MUSIC_999','SONGNAME':'别的书-1',
'ALBUM':'别的书','ALBUMID':'777','DURATION':'60'}]}""";

void main() {
  // decodeLoose 是纯静态逻辑，不需要 Binding；但 RemoteBook 构造不碰平台通道。
  test('单引号 JSON 能被宽松解析成标准 Map', () {
    final map = KuwoCatalog.decodeLoose(_albumBody);
    expect(map['TOTAL'], '3');
    final list = map['albumlist'] as List;
    expect(list.length, 3);
    expect((list.first as Map)['albumid'], '105284833');
  });

  test('标准双引号 JSON 仍然走原路径', () {
    final map = KuwoCatalog.decodeLoose('{"TOTAL":"1","abslist":[]}');
    expect(map['TOTAL'], '1');
  });

  test('集表按专辑聚合：过滤无关专辑、去掉 MUSIC_ 前缀、去重、按集号排序', () {
    final rows = (KuwoCatalog.decodeLoose(_songBody)['abslist'] as List)
        .whereType<Map>()
        .map(
          (r) => {
            'musicId': '${r['MUSICRID']}',
            'name': '${r['SONGNAME']}',
            'albumId': '${r['ALBUMID']}',
            'album': '${r['ALBUM']}',
            'duration': '${r['DURATION']}',
          },
        )
        .toList();
    const book = RemoteBook(
      id: '105284833',
      title: '白眉大侠',
      artist: '单田芳',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      sourceId: RemoteBook.kuwo,
      episodeCount: 320,
    );
    final eps = KuwoCatalog.pickEpisodes(rows, book);
    expect(eps.length, 2, reason: '重复的那条要去掉，别的专辑要滤掉');
    expect(eps.map((e) => e['rid']).toList(), ['659560932', '659558439']);
    expect(eps.first['index'], 1);
    expect(eps.first['duration'], 1415);
  });

  test('albumid 一条都对不上时退回「专辑名包含书名」', () {
    final rows = [
      {
        'musicId': 'MUSIC_1',
        'name': '白眉大侠-1',
        'albumId': '111',
        'album': '白眉大侠 | 单田芳经典',
        'duration': '60',
      },
    ];
    const book = RemoteBook(
      id: 'no-such-album',
      title: '白眉大侠',
      artist: '单田芳',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      sourceId: RemoteBook.kuwo,
    );
    final eps = KuwoCatalog.pickEpisodes(rows, book);
    expect(eps.length, 1);
    expect(eps.first['rid'], '1');
  });

  test('酷我的 localId 用 k 前缀，和回声的 e 前缀分开', () {
    const echo = RemoteBook(
      id: '331',
      title: '三侠剑',
      artist: '单田芳',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
    );
    const kuwo = RemoteBook(
      id: '331',
      title: '三侠剑',
      artist: '单田芳',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      sourceId: RemoteBook.kuwo,
    );
    expect(echo.localId, 'e331');
    expect(kuwo.localId, 'k331');
    expect(kuwo.sourceLabel, '酷我');
    expect(echo.sourceLabel, '回声');
  });

  test('酷我听书的 localId 用 t 前缀，源标记单独显示', () {
    const ts = RemoteBook(
      id: '102911',
      title: '单田芳：乱世枭雄',
      artist: '鞍山广播评书&单田芳',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      sourceId: RemoteBook.kuwoTs,
      episodeCount: 300,
    );
    expect(ts.localId, 't102911');
    expect(ts.sourceLabel, '酷我听书');
  });

  // 真实响应片段：tingshu 搜索是标准双引号 JSON，字段名和音乐站完全不同。
  const tsSearchJson = r"""{"code":200,"msg":"成功","data":{"total":"251","data":[
{"albumId":"102911","albumName":"单田芳：乱世枭雄(300回)",
"coverImg":"http://img3.sycdn.kuwo.cn/a.jpg","title":"从东北王说近代史",
"artistName":"鞍山广播评书&单田芳","songTotal":"300","vip":0},
{"albumId":"","albumName":"","coverImg":"","title":"","artistName":"","songTotal":"0"}]}}""";

  test('听书搜索映射：取 albumName/artistName/songTotal，丢掉空 albumId', () {
    final books = KuwoCatalog.parseTingshuAlbums(
      KuwoCatalog.decodeLoose(tsSearchJson),
    );
    expect(books.length, 1, reason: 'albumId 为空的那条要滤掉');
    final b = books.first;
    expect(b.id, '102911');
    expect(b.title, '单田芳：乱世枭雄(300回)');
    expect(b.artist, '鞍山广播评书、单田芳', reason: '源站的分隔符在数据入口就清干净');
    expect(b.episodeCount, 300);
    expect(b.sourceId, RemoteBook.kuwoTs);
  });

  const tsAlbumJson = r"""{"albumid":"102911","songnum":"300","musiclist":[
{"musicrid":"700791","name":"【免费】乱世枭雄0001","duration":"1535"},
{"musicrid":"MUSIC_700792","name":"乱世枭雄 0002","duration":"1500"}]}""";

  test('听书集表映射：musicrid 去 MUSIC_ 前缀、顺序不动、时长转 int', () {
    final rows = KuwoCatalog.parseTingshuTracks(
      KuwoCatalog.decodeLoose(tsAlbumJson),
    );
    expect(rows.map((r) => r['rid']).toList(), ['700791', '700792']);
    expect(rows.first['name'], '【免费】乱世枭雄0001');
    expect(rows.first['duration'], 1535);
  });
}
