import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/ui/ios/kit.dart';

/// [IosPlainList] 与 [IosGroupedCard] 的唯一区别是那层皮：
///
/// * 列表不铺底、不圆角 —— 行直接坐在页面背景上，背景色才看得见；
/// * 卡片仍然铺 `MeiloSkin.card`、仍然圆角裁剪，分隔线仍然内缩给圆角让位。
///
/// 两条一起钉住，因为「换成列表」最容易被误做成「把卡改成透明」：那样线还
/// 内缩 16、行还被圆角切着，背景是透出来了，可整页看着像一叠没画完的卡。
void main() {
  Widget host(Widget child) => MaterialApp(
    theme: ThemeData.light(),
    home: Scaffold(
      body: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  );

  const rows = <Widget>[IosListRow(title: '播放与歌词'), IosListRow(title: '外观与界面')];

  /// 分隔线是 1dp 高的 SizedBox（宽度靠父级拉伸）。
  Finder dividersOf(Finder list) => find.descendant(
    of: list,
    matching: find.byWidgetPredicate((w) => w is SizedBox && w.height == 1),
  );

  testWidgets('列表不铺底：行直接坐在页面背景上', (tester) async {
    await tester.pumpWidget(host(const IosPlainList(children: rows)));

    expect(
      find.descendant(
        of: find.byType(IosPlainList),
        matching: find.byType(DecoratedBox),
      ),
      findsNothing,
    );
    expect(find.text('播放与歌词'), findsOneWidget);
  });

  testWidgets('列表的分隔线从这一列的左缘起', (tester) async {
    await tester.pumpWidget(host(const IosPlainList(children: rows)));

    final list = find.byType(IosPlainList);
    final divider = dividersOf(list).first;
    expect(
      tester.getTopLeft(divider).dx,
      closeTo(tester.getTopLeft(list).dx, 0.01),
    );
    expect(
      tester.getSize(divider).width,
      closeTo(tester.getSize(list).width, 0.01),
    );
  });

  testWidgets('卡片那层皮没被顺手改掉：仍铺卡面、线仍内缩', (tester) async {
    await tester.pumpWidget(host(const IosGroupedCard(children: rows)));

    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(IosGroupedCard),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect((box.decoration as BoxDecoration).color, MeiloSkin.card(false));

    final card = find.byType(IosGroupedCard);
    final divider = dividersOf(card).first;
    expect(
      tester.getTopLeft(divider).dx - tester.getTopLeft(card).dx,
      closeTo(IosKit.dividerInset, 0.01),
    );
  });
}
