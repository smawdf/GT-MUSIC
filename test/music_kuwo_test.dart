import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_kuwo.dart';
import 'package:gt_listen/music_platform.dart';

void main() {
  group('酷我详情解析', () {
    test('歌单：标准 JSON musiclist', () {
      final songs = parseKuwoPlaylistSongs(
        '{"musiclist":[{"id":"226543302","name":"最伟大的作品",'
        '"artist":"周杰伦","album":"最伟大的作品","duration":"244",'
        '"albumpic":"http://img2.kuwo.cn/a.jpg",'
        '"formats":"MP3128|MP3H|ALFLAC|ZPLY"}]}',
      );
      expect(songs, hasLength(1));
      final s = songs.single;
      expect(s.name, '最伟大的作品');
      expect(s.artist, '周杰伦');
      expect(s.album, '最伟大的作品');
      expect(s.seconds, 244);
      expect(s.rid, '226543302');
      expect(s.source, MusicPlatform.kuwo);
      expect(s.quality, '母带');
      expect(s.cover, 'https://img2.kuwo.cn/a.jpg');
    });

    test('歌手：单引号 JS，musicrid 与 img 都要认', () {
      final songs = parseKuwoJsSongs(
        "{'artist':'周杰伦','musiclist':[{'name':'晴天','musicrid':'228908',"
        "'artist':'周杰伦','album':'叶惠美','duration':'269',"
        "'img':'http://img3.sycdn.kuwo.cn/w.jpg',"
        "'formats':'MP3H|ALFLAC|ZPLY'}]}",
      );
      final s = songs.single;
      expect(s.name, '晴天');
      expect(s.rid, '228908');
      expect(s.album, '叶惠美');
      expect(s.quality, '母带');
      // 酷我老图床 sycdn 只有 http，https 的域名解析不了，主机必须搬到 kuwo.cn。
      expect(s.cover, 'https://img3.kuwo.cn/w.jpg');
    });

    test('专辑：没有单曲封面时用专辑图兜底，&nbsp; 还原成空格', () {
      final songs = parseKuwoAlbumSongs(
        "{'img':'http://img1.kuwo.cn/album.jpg','musiclist':["
        "{'name':'即兴曲','id':'476991828','artist':'周杰伦&nbsp;',"
        "'duration':'99','formats':'MP3128'}]}",
        albumName: '即兴曲',
      );
      final s = songs.single;
      expect(s.album, '即兴曲');
      expect(s.artist, '周杰伦');
      expect(s.quality, '128K');
      expect(s.cover, 'https://img1.kuwo.cn/album.jpg');
    });

    test('专辑：单曲 pic 为相对路径（120/...）时补全域名并升到 500', () {
      final songs = parseKuwoAlbumSongs(
        "{'hts_img':'https://img4.kuwo.cn/star/albumcover/240/a.jpg','musiclist':["
        "{'name':'即兴曲','id':'476991828','pic':'120/s4s47/67/2873018311.jpg'}]}",
      );
      expect(
        songs.single.cover,
        'https://img4.kuwo.cn/star/albumcover/500/s4s47/67/2873018311.jpg',
      );
    });

    test('结构不对回空表，不抛', () {
      expect(parseKuwoPlaylistSongs('{}'), isEmpty);
      expect(parseKuwoJsSongs('not json'), isEmpty);
      expect(parseKuwoAlbumSongs(''), isEmpty);
    });
  });
}
