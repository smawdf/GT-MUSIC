import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/eq_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('EQ 头部在 320dp + 1.3 倍字号下完整折行，重置按钮不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 640) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.3)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: EqPage(state: AppState()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    const blurb = '原音直出，不做频响修饰';
    final badge = find.byKey(const ValueKey<String>('eq-preset-badge'));
    final text = find.text(blurb);
    expect(badge, findsOneWidget);
    expect(text, findsOneWidget);

    final badgeRect = tester.getRect(badge);
    final blurbRect = tester.getRect(text);
    expect(blurbRect.top, greaterThan(badgeRect.bottom));
    expect(blurbRect.left, closeTo(badgeRect.left, 1));
    expect(blurbRect.right, lessThanOrEqualTo(304));
    final paragraph = tester.renderObject<RenderParagraph>(text);
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(tester.widget<Text>(text).maxLines, isNull);

    final detectors = find
        .ancestor(of: find.text('重置平坦'), matching: find.byType(GestureDetector))
        .first;
    final detector = tester.widget<GestureDetector>(detectors);
    expect(detector.onTap, isNull);
  });
}
