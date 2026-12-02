import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/bili.dart';
import 'package:gt_listen/source.dart';

void main() {
  test('SourceException 默认按 parse 记权重', () {
    const e = SourceException('字段缺了');
    expect(e.kind, SourceErrorKind.parse);
    expect(e.kind.countsAsFailure, isTrue);
  });

  test('只有真结论记进权重，风控与网络抖动不记', () {
    expect(SourceErrorKind.parse.countsAsFailure, isTrue);
    expect(SourceErrorKind.invalidUrl.countsAsFailure, isTrue);
    expect(SourceErrorKind.copyright.countsAsFailure, isTrue);
    expect(SourceErrorKind.riskControl.countsAsFailure, isFalse);
    expect(SourceErrorKind.network.countsAsFailure, isFalse);
  });

  group('classifyResolveError', () {
    test('SourceException 保留自带的 kind', () {
      const e = SourceException('残片', kind: SourceErrorKind.invalidUrl);
      expect(classifyResolveError(e), SourceErrorKind.invalidUrl);
    });

    test('B 站风控异常不算链路坏', () {
      const risk = BiliException('接口 -352: 风控', risk: true);
      expect(classifyResolveError(risk), SourceErrorKind.riskControl);
      const parse = BiliException('返回的不是 JSON 对象');
      expect(classifyResolveError(parse), SourceErrorKind.parse);
    });

    test('网络层异常归 network', () {
      expect(
        classifyResolveError(const SocketException('断网')),
        SourceErrorKind.network,
      );
      expect(
        classifyResolveError(TimeoutException('超时')),
        SourceErrorKind.network,
      );
    });
  });

  group('classifyPlaybackError', () {
    test('HTTP 403 / 412 当风控处理', () {
      expect(
        classifyPlaybackError(Exception('Response code: 403')),
        SourceErrorKind.riskControl,
      );
      expect(
        classifyPlaybackError('Response code: 412'),
        SourceErrorKind.riskControl,
      );
    });

    test('404 是地址真的没了', () {
      expect(
        classifyPlaybackError(Exception('Response code: 404')),
        SourceErrorKind.invalidUrl,
      );
    });

    test('连接中断归 network，其余归 parse', () {
      expect(
        classifyPlaybackError(Exception('Connection closed')),
        SourceErrorKind.network,
      );
      expect(
        classifyPlaybackError(Exception('Unsupported format')),
        SourceErrorKind.parse,
      );
    });
  });
}
