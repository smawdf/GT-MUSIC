import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/ui/all_books.dart';

const _books = [
  BookMeta(
    id: 'k1',
    title: '白眉大侠',
    artist: '单田芳',
    category: '评书',
    desc: '',
    episodesCount: 320,
  ),
  BookMeta(
    id: 'k2',
    title: '郭德纲单口相声全集',
    artist: '郭德纲',
    category: '相声',
    desc: '',
    episodesCount: 120,
  ),
];

Widget _host({
  required ValueChanged<String> onOpen,
  required VoidCallback onClose,
}) => MaterialApp(
  home: AllBooksView(
    books: _books,
    coverOf: (_) => '',
    totalOf: (book) => book.episodesCount,
    onOpenBook: (id) async => onOpen(id),
    onClose: onClose,
  ),
);

void main() {
  testWidgets('全部书目：平铺整批书，行上带演播者和回数', (tester) async {
    await tester.pumpWidget(_host(onOpen: (_) {}, onClose: () {}));

    expect(find.text('全部书目'), findsOneWidget);
    expect(find.text('2 部'), findsOneWidget);
    expect(find.text('白眉大侠'), findsOneWidget);
    expect(find.text('单田芳 · 320 回'), findsOneWidget);
    expect(find.text('郭德纲 · 120 回'), findsOneWidget);
  });

  testWidgets('全部书目：点行打开书，点返回关页', (tester) async {
    String? opened;
    var closed = false;
    await tester.pumpWidget(
      _host(onOpen: (id) => opened = id, onClose: () => closed = true),
    );

    await tester.tap(find.text('白眉大侠'));
    await tester.pump();
    expect(opened, 'k1');

    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    expect(closed, isTrue);
  });

  testWidgets('全部书目：书目为空时给出可读提示，而不是一整页空白', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AllBooksView(
          books: const [],
          coverOf: (_) => '',
          totalOf: (book) => book.episodesCount,
          onOpenBook: (id) async {},
          onClose: () {},
        ),
      ),
    );

    expect(find.text('0 部'), findsOneWidget);
    expect(find.textContaining('书目还没取回来'), findsOneWidget);
  });
}
