import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';

/// 通知 / 锁屏 / 超级岛第二行。
///
/// 现场（YG 2026-11-23）：放一首歌，通知大标题是歌名，下面那行小字**又是歌名**
/// —— 因为音乐书里 `BookAudio.title` 装的就是歌名，而第二行一直填的是书名。
void main() {
  group('通知第二行写谁', () {
    test('音乐写歌手，不把歌名印两遍', () {
      final s = notifySubtitleOf(
        rid: 'mg:[ID]:6005751UVZE',
        bookTitle: '万里长城永不倒',
        bookArtist: '香港中乐团、叶振棠',
      );
      expect(s, '香港中乐团、叶振棠');
      expect(s, isNot('万里长城永不倒'));
    });

    test('歌手缺失就退回平台名，至少说明这声音从哪来', () {
      expect(
        notifySubtitleOf(rid: 'wy:12345', bookTitle: '晴天', bookArtist: '   '),
        MusicPlatform.netease.label,
      );
      expect(
        notifySubtitleOf(rid: 'qq:abc', bookTitle: '晴天', bookArtist: ''),
        MusicPlatform.qq.label,
      );
    });

    test('有声书照旧写书名：回目名做大标题时，第二行要回答「在听哪一部」', () {
      expect(
        notifySubtitleOf(rid: '188', bookTitle: '白眉大侠', bookArtist: '单田芳'),
        '白眉大侠',
      );
      // 读数听的 rid 也认不出音乐平台，同样按书走。
      expect(
        notifySubtitleOf(rid: 'bili:xyz', bookTitle: '三国演义', bookArtist: ''),
        '三国演义',
      );
    });

    test('书名为空就不给第二行，不留一行空白', () {
      expect(
        notifySubtitleOf(rid: '188', bookTitle: '   ', bookArtist: '单田芳'),
        isNull,
      );
    });

    test('整条链：搜索结果 → 单集专辑 → 通知第二行', () {
      const song = MusicSong(
        id: 1,
        name: '万里长城永不倒',
        artist: '叶振棠',
        album: '单曲发行',
        seconds: 163,
        source: MusicPlatform.migu,
        rid: 'mg:6005751UVZE:1',
      );
      final book = musicBook(song);
      final ep = book.episodes.first;
      expect(ep.notifyTitle, '万里长城永不倒');
      expect(
        notifySubtitleOf(
          rid: ep.rid,
          bookTitle: book.title,
          bookArtist: book.artist,
        ),
        '叶振棠',
      );
    });

    test('第三行：音乐的 album 位留空，别拿歌名去顶', () {
      final music = notifyLineOf(
        rid: 'mg:[ID]:6005751UVZE',
        episodeTitle: '万里长城永不倒',
        bookTitle: '万里长城永不倒',
        bookArtist: '叶振棠',
      );
      expect(music.title, '万里长城永不倒');
      expect(music.subtitle, '叶振棠');
      expect(music.album, isNull);
    });

    test('第三行：听书写主播，空着就不显示', () {
      final book = notifyLineOf(
        rid: '188',
        episodeTitle: '第13回',
        bookTitle: '白眉大侠',
        bookArtist: ' 单田芳 ',
      );
      expect(book.title, '第13回');
      expect(book.subtitle, '白眉大侠');
      expect(book.album, '单田芳');
      expect(
        notifyLineOf(
          rid: '188',
          episodeTitle: '第13回',
          bookTitle: '白眉大侠',
          bookArtist: '',
        ).album,
        isNull,
      );
    });
  });
}
