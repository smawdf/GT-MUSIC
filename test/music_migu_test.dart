import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

    test('数字专辑 resourceinfo.do 解析 materialId', () {
      const id = '600927015009001083';
      final body = '{"resource":[{"materialId":"$id","title":"数字专辑"}]}';
      expect(parseMiguDigitalAlbumMaterialId(body), id);
      // 结构不对 / 坏 JSON / 缺 materialId 都回空串，不能误用原 id。
      expect(parseMiguDigitalAlbumMaterialId('{"resource":[]}'), '');
      expect(parseMiguDigitalAlbumMaterialId('{"resource":[{}]}'), '');
      expect(parseMiguDigitalAlbumMaterialId('nope'), '');
    });

    test('缺 contentId 或歌名就跳过；坏 JSON 回空', () {
      expect(
        parseMiguAlbumSongs('{"data":{"songList":[{"songName":"x"}]}}'),
        isEmpty,
      );
      expect(parseMiguPlaylistSongs('nope'), isEmpty);
    });
  });

  group('咪咕歌词', () {
    const info =
        '{"resource":[{"lrcUrl":"http:// lyric.cdn/lrc/1.lrc",'
        '"trcUrl":"http:// lyric.cdn/trc/1.trc"}]}';

    test('resource[0] 的 lrcUrl / trcUrl 提地址并升级成 https', () {
      final urls = parseMiguLyricUrls(info.replaceAll(' ', ''));
      expect(urls.lrcUrl, 'https://lyric.cdn/lrc/1.lrc');
      expect(urls.trcUrl, 'https://lyric.cdn/trc/1.trc');
      expect(
        parseMiguLyricUrls('{"resource":[]}').lrcUrl,
        isEmpty,
      );
    });

    test('lyric() 解析 mg: rid 并按版权号查询，拉正文与译文', () async {
      final http = _LyricHttp((uri) {
        if (uri.path.endsWith('resourceinfo.do')) {
          return _Reply(HttpStatus.ok, info.replaceAll(' ', ''));
        }
        if (uri.path.endsWith('.lrc')) {
          return _Reply(
            HttpStatus.ok,
            '[00:01.00]First line\n[00:03.00]Second line',
          );
        }
        return _Reply(HttpStatus.ok, '[00:01.00]第一句译文');
      });
      final client = MiguMusicClient(client: http);

      final lrc = await client.lyric('mg:C1:CP2');
      final infoUri = http.calls.first;
      expect(
        infoUri.queryParameters['resourceId'],
        'C1',
      );
      expect(infoUri.queryParameters['resourceType'], '2');
      expect(lrc.lines, hasLength(2));
      expect(lrc.lines.first.translation, '第一句译文');
    });

    test('mg::CP 只给版权号时改查 copyrightId 参数', () async {
      final http = _LyricHttp(
        (_) => _Reply(HttpStatus.ok, '{"resource":[]}'),
      );
      final client = MiguMusicClient(client: http);

      expect((await client.lyric('mg::CP7')).isEmpty, isTrue);
      expect(
        http.calls.single.queryParameters['copyrightId'],
        'CP7',
      );
    });

    test('空 lrcUrl 回 Lrc.empty；翻译轨失败不连累主歌词', () async {
      final empty = _LyricHttp(
        (_) => _Reply(HttpStatus.ok, '{"resource":[{}]}'),
      );
      final emptyClient = MiguMusicClient(client: empty);
      expect((await emptyClient.lyric('C1')).isEmpty, isTrue);
      expect(empty.calls, hasLength(1));

      final http = _LyricHttp((uri) {
        if (uri.path.endsWith('resourceinfo.do')) {
          return _Reply(HttpStatus.ok, info.replaceAll(' ', ''));
        }
        if (uri.path.endsWith('.lrc')) {
          return _Reply(HttpStatus.ok, '[00:01.00]主歌词');
        }
        return _Reply(HttpStatus.internalServerError, 'boom');
      });
      final client = MiguMusicClient(client: http);

      final lrc = await client.lyric('C1', copyrightId: 'CP9');
      expect(http.calls.first.queryParameters['resourceId'], 'C1');
      expect(lrc.lines.single.text, '主歌词');
    });
  });
}

class _Reply {
  const _Reply(this.status, this.body);
  final int status;
  final String body;
}

class _LyricHttp implements HttpClient {
  _LyricHttp(this.reply, {List<Uri>? calls}) : calls = calls ?? <Uri>[];
  final _Reply Function(Uri uri) reply;
  final List<Uri> calls;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    calls.add(url);
    return _LyricRequest(reply(url));
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LyricRequest implements HttpClientRequest {
  _LyricRequest(this.reply);
  final _Reply reply;

  @override
  HttpHeaders get headers => _LyricHeaders();

  @override
  Future<HttpClientResponse> close() async => _LyricResponse(reply);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LyricHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _LyricResponse extends Stream<List<int>> implements HttpClientResponse {
  _LyricResponse(this.reply);
  final _Reply reply;

  @override
  int get statusCode => reply.status;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(reply.body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
