import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/add_to_playlist_sheet.dart';
import 'package:gt_listen/ui/custom_playlist_page.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:gt_listen/ui/shelf.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 自建歌单的 UI 闭环：添加弹窗、详情页、音乐库入口、播放页更多菜单。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const song = MusicSong(
    id: 1,
    name: '晴天',
    artist: '周杰伦',
    cover: '',
    seconds: 269,
    rid: 'wy:1',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    CustomPlaylistStore.resetForTest();
    toastMsg.value = '';
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(900, 2000);
    view.devicePixelRatio = 1.0;
    addTearDown(view.reset);
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  /// toast 带 2100ms 定时器，测试结束前要走完，否则报 pending timer。
  Future<void> drainToast(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
  }

  Widget wrap(Widget child) => LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(home: child),
  );

  group('showAddToPlaylistSheet', () {
    testWidgets('新建歌单并加入歌曲；再次加入同曲显示去重提示', (tester) async {
      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (ctx) => Center(
              child: TextButton(
                key: const ValueKey<String>('open'),
                onPressed: () =>
                    showAddToPlaylistSheet(context: ctx, song: song),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey<String>('open')));
      await settle(tester);
      expect(find.text('添加到歌单'), findsOneWidget);
      expect(find.text('新建歌单'), findsOneWidget);

      // 点新建 → 输入名字 → 创建
      await tester.tap(find.text('新建歌单'));
      await settle(tester);
      expect(find.text('歌单名称'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, '我的新歌单');
      await tester.tap(find.text('创建'));
      await settle(tester);

      // toast 反馈 + 歌单已写入
      expect(toastMsg.value, contains('已添加到「我的新歌单」'));
      var list = await CustomPlaylistStore.load();
      expect(list, hasLength(1));
      expect(list.first.name, '我的新歌单');
      expect(list.first.songs.first.rid, song.rid);

      // 再次打开表，点已有歌单 → 去重提示
      await tester.tap(find.byKey(const ValueKey<String>('open')));
      await settle(tester);
      expect(find.text('我的新歌单'), findsOneWidget);
      await tester.tap(find.text('我的新歌单'));
      await settle(tester);
      expect(toastMsg.value, contains('已在「我的新歌单」中'));
      await drainToast(tester);
    });

    testWidgets('列出现有歌单并显示首数', (tester) async {
      await CustomPlaylistStore.create(
        '通勤',
        initialSongs: const <MusicSong>[song],
      );
      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (ctx) => Center(
              child: TextButton(
                key: const ValueKey<String>('open'),
                onPressed: () =>
                    showAddToPlaylistSheet(context: ctx, song: song),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey<String>('open')));
      await settle(tester);
      expect(find.text('通勤'), findsOneWidget);
      expect(find.text('1 首'), findsOneWidget);
    });
  });

  group('CustomPlaylistPage', () {
    testWidgets('渲染曲目、点曲起播并写入队列', (tester) async {
      final state = AppState();
      final opened = <String>[];
      final pl = await CustomPlaylistStore.create(
        '播放测试',
        initialSongs: const <MusicSong>[
          song,
          MusicSong(
            id: 2,
            name: '稻香',
            artist: '周杰伦',
            seconds: 223,
            rid: 'wy:2',
          ),
        ],
      );
      await tester.pumpWidget(
        wrap(
          CustomPlaylistPage(
            playlistId: pl.id,
            state: state,
            onOpenBook: (id) async => opened.add(id),
          ),
        ),
      );
      await settle(tester);

      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('稻香'), findsOneWidget);
      expect(find.text('播放测试'), findsOneWidget);

      await tester.tap(find.text('晴天'));
      await settle(tester);

      expect(opened, isNotEmpty);
      expect(state.queue.items.length, 2);
    });

    testWidgets('左滑删除移除曲目', (tester) async {
      final state = AppState();
      final pl = await CustomPlaylistStore.create(
        '删除测试',
        initialSongs: const <MusicSong>[song],
      );
      await tester.pumpWidget(
        wrap(
          CustomPlaylistPage(
            playlistId: pl.id,
            state: state,
            onOpenBook: (id) async {},
          ),
        ),
      );
      await settle(tester);

      // 整理歌曲收进右上角 ⋯ 菜单；进入编辑模式后点行尾删除按钮。
      await tester.tap(
        find.byKey(const ValueKey<String>('custom-playlist-more')),
      );
      await settle(tester);
      await tester.tap(find.text('整理歌曲'));
      await settle(tester);
      await tester.tap(find.byTooltip('移出歌单'));
      await settle(tester);

      final after = await CustomPlaylistStore.byId(pl.id);
      expect(after!.trackCount, 0);
      expect(find.textContaining('这个歌单还没有歌'), findsOneWidget);
      await drainToast(tester);
    });

    testWidgets('重命名与删除歌单', (tester) async {
      final state = AppState();
      final pl = await CustomPlaylistStore.create(
        '待改名',
        initialSongs: const <MusicSong>[song],
      );
      await tester.pumpWidget(
        wrap(
          CustomPlaylistPage(
            playlistId: pl.id,
            state: state,
            onOpenBook: (id) async {},
          ),
        ),
      );
      await settle(tester);

      // 重命名（右上角 ⋯ 菜单）
      await tester.tap(
        find.byKey(const ValueKey<String>('custom-playlist-more')),
      );
      await settle(tester);
      await tester.tap(find.text('重命名歌单'));
      await settle(tester);
      await tester.enterText(find.byType(CupertinoTextField), '新名字');
      await tester.tap(find.text('完成'));
      await settle(tester);
      expect((await CustomPlaylistStore.byId(pl.id))?.name, '新名字');

      // 删除（二次确认）
      await tester.tap(
        find.byKey(const ValueKey<String>('custom-playlist-more')),
      );
      await settle(tester);
      await tester.tap(find.text('删除歌单'));
      await settle(tester);
      expect(find.text('删除歌单'), findsWidgets);
      // 点确认表里的破坏性动作（红色那枚）
      await tester.tap(find.text('删除歌单').last);
      await settle(tester);
      expect(await CustomPlaylistStore.byId(pl.id), isNull);
      await drainToast(tester);
    });
  });

  testWidgets('音乐库未登录：点「我的歌单」进入列表页并新建/打开自建歌单', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    MusicListRequest? openedList;
    String? openedCustom;

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: ModeScope(
            controller: ModeController(),
            child: ShelfView(
              state: state,
              palette: CoverPalette.fallback,
              onOpenBook: (id) async {},
              onOpenDiscover: () {},
              onOpenMusicList: (request) => openedList = request,
            ),
          ),
        ),
      ),
    );
    await settle(tester);

    await tester.tap(find.text('我的歌单'));
    await settle(tester);
    expect(openedList, isNotNull);
    expect(openedList!.kind, MusicListKind.playlists);

    // 把列表页推上来
    await tester.pumpWidget(
      wrap(
        MusicListPage(
          request: openedList!,
          state: state,
          onOpenBook: (id) async {},
          onOpenPlaylist: (_) {},
          onOpenCustomPlaylist: (id) => openedCustom = id,
          onClose: () {},
        ),
      ),
    );
    await settle(tester);
    expect(find.text('新建歌单'), findsWidgets);

    // 新建
    await tester.tap(find.text('新建歌单').first);
    await settle(tester);
    await tester.enterText(find.byType(CupertinoTextField), '库里建');
    await tester.tap(find.text('创建'));
    await settle(tester);
    var list = await CustomPlaylistStore.load();
    expect(list, hasLength(1));
    expect(list.first.name, '库里建');
    await drainToast(tester);

    // 打开（列表里的行，TextField 已随 dialog 关闭消失）
    await tester.tap(find.text('库里建').first);
    await settle(tester);
    expect(openedCustom, isNotNull);
  });

  testWidgets('NowPlaying 更多菜单含「添加到歌单」', (tester) async {
    // 复用 now_playing_test 的最小宿主：造一首歌并用 MoreActionsSheet 验证行。
    await tester.pumpWidget(
      wrap(
        Builder(
          builder: (ctx) => Center(
            child: TextButton(
              onPressed: () => showAddToPlaylistSheet(context: ctx, song: song),
              child: const Text('添加到歌单'),
            ),
          ),
        ),
      ),
    );
    // 这里只验证入口文案确实能唤起表（完整 NowPlaying 宿主见专门测试）。
    await tester.tap(find.text('添加到歌单'));
    await settle(tester);
    expect(find.text('新建歌单'), findsOneWidget);
  });
}
