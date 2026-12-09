// 档位一致性判据的行为契约：认得出就较真，认不出就放行（宁可漏杀，不可错杀）。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/source.dart';

/// 34 字节的 FLAC 头：'fLaC' + STREAMINFO 块头 + 采样参数打包在 [18..21]。
Uint8List flacHead({
  required int sampleRate,
  required int bits,
  required int channels,
}) {
  final head = Uint8List(34);
  head[0] = 0x66;
  head[1] = 0x4C;
  head[2] = 0x61;
  head[3] = 0x43;
  head[4] = 0x00;
  head[5] = 0x00;
  head[6] = 0x00;
  head[7] = 0x22;
  head[18] = (sampleRate >> 12) & 0xFF;
  head[19] = (sampleRate >> 4) & 0xFF;
  head[20] =
      ((sampleRate & 0x0F) << 4) |
      (((channels - 1) & 0x07) << 1) |
      (((bits - 1) >> 4) & 0x01);
  head[21] = ((bits - 1) & 0x0F) << 4;
  return head;
}

/// 裸 MPEG1 Layer III 帧头：0xFF 0xFB 0x90 0x00 = MPEG1/L3/128kbps/44.1kHz。
Uint8List mp3Head128() =>
    Uint8List.fromList(<int>[0xFF, 0xFB, 0x90, 0x00, 0, 0, 0, 0]);

/// 带头 ID3v2 的 mp3：真正的帧头要跳过 10+size 的标签才找得到。
Uint8List mp3WithId3(int tagBytes) {
  final head = Uint8List(10 + tagBytes + 8);
  head[0] = 0x49; // 'I'
  head[1] = 0x44; // 'D'
  head[2] = 0x33; // '3'
  head[3] = 0x03;
  // syncsafe size：每字节只用低 7 位
  head[6] = (tagBytes >> 21) & 0x7F;
  head[7] = (tagBytes >> 14) & 0x7F;
  head[8] = (tagBytes >> 7) & 0x7F;
  head[9] = tagBytes & 0x7F;
  final at = 10 + tagBytes;
  head[at] = 0xFF;
  head[at + 1] = 0xFB;
  head[at + 2] = 0x90;
  head[at + 3] = 0x00;
  return head;
}

Uint8List m4aHead() => Uint8List.fromList(<int>[
  0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70, // ....ftyp
  0x4D, 0x34, 0x41, 0x20,
]);

