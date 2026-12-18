import 'package:flutter/material.dart';

import '../data/library_repository.dart';
import '../data/remote_catalog_service.dart';
import '../domain/abc.dart';
import '../domain/song.dart';
import 'chart_screen.dart';
import 'guide_screen.dart';
import 'listen_screen.dart';
import 'online_search_screen.dart';
import 'score_import.dart';
import 'source_label.dart';
import 'theme.dart';
import 'widgets/update_banner.dart';

/// Écran bibliothèque : table des matières du carnet + recherche.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _repository = const LibraryRepository();
  late Future<List<Song>> _songsFuture;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _songsFuture = _repository.loadSongs();
  }

  void _reload() {
    setState(() => _songsFuture = _repository.loadSongs());
  }

  Future<void> _openOnlineSearch() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OnlineSearchScreen(repository: _repository),
      ),
    );
    // La bibliothèque perso a pu changer : on recharge la liste au retour.
    if (mounted) _reload();
  }

  /// Nouveau morceau à partir d'un fichier de partition (MusicXML, ABC).
  Future<void> _importScore() async {
    final abc = await pickScoreFile(context);
    if (abc == null || !mounted) return;
    final s = AbcScore(abc);
    final title = s.field('T') ?? 'Partition importée';
    final song = Song(
      id: 'import-${RemoteCatalogService.slug(title)}',
      title: title,
      artist: s.field('C'),
    );
    final ok = await _repository.saveScore(song, abc, source: 'import');
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Stockage local indisponible : partition non importée.')));
      return;
    }
    _reload();
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChartScreen(
        song: Song(
          id: song.id,
          title: song.title,
          artist: song.artist,
          representations: [
            LibraryRepository.storeRepresentation(song.id, RepresentationType.score,
                source: 'import'),
          ],
        ),
        repository: _repository,
        onChartSaved: _reload,
      ),
    ));
  }

  List<Song> _filter(List<Song> songs) {
    if (_query.trim().isEmpty) return songs;
    final q = _query.toLowerCase();
    return songs
        .where((s) =>
            s.title.toLowerCase().contains(q) ||
            (s.artist?.toLowerCase().contains(q) ?? false))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: const _Wordmark(),
        actions: [
          IconButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const GuideScreen()),
            ),
            icon: const Icon(Icons.auto_stories_outlined),
            color: p.brass,
            tooltip: 'Guide des styles',
          ),
          IconButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ListenScreen()),
            ),
            icon: const Icon(Icons.graphic_eq),
            color: p.brass,
            tooltip: 'Écouter : reconnaître l\'accord joué',
          ),
          IconButton(
            onPressed: _importScore,
            icon: const Icon(Icons.upload_file),
            color: p.brass,
            tooltip: 'Importer une partition (MusicXML, ABC)',
          ),
          IconButton(
            onPressed: _openOnlineSearch,
            icon: const Icon(Icons.travel_explore),
            color: p.brass,
            tooltip: 'Chercher un morceau en ligne',
          ),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: p.line),
        ),
      ),
      body: Column(
        children: [
          const UpdateBanner(),
          Expanded(child: _songs(p)),
        ],
      ),
    );
  }

  Widget _songs(RubatoPalette p) {
    return FutureBuilder<List<Song>>(
      future: _songsFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('Erreur : ${snapshot.error}'));
        }
        // Pendant un rechargement, la liste précédente reste affichée.
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final songs = _filter(snapshot.data!);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search, size: 20),
                  hintText: 'Rechercher un morceau, un artiste…',
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Row(
                children: [
                  Text(
                    songs.length.toString().padLeft(2, '0'),
                    style: RubatoType.caption(p.brass),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    songs.length > 1 ? 'MORCEAUX' : 'MORCEAU',
                    style: RubatoType.caption(p.inkMuted),
                  ),
                ],
              ),
            ),
            Expanded(
              child: songs.isEmpty
                  ? Center(
                      child: Text('Aucun morceau.',
                          style: TextStyle(color: p.inkMuted)),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: songs.length,
                      itemBuilder: (context, i) => _SongTile(
                        index: i + 1,
                        song: songs[i],
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ChartScreen(
                              song: songs[i],
                              repository: _repository,
                              onChartSaved: _reload,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// Logo texte « rubato » en serif, avec une baseline laiton discrète.
class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          'rubato',
          style: RubatoType.serif(
            size: 26,
            weight: FontWeight.w600,
            color: p.ink,
            style: FontStyle.italic,
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Text('CARNET D’ACCORDS', style: RubatoType.caption(p.brass)),
        ),
      ],
    );
  }
}

/// Ligne de morceau, façon table des matières : numéro laiton, titre gravé,
/// artiste + tags atténués, filet de séparation.
class _SongTile extends StatelessWidget {
  final int index;
  final Song song;
  final VoidCallback onTap;

  const _SongTile({
    required this.index,
    required this.song,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tags = song.tags.join('  ·  ');
    final sources = songSources(song);
    return InkWell(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.line)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 34,
              child: Text(
                index.toString().padLeft(2, '0'),
                style: RubatoType.serif(
                  size: 15,
                  weight: FontWeight.w500,
                  color: p.brass,
                  style: FontStyle.italic,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    style: RubatoType.serif(
                        size: 18, weight: FontWeight.w600, color: p.ink),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      if (song.artist != null) song.artist!,
                      if (tags.isNotEmpty) tags,
                    ].join('   —   '),
                    style: TextStyle(fontSize: 12.5, color: p.inkMuted),
                  ),
                  if (sources != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      'via $sources',
                      style: TextStyle(
                          fontSize: 11.5,
                          color: p.brass,
                          fontStyle: FontStyle.italic),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 20, color: p.line),
          ],
        ),
      ),
    );
  }
}
