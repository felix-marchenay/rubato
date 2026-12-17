import 'package:flutter/material.dart';

import '../data/library_repository.dart';
import '../domain/chord_chart.dart';
import '../domain/song.dart';
import 'chart_editor_screen.dart';
import 'practice_view.dart';
import 'source_label.dart';
import 'theme.dart';
import 'widgets/chord_grid_view.dart';
import 'widgets/lyrics_pane.dart';
import 'widgets/pill_toggle.dart';
import 'widgets/score_view.dart';

enum _ViewMode { grid, lyrics, melody }

/// Écran de lecture : bascule entre la grille d'accords, les paroles et la
/// mélodie (partition). Le sélecteur de vue est toujours affiché en haut.
class ChartScreen extends StatefulWidget {
  final Song song;
  final LibraryRepository repository;

  /// Appelé après l'enregistrement d'une grille modifiée.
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
    // Vue par défaut : grille si dispo, sinon paroles, sinon mélodie.
    _mode = _grid != null
        ? _ViewMode.grid
        : widget.song.primaryLyrics != null
        ? _ViewMode.lyrics
        : _score != null
        ? _ViewMode.melody
        : _ViewMode.lyrics;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final song = widget.song;
    final source = switch (_mode) {
      _ViewMode.grid => _grid,
      _ViewMode.lyrics => song.primaryLyrics,
      _ViewMode.melody => _score,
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
                    _ViewMode.melody: 'Mélodie',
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
      case _ViewMode.melody:
        final rep = _score;
        if (rep == null) {
          return const _Message(
            'Aucune partition mélodie pour ce morceau.\n'
            'On peut en ajouter une au format ABC (assets/scores/<id>.abc).',
          );
        }
        return ScoreView(
          song: widget.song,
          repository: widget.repository,
          scoreRep: rep,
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
