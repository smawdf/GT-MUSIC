import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/category_grid.dart';

void main() {
  test('角色表覆盖每一档语义，且字形都不为空', () {
    expect(AppIcons.catalogue.length, greaterThanOrEqualTo(120));
    for (final entry in AppIcons.catalogue.entries) {
      expect(
        entry.value.codePoint,
        greaterThan(0),
        reason: '${entry.key} 没有字形',
      );
    }
  });

  test('导航与设置六组互不相同（结构字形不许重复）', () {
    expect(AppIcons.structural.length, 10);
    expect(AppIcons.structural.toSet().length, AppIcons.structural.length);
  });

  test('分类磁贴的字形全部来自角色表', () {
    final known = AppIcons.catalogue.values.toSet();
    final tiles = <IosCategoryTile>[
      ...kEchoCategoryTiles.values,
      ...kMusicGenreTiles.values,
      kFallbackCategoryTile,
    ];
    for (final tile in tiles) {
      expect(known, contains(tile.icon), reason: '${tile.label} 用了表外字形');
    }
  });

  test('lib/ 里不再出现裸 Icons.* / CupertinoIcons.*（语义字形只能从 AppIcons 取）', () {
    final offenders = <String>[];
    final bare = RegExp(
      r'(?<![A-Za-z])(?:Icons|CupertinoIcons)\.[A-Za-z0-9_]+',
    );
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.uri.path;
      if (entity.uri.pathSegments.last == 'app_icons.dart') continue;
      if (path.endsWith('ios/app_icons.dart')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final code = line.split('//').first;
        if (bare.hasMatch(code)) offenders.add('$path:${i + 1} $line');
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('lucide_icons 只剩依赖声明，源码里没有调用点', () {
    final hits = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.uri.path;
      if (entity.uri.pathSegments.last == 'app_icons.dart') continue;
      if (path.endsWith('ios/app_icons.dart')) continue;
      // 只看代码行：文档注释里会提到 lucide 的历史。
      final code = entity
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      if (code.contains('LucideIcons.')) hits.add(path);
    }
    expect(hits, isEmpty, reason: hits.join('\n'));
  });
}
