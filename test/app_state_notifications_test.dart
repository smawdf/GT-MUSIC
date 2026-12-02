import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('progress preserves playback listeners and only announces duration changes structurally', () async {
    final state = AppState();
    addTearDown(state.dispose);
    state.db['fixture'] = const BookAudio(
      id: 'fixture',
      title: 'Fixture',
      artist: '',
      albumId: 1,
      cover: '',
      palette: CoverPalette.fallback,
      total: 1,
      episodes: [
        Episode(index: 1, rid: 'fixture', name: 'Fixture', duration: 240),
      ],
    );
    state.setBook('fixture');
    var playback = 0;
    var structural = 0;
    state.addListener(() => playback++);
    state.structuralChanges.addListener(() => structural++);

    state.markProgress(
      const Duration(seconds: 10),
      const Duration(seconds: 240),
    );
    expect(playback, 1);
    expect(structural, 1);
    state.markProgress(
      const Duration(seconds: 11),
      const Duration(seconds: 240),
    );
    expect(playback, 2);
    expect(structural, 1);
    state.markPlaying(true);
    expect(playback, 3);
    expect(structural, 2);
    state.markProgress(
      const Duration(seconds: 20),
      const Duration(seconds: 240),
    );
    await state.savePlayback(force: true);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('pb.pos'), 20);
    expect(state.position, const Duration(seconds: 20));
  });
}
