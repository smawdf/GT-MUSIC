import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/core/text_scale.dart';
import 'package:gt_listen/ui/am_chrome.dart';

void _noop() {}

void main() {
  testWidgets('系统字号超过上限时钳到 1.3×，其余 MediaQuery 字段透传', (tester) async {
    double? scaled;
    double? width;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          textScaler: TextScaler.linear(2.0),
          size: Size(360, 720),
        ),
        child: TextScaleClamp(
          child: Builder(
            builder: (context) {
              scaled = MediaQuery.textScalerOf(context).scale(10);
              width = MediaQuery.sizeOf(context).width;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(scaled, closeTo(13, 0.001));
    expect(width, 360);
  });

  testWidgets('系统字号未超上限时原样保留', (tester) async {
    double? scaled;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.2)),
        child: TextScaleClamp(
          child: Builder(
            builder: (context) {
              scaled = MediaQuery.textScalerOf(context).scale(10);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(scaled, closeTo(12, 0.001));
  });

  testWidgets('歌名行的高度不随系统字号变化（播放页 46dp 槽位不被撑破）', (tester) async {
    Future<double> heightAt(double scale) async {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: const MaterialApp(
            home: Scaffold(
              body: AmTitleRow(
                title: '一个很长很长的歌曲名字用来测换行',
                artist: '歌手名字也长一点',
                dark: true,
                tracking: 0,
                liked: false,
                onLike: _noop,
                titleSize: AmLayout.titleSize,
                artistSize: AmLayout.artistSize,
                coverSlot: 0,
                coverGap: 0,
              ),
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(AmTitleRow)).height;
    }

    final h1 = await heightAt(1.0);
    final h2 = await heightAt(2.0);
    expect(h2, closeTo(h1, 0.5), reason: '2.0× 下歌名行被放大就会压到进度条上');
  });
}
