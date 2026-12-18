import 'package:flutter/material.dart';

import '../data/library_repository.dart';
import '../domain/abc.dart';
import '../domain/chord_chart.dart';
import '../domain/song.dart';
import 'chart_editor_screen.dart';
import 'chord_format.dart';
import 'practice_view.dart';
import 'score_import.dart';
import 'score_editor_screen.dart';
import 'source_label.dart';
import 'theme.dart';
import 'widgets/chord_grid_view.dart';
import 'widgets/lyrics_pane.dart';
import 'widgets/pill_toggle.dart';
import 'widgets/abc_view.dart';

enum _ViewMode { grid, lyrics, score }

/// Écran de lecture : bascule entre la grille d'accords, les paroles et la
/// partition. Le sélecteur de vue est toujours affiché en haut.
class ChartScreen extends StatefulWidget {
  final Song song;
  final LibraryRepository repository;

  /// Appelé après l'enregistrement d'une grille ou d'une partition modifiée.
  final VoidCallback? onChartSaved;

  const ChartScreen({
    super.key,
    required this.song,
    required this.repository,
    this.onChartSaved,
  });

  @override
  State<ChartScreen> createState() => _ChartScreenState();
}

class _ChartScreenState extends State<ChartScreen> {
  late _ViewMode _mode;

  /// Mode entraînement : le micro valide les accords de la grille un à un.
  bool _practicing = false;

  Representation? get _grid => widget.song.primaryChordGrid;
  Representation? get _score => widget.song.primaryScore;

  // Chargée une fois : l'écran se reconstruit souvent (changement de vue).
  // Remplacée par la grille modifiée après enregistrement.
  late Future<ChordChart>? _chart = _grid == null
      ? null
      : widget.repository.loadChart(_grid!);

  late Future<String>? _abc = _score == null
      ? null
      : widget.repository.loadScoreSource(_score!);

