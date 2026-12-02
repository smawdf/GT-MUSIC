import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/palette.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';

void main() {
  // rootBundle 需要一个已初始化的 binding。
  TestWidgetsFlutterBinding.ensureInitialized();

  test('回目名净化：剥掉序号/前缀后无独立标题就返回空串，不编造', () {
    const a = Episode(index: 1, rid: '1', name: '白眉大侠0001', duration: 0);
    expect(a.cleanTitle('白眉大侠'), '');
    const b = Episode(
      index: 2,
      rid: '1',
      name: '001 八义集结逢虎山 弟兄鼓动秦天豹',
      duration: 0,
    );
    expect(b.cleanTitle('三侠剑'), '八义集结逢虎山 弟兄鼓动秦天豹');
    const c = Episode(index: 3, rid: '1', name: '【首发】童林传（上）0001', duration: 0);
    expect(c.cleanTitle('童林传'), '');
  });

  test('时长格式化', () {
    expect(fmtDur(Duration.zero), '00:00');
    expect(fmtDur(const Duration(seconds: 1611)), '26:51');
    expect(fmtDur(const Duration(seconds: 3661)), '1:01:01');
    expect(humanDur(1611), '本回 26 分 51 秒');
    expect(humanDur(59), '本回 59 秒');
    expect(humanDur(0), '时长未知');
  });

  test('取色：底色近无彩 / 强调色高饱和（压住整屏偏色压字的定标）', () {
    final p = CoverSampler.pick(_solid(200, 40, 40));
    expect(p, isNotNull);
    expect(_sat(p!.base), lessThan(0.20));
    expect(_sat(p.deep), lessThan(0.25));
    expect(_sat(p.accent), greaterThan(0.60));
  });

  test('取色：全白封面被过滤器剔除，返回 null 由调用方回落', () {
    expect(CoverSampler.pick(_solid(255, 255, 255)), isNull);
  });

  test('兜底配色 = GTMusic 暖香槟', () {
    const f = CoverPalette.fallback;
    expect(f.base.toARGB32(), 0xFFFAF0E9);
    expect(f.deep.toARGB32(), 0xFFE7D6C8);
    expect(f.accent.toARGB32(), 0xFFE23A4A);
  });

  test('App 不自带书目：load 之后库仍然是空的', () async {
    final state = AppState();
    await state.load();
    // 内置目录已从包里摘除（assets/audio_db.json 不再发布），
    // 书只能从音源进来，所以开屏就是空库。
    expect(AppState.metas, isEmpty);
    expect(state.db, isEmpty);
    expect(state.dbReady, isFalse);
    expect(state.totalEpisodes, 0);
    expect(state.bookId, isEmpty);
    expect(state.favs, isEmpty);
  });
}

/// 造一张 64×64 的纯色 RGBA 图，喂给取色器。
Uint8List _solid(int r, int g, int b) {
  const n = 64 * 64;
  final out = Uint8List(n * 4);
  for (var i = 0; i < n; i++) {
    out[i * 4] = r;
    out[i * 4 + 1] = g;
    out[i * 4 + 2] = b;
    out[i * 4 + 3] = 255;
  }
  return out;
}

double _sat(Color c) => CoverSampler.rgb2hsv(
  (c.r * 255).round(),
  (c.g * 255).round(),
  (c.b * 255).round(),
)[1];
