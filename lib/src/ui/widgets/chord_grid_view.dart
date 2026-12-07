import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../../audio/practice.dart' show ChordRef;
import '../../domain/chord_chart.dart';
import '../theme.dart';
import 'chord_symbol.dart';
import 'meta_chip.dart';

/// Surlignage du mode entraînement : accord à jouer, accords déjà joués.
class GridHighlight {
  final Set<ChordRef> current;
  final Set<ChordRef> done;

  /// Accord que la grille fait défiler à l'écran quand il change.
  final ChordRef? reveal;
  final ValueChanged<ChordRef>? onTap;

  const GridHighlight({
    this.current = const {},
    this.done = const {},
    this.reveal,
    this.onTap,
  });
}

/// Mode édition : tout se touche (en-tête, repères, mesures) et chaque section
/// finit par une case « + ».
class GridEditing {
  final ({int section, int bar})? selected;
  final void Function(int section, int bar) onBarTap;
  final ValueChanged<int> onSectionTap;
  final ValueChanged<int> onAddBar;
  final VoidCallback onAddSection;
  final VoidCallback onKeyTap;
  final VoidCallback onTimeTap;

  const GridEditing({
    this.selected,
    required this.onBarTap,
    required this.onSectionTap,
    required this.onAddBar,
    required this.onAddSection,
    required this.onKeyTap,
    required this.onTimeTap,
  });
}

/// Rendu « grille gravée façon real book » : en-tête (tonalité + mesure),
/// sections marquées d'un repère (A, B…) façon lettre de renvoi, mesures en
/// cases régulières — N par ligne selon la largeur. Dans une mesure, chaque
/// accord prend une largeur proportionnelle à ses temps, marqués d'un trait.
class ChordGridView extends StatefulWidget {
  final ChordChart chart;
  final GridHighlight? highlight;
  final GridEditing? editing;
  const ChordGridView({
    super.key,
    required this.chart,
    this.highlight,
    this.editing,
  });

  @override
  State<ChordGridView> createState() => _ChordGridViewState();
}

