import 'package:flutter/material.dart';

import '../codec/chord_parser.dart';
import '../domain/chart_edit.dart';
import '../domain/chord_chart.dart';
import 'theme.dart';
import 'widgets/chord_grid_view.dart';
import 'widgets/chord_symbol.dart';
import 'widgets/pill_toggle.dart';

/// Édition d'une grille : on touche une mesure, un repère, la tonalité ou la
/// mesure pour les modifier dans une feuille. Rend la grille modifiée à
/// « Enregistrer » (null si on quitte sans enregistrer).
class ChartEditorScreen extends StatefulWidget {
  final ChordChart chart;
  final String title;
  const ChartEditorScreen({
    super.key,
    required this.chart,
    required this.title,
  });

  @override
  State<ChartEditorScreen> createState() => _ChartEditorScreenState();
}

enum _BarAction {
  insertBefore,
  insertAfter,
  duplicate,
  mergeNext,
  split,
  newSection,
  delete,
}

enum _SectionAction { up, down, duplicate, mergeNext, addAfter, delete }

class _ChartEditorScreenState extends State<ChartEditorScreen> {
  late ChordChart _chart = widget.chart;
  final _undo = <ChordChart>[];
  final _redo = <ChordChart>[];
  ({int section, int bar})? _selected;

  bool get _dirty => !identical(_chart, widget.chart);

  void _commit(ChordChart next) => setState(() {
    _undo.add(_chart);
    _redo.clear();
    _chart = next;
  });

  void _undoLast() => setState(() {
    _redo.add(_chart);
    _chart = _undo.removeLast();
  });

  void _redoLast() => setState(() {
    _undo.add(_chart);
    _chart = _redo.removeLast();
  });

