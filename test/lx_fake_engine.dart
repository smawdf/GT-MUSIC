import 'dart:convert';

import 'package:gt_listen/lx_sandbox.dart';

/// 记账用的假引擎：把宿主发进来的指令当消息处理，并按配置回话。
///
/// 这里不跑 JS —— 协议层的行为在 lx_sandbox_test 里已经验过，用它的文件关心的是
/// 「多条脚本、多档退让、错误翻译、试跑」，所以引擎只要会说话就够了。
final class FakeEngine implements LxEngine {
  FakeEngine({
    this.sources = const <String, Object?>{
      'wy': {
        'actions': ['musicUrl'],
        'qualitys': ['128k', '320k', 'flac', 'master'],
      },
    },
    this.mode = 'ok',
    this.servedType,
    this.failOn = const <String>{},
    this.httpRequestMode = false,
    this.httpTimeoutMs,
  });

  final Map<String, Object?> sources;
  final String mode;
  final String? servedType;
  final Set<String> failOn;

  /// true = 脚本先发一次 HTTP 再给直链；false = 直接给直链。
  final bool httpRequestMode;
  /// 脚本显式写的 HTTP 超时（毫秒）。null = 不写，由沙箱按调用方预算兜底。
  final int? httpTimeoutMs;

  late void Function(Map<String, Object?> message) onMessage;

  final List<Map<String, Object?>> requests = <Map<String, Object?>>[];
  bool destroyed = false;

  @override
  String evaluate(String code) {
    if (code.trim().isEmpty) return 'undefined';
    final call = RegExp(r'^__lx_native__\("(.*?)", "(.*?)", "(.*)"\)$')
        .firstMatch(code.trim());
    if (call == null) {
      if (mode == 'badInit') {
        onMessage(<String, Object?>{
          'action': 'init',
          'data': <String, Object?>{
            'status': false,
            'info': null,
            'errorMessage': '脚本写坏了',
          },
        });
      } else {
        onMessage(<String, Object?>{
          'action': 'init',
          'data': <String, Object?>{
            'status': true,
            'info': <String, Object?>{'sources': sources},
          },
        });
      }
      return 'undefined';
    }
    final action = call.group(2)!;
    final payload =
        jsonDecode(jsonDecode('"${call.group(3)!}"') as String) as Object?;
    switch (action) {
      case 'request':
        final data = Map<String, Object?>.from(payload as Map);
        requests.add(data);
        if (httpRequestMode && data.containsKey('info')) {
          // 脚本先发一次 HTTP 再给直链；回包由 evaluate('response') 送回来。
          onMessage(<String, Object?>{
            'action': 'request',
            'data': <String, Object?>{
              'requestKey': 'h-${data['requestKey'] ?? ''}',
              'url': 'http://api.test/play',
              'options': <String, Object?>{
                'method': 'get',
                if (httpTimeoutMs != null) 'timeout': httpTimeoutMs,
              },
            },
          });
          break;
        }
        _answer(data);
        break;
      case 'response':
        final data = Map<String, Object?>.from(payload as Map);
        if (httpRequestMode && data.containsKey('response')) {
          final key = data['requestKey']?.toString().replaceFirst('h-', '') ?? '';
          onMessage(<String, Object?>{
            'action': 'response',
            'data': <String, Object?>{
              'requestKey': key,
              'status': true,
              'result': <String, Object?>{
                'source': 'wy',
                'action': 'musicUrl',
                'data': <String, Object?>{
                  'url': 'http://cdn.test/wy/flac',
                  'type': 'flac',
                },
              },
            },
          });
        }
        break;
      case 'destroy':
        destroyed = true;
        break;
    }
    return 'undefined';
  }

  void _answer(Map<String, Object?> data) {
    final requestKey = (data['requestKey'] ?? '').toString();
    final source = (data['source'] ?? '').toString();
    final info = data['info'] is Map
        ? Map<String, Object?>.from(data['info'] as Map)
        : const <String, Object?>{};
    final type = (info['type'] ?? '').toString();
    if (failOn.contains(type)) {
      onMessage(<String, Object?>{
        'action': 'response',
        'data': <String, Object?>{
          'requestKey': requestKey,
          'status': false,
          'errorMessage': '该曲目为付费歌曲',
        },
      });
      return;
    }
    onMessage(<String, Object?>{
      'action': 'response',
      'data': <String, Object?>{
        'requestKey': requestKey,
        'status': true,
        'result': <String, Object?>{
          'source': source,
          'action': 'musicUrl',
          'data': <String, Object?>{
            'url': 'http://cdn.test/$source/$type',
            'type': servedType ?? type,
          },
        },
      },
    });
  }

  @override
  void pump() {}

  @override
  void dispose() => destroyed = true;
}