void main() {
  test('FLAC 头认得出采样率/位深/声道', () {
    final p = SourceRouter.parseMediaHead(
      flacHead(sampleRate: 96000, bits: 24, channels: 2),
      45000000,
    );
    expect(p.format, 'flac');
    expect(p.sampleRate, 96000);
    expect(p.bits, 24);
    expect(p.channels, 2);
    expect(p.bytes, 45000000);
  });

  test('MP3 帧头认得出码率，带 ID3v2 也能跳过', () {
    final bare = SourceRouter.parseMediaHead(mp3Head128(), 4400000);
    expect(bare.format, 'mp3');
    expect(bare.bitrate, 128);

    final tagged = SourceRouter.parseMediaHead(mp3WithId3(300), 4400000);
    expect(tagged.format, 'mp3');
    expect(tagged.bitrate, 128);
  });

  test('m4a 认得出容器但拿不到码率', () {
    final p = SourceRouter.parseMediaHead(m4aHead(), 8000000);
    expect(p.format, 'm4a');
    expect(p.bitrate, isNull);
  });

  test('认不出来的回包：format 为 null，且一律放行', () {
    final p = SourceRouter.parseMediaHead(
      Uint8List.fromList('<html>403 Forbidden</html>'.codeUnits),
      146,
    );
    expect(p.format, isNull);
    expect(describeTierMismatch(MusicQuality.master, p), isNull);
    expect(describeTierMismatch(MusicQuality.k320, p), isNull);
  });

  test('母带：24bit/192k 通过，16bit/44.1k 判不符', () {
    final good = SourceRouter.parseMediaHead(
      flacHead(sampleRate: 192000, bits: 24, channels: 2),
      118834452,
    );
    expect(describeTierMismatch(MusicQuality.master, good), isNull);

    final bad = SourceRouter.parseMediaHead(
      flacHead(sampleRate: 44100, bits: 16, channels: 2),
      21000000,
    );
    expect(describeTierMismatch(MusicQuality.master, bad), contains('Master'));
  });

  test('24Bit / Hi-Res 要 24bit；FLAC 只要求无损容器', () {
    final f16 = SourceRouter.parseMediaHead(
      flacHead(sampleRate: 44100, bits: 16, channels: 2),
      21000000,
    );
    expect(describeTierMismatch(MusicQuality.flac, f16), isNull);
    expect(describeTierMismatch(MusicQuality.flac24bit, f16), isNotNull);
    expect(describeTierMismatch(MusicQuality.hires, f16), isNotNull);

    final f24 = SourceRouter.parseMediaHead(
      flacHead(sampleRate: 48000, bits: 24, channels: 2),
      47000000,
    );
    expect(describeTierMismatch(MusicQuality.flac24bit, f24), isNull);
  });

  test('320K 拿到 128kbps mp3 判不符；128K 放行', () {
    final p = SourceRouter.parseMediaHead(mp3Head128(), 4400000);
    expect(describeTierMismatch(MusicQuality.k320, p), contains('128kbps'));
    expect(describeTierMismatch(MusicQuality.k128, p), isNull);
  });

  test('请求无损却给 mp3：判不符且文案点明「无损」', () {
    final p = SourceRouter.parseMediaHead(mp3Head128(), 4400000);
    expect(describeTierMismatch(MusicQuality.flac, p), contains('无损'));
  });

  test('320K 拿到 m4a：放行（码率问不到，不硬拦）', () {
    final p = SourceRouter.parseMediaHead(m4aHead(), 8000000);
    expect(describeTierMismatch(MusicQuality.k320, p), isNull);
    expect(describeTierMismatch(MusicQuality.k128, p), isNull);
  });

  // ── 全景声判据回归：多声道 FLAC / E-AC-3 m4a 都要认，假立体声不许蒙混 ──
  test('16bit/44.1k/6ch FLAC 是真全景声：校验通过且实测档位就是 atmos', () {
    final p = SourceRouter.parseMediaHead(
      flacHead(sampleRate: 44100, bits: 16, channels: 6),
      30000000,
    );
    expect(describeTierMismatch(MusicQuality.atmos, p), isNull);
    expect(measuredQualityOf(p, MusicQuality.atmos), MusicQuality.atmos);
  });

  test('Dolby Atmos 的 m4a 容器：校验通过且实测档位就是 atmos', () {
    final p = SourceRouter.parseMediaHead(m4aHead(), 8000000);
    expect(describeTierMismatch(MusicQuality.atmos, p), isNull);
    expect(measuredQualityOf(p, MusicQuality.atmos), MusicQuality.atmos);
  });

  test('16bit/44.1k/2ch FLAC 冒充全景声：实测档位打回 flac', () {
    final p = SourceRouter.parseMediaHead(
      flacHead(sampleRate: 44100, bits: 16, channels: 2),
      21000000,
    );
    expect(measuredQualityOf(p, MusicQuality.atmos), MusicQuality.flac);
  });

  test('24bit/96k/2ch FLAC：请求 hires 不吹成 master，请求 master 才认 master', () {
    final p = SourceRouter.parseMediaHead(
      flacHead(sampleRate: 96000, bits: 24, channels: 2),
      47000000,
    );
    expect(measuredQualityOf(p, MusicQuality.hires), MusicQuality.hires);
    expect(measuredQualityOf(p, MusicQuality.master), MusicQuality.master);
  });

  test('24bit/192k/2ch FLAC：请求 hires 也按 master 认', () {
    final p = SourceRouter.parseMediaHead(
      flacHead(sampleRate: 192000, bits: 24, channels: 2),
      118834452,
    );
    expect(measuredQualityOf(p, MusicQuality.hires), MusicQuality.master);
  });

  test('24bit/48k/2ch FLAC：hires 请求放行，master 请求打回 flac24bit', () {
    final p = SourceRouter.parseMediaHead(
      flacHead(sampleRate: 48000, bits: 24, channels: 2),
      30000000,
    );
    expect(measuredQualityOf(p, MusicQuality.hires), MusicQuality.hires);
    expect(measuredQualityOf(p, MusicQuality.master), MusicQuality.flac24bit);
  });
}
