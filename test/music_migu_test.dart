import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_migu.dart';
import 'package:gt_listen/music_platform.dart';

void main() {
  group('咪咕详情解析', () {
    test('专辑曲目：data.songList，封面取 albumImgs', () {
      final songs = parseMiguAlbumSongs(
        '{"code":"000000","data":{"songList":[{"songId":"1143501713",'
        '"contentId":"[ID]","copyrightId":"69075000319",'
        '"songName":"即兴曲","singer":"周杰伦","album":"即兴曲",'
        '"albumImgs":[{"img":"/data/oss/a.webp"}]}]}}',
      );
      final s = songs.single;
      expect(s.name, '即兴曲');
      expect(s.artist, '周杰伦');
      expect(s.source, MusicPlatform.migu);
      expect(s.rid, 'mg:[ID]:69075000319');
      expect(s.cover, 'https://d.musicapp.migu.cn/data/oss/a.webp');
    });

    test('歌单曲目：duration / audioFormats / singerList / img1', () {
      final songs = parseMiguPlaylistSongs(
        '{"code":"000000","data":{"songList":[{"songId":"6603",'
        '"contentId":"[ID]","copyrightId":"63480207146","songName":"知足",'
        '"duration":256,"album":"知足","img1":"/data/oss/b.jpg",'
        '"singerList":[{"name":"五月天"},{"name":"阿信"}],'
        '"audioFormats":[{"formatType":"PQ"},{"formatType":"SQ"}]}]}}',
      );
      final s = songs.single;
      expect(s.name, '知足');
      expect(s.artist, '五月天 / 阿信');
      expect(s.seconds, 256);
      expect(s.quality, '无损');
      expect(s.cover, 'https://d.musicapp.migu.cn/data/oss/b.jpg');
    });

    test('缺 contentId 或歌名就跳过；坏 JSON 回空', () {
      expect(
        parseMiguAlbumSongs('{"data":{"songList":[{"songName":"x"}]}}'),
        isEmpty,
      );
      expect(parseMiguPlaylistSongs('nope'), isEmpty);
    });
  });
}