class _ChordGridViewState extends State<ChordGridView> {
  final _revealKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _scheduleReveal();
  }

  @override
  void didUpdateWidget(ChordGridView old) {
    super.didUpdateWidget(old);
    if (old.highlight?.reveal != widget.highlight?.reveal ||
        !setEquals(old.highlight?.current, widget.highlight?.current)) {
      _scheduleReveal();
    }
  }

  void _scheduleReveal() {
    if (widget.highlight?.reveal == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _revealKey.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.3,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  int _barsPerRow(double width) {
    if (width >= 900) return 8; // tablette / paysage large
    if (width >= 600) return 6; // grande tablette portrait
    return 4; // téléphone
  }

  @override
  Widget build(BuildContext context) {
    final chart = widget.chart;
    return LayoutBuilder(
      builder: (context, constraints) {
        final barsPerRow = _barsPerRow(constraints.maxWidth);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1040),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ChartHeader(chart: chart, editing: widget.editing),
                  const SizedBox(height: 24),
                  for (var s = 0; s < chart.sections.length; s++) ...[
                    _SectionBlock(
                      section: chart.sections[s],
                      sectionIndex: s,
                      time: chart.time,
                      barsPerRow: barsPerRow,
                      highlight: widget.highlight,
                      editing: widget.editing,
                      revealKey: _revealKey,
                    ),
                    if (s != chart.sections.length - 1)
                      const SizedBox(height: 28),
                  ],
                  if (widget.editing != null) ...[
                    const SizedBox(height: 28),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: widget.editing!.onAddSection,
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Ajouter une section'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Ligne de méta : tonalité et mesure, en petites étiquettes encadrées.
class _ChartHeader extends StatelessWidget {
  final ChordChart chart;
  final GridEditing? editing;
  const _ChartHeader({required this.chart, this.editing});

  @override
  Widget build(BuildContext context) {
    final e = editing;
    if (e != null) {
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          _tap(
            e.onKeyTap,
            MetaChip(
              label: 'TONALITÉ',
              value: '${chart.key ?? '—'}',
              editable: true,
            ),
          ),
          _tap(
            e.onTimeTap,
            MetaChip(
              label: 'MESURE',
              value: '${chart.time ?? '—'}',
              editable: true,
            ),
          ),
        ],
      );
    }
    final chips = <Widget>[
      if (chart.key != null) MetaChip(label: 'TONALITÉ', value: '${chart.key}'),
      if (chart.time != null) MetaChip(label: 'MESURE', value: '${chart.time}'),
    ];
    if (chips.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 10, runSpacing: 10, children: chips);
  }

  Widget _tap(VoidCallback onTap, Widget child) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: child,
  );
}

/// Une section : repère (A, B…) + filet, puis la grille de mesures.
class _SectionBlock extends StatelessWidget {
  final Section section;
  final int sectionIndex;
  final TimeSignature? time;
  final int barsPerRow;
  final GridHighlight? highlight;
  final GridEditing? editing;
  final GlobalKey revealKey;
  const _SectionBlock({
    required this.section,
    required this.sectionIndex,
    required this.time,
    required this.barsPerRow,
    required this.highlight,
    required this.editing,
    required this.revealKey,
  });

  @override
  Widget build(BuildContext context) {
    final e = editing;
    final cells = <Widget>[
      for (var b = 0; b < section.bars.length; b++)
        _BarCell(
          bar: section.bars[b],
          time: time,
          sectionIndex: sectionIndex,
          barIndex: b,
          highlight: highlight,
          revealKey: revealKey,
          selected: e?.selected == (section: sectionIndex, bar: b),
          onTap: e == null ? null : () => e.onBarTap(sectionIndex, b),
        ),
      if (e != null) _AddBarCell(onTap: () => e.onAddBar(sectionIndex)),
    ];
    final rows = <Widget>[
      for (var i = 0; i < cells.length; i += barsPerRow)
        _BarRow(
          cells: cells.sublist(i, (i + barsPerRow).clamp(0, cells.length)),
          barsPerRow: barsPerRow,
        ),
    ];
    final label = section.label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label != null || e != null) ...[
          e == null
              ? _SectionMark(label: label!)
              : InkWell(
                  onTap: () => e.onSectionTap(sectionIndex),
                  borderRadius: BorderRadius.circular(6),
                  child: _SectionMark(label: label ?? '·', editable: true),
                ),
          const SizedBox(height: 10),
        ],
        ...rows,
      ],
    );
  }
}

/// Repère de section en pastille laiton, suivi d'un filet — lettre de renvoi.
class _SectionMark extends StatelessWidget {
  final String label;
  final bool editable;
  const _SectionMark({required this.label, this.editable = false});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      children: [
        Container(
          constraints: const BoxConstraints(minWidth: 26),
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: p.brassTint,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            style: RubatoType.serif(
              size: 14,
              weight: FontWeight.w700,
              color: p.onBrassTint,
            ),
          ),
        ),
        if (editable) ...[
          const SizedBox(width: 6),
          Icon(Icons.edit_outlined, size: 15, color: p.inkMuted),
        ],
        const SizedBox(width: 12),
        Expanded(child: Container(height: 1, color: p.line)),
      ],
    );
  }
}

class _BarRow extends StatelessWidget {
  final List<Widget> cells;
  final int barsPerRow;
  const _BarRow({required this.cells, required this.barsPerRow});

  @override
  Widget build(BuildContext context) {
    final row = <Widget>[
      for (final c in cells) Expanded(child: c),
      // Cases vides pour aligner la dernière ligne.
      for (var i = cells.length; i < barsPerRow; i++)
        const Expanded(child: SizedBox()),
    ];
    // IntrinsicHeight borne la hauteur de la ligne (= case la plus haute) : sans
    // lui, `CrossAxisAlignment.stretch` reçoit une hauteur infinie (Row imbriqué
    // dans un SingleChildScrollView vertical) et fait planter le layout.
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: row),
    );
  }
}

