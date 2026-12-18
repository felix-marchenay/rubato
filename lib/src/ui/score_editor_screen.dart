import 'dart:async';

import 'package:flutter/material.dart';

import '../domain/abc.dart';
import 'theme.dart';
import 'widgets/abc_view.dart';

/// Édition d'une partition ABC : toucher un élément le sélectionne, glisser
/// une note la monte ou la descend, la palette saisit et modifie. Le mode
/// « Code » donne la main sur le texte ABC (plusieurs voix, paroles…).
///
/// Renvoie le texte ABC à l'enregistrement, null si on abandonne.
class ScoreEditorScreen extends StatefulWidget {
  final String abc;
  final String title;

  const ScoreEditorScreen({super.key, required this.abc, required this.title});

  @override
  State<ScoreEditorScreen> createState() => _ScoreEditorScreenState();
}

const _durations = <(String, int)>[
  ('Ronde', 1),
  ('Blanche', 2),
  ('Noire', 4),
  ('Croche', 8),
  ('D. croche', 16),
];

const _solfege = ['Do', 'Ré', 'Mi', 'Fa', 'Sol', 'La', 'Si'];

class _ScoreEditorScreenState extends State<ScoreEditorScreen> {
  late String _abc = widget.abc;
  int? _sel;
  final _undo = <(String, int?)>[];
  final _redo = <(String, int?)>[];

  int _durationDen = 4;
  bool _dotted = false;

  /// La sélection vient d'une saisie : une durée choisie vaut pour la
  /// prochaine note, pas pour celle qu'on vient de poser.
  bool _justInserted = false;

  bool _code = false;
  final _codeCtl = TextEditingController();
  Timer? _debounce;

  bool get _dirty => _abc != widget.abc;

  AbcScore get _score => AbcScore(_abc);

  Frac get _duration =>
      _dotted ? Frac(3, 2 * _durationDen) : Frac(1, _durationDen);

  @override
  void initState() {
    super.initState();
    _sel = _score.firstEvent?.start;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _codeCtl.dispose();
    super.dispose();
  }

  void _apply(AbcEdit e, {bool inserted = false}) {
    if (e.abc == _abc && e.selection == _sel) return;
    setState(() {
      if (e.abc != _abc) {
        _undo.add((_abc, _sel));
        _redo.clear();
      }
      _abc = e.abc;
      _sel = e.selection;
      _justInserted = inserted;
    });
  }

  void _undoLast() => setState(() {
        _redo.add((_abc, _sel));
        final (abc, sel) = _undo.removeLast();
        _abc = abc;
        _sel = sel;
        if (_code) _codeCtl.text = _abc;
      });

  void _redoLast() => setState(() {
        _undo.add((_abc, _sel));
        final (abc, sel) = _redo.removeLast();
        _abc = abc;
        _sel = sel;
        if (_code) _codeCtl.text = _abc;
      });

  // --- Sélection -----------------------------------------------------------

  void _onSelect(int start, int step) {
    final token = _score.tokenAt(start);
    if (token == null) return;
    if (step != 0) {
      _apply(AbcEditing.stepPitch(_abc, token.start, step));
      return;
    }
    setState(() {
      _sel = token.start;
      _justInserted = false;
      _syncDuration(token);
    });
  }

  /// La palette reprend la durée de l'élément touché.
  void _syncDuration(AbcToken t) {
    if (!t.isEvent) return;
    final d = _score.durationOf(t);
    for (final (_, den) in _durations) {
      if (d == Frac(1, den)) {
        _durationDen = den;
        _dotted = false;
        return;
      }
      if (d == Frac(3, 2 * den)) {
        _durationDen = den;
        _dotted = true;
        return;
      }
    }
  }

  AbcToken? get _selected => _score.tokenAt(_sel);

  /// Hauteur de référence pour une nouvelle note : la note sélectionnée ou la
  /// dernière avant elle ; sinon le si du milieu de la portée de sol.
  int get _referenceStep {
    final s = _score;
    final upTo = _sel ?? s.text.length;
    for (final t in s.tokens.reversed) {
      if (t.start > upTo) continue;
      final notes = s.notesOf(t);
      if (notes.isNotEmpty) return notes.last.step;
    }
    return 6;
  }

  // --- Actions -------------------------------------------------------------

  void _note(int degree) {
    final ref = _referenceStep;
    final step = degree + 7 * ((ref - degree) / 7).round();
    _apply(
        AbcEditing.insertNote(_abc, _sel, step: step, duration: _duration),
        inserted: true);
  }

