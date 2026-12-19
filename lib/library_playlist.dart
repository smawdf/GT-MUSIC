import 'library_store.dart';
import 'music_feed.dart';
import 'music_platform.dart';

// QQ 歌单的 mid 是创建者标识。同一作者可以有多张歌单。
LibraryEntry playlistEntry(MusicPlaylist playlist) {
  final qq = playlist.source == MusicPlatform.qq;
  return LibraryEntry(
    kind: LibraryKind.playlist,
    sourceId: playlist.source.id,
    id: qq || playlist.mid.isEmpty ? '${playlist.id}' : playlist.mid,
    name: playlist.name,
    cover: playlist.cover,
    artist: playlist.desc,
    trackCount: playlist.trackCount,
    quality: playlist.quality,
    creatorMid: qq ? playlist.mid : '',
    playlistKind: playlist.kind,
  );
}

// 收藏、置顶和库内搜索共用同一个还原路径，兼容仅存有字符串 id 的旧记录。
MusicPlaylist playlistFromEntry(LibraryEntry entry) {
  final numeric = int.tryParse(entry.id);
  final source = MusicPlatform.tryOf(entry.sourceId) ?? MusicPlatform.netease;
  final kind = switch (entry.kind) {
    LibraryKind.album => 'album',
    LibraryKind.artist => 'artist',
    LibraryKind.playlist =>
      entry.playlistKind.isEmpty ? 'playlist' : entry.playlistKind,
  };
  return MusicPlaylist(
    id: numeric ?? 0,
    mid: numeric == null ? entry.id : entry.creatorMid,
    name: entry.name,
    cover: entry.cover,
    desc: entry.artist,
    trackCount: entry.trackCount,
    source: source,
    kind: kind,
    quality: entry.quality,
  );
}