  /// Ouvre l'éditeur sur la partition, une nouvelle (modèle à choisir) ou
  /// celle d'un fichier importé ([imported]) ; enregistre au retour.
  Future<void> _editScore({String? imported}) async {
    String current;
    try {
      current = imported ??
          (_abc == null ? await _newScore() ?? '' : await _abc!);
    } catch (_) {
      return;
    }
    if (current.isEmpty || !mounted) return;
    final edited = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) =>
            ScoreEditorScreen(abc: current, title: widget.song.title),
      ),
    );
    if (edited == null || !mounted) return;
    final ok = await widget.repository.saveScore(widget.song, edited,
        source: imported != null ? 'import' : null);
    if (!mounted) return;
    setState(() {
      _abc = Future.value(edited);
      _mode = _ViewMode.score;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Partition enregistrée.'
              : 'Partition modifiée, mais le stockage local est indisponible : '
                    'elle ne sera pas conservée.',
        ),
      ),
    );
    if (ok) widget.onChartSaved?.call();
  }

  Future<void> _importScore() async {
    final abc = await pickScoreFile(context);
    if (abc != null && mounted) await _editScore(imported: abc);
  }

  /// Modèle de départ d'une nouvelle partition, choisi par l'utilisateur.
  Future<String?> _newScore() async {
    ChordChart? chart;
    try {
      chart = await _chart;
    } catch (_) {}
    if (!mounted) return null;
    final choice = await showModalBottomSheet<(bool, bool)>(
      context: context,
      builder: (_) => _NewScoreSheet(hasChart: chart != null),
    );
    if (choice == null) return null;
    final (piano, withChords) = choice;
    return abcTemplate(
      title: widget.song.title,
      composer: widget.song.artist,
      chart: withChords ? chart : null,
      piano: piano,
      chordName: ChordFormat.display,
    );
  }

  Future<void> _edit() async {
    ChordChart current;
    try {
      current = _chart == null
          ? ChordChart(
              time: const TimeSignature(4, 4),
              sections: [Section(label: 'A', bars: const [])],
            )
          : await _chart!;
    } catch (_) {
      return; // grille illisible : l'erreur est déjà affichée
    }
    if (!mounted) return;
    final edited = await Navigator.of(context).push<ChordChart>(
      MaterialPageRoute(
        builder: (_) =>
            ChartEditorScreen(chart: current, title: widget.song.title),
      ),
    );
    if (edited == null || !mounted) return;
    final ok = await widget.repository.saveChart(widget.song, edited);
    if (!mounted) return;
    setState(() {
      _chart = Future.value(edited);
      _mode = _ViewMode.grid;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Grille enregistrée.'
              : 'Grille modifiée, mais le stockage local est indisponible : '
                    'elle ne sera pas conservée.',
        ),
      ),
    );
    if (ok) widget.onChartSaved?.call();
  }

  @override
  void initState() {
    super.initState();
    // Vue par défaut : grille si dispo, sinon paroles, sinon partition.
    _mode = _grid != null
        ? _ViewMode.grid
        : widget.song.primaryLyrics != null
        ? _ViewMode.lyrics
        : _score != null
        ? _ViewMode.score
        : _ViewMode.lyrics;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final song = widget.song;
    final source = switch (_mode) {
      _ViewMode.grid => _grid,
      _ViewMode.lyrics => song.primaryLyrics,
      _ViewMode.score => _score,
    }?.source;
    final subtitle = [
      ?song.artist,
      if (source != null) 'via ${sourceLabel(source)}',
    ].join('  ·  ');

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 4,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              song.title,
              style: RubatoType.serif(
                size: 19,
                weight: FontWeight.w600,
                color: p.ink,
              ),
              overflow: TextOverflow.ellipsis,
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                style: TextStyle(fontSize: 12, color: p.inkMuted),
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          if (_mode == _ViewMode.grid && _chart != null && !_practicing)
            IconButton(
              onPressed: _edit,
              icon: const Icon(Icons.edit_outlined),
              color: p.brass,
              tooltip: 'Modifier la grille',
            ),
          if (_mode == _ViewMode.score)
            IconButton(
              onPressed: _importScore,
              icon: const Icon(Icons.upload_file),
              color: p.brass,
              tooltip: 'Importer une partition (MusicXML, ABC)',
            ),
          if (_mode == _ViewMode.score && _abc != null)
            IconButton(
              onPressed: _editScore,
              icon: const Icon(Icons.edit_outlined),
              color: p.brass,
              tooltip: 'Modifier la partition',
            ),
          if (_mode == _ViewMode.grid && _chart != null)
            IconButton(
              onPressed: () => setState(() => _practicing = !_practicing),
              icon: Icon(_practicing ? Icons.close : Icons.graphic_eq),
              color: p.brass,
              tooltip: _practicing
                  ? 'Arrêter l\'entraînement'
                  : 'S\'entraîner : jouer les accords un à un',
            ),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: PillToggle<_ViewMode>(
                  value: _mode,
                  options: const {
                    _ViewMode.grid: 'Grille',
                    _ViewMode.lyrics: 'Paroles',
                    _ViewMode.score: 'Partition',
                  },
                  onChanged: (m) => setState(() {
                    _mode = m;
                    _practicing = false;
                  }),
                ),
              ),
              Container(height: 1, color: p.line),
            ],
          ),
        ),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    switch (_mode) {
      case _ViewMode.grid:
        if (_chart == null) {
          return _Message(
            'Pas de grille d\'accords pour ce morceau.',
            action: OutlinedButton.icon(
              onPressed: _edit,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Créer une grille'),
            ),
          );
        }
        return FutureBuilder<ChordChart>(
          future: _chart,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return _Message('Erreur de chargement : ${snapshot.error}');
            }
            final chart = snapshot.data!;
            return _practicing
                ? PracticeView(chart: chart)
                : ChordGridView(chart: chart);
          },
        );
      case _ViewMode.lyrics:
        return LyricsPane(
          song: widget.song,
          repository: widget.repository,
          lyricsRep: widget.song.primaryLyrics,
        );
      case _ViewMode.score:
        if (_abc == null) {
          return _Message(
            'Pas de partition pour ce morceau.',
            action: Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _editScore,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Créer une partition'),
                ),
                OutlinedButton.icon(
                  onPressed: _importScore,
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: const Text('Importer un fichier'),
                ),
              ],
            ),
          );
        }
        return FutureBuilder<String>(
          future: _abc,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return _Message('Erreur de chargement : ${snapshot.error}');
            }
            return AbcView(abc: snapshot.data!);
          },
        );
    }
  }
}

class _Message extends StatelessWidget {
  final String text;
  final Widget? action;
  const _Message(this.text, {this.action});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.palette.inkMuted, height: 1.4),
          ),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    ),
  );
}

/// Choix du modèle d'une nouvelle partition : rend `(piano, avec accords)`.
class _NewScoreSheet extends StatefulWidget {
  final bool hasChart;
  const _NewScoreSheet({required this.hasChart});

  @override
  State<_NewScoreSheet> createState() => _NewScoreSheetState();
}

class _NewScoreSheetState extends State<_NewScoreSheet> {
  late bool _withChords = widget.hasChart;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget option(String title, String subtitle, IconData icon, bool piano) =>
        ListTile(
          leading: Icon(icon, color: p.brass),
          title: Text(title),
          subtitle: Text(subtitle),
          onTap: () => Navigator.of(context).pop((piano, _withChords)),
        );
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Text('Nouvelle partition',
                style: RubatoType.serif(
                    size: 18, weight: FontWeight.w600, color: p.ink)),
          ),
          option('Mélodie', 'Une portée, clef de sol', Icons.music_note, false),
          option('Piano', 'Deux portées, clef de sol et clef de fa',
              Icons.piano, true),
          if (widget.hasChart)
            SwitchListTile(
              value: _withChords,
              onChanged: (v) => setState(() => _withChords = v),
              title: const Text('Reprendre la grille'),
              subtitle: const Text(
                  'Une mesure de silence par mesure, accords au-dessus'),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