  /// Ouvre une feuille qui modifie la grille en direct ; toutes ses retouches
  /// comptent pour une seule étape d'annulation.
  Future<T?> _liveSheet<T>(WidgetBuilder builder) async {
    final before = _chart;
    final result = await showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: builder,
    );
    if (!mounted) return null;
    if (!identical(before, _chart)) {
      setState(() {
        _undo.add(before);
        _redo.clear();
      });
    }
    return result;
  }

  void _live(ChordChart next) => setState(() => _chart = next);

  // --- Mesures -------------------------------------------------------------

  Future<void> _editBar(int s, int b, {bool autofocus = false}) async {
    setState(() => _selected = (section: s, bar: b));
    final action = await _liveSheet<_BarAction>(
      (_) => _BarSheet(
        bar: _chart.sections[s].bars[b],
        time: _chart.time,
        title: _barTitle(s, b),
        isLast: b == _chart.sections[s].bars.length - 1,
        isFirst: b == 0,
        autofocus: autofocus,
        onChanged: (bar) => _live(_chart.replaceBar(s, b, bar)),
      ),
    );
    if (!mounted) return;
    setState(() => _selected = null);
    final c = _chart;
    final bar = c.sections[s].bars[b];
    switch (action) {
      case null:
        break;
      case _BarAction.insertBefore:
        _commit(c.insertBar(s, b, Bar([bar.chords.last])));
        _editBar(s, b, autofocus: true);
      case _BarAction.insertAfter:
        _commit(c.insertBar(s, b + 1, Bar([bar.chords.last])));
        _editBar(s, b + 1, autofocus: true);
      case _BarAction.duplicate:
        _commit(c.duplicateBar(s, b));
      case _BarAction.mergeNext:
        _commit(c.mergeBarWithNext(s, b));
      case _BarAction.split:
        _commit(c.splitBar(s, b));
      case _BarAction.newSection:
        _commit(c.splitSectionAt(s, b));
      case _BarAction.delete:
        _commit(c.removeBar(s, b));
    }
  }

  String _barTitle(int s, int b) {
    final label = _chart.sections[s].label;
    return label == null ? 'Mesure ${b + 1}' : 'Mesure ${b + 1} · $label';
  }

  void _addBar(int s) {
    final bars = _chart.sections[s].bars;
    final last = bars.isEmpty ? _lastChord() : bars.last.chords.last;
    _commit(_chart.insertBar(s, bars.length, Bar([last])));
    _editBar(s, bars.length, autofocus: true);
  }

  Chord _lastChord() {
    for (final sec in _chart.sections.reversed) {
      if (sec.bars.isNotEmpty) return sec.bars.last.chords.last;
    }
    return const Chord(rootName: 'C');
  }

  // --- Sections ------------------------------------------------------------

  Future<void> _editSection(int s) async {
    final action = await _liveSheet<_SectionAction>(
      (_) => _SectionSheet(
        label: _chart.sections[s].label,
        isFirst: s == 0,
        isLast: s == _chart.sections.length - 1,
        onLabel: (l) => _live(_chart.renameSection(s, l)),
      ),
    );
    if (!mounted) return;
    final c = _chart;
    switch (action) {
      case null:
        break;
      case _SectionAction.up:
        _commit(c.moveSection(s, -1));
      case _SectionAction.down:
        _commit(c.moveSection(s, 1));
      case _SectionAction.duplicate:
        _commit(c.duplicateSection(s));
      case _SectionAction.mergeNext:
        _commit(c.mergeSectionWithNext(s));
      case _SectionAction.addAfter:
        _addSection(at: s + 1);
      case _SectionAction.delete:
        _commit(c.removeSection(s));
    }
  }

  void _addSection({int? at}) {
    final i = at ?? _chart.sections.length;
    final used = {for (final sec in _chart.sections) sec.label};
    final label = [
      for (final l in 'ABCDEFGH'.split(''))
        if (!used.contains(l)) l,
    ].firstOrNull;
    _commit(
      _chart.insertSection(
        i,
        Section(
          label: label,
          bars: [
            Bar([_lastChord()]),
          ],
        ),
      ),
    );
    _editBar(i, 0, autofocus: true);
  }

  // --- Tonalité, mesure ----------------------------------------------------

  void _editKey() => _liveSheet<void>(
    (_) => _KeySheet(
      initial: _chart.key,
      onChanged: (k) => _live(_chart.withKey(k)),
    ),
  );

  void _editTime() => _liveSheet<void>(
    (_) => _TimeSheet(
      initial: _chart.time,
      onChanged: (t) => _live(_chart.withTime(t)),
    ),
  );

  // --- Sortie --------------------------------------------------------------

  void _save() {
    final clean = _chart.withSections([
      for (final s in _chart.sections)
        if (s.bars.isNotEmpty) s,
    ]);
    Navigator.of(context).pop(clean);
  }

  Future<void> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quitter sans enregistrer ?'),
        content: const Text('Les modifications de la grille seront perdues.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Continuer'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Abandonner'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 4,
          title: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Modifier la grille',
                style: RubatoType.serif(
                  size: 19,
                  weight: FontWeight.w600,
                  color: p.ink,
                ),
              ),
              Text(
                widget.title,
                style: TextStyle(fontSize: 12, color: p.inkMuted),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            IconButton(
              onPressed: _undo.isEmpty ? null : _undoLast,
              icon: const Icon(Icons.undo),
              tooltip: 'Annuler',
            ),
            IconButton(
              onPressed: _redo.isEmpty ? null : _redoLast,
              icon: const Icon(Icons.redo),
              tooltip: 'Rétablir',
            ),
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 12),
              child: FilledButton(
                onPressed: _dirty ? _save : null,
                child: const Text('Enregistrer'),
              ),
            ),
          ],
        ),
        body: ChordGridView(
          chart: _chart,
          editing: GridEditing(
            selected: _selected,
            onBarTap: _editBar,
            onSectionTap: _editSection,
            onAddBar: _addBar,
            onAddSection: _addSection,
            onKeyTap: _editKey,
            onTimeTap: _editTime,
          ),
        ),
      ),
    );
  }
}

// --- Feuille « mesure » ------------------------------------------------------

class _BarSheet extends StatefulWidget {
  final Bar bar;
  final TimeSignature? time;
  final String title;
  final bool isFirst;
  final bool isLast;
  final bool autofocus;
  final ValueChanged<Bar> onChanged;
  const _BarSheet({
    required this.bar,
    required this.time,
    required this.title,
    required this.isFirst,
    required this.isLast,
    required this.autofocus,
    required this.onChanged,
  });

  @override
  State<_BarSheet> createState() => _BarSheetState();
}

class _BarSheetState extends State<_BarSheet> {
  late final List<TextEditingController> _fields = [
    for (final c in widget.bar.chords)
      TextEditingController(text: c.isNoChord ? 'N.C.' : c.raw),
  ];
  late List<int>? _beats = widget.bar.beats;

  int get _barBeats => widget.time?.beats ?? 4;

  List<Chord> get _chords => [
    for (final f in _fields) ChordParser.parse(f.text),
  ];

  Bar get _bar => barWithBeats(_chords, _beats, widget.time);

  @override
  void initState() {
    super.initState();
    if (widget.autofocus && _fields.isNotEmpty) {
      final f = _fields.first;
      f.selection = TextSelection(baseOffset: 0, extentOffset: f.text.length);
    }
  }

