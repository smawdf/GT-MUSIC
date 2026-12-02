import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/qq_session.dart';

void main() {
  group('qqHash33', () {
    // 期望值用 32 位无符号语义独立算出来（每一步取模 2^32），不是抄本实现的
    // 输出 —— 否则这条测试只能证明「代码没变」，证不了「算法对」。
    test('与网页端 g_tk 一致', () {
      expect(qqHash33('abc'), 193485963);
      expect(qqHash33('@abc123'), 733459617);
      expect(qqHash33('Q_H_L_5m9uI'), 1224260448);
    });

    test('空串回 5381（hash33 的初值，不是 0）', () {
      expect(qqHash33(''), 5381);
    });
  });

  group('qqUin', () {
    test('uin / p_uin / wxuin / luin 四个键都认', () {
      expect(qqUin('uin=1234567; a=1'), '1234567');
      expect(qqUin('p_uin=o0123456; a=1'), '0123456');
      expect(qqUin('wxuin=99887766; a=1'), '99887766');
      expect(qqUin('luin=4455; a=1'), '4455');
    });

    test('非数字（openid 形态没剥干净）宁可不认', () {
      expect(qqUin('uin=oABCdef; a=1'), isNull);
      expect(qqUin('uin=; a=1'), isNull);
      expect(qqUin('a=1'), isNull);
    });
  });

  group('qqSkey', () {
    test('新版 qqmusic_key 优先，老版 qm_keyst 兜底', () {
      expect(qqSkey('qqmusic_key=NEW; qm_keyst=OLD'), 'NEW');
      expect(qqSkey('qm_keyst=OLD'), 'OLD');
      expect(qqSkey('a=1'), isNull);
    });
  });

  group('QqSession.fromCookie', () {
    test('凭据齐了才给实例，gTk 由 skey 派生', () {
      final s = QqSession.fromCookie('uin=1234567; qqmusic_key=abc');
      expect(s, isNotNull);
      expect(s!.uin, '1234567');
      expect(s.skey, 'abc');
      expect(s.gTk, qqHash33('abc'));
    });

    test('缺 uin、缺 skey、空串都回 null', () {
      expect(QqSession.fromCookie('qqmusic_key=abc'), isNull);
      expect(QqSession.fromCookie('uin=1234567'), isNull);
      expect(QqSession.fromCookie(''), isNull);
      expect(QqSession.fromCookie(null), isNull);
    });
  });
}
