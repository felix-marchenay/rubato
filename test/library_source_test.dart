import 'package:flutter_test/flutter_test.dart';
import 'package:mscore/src/data/catalog_repository.dart';
import 'package:mscore/src/data/library_repository.dart';
import 'package:mscore/src/data/user_library_store.dart';
import 'package:mscore/src/domain/song.dart';

class _EmptyCatalog implements CatalogRepository {
  @override
  Future<List<Song>> loadSongs() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryStore implements UserLibraryStore {
  final files = <String, String>{};
  String? index;

  @override
  Future<String?> read(String songId, String type) async =>
      files['$songId/$type'];
  @override
  Future<bool> write(String songId, String type, String content) async {
    files['$songId/$type'] = content;
    return true;
  }

  @override
  Future<String?> readIndex() async => index;
  @override
  Future<bool> writeIndex(String json) async {
    index = json;
    return true;
  }
}

void main() {
  test('la source de chaque représentation survit au rechargement', () async {
    final repo = LibraryRepository(
        catalog: _EmptyCatalog(), store: _MemoryStore());
    Future<void> add(RepresentationType type, String? source) =>
        repo.addRepresentation(
          songId: 'creep',
          title: 'Creep',
          type: type,
          content: '{}',
          source: source,
        );

    await add(RepresentationType.chordGrid, 'irealpro');
    await add(RepresentationType.lyrics, 'lrclib');
    // Grille modifiée puis réenregistrée sans source : l'origine reste.
    await add(RepresentationType.chordGrid, null);

    final song = (await repo.loadSongs()).single;
    expect(song.primaryChordGrid?.source, 'irealpro');
    expect(song.primaryLyrics?.source, 'lrclib');
  });
}
