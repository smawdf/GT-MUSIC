import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/book_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BookHotWords', () {
    test('topData.word + searchData[].word：去重保序，最多 12 条', () {
      const body = '''
{"code":200,"data":{"topData":{"word":"单田芳"},
"searchData":[{"word":"北派盗墓笔记"},{"word":"单田芳"},{"word":"斗破苍穹"}]}}
''';
      final words = BookHotWords.parseHotWords(body);
      expect(words, <String>['单田芳', '北派盗墓笔记', '斗破苍穹']);
    });

    test('结构不对或不是 JSON 时回空表，不抛', () {
      expect(BookHotWords.parseHotWords('<html>'), isEmpty);
      expect(BookHotWords.parseHotWords('{"data":{}}'), isEmpty);
      expect(BookHotWords.parseHotWords('{"code":0}'), isEmpty);
    });
  });

  group('BookSearchHistory', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('新的排最前，重复只留一条，上限 15 条', () async {
      await BookSearchHistory.remember('单田芳');
      await BookSearchHistory.remember('郭德纲');
      await BookSearchHistory.remember('单田芳');
      expect(await BookSearchHistory.load(), <String>['单田芳', '郭德纲']);

      for (var i = 0; i < 20; i++) {
        await BookSearchHistory.remember('词$i');
      }
      final list = await BookSearchHistory.load();
      expect(list.length, BookSearchHistory.limit);
      expect(list.first, '词19');
    });

    test('清空后一条不剩，落盘一起抹掉', () async {
      await BookSearchHistory.remember('单田芳');
      await BookSearchHistory.clear();
      expect(await BookSearchHistory.load(), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(BookSearchHistory.prefsKey), isNull);
    });

    test('记一次就通知出去，听书面不用重开也能看到', () async {
      var fired = 0;
      void listener() => fired++;
      BookSearchHistory.notifier.addListener(listener);
      addTearDown(() => BookSearchHistory.notifier.removeListener(listener));

      await BookSearchHistory.remember('白眉大侠');
      expect(fired, 1);
      expect(BookSearchHistory.notifier.value, <String>['白眉大侠']);
    });
  });
}