  @override
  void dispose() {
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  void _emit() {
    setState(() {});
    widget.onChanged(_bar);
  }

  void _addChord() {
    _fields.add(TextEditingController());
    _beats = null;
    _emit();
  }

  void _removeChord(int i) {
    _fields.removeAt(i).dispose();
    final b = _beats;
    if (b != null && b.length > i) _beats = [...b]..removeAt(i);
    _emit();
  }

  void _setBeats(int i, int value) {
    _beats = rebalanceBeats(_bar.beatsIn(widget.time), i, value);
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final beats = _bar.beatsIn(widget.time);
    final total = beats.fold<int>(0, (a, b) => a + b);
    final chords = _chords;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.title,
              style: RubatoType.serif(
                size: 18,
                weight: FontWeight.w600,
                color: p.ink,
              ),
            ),
            const SizedBox(height: 16),
            for (var i = 0; i < _fields.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ChordRow(
                  controller: _fields[i],
                  chord: chords[i],
                  beats: beats[i],
                  maxBeats: _barBeats * 2,
                  autofocus: widget.autofocus && i == 0,
                  onChanged: (_) => _emit(),
                  onBeats: (v) => _setBeats(i, v),
                  onRemove: _fields.length > 1 ? () => _removeChord(i) : null,
                ),
              ),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _addChord,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Ajouter un accord'),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    total == _barBeats
                        ? '$total temps sur $_barBeats'
                        : '$total temps pour une mesure à $_barBeats',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12,
                      color: total == _barBeats ? p.inkMuted : p.brass,
                      fontWeight: total == _barBeats
                          ? FontWeight.w400
                          : FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            if (_bar.beats != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    _beats = null;
                    _emit();
                  },
                  child: const Text('Répartir également'),
                ),
              ),
            const SizedBox(height: 8),
            Container(height: 1, color: p.line),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _action(Icons.west, 'Insérer avant', _BarAction.insertBefore),
                _action(Icons.east, 'Insérer après', _BarAction.insertAfter),
                _action(Icons.copy, 'Dupliquer', _BarAction.duplicate),
                if (!widget.isLast)
                  _action(
                    Icons.merge,
                    'Fusionner avec la suivante',
                    _BarAction.mergeNext,
                  ),
                if (_fields.length > 1)
                  _action(
                    Icons.call_split,
                    'Un accord par mesure',
                    _BarAction.split,
                  ),
                if (!widget.isFirst)
                  _action(
                    Icons.segment,
                    'Nouvelle section ici',
                    _BarAction.newSection,
                  ),
                _action(
                  Icons.delete_outline,
                  'Supprimer la mesure',
                  _BarAction.delete,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _action(IconData icon, String label, _BarAction action) => ActionChip(
    avatar: Icon(icon, size: 16),
    label: Text(label),
    onPressed: () => Navigator.of(context).pop(action),
  );
}

/// Un accord de la mesure : aperçu gravé, saisie, temps, suppression.
class _ChordRow extends StatelessWidget {
  final TextEditingController controller;
  final Chord chord;
  final int beats;
  final int maxBeats;
  final bool autofocus;
  final ValueChanged<String> onChanged;
  final ValueChanged<int> onBeats;
  final VoidCallback? onRemove;
  const _ChordRow({
    required this.controller,
    required this.chord,
    required this.beats,
    required this.maxBeats,
    required this.autofocus,
    required this.onChanged,
    required this.onBeats,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unreadable = !chord.isNoChord && chord.root == null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 58,
          height: 52,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: ChordSymbol(chord: chord, size: 22),
            ),
          ),
        ),
        Expanded(
          child: TextField(
            controller: controller,
            autofocus: autofocus,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.none,
            onChanged: onChanged,
            decoration: InputDecoration(
              hintText: 'Am7, Bb^7, C/E, N.C.…',
              errorText: unreadable ? 'Accord non reconnu' : null,
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Column(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _StepButton(
                  icon: Icons.remove,
                  onTap: beats > 1 ? () => onBeats(beats - 1) : null,
                ),
                SizedBox(
                  width: 24,
                  child: Text(
                    '$beats',
                    textAlign: TextAlign.center,
                    style: RubatoType.serif(
                      size: 18,
                      weight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                ),
                _StepButton(
                  icon: Icons.add,
                  onTap: beats < maxBeats ? () => onBeats(beats + 1) : null,
                ),
              ],
            ),
            Text('temps', style: TextStyle(fontSize: 11, color: p.inkMuted)),
          ],
        ),
        IconButton(
          onPressed: onRemove,
          icon: const Icon(Icons.close, size: 20),
          tooltip: 'Retirer l\'accord',
        ),
      ],
    );
  }
}

class _StepButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  const _StepButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: onTap == null ? p.line : p.brass),
        ),
        child: Icon(icon, size: 16, color: onTap == null ? p.line : p.brass),
      ),
    );
  }
}