  void _rest() => _apply(AbcEditing.insertRest(_abc, _sel, duration: _duration),
      inserted: true);

  void _bar() => _apply(AbcEditing.insertBar(_abc, _sel), inserted: true);

  void _delete() {
    if (_sel == null) return;
    _apply(AbcEditing.delete(_abc, _sel!));
  }

  void _withSelection(AbcEdit Function(int at) edit) {
    final at = _sel;
    if (at == null) return;
    _apply(edit(at), inserted: _justInserted);
  }

  void _pickDuration(int den) {
    setState(() => _durationDen = den);
    _applyDurationToSelection();
  }

  void _toggleDot() {
    setState(() => _dotted = !_dotted);
    _applyDurationToSelection();
  }

  void _applyDurationToSelection() {
    final t = _selected;
    if (_justInserted || t == null || !t.isEvent) return;
    _apply(AbcEditing.setDuration(_abc, t.start, _duration));
  }

  Future<void> _chordSymbol() async {
    final at = _sel;
    final t = _selected;
    if (at == null || t == null || !t.isEvent) return;
    final ctl = TextEditingController(text: AbcEditing.chordSymbolOf(_abc, at));
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Accord au-dessus'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Am7, G/B… (vide : aucun)'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, ctl.text),
              child: const Text('OK')),
        ],
      ),
    );
    ctl.dispose();
    if (value == null) return;
    _apply(AbcEditing.setChordSymbol(_abc, at, value));
  }

  Future<void> _properties() async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PropertiesSheet(abc: _abc),
    );
    if (result != null && result != _abc) {
      _apply(AbcEdit(result, AbcScore(result).firstEvent?.start));
    }
  }

  void _toggleCode() {
    _debounce?.cancel();
    setState(() {
      if (_code) {
        _abc = _codeCtl.text;
        _sel = _score.firstEvent?.start;
      } else {
        _undo.add((_abc, _sel));
        _redo.clear();
        _codeCtl.text = _abc;
      }
      _code = !_code;
    });
  }

  void _onCodeChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _abc = text);
    });
  }

  // --- Sortie --------------------------------------------------------------

  void _save() {
    _debounce?.cancel();
    Navigator.of(context).pop(_code ? _codeCtl.text : _abc);
  }

  Future<void> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quitter sans enregistrer ?'),
        content: const Text('Les modifications de la partition seront perdues.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Continuer')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Abandonner')),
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
              Text('Modifier la partition',
                  style: RubatoType.serif(
                      size: 19, weight: FontWeight.w600, color: p.ink)),
              Text(widget.title,
                  style: TextStyle(fontSize: 12, color: p.inkMuted),
                  overflow: TextOverflow.ellipsis),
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
            IconButton(
              onPressed: _code ? null : _properties,
              icon: const Icon(Icons.tune),
              tooltip: 'Titre, mesure, tonalité, clef',
            ),
            IconButton(
              onPressed: _toggleCode,
              icon: Icon(_code ? Icons.piano : Icons.code),
              color: _code ? p.brass : null,
              tooltip: _code ? 'Revenir à la palette' : 'Code ABC',
            ),
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 12),
              child: FilledButton(
                onPressed: _dirty || _code ? _save : null,
                child: const Text('Enregistrer'),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              flex: 3,
              child: AbcView(
                abc: _abc,
                selection: _code ? null : _sel,
                editable: !_code,
                onSelect: _onSelect,
              ),
            ),
            Container(height: 1, color: p.line),
            if (_code)
              Expanded(flex: 2, child: _CodePane(
                controller: _codeCtl,
                onChanged: _onCodeChanged,
              ))
            else
              _palette(p),
          ],
        ),
      ),
    );
  }

  String _describe() {
    final t = _selected;
    if (t == null) return 'Touchez une note pour la sélectionner.';
    final s = _score;
    switch (t.kind) {
      case AbcKind.bar:
        return 'Barre de mesure';
      case AbcKind.symbol:
        return 'Texte « ${t.text.replaceAll('"', '')} »';
      default:
    }
    final d = durationName(s.durationOf(t));
    final chord = AbcEditing.chordSymbolOf(_abc, t.start);
    final what = t.kind == AbcKind.rest
        ? 'Silence'
        : s.notesOf(t).map(frenchNoteName).join(' + ');
    return [what, ?d, if (chord != null) 'accord $chord'].join(' · ');
  }

  Widget _palette(RubatoPalette p) {
    final t = _selected;
    final hasNote = t != null && (t.kind == AbcKind.note || t.kind == AbcKind.chord);
    final hasEvent = t != null && t.isEvent;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 6, left: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(_describe(),
                    style: TextStyle(fontSize: 12.5, color: p.inkMuted)),
              ),
            ),
            _KeyRow([
              for (final (label, den) in _durations)
                _Key(label,
                    small: true,
                    selected: _durationDen == den,
                    onTap: () => _pickDuration(den)),
              _Key('Pointée',
                  small: true, selected: _dotted, onTap: _toggleDot),
            ]),
            _KeyRow([
              for (var i = 0; i < 7; i++)
                _Key(_solfege[i], serif: true, onTap: () => _note(i)),
              _Key('Silence', small: true, onTap: _rest),
            ]),
            _KeyRow([
              _Key('♯', serif: true,
                  onTap: hasNote ? () => _withSelection((at) => AbcEditing.setAccidental(_abc, at, '^')) : null,
                  tooltip: 'Dièse'),
              _Key('♭', serif: true,
                  onTap: hasNote ? () => _withSelection((at) => AbcEditing.setAccidental(_abc, at, '_')) : null,
                  tooltip: 'Bémol'),
              _Key('♮', serif: true,
                  onTap: hasNote ? () => _withSelection((at) => AbcEditing.setAccidental(_abc, at, '=')) : null,
                  tooltip: 'Bécarre'),
              _Key.icon(Icons.keyboard_arrow_up,
                  onTap: hasNote ? () => _withSelection((at) => AbcEditing.stepPitch(_abc, at, 1)) : null,
                  tooltip: 'Un degré plus haut'),
              _Key.icon(Icons.keyboard_arrow_down,
                  onTap: hasNote ? () => _withSelection((at) => AbcEditing.stepPitch(_abc, at, -1)) : null,
                  tooltip: 'Un degré plus bas'),
              _Key.icon(Icons.keyboard_double_arrow_up,
                  onTap: hasNote ? () => _withSelection((at) => AbcEditing.stepPitch(_abc, at, 7)) : null,
                  tooltip: 'Une octave plus haut'),
              _Key.icon(Icons.keyboard_double_arrow_down,
                  onTap: hasNote ? () => _withSelection((at) => AbcEditing.stepPitch(_abc, at, -7)) : null,
                  tooltip: 'Une octave plus bas'),
            ]),
            _KeyRow([
              _Key('Accord', small: true,
                  onTap: hasEvent ? _chordSymbol : null,
                  tooltip: 'Symbole d\'accord au-dessus de la note'),
              _Key('Barre |', small: true, onTap: _bar,
                  tooltip: 'Barre de mesure après la sélection'),
              _Key.icon(Icons.backspace_outlined,
                  onTap: _sel == null ? null : _delete,
                  tooltip: 'Supprimer (une note devient un silence)'),
            ]),
          ],
        ),
      ),
    );
  }
}

