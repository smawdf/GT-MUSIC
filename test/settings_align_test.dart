import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/ui/ios/kit.dart';

/// 设置栈的两套行首，各有自己的左缘，都由常量推出来，不许页面里手写数字：
///
/// * 裸字形行（设置 / 外观 / 缓存 / 数据）：16 + 26 + 12 = 54，分隔线 16 ——
///   MeiloX 分组卡实测就是这两条（线从字形下方穿过，不是对齐文字左缘）。
/// * 方片行（「更多操作」这类弹层）：16 + 34 + 12 = 62，分隔线也走 62。
///
/// 以前两套混着用又只标定过一套，行文字差 11dp、线压 12dp，卡片之间看着没对齐。
void main() {
  Widget host(Widget child) => MaterialApp(
    theme: ThemeData.light(),
    home: Scaffold(body: child),
  );

  group('行首裸字形', () {
    testWidgets('26dp 盒 + 22dp 字形，字形取正文墨色不压透明', (tester) async {
      await tester.pumpWidget(host(const IosGlyph(Icons.settings)));
      final box = tester.getSize(find.byType(IosGlyph));
      expect(box.width, IosKit.glyphSize);
      expect(box.height, IosKit.glyphSize);
      expect(box.width, 26);

      final icon = tester.widget<Icon>(
        find.descendant(of: find.byType(IosGlyph), matching: find.byType(Icon)),
      );
      expect(icon.size, 22);
      // 浅色纯黑、深色纯白，和行标题同一个墨色。
      // 旧实现压到 30%（深色 42%），22dp 的 Material 细笔画实机上像「禁用态」。
      expect(icon.color!.a, closeTo(1.0, 0.001));
      expect(icon.color, MeiloSkin.text(false));
    });

    testWidgets('深色字形是纯白，与标题同色', (tester) async {
      await tester.pumpWidget(host(const IosGlyph(Icons.settings, dark: true)));
      final icon = tester.widget<Icon>(
        find.descendant(of: find.byType(IosGlyph), matching: find.byType(Icon)),
      );
      expect(icon.color!.a, closeTo(1.0, 0.001));
      expect(icon.color, MeiloSkin.text(true));
    });

    test('裸字形行的文字左缘由盒宽决定', () {
      // 文字左缘 = 行内距 16 + 字形盒 26 + 间隔 12。
      expect(IosGlyph.box, IosKit.glyphSize);
      expect(IosGlyph.glyph, IosKit.glyphIcon);
      expect(IosKit.rowInset + IosGlyph.box + IosKit.iconGap, 54);
    });
  });

  group('方片行（弹层用）', () {
    testWidgets('34dp 方片 + 19dp 字形 + 12% 底色', (tester) async {
      await tester.pumpWidget(
        host(const IosIconTile(icon: Icons.settings, color: Color(0xFFE83D56))),
      );
      final box = tester.getSize(find.byType(IosIconTile));
      expect(box.width, 34);
      expect(box.height, 34);

      final container = tester.widget<Container>(
        find.descendant(
          of: find.byType(IosIconTile),
          matching: find.byType(Container),
        ),
      );
      final bg = (container.decoration! as BoxDecoration).color!;
      expect(bg.a, closeTo(0.12, 0.005));

      final icon = tester.widget<Icon>(
        find.descendant(
          of: find.byType(IosIconTile),
          matching: find.byType(Icon),
        ),
      );
      expect(icon.size, 19);
    });

    test('方片行的左缘由方片定，分隔线也跟着走', () {
      expect(IosIconTile.defaultSize, 34);
      expect(IosIconTile.defaultIconSize, 19);
      expect(
        IosKit.dividerTextInset,
        IosKit.rowInset + IosIconTile.defaultSize + IosKit.iconGap,
      );
      expect(IosKit.dividerTextInset, 62);
    });
  });

  group('行与分隔线', () {
    testWidgets('裸字形行，文字正好从 54dp 起排', (tester) async {
      await tester.pumpWidget(
        host(
          IosGroupedCard(
            dark: false,
            children: [
              IosListRow(
                leading: const IosGlyph(Icons.settings),
                title: '外观与界面',
              ),
            ],
          ),
        ),
      );
      final card = tester.getTopLeft(find.byType(IosGroupedCard)).dx;
      final text = tester.getTopLeft(find.text('外观与界面')).dx;
      expect(text - card, 54);
    });

    testWidgets('方片行，文字正好从 62dp 起排', (tester) async {
      await tester.pumpWidget(
        host(
          IosGroupedCard(
            dark: false,
            dividerInset: IosKit.dividerTextInset,
            children: [
              IosListRow(
                leading: const IosIconTile(
                  icon: Icons.settings,
                  color: Color(0xFFE83D56),
                ),
                title: '外观与界面',
              ),
            ],
          ),
        ),
      );
      final card = tester.getTopLeft(find.byType(IosGroupedCard)).dx;
      final text = tester.getTopLeft(find.text('外观与界面')).dx;
      expect(text - card, 62);
    });

    testWidgets('发丝线真有宽度：卡宽减去两侧内距', (tester) async {
      await tester.pumpWidget(
        host(
          Center(
            child: SizedBox(
              width: 320,
              child: IosGroupedCard(
                dark: false,
                children: const [
                  IosListRow(title: '账号'),
                  IosListRow(title: '播放与歌词'),
                ],
              ),
            ),
          ),
        ),
      );
      final line = tester.getSize(
        find.byWidgetPredicate(
          (w) => w is SizedBox && w.height == 1 && w.width == null,
        ),
      );
      expect(line.width, 320 - IosKit.dividerInset * 2);
      expect(line.height, 1);
      expect(find.byType(ColoredBox), findsWidgets);
    });

    testWidgets('分隔线内距：默认 16，方片行可覆盖成 62', (tester) async {
      double lineInset(WidgetTester t) {
        final line = find.byWidgetPredicate(
          (w) => w is SizedBox && w.height == 1 && w.width == null,
        );
        expect(line, findsOneWidget);
        final pad = t.widget<Padding>(
          find.ancestor(of: line, matching: find.byType(Padding)).first,
        );
        return (pad.padding as EdgeInsets).left;
      }

      await tester.pumpWidget(
        host(
          const IosGroupedCard(
            dark: false,
            children: [
              IosListRow(title: '预加载后面几首'),
              IosListRow(title: '已缓存'),
            ],
          ),
        ),
      );
      expect(lineInset(tester), IosKit.dividerInset);
      expect(IosKit.dividerInset, IosKit.rowInset);

      await tester.pumpWidget(
        host(
          IosGroupedCard(
            dark: false,
            dividerInset: IosKit.dividerTextInset,
            children: const [
              IosListRow(
                leading: IosIconTile(
                  icon: Icons.sd_storage_outlined,
                  color: Color(0xFFE83D56),
                ),
                title: '预加载后面几首',
              ),
              IosListRow(title: '已缓存'),
            ],
          ),
        ),
      );
      expect(lineInset(tester), 62);
    });
  });

  // 分段控件的圆角必须 = 高的一半。420dpi 实拍复核过：轨道顶角逐行内缩
  // d5=21 / d10=14 / d15=10 / d20=6 / d30=2，对上 r=16dp 的理论值 22.1/14.8/9.8/6.2/1.8；
  // 旧的定值 9dp 理论值是 9.1/4.3/1.6/0.3，差一个量级 —— 同屏的搜索框、平台药丸、
  // 弹窗按钮全是全圆胶囊，分段偏方就只有它一个。
  group('分段控件几何', () {
    Future<void> seg(WidgetTester tester) => tester.pumpWidget(
      host(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: IosSegmented(
            labels: const <String>['歌曲', '歌单', '专辑', '歌手', 'MV'],
            selected: 0,
            onChanged: (_) {},
          ),
        ),
      ),
    );

    testWidgets('轨道高 32dp、圆角 16dp = 高/2', (tester) async {
      await seg(tester);
      final track = find.descendant(
        of: find.byType(IosSegmented),
        matching: find.byType(Container),
      );
      expect(tester.getSize(find.byType(IosSegmented)).height, 32);
      final dec = tester.widget<Container>(track).decoration! as BoxDecoration;
      expect((dec.borderRadius! as BorderRadius).topLeft.x, 16);
    });

    testWidgets('选中块高 28dp、圆角 14dp，上下缝各 2dp', (tester) async {
      await seg(tester);
      // 按底色认块，不按类型认：子树里 DecoratedBox 不止一个。
      final block = find.descendant(
        of: find.byType(IosSegmented),
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color ==
                  MeiloSkin.segmentThumb(false),
        ),
      );
      expect(block, findsOneWidget);
      final dec =
          tester.widget<DecoratedBox>(block).decoration as BoxDecoration;
      expect((dec.borderRadius! as BorderRadius).topLeft.x, 14);
      expect(tester.getSize(block).height, 28);
      final base = tester.getTopLeft(find.byType(IosSegmented)).dy;
      expect(tester.getTopLeft(block).dy - base, 2);
      expect(
        tester.getBottomLeft(find.byType(IosSegmented)).dy -
            tester.getBottomLeft(block).dy,
        2,
      );
    });
  });
}