// --- Feuille « section » -----------------------------------------------------

class _SectionSheet extends StatefulWidget {
  final String? label;
  final bool isFirst;
  final bool isLast;
  final ValueChanged<String?> onLabel;
  const _SectionSheet({
    required this.label,
    required this.isFirst,
    required this.isLast,
    required this.onLabel,
  });

  @override
  State<_SectionSheet> createState() => _SectionSheetState();
}

class _SectionSheetState extends State<_SectionSheet> {
  late final _field = TextEditingController(text: widget.label ?? '');

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Section',
              style: RubatoType.serif(
                size: 18,
                weight: FontWeight.w600,
                color: p.ink,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _field,
              onChanged: widget.onLabel,
              decoration: const InputDecoration(
                labelText: 'Repère',
                hintText: 'A, B, Intro, Refrain… (vide : aucun)',
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!widget.isFirst)
                  _action(Icons.arrow_upward, 'Monter', _SectionAction.up),
                if (!widget.isLast)
                  _action(
                    Icons.arrow_downward,
                    'Descendre',
                    _SectionAction.down,
                  ),
                _action(Icons.copy, 'Dupliquer', _SectionAction.duplicate),
                if (!widget.isLast)
                  _action(
                    Icons.merge,
                    'Fusionner avec la suivante',
                    _SectionAction.mergeNext,
                  ),
                _action(
                  Icons.add,
                  'Nouvelle section après',
                  _SectionAction.addAfter,
                ),
                _action(
                  Icons.delete_outline,
                  'Supprimer la section',
                  _SectionAction.delete,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _action(IconData icon, String label, _SectionAction action) =>
      ActionChip(
        avatar: Icon(icon, size: 16),
        label: Text(label),
        onPressed: () => Navigator.of(context).pop(action),
      );
}

// --- Feuilles « tonalité » et « mesure » -------------------------------------

const _roots = [
  'C',
  'Db',
  'D',
  'Eb',
  'E',
  'F',
  'F#',
  'G',
  'Ab',
  'A',
  'Bb',
  'B',
];
final _keyRe = RegExp(r'^([A-G][#b]?)(m|-)?$');

class _KeySheet extends StatefulWidget {
  final MusicKey? initial;
  final ValueChanged<MusicKey?> onChanged;
  const _KeySheet({required this.initial, required this.onChanged});

  @override
  State<_KeySheet> createState() => _KeySheetState();
}

class _KeySheetState extends State<_KeySheet> {
  String? _root;
  bool _minor = false;

  @override
  void initState() {
    super.initState();
    final m = _keyRe.firstMatch(widget.initial?.name ?? '');
    if (m != null) {
      _root = m.group(1);
      _minor = m.group(2) != null;
    }
  }

  void _emit() {
    setState(() {});
    widget.onChanged(
      _root == null ? null : MusicKey('$_root${_minor ? 'm' : ''}'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Tonalité',
              style: RubatoType.serif(
                size: 18,
                weight: FontWeight.w600,
                color: p.ink,
              ),
            ),
            const SizedBox(height: 16),
            PillToggle<bool>(
              value: _minor,
              options: const {false: 'Majeur', true: 'Mineur'},
              onChanged: (v) {
                _minor = v;
                _emit();
              },
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in _roots)
                  ChoiceChip(
                    label: Text(r),
                    selected: _root == r,
                    onSelected: (_) {
                      _root = r;
                      _emit();
                    },
                  ),
                ChoiceChip(
                  label: const Text('Aucune'),
                  selected: _root == null,
                  onSelected: (_) {
                    _root = null;
                    _emit();
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

const _times = ['2/4', '3/4', '4/4', '5/4', '6/4', '6/8', '7/8', '9/8', '12/8'];

class _TimeSheet extends StatefulWidget {
  final TimeSignature? initial;
  final ValueChanged<TimeSignature?> onChanged;
  const _TimeSheet({required this.initial, required this.onChanged});

  @override
  State<_TimeSheet> createState() => _TimeSheetState();
}

class _TimeSheetState extends State<_TimeSheet> {
  late String? _value = widget.initial?.toString();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final options = {..._times, ?_value};
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Mesure',
              style: RubatoType.serif(
                size: 18,
                weight: FontWeight.w600,
                color: p.ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Les mesures dont les temps ne sont pas fixés à la main sont '
              'réparties d\'office.',
              style: TextStyle(fontSize: 12, color: p.inkMuted),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in options)
                  ChoiceChip(
                    label: Text(t),
                    selected: _value == t,
                    onSelected: (_) {
                      setState(() => _value = t);
                      widget.onChanged(TimeSignature.parse(t));
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