/// « noire », « croche pointée »… ; null pour une durée hors palette.
String? durationName(Frac d) {
  const names = {1: 'ronde', 2: 'blanche', 4: 'noire', 8: 'croche', 16: 'double croche'};
  for (final e in names.entries) {
    if (d == Frac(1, e.key)) return e.value;
    if (d == Frac(3, 2 * e.key)) return '${e.value} pointée';
  }
  return null;
}

/// Nom français avec octave (Do3 = do central), altération écrite comprise.
String frenchNoteName(AbcNote n) {
  const acc = {'^': '♯', '^^': '𝄪', '_': '♭', '__': '𝄫', '=': '♮'};
  return '${_solfege[n.step % 7]}${acc[n.accidental] ?? ''}${n.octave - 1}';
}

class _KeyRow extends StatelessWidget {
  final List<Widget> children;
  const _KeyRow(this.children);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          for (final c in children)
            Expanded(
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: c)),
        ]),
      );
}

class _Key extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool selected;
  final bool serif;
  final bool small;
  final String? tooltip;

  const _Key(String this.label,
      {this.onTap,
      this.selected = false,
      this.serif = false,
      this.small = false,
      this.tooltip})
      : icon = null;

  const _Key.icon(IconData this.icon, {this.onTap, this.tooltip})
      : label = null,
        selected = false,
        serif = false,
        small = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onTap != null;
    final fg = selected
        ? p.onBrass
        : enabled
            ? p.ink
            : p.inkMuted.withValues(alpha: 0.45);
    final child = icon != null
        ? Icon(icon, size: 20, color: fg)
        : Text(
            label!,
            maxLines: 1,
            overflow: TextOverflow.fade,
            softWrap: false,
            style: serif
                ? RubatoType.serif(size: 16, weight: FontWeight.w600, color: fg)
                : TextStyle(
                    fontSize: small ? 11.5 : 13,
                    fontWeight: FontWeight.w600,
                    color: fg),
          );
    final key = Material(
      color: selected ? p.brass : p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: selected ? p.brass : p.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: SizedBox(height: 40, child: Center(child: child)),
      ),
    );
    return tooltip == null ? key : Tooltip(message: tooltip!, child: key);
  }
}

