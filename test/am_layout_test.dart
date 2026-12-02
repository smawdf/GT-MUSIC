import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';

void main() {
  group('竖向节奏（照 MeiloX 的底向上排法）', () {
    test('控制区总高 = 各段之和，321（含音量槽位）', () {
      // 46 歌名行 + 8 + 52 进度条块 + 19 + 84 传输键
      // + 8 + 28 音量行 + 12 + 48 动作栏 + 16 收边。
      //
      // 2026-11-12：传输键与动作栏之间补上 Apple Music 那条音量槽位。原来是
      // 一整段 transportToActions = 40，现在拆成 8 + 28 + 12 = 48，所以总高
      // 从 313 长到 321。传输键、动作栏、封面的绝对位置由 playPlan 一起重算，
      // 相对次序不变。
      expect(AmLayout.mainControlsHeight, 321);
      expect(
        AmLayout.mainControlsHeight,
        AmLayout.titleBlockHeight +
            AmLayout.infoToProgress +
            AmLayout.scrubBlockHeight +
            AmLayout.progressToTransport +
            AmLayout.transportRowHeight +
            AmLayout.transportToVolume +
            AmLayout.volumeRowHeight +
            AmLayout.volumeToActions +
            AmLayout.bottomRowHeight +
            AmLayout.bottomPad,
      );
      // 老名字还在：它现在是「音量槽位整段」的和，不是另一处独立刻度。
      expect(
        AmLayout.transportToActions,
        AmLayout.transportToVolume +
            AmLayout.volumeRowHeight +
            AmLayout.volumeToActions,
      );
    });

    test('封面到歌名 30、歌名块 46、间距按实拍对齐 MeiloX', () {
      expect(AmLayout.coverGap, 30);
      expect(AmLayout.artworkTopLimit, 40);
      expect(AmLayout.handleTop, 18);
      expect(AmLayout.titleBlockHeight, 46);
      // 源码名义 24，扣掉我们进度块内多出来的 16（轨道居中 8 + 标签在块内）后取 8。
      expect(AmLayout.infoToProgress, 8);
      // 时间行抬到 22（源码 min 22）多出的 5dp 从前一条 24 里让出 → 19。
      expect(AmLayout.progressToTransport, 19);
      expect(AmLayout.timeRowHeight, 22);
      // 传输键 → 动作栏那一段现在由音量槽位占住：前缝 8 + 行高 28 + 后缝 12。
      expect(AmLayout.transportToVolume, 8);
      expect(AmLayout.volumeRowHeight, 28);
      expect(AmLayout.volumeToActions, 12);
      expect(AmLayout.transportToActions, 48);
      // 音量条两侧的喇叭：图标 15、缝 12（轨道两端各让一颗）。
      expect(AmLayout.volumeIconSize, 15);
      expect(AmLayout.volumeIconGap, 12);
      expect(AmLayout.volumeIconHit, 32);
      expect(AmLayout.bottomPad, 16);
    });

    test('音量条的手感与进度条同源：步进 0.1、按下提亮 0.45 → 0.85', () {
      expect(AmLayout.volumeStep, 0.1);
      expect(AmLayout.volumeIconAlphaIdle, 0.45);
      expect(AmLayout.volumeIconAlphaActive, 0.85);
      // 轨道粗细直接复用进度条那一对常量（7 / 12），不是新造一套。
      expect(AmLayout.scrubHeightIdle, 7);
      expect(AmLayout.scrubHeightActive, 12);
      expect(AmLayout.scrubPressScale, 1.05);
    });

    test('进度条粗细是上下维度：常态 7 / 按下 12 / 画布 14 / 命中区 28', () {
      // 源码 AppleMusicProgressSlider.kt：thickness 7dp，按下 12dp，
      // Canvas 14dp，容器 20dp。命中区放大到 28 只是为了好拖。
      expect(AmLayout.scrubHeightIdle, 7);
      expect(AmLayout.scrubHeightActive, 12);
      expect(AmLayout.scrubCanvasHeight, 14);
      expect(AmLayout.scrubHitHeight, 28);
      expect(AmLayout.actionHit, 48);
      // 块高 = 命中区 28 + 间隙 2 + 时间行 22。
      expect(AmLayout.scrubBlockHeight, 52);
    });

    test('360x640 用一套比例：封面吃满宽，控制区等比缩回贴底', () {
      final plan = AmLayout.playPlan(const Size(360, 640));
      expect(plan.side / 360, closeTo(0.855, 0.01));
      expect(
        plan.controlsTop + plan.controlsHeight * plan.controlsScale,
        closeTo(640, 0.001),
      );
      expect(plan.controlsScale, lessThan(1.0));
      expect(plan.controlsScale, greaterThanOrEqualTo(0.80));
    });

    test('音量行高度真的进了 playPlan：控制区高度就是 mainControlsHeight', () {
      // 这条防的是「渲染层又加了一处常量」：音量槽位的高度只能从
      // mainControlsHeight 里来，playPlan 算出来的控制区必须正好装下它。
      final plan = AmLayout.playPlan(const Size(360, 640));
      expect(plan.controlsHeight, AmLayout.mainControlsHeight);
      expect(
        plan.controlsTop + plan.controlsHeight * plan.controlsScale,
        closeTo(640, 0.001),
        reason: '缩放后底边必须贴屏幕底（多一行音量条也不能溢出）',
      );
      // progressTop 仍然只由「控制区顶 + 歌名块 + infoToProgress」决定：
      // 音量条在进度条下面，不该把歌词渐隐带的锚点往下推。
      expect(
        plan.progressTop,
        closeTo(
          plan.controlsTop +
              (AmLayout.titleBlockHeight + AmLayout.infoToProgress) *
                  plan.controlsScale,
          0.001,
        ),
      );
    });

    test('常规屏 390×844 / 412×915：封面与控制区都不缩，比例舒展', () {
      for (final size in const <Size>[Size(390, 844), Size(412, 915)]) {
        final plan = AmLayout.playPlan(size);
        expect(plan.controlsScale, 1.0, reason: '$size 不该缩控制区');
        expect(
          plan.side,
          closeTo(
            size.width - 2 * AmLayout.artworkInset * plan.scale,
            0.001,
          ),
          reason: '$size 封面吃满可用宽',
        );
        // 封面顶还在 topLimit 之下：不被挤进状态栏，也没把控制区顶出屏幕。
        expect(
          plan.artBottom - plan.side,
          greaterThanOrEqualTo(plan.topLimit),
          reason: '$size 封面被挤出顶部',
        );
        expect(
          plan.controlsTop + plan.controlsHeight * plan.controlsScale,
          closeTo(size.height, 0.001),
          reason: '$size 控制区贴底',
        );
        // 音量条（+8）之后锚点仍落在控制区里，不是顶边也不是底边。
        expect(plan.progressTop, greaterThan(plan.controlsTop));
        expect(
          plan.progressTop,
          lessThan(plan.controlsTop + plan.controlsHeight),
          reason: '$size 进度条锚点还在控制区里',
        );
      }
    });
  });

  group('时间格式', () {
    test('已播时间：不足一小时不带小时位', () {
      expect(AmLayout.amPosition(Duration.zero), '0:00');
      expect(AmLayout.amPosition(const Duration(seconds: 7)), '0:07');
      expect(
        AmLayout.amPosition(const Duration(minutes: 3, seconds: 41)),
        '3:41',
      );
    });

    test('已播时间：过一小时补小时位，分秒都补零', () {
      expect(
        AmLayout.amPosition(const Duration(hours: 1, minutes: 2, seconds: 33)),
        '1:02:33',
      );
      expect(
        AmLayout.amPosition(const Duration(hours: 12, seconds: 5)),
        '12:00:05',
      );
    });

    test('负位置不会写成 --1:59（拖动/回退时出现）', () {
      expect(AmLayout.amPosition(const Duration(seconds: -3)), '0:00');
    });

    test('剩余时间带负号，是剩下的那一段而不是总长', () {
      const total = Duration(minutes: 3, seconds: 48);
      expect(AmLayout.amRemaining(total, const Duration(seconds: 7)), '-3:41');
    });

    test('剩余时间到末尾是 -0:00，不会变成 0:00 或 -0:-0', () {
      const total = Duration(minutes: 3, seconds: 48);
      expect(AmLayout.amRemaining(total, total), '-0:00');
    });

    test('位置超过总长时夹到 -0:00（源站报的时长偏短）', () {
      const total = Duration(seconds: 30);
      expect(AmLayout.amRemaining(total, const Duration(seconds: 90)), '-0:00');
    });

    test('总长未知时剩余时间是 -0:00，不抛异常', () {
      expect(
        AmLayout.amRemaining(Duration.zero, const Duration(seconds: 5)),
        '-0:00',
      );
    });
  });

  group('进度比例', () {
    test('常规比例', () {
      expect(
        AmLayout.amScrubFraction(
          const Duration(seconds: 100),
          const Duration(seconds: 25),
        ),
        0.25,
      );
    });

    test('总长为 0 / 负数 / NaN 一律回 0', () {
      expect(
        AmLayout.amScrubFraction(Duration.zero, const Duration(seconds: 3)),
        0,
      );
      expect(
        AmLayout.amScrubFraction(
          const Duration(seconds: -5),
          const Duration(seconds: 3),
        ),
        0,
      );
      expect(
        AmLayout.amScrubFraction(
          const Duration(microseconds: 0),
          const Duration(seconds: 3),
        ),
        0,
      );
    });

    test('越界夹到 0..1', () {
      expect(
        AmLayout.amScrubFraction(
          const Duration(seconds: 10),
          const Duration(seconds: 30),
        ),
        1,
      );
      expect(
        AmLayout.amScrubFraction(
          const Duration(seconds: 10),
          const Duration(seconds: -30),
        ),
        0,
      );
    });
  });

  group('待播清单标题', () {
    test('有歌报数量', () {
      expect(AmLayout.upcomingLabel(0), '即将播放 · 队列是空的');
      expect(AmLayout.upcomingLabel(1), '即将播放 · 1 首');
      expect(AmLayout.upcomingLabel(12), '即将播放 · 12 首');
    });
  });

  group('配色', () {
    test('深色标题纯白、浅色纯黑', () {
      expect(AmColors.title(true), const Color(0xFFFFFFFF));
      expect(AmColors.title(false), const Color(0xFF000000));
    });

    test('副标题是黑/白的 .60，浅色淡、深色也淡', () {
      expect(AmColors.subtitle(true).a, closeTo(0.60, 0.005));
      expect(AmColors.subtitle(false).a, closeTo(0.60, 0.005));
    });

    test('已播段比轨道亮 —— 两者拉开才看得出进度', () {
      expect(AmColors.trackPlayed(true).a, greaterThan(AmColors.track(true).a));
      expect(
        AmColors.trackPlayed(false).a,
        greaterThan(AmColors.track(false).a),
      );
    });

    test('进度条三档 α 照源码：未播 0.5×0.6 / 已播 1.0×0.6 / 时间字 0.45', () {
      // 源码 .kt:220-234 只画两段矩形：未播 White α0.5、已播纯白，
      // 再整体乘 trackOpacity 0.6（按下 0.8）；时间文字 0.45 → 0.62。
      expect(AmColors.track(true).a, closeTo(0.30, 0.001));
      expect(AmColors.track(true, press: 1).a, closeTo(0.40, 0.001));
      expect(AmColors.trackPlayed(true).a, closeTo(0.60, 0.001));
      expect(AmColors.trackPlayed(true, press: 1).a, closeTo(0.80, 0.001));
      expect(AmColors.timeLabel(true).a, closeTo(0.45, 0.001));
      expect(AmColors.timeLabel(true, press: 1).a, closeTo(0.62, 0.001));
      // 浅色同样一套档位（只是换成黑色）。
      expect(AmColors.track(false).a, closeTo(0.30, 0.001));
      expect(AmColors.trackPlayed(false).a, closeTo(0.60, 0.001));
      // 时间文字不再借用 faint 的 0.36。
      expect(AmColors.faint(true).a, closeTo(0.36, 0.001));
      // spring 过冲时 press 可能 >1，α 必须夹在 1 以内。
      expect(AmColors.trackPlayed(true, press: 1.4).a, lessThanOrEqualTo(1.0));
    });
  });

  group('控制区渐隐带（照抄 appleMusicLyricsControlsFadeRange）', () {
    // 公式（AppleMusicArtworkMotion.kt:50-60）：
    //   end   = controlsTop（夹在视口内）
    //   start = end − 视口高 × 0.15
    //   travel = (视口高 − start) × 收起进度
    // 返回 (start + travel)..(end + travel)。
    (double, double) band({
      required double height,
      required double controlsTop,
      required double fade,
    }) {
      final end = controlsTop.clamp(0.0, height);
      final start = end - height * 0.15;
      final travel = (height - start) * fade.clamp(0.0, 1.0);
      return (start + travel, end + travel);
    }

    test('控制区全可见时，只在它上沿前 15% 视口里淡出', () {
      const height = 600.0;
      const controlsTop = 500.0;
      final (start, end) = band(
        height: height,
        controlsTop: controlsTop,
        fade: 0,
      );
      expect(end, 500);
      expect(start, closeTo(500 - 90, 0.001));

      final g = AmLayout.lyricFadeGradient(
        height: height,
        topFade: 100,
        bottomFade: 0,
        bandStart: start,
        bandEnd: end,
      )!;
      // 顶部 0→100 透明到实心；到带子起点仍实心；带子终点透明并保持到底。
      expect(g.stops!, [
        0.0,
        closeTo(100 / 600, 1e-9),
        closeTo(410 / 600, 1e-9),
        closeTo(500 / 600, 1e-9),
        1.0,
      ]);
      expect(g.colors.first.a, 0);
      expect(g.colors[1].a, 1);
      expect(g.colors[2].a, 1);
      expect(g.colors[3].a, 0);
      expect(g.colors.last.a, 0);
    });

    test('带子末端留一档余量再淡到视口底：控制区下面不再整片空白', () {
      const height = 600.0;
      const controlsTop = 500.0;
      final g = AmLayout.lyricFadeGradient(
        height: height,
        topFade: 100,
        bottomFade: 0,
        bandStart: AmLayout.lyricBandStart(
          height: height,
          bandEnd: controlsTop,
        ),
        bandEnd: controlsTop,
        bandTailAlpha: AmLayout.lyricTailAlpha,
      )!;
      expect(g.stops!, [
        0.0,
        closeTo(100 / 600, 1e-9),
        closeTo(410 / 600, 1e-9),
        closeTo(500 / 600, 1e-9),
        1.0,
      ]);
      // 末端不再是 clear：留一档余量，再一路淡到视口底。
      expect(g.colors[3].a, closeTo(AmLayout.lyricTailAlpha, 1e-9));
      expect(g.colors[3].a, greaterThan(0));
      expect(g.colors.last.a, 0);
    });

    test('控制区收起后带子整体下移，视口内不再淡出', () {
      const height = 600.0;
      final (start, end) = band(height: height, controlsTop: 500, fade: 1);
      expect(start, closeTo(height, 0.001));
      expect(end, greaterThan(height));

      final g = AmLayout.lyricFadeGradient(
        height: height,
        topFade: 100,
        bottomFade: 0,
        bandStart: start,
        bandEnd: end,
      )!;
      // 只剩顶部淡入：带子在视口外，不能退回「贴底硬淡出」。
      // 渐变与不带子时逐 stop 相同（0 → 100 透明到实心，实心到视口底）。
      expect(g.stops!, [0.0, closeTo(100 / 600, 1e-9), 1.0]);
      expect(g.colors.map((c) => c.a), [0, 1, 1]);
    });

    test('收起中途带子只走一部分，半透明过渡仍在视口内', () {
      const height = 600.0;
      final (start, end) = band(height: height, controlsTop: 500, fade: 0.5);
      expect(start, closeTo(410 + 95, 0.001));
      expect(end, closeTo(500 + 95, 0.001));

      final g = AmLayout.lyricFadeGradient(
        height: height,
        topFade: 100,
        bottomFade: 0,
        bandStart: start,
        bandEnd: end,
      )!;
      final stops = g.stops!;
      expect(stops.last, 1.0);
      expect(g.colors.last.a, 0);
      expect(stops[stops.length - 2], closeTo(595 / 600, 1e-9));
    });

    test('不带子时行为与旧实现的 topFade / bottomFade 完全一致', () {
      final top = AmLayout.lyricFadeGradient(
        height: 600,
        topFade: 20,
        bottomFade: 100,
      )!;
      expect(top.stops!, [
        0.0,
        closeTo(20 / 600, 1e-9),
        closeTo(500 / 600, 1e-9),
        1.0,
      ]);
      expect(top.colors.first.a, 0);
      expect(top.colors.last.a, 0);

      final none = AmLayout.lyricFadeGradient(
        height: 600,
        topFade: 0,
        bottomFade: 0,
      );
      expect(none, isNull);
    });
  });

  group('当前行落点：视口顶 + topFade + 48dp（源码口径），控件显隐都不动', () {
    test('没有控制区锚点时退回视口中点（听书页行为不变）', () {
      expect(
        AmLayout.lyricFocusY(height: 600, topFade: 100, controlsTop: null),
        300,
      );
    });

    test('控制区展开：落点 = topFade + 48dp，整行都在实心段', () {
      const h = 600.0, ct = 500.0;
      final focus = AmLayout.lyricFocusY(
        height: h,
        topFade: 100,
        controlsTop: ct,
      );
      final bandStart = AmLayout.lyricBandStart(height: h, bandEnd: ct);
      expect(bandStart, closeTo(410, 0.001));
      // 源码 PlayerLyricsView.kt:288-353 的 offset = 48.dp
      expect(focus, closeTo(148, 0.001));
      expect(AmLayout.lyricFocusOffset, 48);
      // 28sp 当前行约 52 高，上下都不越界
      expect(focus - 26, greaterThanOrEqualTo(100));
      expect(focus + 26, lessThan(bandStart));
    });

    test('落点只由锚点决定：函数签名里没有「收起进度」这个变量', () {
      // 控制区五秒无操作会自动隐藏，落点必须纹丝不动（YG：「底部回缩之后也
      // 不变」）。这里用同一组入参连算两次，并把上游 travel 的旧终点 305 钉死
      // 为「绝不该出现」。
      const h = 600.0, ct = 500.0;
      final a = AmLayout.lyricFocusY(height: h, topFade: 100, controlsTop: ct);
      final b = AmLayout.lyricFocusY(height: h, topFade: 100, controlsTop: ct);
      expect(a, b);
      expect(a, isNot(closeTo(305, 0.001)));
      // 渐隐带末端就是锚点本身，不随任何进度外扩到视口底。
      expect(
        AmLayout.lyricBandStart(height: h, bandEnd: ct),
        closeTo(410, 0.001),
      );
    });

    test('各分辨率同一口径：放得下就是 48dp，矮到自己都不够才贴住渐隐带', () {
      // 320×568 / 360×640 / 393×852 以及更矮的极端视口：锚点只随 topFade 走，
      // 48dp 固定（源码是 dp，不按屏高比例缩放），上下两条防御都要成立。
      for (final h in <double>[852, 780, 640, 532, 480, 360, 300, 240]) {
        final ct = h * 0.72; // 进度条顶随屏高下移，近似真机比例
        final focus = AmLayout.lyricFocusY(
          height: h,
          topFade: 100,
          controlsTop: ct,
        );
        final bandStart = AmLayout.lyricBandStart(height: h, bandEnd: ct);
        expect(focus, greaterThanOrEqualTo(100), reason: 'h=$h 落进顶部淡出');
        expect(
          focus,
          lessThanOrEqualTo(bandStart - AmLayout.lyricMainSize / 2 + 0.001),
          reason: 'h=$h 压进底部渐隐带',
        );
        if (bandStart - AmLayout.lyricMainSize / 2 >= 148) {
          expect(focus, closeTo(148, 0.001), reason: 'h=$h 放得下就该是 148');
        }
      }
    });

    test('360×640 实拍尺寸：当前句不再掉进渐隐带里', () {
      // 视口 = 640 − 108 = 532；进度轨道顶 381 → 带子末 273
      const h = 532.0, ct = 273.0;
      final focus = AmLayout.lyricFocusY(
        height: h,
        topFade: 100,
        controlsTop: ct,
      );
      final bandStart = AmLayout.lyricBandStart(height: h, bandEnd: ct);
      expect(bandStart, closeTo(193.2, 0.001));
      // 100 + 48
      expect(focus, closeTo(148, 0.001));
      expect(focus + 26, lessThan(bandStart));
      expect(focus, lessThan(h / 2));
    });
  });
}