class _BarCell extends StatelessWidget {
  final Bar bar;
  final TimeSignature? time;
  final int sectionIndex;
  final int barIndex;
  final GridHighlight? highlight;
  final GlobalKey revealKey;
  final bool selected;
  final VoidCallback? onTap;
  const _BarCell({
    required this.bar,
    required this.time,
    required this.sectionIndex,
    required this.barIndex,
    required this.highlight,
    required this.revealKey,
    this.selected = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final h = highlight;
    final refs = [
      for (var c = 0; c < bar.chords.length; c++)
        (section: sectionIndex, bar: barIndex, chord: c),
    ];
    final beats = bar.beatsIn(time);
    final irregular = beats.fold<int>(0, (a, b) => a + b) != (time?.beats ?? 4);
    final strong = selected || (h != null && refs.any(h.current.contains));
    final cell = Container(
      key: h?.reveal != null && refs.contains(h!.reveal) ? revealKey : null,
      constraints: const BoxConstraints(minHeight: 72),
      decoration: BoxDecoration(
        color: selected ? p.brassTint : p.surface,
        border: Border.all(
          color: strong ? p.brass : p.line,
          width: strong ? 1.5 : 1,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
      child: Row(
        children: [
          for (var c = 0; c < bar.chords.length; c++)
            Expanded(
              flex: beats[c],
              child: _tappable(
                refs[c],
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _ChordText(
                        chord: bar.chords[c],
                        compact: bar.chords.length > 1,
                        state: h == null
                            ? _ChordState.normal
                            : h.current.contains(refs[c])
                            ? _ChordState.current
                            : h.done.contains(refs[c])
                            ? _ChordState.done
                            : _ChordState.normal,
                      ),
                    ),
                    const SizedBox(height: 6),
                    _BeatTicks(count: beats[c], irregular: irregular),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (onTap == null) return cell;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: cell,
    );
  }

  Widget _tappable(ChordRef ref, Widget child) {
    final onTap = highlight?.onTap;
    if (onTap == null) return child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(ref),
      child: child,
    );
  }
}

/// Un trait par temps sous l'accord : le premier (l'attaque) plus marqué.
/// En laiton quand la mesure n'a pas le compte de temps de la signature.
class _BeatTicks extends StatelessWidget {
  final int count;
  final bool irregular;
  const _BeatTicks({required this.count, required this.irregular});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            Container(
              width: 2,
              height: 7,
              margin: const EdgeInsets.symmetric(horizontal: 2.5),
              decoration: BoxDecoration(
                color: irregular
                    ? p.brass
                    : i == 0
                    ? p.inkMuted
                    : p.line,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
        ],
      ),
    );
  }
}

/// Case « + » en fin de section (mode édition).
class _AddBarCell extends StatelessWidget {
  final VoidCallback onTap;
  const _AddBarCell({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 72),
        decoration: BoxDecoration(border: Border.all(color: p.line)),
        alignment: Alignment.center,
        child: Icon(
          Icons.add,
          color: p.brass,
          semanticLabel: 'Ajouter une mesure',
        ),
      ),
    );
  }
}

enum _ChordState { normal, current, done }

/// Accord de la grille, selon son état en mode entraînement.
class _ChordText extends StatelessWidget {
  final Chord chord;
  final bool compact;
  final _ChordState state;
  const _ChordText({
    required this.chord,
    required this.compact,
    this.state = _ChordState.normal,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = ChordSymbol(
      chord: chord,
      size: compact ? 17.0 : 22.0,
      color: state == _ChordState.current ? p.onBrassTint : null,
    );
    return switch (state) {
      _ChordState.normal => text,
      _ChordState.done => Opacity(opacity: 0.35, child: text),
      _ChordState.current => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: p.brassTint,
          borderRadius: BorderRadius.circular(6),
        ),
        child: text,
      ),
    };
  }
}