class _CodePane extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  const _CodePane({required this.controller, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        maxLines: null,
        expands: true,
        textAlignVertical: TextAlignVertical.top,
        autocorrect: false,
        enableSuggestions: false,
        style: TextStyle(
            fontFamily: 'monospace', fontSize: 13, height: 1.4, color: p.ink),
        decoration: const InputDecoration(
          hintText: 'X:1\nT:Titre\nM:4/4\nL:1/8\nK:C\nCDEF GABc |',
        ),
      ),
    );
  }
}

/// En-tête de la partition : titre, compositeur, mesure, tonalité, tempo, clef.
class _PropertiesSheet extends StatefulWidget {
  final String abc;
  const _PropertiesSheet({required this.abc});

  @override
  State<_PropertiesSheet> createState() => _PropertiesSheetState();
}

class _PropertiesSheetState extends State<_PropertiesSheet> {
  late final AbcScore _s = AbcScore(widget.abc);
  late final _title = TextEditingController(text: _s.field('T'));
  late final _composer = TextEditingController(text: _s.field('C'));
  late final _meter = TextEditingController(text: _s.field('M') ?? '4/4');
  late final _key = TextEditingController(
      text: (_s.field('K') ?? 'C').split(RegExp(r'\s+')).first);
  late final _tempo = TextEditingController(text: _s.field('Q'));
  late String _clef = RegExp(r'clef=(\w+)').firstMatch(_s.field('K') ?? '')?.group(1) ??
      'treble';

  @override
  void dispose() {
    for (final c in [_title, _composer, _meter, _key, _tempo]) {
      c.dispose();
    }
    super.dispose();
  }

  void _done() {
    var abc = widget.abc;
    abc = AbcEditing.setField(abc, 'T', _title.text);
    abc = AbcEditing.setField(abc, 'C', _composer.text);
    abc = AbcEditing.setField(abc, 'M', _meter.text);
    abc = AbcEditing.setField(abc, 'Q', _tempo.text);
    final k = (_s.field('K') ?? 'C').split(RegExp(r'\s+'));
    final key = _key.text.trim().isEmpty ? 'C' : _key.text.trim();
    abc = AbcEditing.setField(abc, 'K', [key, ...k.skip(1)].join(' '));
    abc = AbcEditing.setClef(abc, _clef);
    Navigator.of(context).pop(abc);
  }

  Widget _field(String label, TextEditingController c, {String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: c,
          decoration: InputDecoration(labelText: label, hintText: hint),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Partition',
                style: RubatoType.serif(
                    size: 18, weight: FontWeight.w600, color: p.ink)),
            const SizedBox(height: 14),
            _field('Titre', _title),
            _field('Compositeur', _composer),
            Row(children: [
              Expanded(child: _field('Mesure', _meter, hint: '4/4, 6/8, C|')),
              const SizedBox(width: 12),
              Expanded(child: _field('Tonalité', _key, hint: 'G, Em, Ddor')),
              const SizedBox(width: 12),
              Expanded(child: _field('Tempo', _tempo, hint: '1/4=100')),
            ]),
            const SizedBox(height: 4),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'treble', label: Text('Clef de sol')),
                ButtonSegment(value: 'bass', label: Text('Clef de fa')),
                ButtonSegment(value: 'alto', label: Text('Clef d\'ut')),
              ],
              selected: {_clef},
              onSelectionChanged: (s) => setState(() => _clef = s.first),
            ),
            const SizedBox(height: 6),
            Text(
              'Pour plusieurs portées (piano, voix + accompagnement), passer '
              'par le code ABC (V:).',
              style: TextStyle(fontSize: 11.5, color: p.inkMuted),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(onPressed: _done, child: const Text('Appliquer')),
            ),
          ],
        ),
      ),
    );
  }
}
