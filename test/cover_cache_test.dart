import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/cover_cache.dart';

/// 造一张纯色 PNG，用来验证落盘时的方图裁切。
Future<Uint8List> _png(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  // 纯色块压出来只有几百字节，会被 CoverCache 的「小于 1KB 判失败」挡掉，
  // 所以撒一层伪随机色块把 PNG 撑到 KB 级。
  for (var i = 0; i < 600; i++) {
    final x = ((i * 37) % w).toDouble();
    final y = ((i * 53) % h).toDouble();
    canvas.drawRect(
      ui.Rect.fromLTWH(x, y, 21, 21),
      ui.Paint()..color = ui.Color(0xFF000000 | ((i * 2654435761) & 0xFFFFFF)),
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    // flutter_test 默认把 HttpClient 换成返回 400 的假实现，这里要真网络。
    HttpOverrides.global = null;
  });

  test('空地址直接放弃，不去碰网络', () async {
    expect(await CoverCache.pathFor(''), isNull);
  });

  test('非 http(s) 地址不当作封面下载', () async {
    expect(await CoverCache.pathFor('file:///tmp/not-a-cover.jpg'), isNull);
    expect(await CoverCache.pathFor('ftp://example.com/a.jpg'), isNull);
  });

  test('能从服务器抓下封面，第二次复用本地文件不再回源', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var hits = 0;
    server.listen((request) async {
      hits++;
      request.response.headers.contentType = ContentType('image', 'jpeg');
      request.response.add(List<int>.filled(4096, 0x41));
      await request.response.close();
    });

    final url = 'http://127.0.0.1:${server.port}/cover.jpg';
    final path = await CoverCache.pathFor(url);
    expect(path, isNotNull);
    expect(await File(path!).length(), 4096);

    final again = await CoverCache.pathFor(url);
    expect(again, path);
    expect(hits, 1, reason: '本地文件已在，不该再回源');

    await server.close(force: true);
  });

  test('竖版封面落盘时中心裁成 512 方图，通知图槽不再被压窄', () async {
    final bytes = await _png(300, 400);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(bytes);
      await request.response.close();
    });

    final url = 'http://${server.address.address}:${server.port}/portrait.png';
    final path = await CoverCache.pathFor(url);
    expect(path, isNotNull);

    final codec = await ui.instantiateImageCodec(
      await File(path!).readAsBytes(),
    );
    final frame = await codec.getNextFrame();
    expect(frame.image.width, 512);
    expect(frame.image.height, 512);

    await server.close(force: true);
  });

  test('已经够方正的小图不重编码，原字节照用', () async {
    final bytes = await _png(200, 200);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(bytes);
      await request.response.close();
    });

    final url = 'http://${server.address.address}:${server.port}/square.png';
    final path = await CoverCache.pathFor(url);
    expect(path, isNotNull);
    expect(await File(path!).length(), bytes.length);

    await server.close(force: true);
  });

  test('服务器返回 404 时放弃，不留下半截文件', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });

    final url = 'http://127.0.0.1:${server.port}/missing.jpg';
    expect(await CoverCache.pathFor(url), isNull);

    await server.close(force: true);
  });
}
