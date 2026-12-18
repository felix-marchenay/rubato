/// Partition en notation **ABC** : lecture des éléments du corps (notes,
/// silences, accords plaqués, barres, symboles d'accord) avec leur position
/// dans le texte, et opérations d'édition pures qui réécrivent le texte.
///
/// Les positions sont celles qu'abcjs renvoie au clic (`startChar`) : une
/// sélection est l'offset de début d'un élément.
library;

import 'chord_chart.dart';

/// Durée exacte (fraction de ronde, ou multiple de l'unité `L:`).
class Frac implements Comparable<Frac> {
  final int n;
  final int d;

  const Frac._(this.n, this.d);

  factory Frac(int n, [int d = 1]) {
    if (d < 0) {
      n = -n;
      d = -d;
    }
    final g = _gcd(n.abs(), d);
    return Frac._(n ~/ (g == 0 ? 1 : g), d ~/ (g == 0 ? 1 : g));
  }

  static int _gcd(int a, int b) => b == 0 ? a : _gcd(b, a % b);

  Frac operator +(Frac o) => Frac(n * o.d + o.n * d, d * o.d);
  Frac operator -(Frac o) => Frac(n * o.d - o.n * d, d * o.d);
  Frac operator *(Frac o) => Frac(n * o.n, d * o.d);
  Frac operator /(Frac o) => Frac(n * o.d, d * o.n);

  bool get isPositive => n > 0;

  @override
  int compareTo(Frac other) => (n * other.d).compareTo(other.n * d);

  @override
  bool operator ==(Object other) =>
      other is Frac && other.n == n && other.d == d;

  @override
  int get hashCode => Object.hash(n, d);

  /// Suffixe de longueur ABC : `` (1), `2`, `/2`, `3/2`.
  String get abcLength {
    if (n == d) return '';
    if (d == 1) return '$n';
    if (n == 1) return '/$d';
    return '$n/$d';
  }

  static Frac? parse(String s) {
    final m = RegExp(r'^(\d+)/(\d+)$').firstMatch(s.trim());
    if (m == null) return null;
    final d = int.parse(m.group(2)!);
    return d == 0 ? null : Frac(int.parse(m.group(1)!), d);
  }

  /// Longueur ABC (`2`, `/`, `//`, `3/2`, `3/`) en multiple de l'unité.
  static Frac parseLength(String s) {
    if (s.isEmpty) return Frac(1);
    final m = RegExp(r'^(\d*)(/*)(\d*)$').firstMatch(s);
    if (m == null) return Frac(1);
    final num = m.group(1)!.isEmpty ? 1 : int.parse(m.group(1)!);
    final slashes = m.group(2)!.length;
    if (slashes == 0) return Frac(num);
    final den = m.group(3)!.isNotEmpty
        ? int.parse(m.group(3)!)
        : 1 << slashes;
    return den == 0 ? Frac(num) : Frac(num, den);
  }

  @override
  String toString() => '$n/$d';
}

enum AbcKind { note, rest, chord, bar, symbol }

class AbcToken {
  final AbcKind kind;
  final int start;
  final int end;
  final String text;

  const AbcToken(this.kind, this.start, this.end, this.text);

  /// Note, silence ou accord plaqué : ce qui occupe du temps.
  bool get isEvent =>
      kind == AbcKind.note || kind == AbcKind.rest || kind == AbcKind.chord;

  /// Symbole d'accord (« "Am7" »), par opposition à une annotation
  /// (« "^texte" »).
  bool get isChordSymbol =>
      kind == AbcKind.symbol &&
      text.length > 2 &&
      !'^_<>@'.contains(text[1]);

  /// Longueur (multiple de l'unité `L:`), pour un élément qui dure.
  Frac get length {
    final m = _lengthRe.firstMatch(text);
    return Frac.parseLength(m?.group(1) ?? '');
  }

  static final _lengthRe = RegExp(r'(\d*/*\d*)$');

  @override
  String toString() => '$kind@$start:$text';
}

/// Une note : altération, hauteur diatonique et longueur.
///
/// [step] compte les degrés depuis le do central : `C` = 0, `D` = 1, `c` = 7,
/// `C,` = −7, `c'` = 14.
class AbcNote {
  final String accidental;
  final int step;
  final Frac length;

  const AbcNote(this.step, {this.accidental = '', required this.length});

  static final _re =
      RegExp(r"^(\^\^|\^|__|_|=)?([A-Ga-g])([',]*)(\d*/*\d*)$");
  static const _letters = 'CDEFGAB';

  static AbcNote? parse(String text) {
    final m = _re.firstMatch(text);
    if (m == null) return null;
    final letter = m.group(2)!;
    var step = _letters.indexOf(letter.toUpperCase());
    if (letter == letter.toLowerCase()) step += 7;
    for (final c in m.group(3)!.split('')) {
      step += c == "'" ? 7 : -7;
    }
    return AbcNote(step,
        accidental: m.group(1) ?? '', length: Frac.parseLength(m.group(4)!));
  }

  AbcNote copyWith({int? step, String? accidental, Frac? length}) => AbcNote(
        step ?? this.step,
        accidental: accidental ?? this.accidental,
        length: length ?? this.length,
      );

  /// Nom de la note sans octave (« C »…« B »).
  String get letter => _letters[step % 7];

  /// Octave scientifique (le do central est C4).
  int get octave => 4 + (step / 7).floor();

  String format() {
    final degree = step % 7;
    final octave = (step / 7).floor();
    final buf = StringBuffer(accidental);
    if (octave >= 1) {
      buf.write(_letters[degree].toLowerCase());
      buf.write("'" * (octave - 1));
    } else {
      buf.write(_letters[degree]);
      buf.write(',' * -octave);
    }
    buf.write(length.abcLength);
    return buf.toString();
  }
}

/// Lecture d'une partition ABC.
class AbcScore {
  final String text;

  AbcScore(this.text);

  late final List<AbcToken> tokens = _tokenize(text);

  static final _fieldLine = RegExp(r'^[A-Za-z+]:');

  /// Premier champ d'en-tête [name] (`T`, `M`, `L`, `K`…), sans le préfixe.
  String? field(String name) {
    for (final line in text.split('\n')) {
      if (line.startsWith('$name:')) return line.substring(name.length + 1).trim();
    }
    return null;
  }

  /// Unité de longueur (`L:`). Sans elle, la norme ABC prend 1/16 pour une
  /// mesure de moins de 3/4 (2/4, 3/8), sinon 1/8.
  Frac get unit {
    final l = Frac.parse(field('L') ?? '');
    if (l != null) return l;
    final m = field('M') ?? '';
    final meter = m.startsWith('C') ? Frac(1) : Frac.parse(m);
    return meter != null && meter.compareTo(Frac(3, 4)) < 0
        ? Frac(1, 16)
        : Frac(1, 8);
  }

  /// Durée en fraction de ronde d'un élément qui dure.
  Frac durationOf(AbcToken t) => t.length * unit;

  int indexAt(int offset) =>
      tokens.indexWhere((t) => t.start <= offset && offset < t.end);

  AbcToken? tokenAt(int? offset) {
    if (offset == null) return null;
    final i = indexAt(offset);
    return i < 0 ? null : tokens[i];
  }

  AbcToken? get firstEvent => tokens.where((t) => t.isEvent).firstOrNull;

  /// Fin du corps : là où s'ajoute un élément quand rien n'est sélectionné.
  int get bodyEnd {
    var end = text.length;
    while (end > 0 && (text[end - 1] == '\n' || text[end - 1] == ' ')) {
      end--;
    }
    return end;
  }

  /// Notes d'un élément (une seule, ou celles d'un accord plaqué).
  List<AbcNote> notesOf(AbcToken t) {
    switch (t.kind) {
      case AbcKind.note:
        final n = AbcNote.parse(t.text);
        return n == null ? const [] : [n];
      case AbcKind.chord:
        final inner = t.text.substring(1, t.text.lastIndexOf(']'));
        return [
          for (final m in _noteRe.allMatches(inner))
            ?AbcNote.parse(m.group(0)!),
        ];
      default:
        return const [];
    }
  }

  static final _noteRe = RegExp(r"(\^\^|\^|__|_|=)?[A-Ga-g][',]*\d*/*\d*");
  static final _restRe = RegExp(r'[zxZX]\d*/*\d*');
  static final _barRe = RegExp(r'(\[\||:*\|[|\]:]*|:{2,})\d*');
  static final _lengthRe = RegExp(r'\d*/*\d*');

  static List<AbcToken> _tokenize(String abc) {
    final out = <AbcToken>[];
    var pos = 0;
    var inBody = false;
    for (final line in abc.split('\n')) {
      final lineStart = pos;
      pos += line.length + 1;
      if (line.startsWith('%') || _fieldLine.hasMatch(line)) {
        if (line.startsWith('K:')) inBody = true;
        continue;
      }
      if (!inBody) continue;
      _scanLine(line, lineStart, out);
    }
    return out;
  }

  static void _scanLine(String line, int base, List<AbcToken> out) {
    var i = 0;
    void add(AbcKind kind, int end) {
      out.add(AbcToken(kind, base + i, base + end, line.substring(i, end)));
      i = end;
    }

    int closing(String c, int from) {
      final j = line.indexOf(c, from);
      return j < 0 ? line.length : j + 1;
    }

    while (i < line.length) {
      final c = line[i];
      if (c == '%') return;
      if (c == '"') {
        add(AbcKind.symbol, closing('"', i + 1));
        continue;
      }
      if (c == '!' || c == '+') {
        i = closing(c, i + 1);
        continue;
      }
      if (c == '{') {
        i = closing('}', i + 1);
        continue;
      }
      if (c == '[') {
        final next = i + 1 < line.length ? line[i + 1] : '';
        if (RegExp(r'[A-Za-z]').hasMatch(next) &&
            i + 2 < line.length &&
            line[i + 2] == ':') {
          i = closing(']', i + 1);
          continue;
        }
        if (RegExp(r'\d').hasMatch(next)) {
          i++;
          while (i < line.length && RegExp(r'[\d,-]').hasMatch(line[i])) {
            i++;
          }
          continue;
        }
        if (next != '|') {
          final end = closing(']', i + 1);
          final len = _lengthRe.matchAsPrefix(line, end);
          add(AbcKind.chord, len?.end ?? end);
          continue;
        }
      }
      if (c == '|' || c == ':' || c == '[') {
        final m = _barRe.matchAsPrefix(line, i);
        if (m != null && m.end > i) {
          add(AbcKind.bar, m.end);
          continue;
        }
      }
      final rest = _restRe.matchAsPrefix(line, i);
      if (rest != null) {
        add(AbcKind.rest, rest.end);
        continue;
      }
      final note = _noteRe.matchAsPrefix(line, i);
      if (note != null) {
        add(AbcKind.note, note.end);
        continue;
      }
      i++;
    }
  }
}

/// Résultat d'une édition : le nouveau texte et l'élément à sélectionner.
class AbcEdit {
  final String abc;
  final int? selection;
  const AbcEdit(this.abc, this.selection);
}

/// Opérations d'édition. Chacune prend le texte et l'offset de l'élément
/// sélectionné, et rend le texte réécrit.
abstract final class AbcEditing {
  static String _splice(String s, int start, int end, String insert) =>
      s.replaceRange(start, end, insert);

  /// Silence de durée [d] (fraction de ronde) dans l'unité [unit].
  static String rest(Frac d, Frac unit) => 'z${(d / unit).abcLength}';

  /// Le silence à combler en insérant après [from] : [from] lui-même, ou le
  /// prochain élément s'il s'agit d'un silence (en sautant symboles et barres).
  static AbcToken? _restToFill(AbcScore s, AbcToken? from) {
    if (from == null) return null;
    if (from.kind == AbcKind.rest) return from;
    final i = s.tokens.indexOf(from);
    for (var j = i + 1; j < s.tokens.length; j++) {
      final t = s.tokens[j];
      if (t.kind == AbcKind.symbol || t.kind == AbcKind.bar) continue;
      return t.kind == AbcKind.rest ? t : null;
    }
    return null;
  }

  /// Insère un élément de durée [d] après la sélection. S'il tombe sur un
  /// silence, il le remplace (en gardant le reste du silence) : on remplit
  /// les mesures sans les déborder.
  static AbcEdit _insertEvent(
      String abc, int? after, Frac d, String Function(Frac unit) text) {
    final s = AbcScore(abc);
    final from = s.tokenAt(after);
    final fill = _restToFill(s, from);
    final unit = s.unit;
    if (fill != null) {
      final left = s.durationOf(fill) - d;
      final insert = text(unit) + (left.isPositive ? rest(left, unit) : '');
      return AbcEdit(_splice(abc, fill.start, fill.end, insert), fill.start);
    }
    final at = from?.end ?? s.bodyEnd;
    final sep = from == null || from.kind == AbcKind.bar ? ' ' : '';
    return AbcEdit(
        _splice(abc, at, at, '$sep${text(unit)}'), at + sep.length);
  }

  static AbcEdit insertNote(String abc, int? after,
          {required int step, String accidental = '', required Frac duration}) =>
      _insertEvent(
          abc,
          after,
          duration,
          (unit) => AbcNote(step, accidental: accidental, length: duration / unit)
              .format());

  static AbcEdit insertRest(String abc, int? after, {required Frac duration}) =>
      _insertEvent(abc, after, duration, (unit) => rest(duration, unit));

  static AbcEdit insertBar(String abc, int? after) {
    final s = AbcScore(abc);
    final at = s.tokenAt(after)?.end ?? s.bodyEnd;
    return AbcEdit(_splice(abc, at, at, ' |'), at + 1);
  }

  /// Supprime : une note devient un silence de même durée (la mesure reste
  /// juste), un silence ou une barre disparaît.
  static AbcEdit delete(String abc, int at) {
    final s = AbcScore(abc);
    final i = s.indexAt(at);
    if (i < 0) return AbcEdit(abc, at);
    final t = s.tokens[i];
    if (t.kind == AbcKind.note || t.kind == AbcKind.chord) {
      return AbcEdit(_splice(abc, t.start, t.end, 'z${t.length.abcLength}'),
          t.start);
    }
    final prev = i > 0 ? s.tokens[i - 1] : null;
    return AbcEdit(_splice(abc, t.start, t.end, ''), prev?.start);
  }

  static AbcEdit _mapNotes(
      String abc, int at, AbcNote Function(AbcNote n) change) {
    final s = AbcScore(abc);
    final t = s.tokenAt(at);
    if (t == null) return AbcEdit(abc, at);
    String rewrite(String src) => src.replaceAllMapped(
        AbcScore._noteRe, (m) => change(AbcNote.parse(m.group(0)!)!).format());
    switch (t.kind) {
      case AbcKind.note:
        return AbcEdit(_splice(abc, t.start, t.end, rewrite(t.text)), t.start);
      case AbcKind.chord:
        final close = t.text.lastIndexOf(']');
        final inner = rewrite(t.text.substring(1, close));
        return AbcEdit(
            _splice(abc, t.start, t.end, '[$inner${t.text.substring(close)}'),
            t.start);
      default:
        return AbcEdit(abc, at);
    }
  }

  /// Monte ou descend d'autant de degrés (l'altération écrite saute).
  static AbcEdit stepPitch(String abc, int at, int delta) => _mapNotes(
      abc, at, (n) => n.copyWith(step: n.step + delta, accidental: ''));

  /// Pose une altération (`^` dièse, `_` bémol, `=` bécarre) ; la reposer
  /// l'enlève.
  static AbcEdit setAccidental(String abc, int at, String accidental) =>
      _mapNotes(
          abc,
          at,
          (n) => n.copyWith(
              accidental: n.accidental == accidental ? '' : accidental));

  /// Change la durée. Raccourcir laisse un silence derrière ; allonger prend
  /// sur le silence qui suit, s'il y en a un.
  static AbcEdit setDuration(String abc, int at, Frac duration) {
    final s = AbcScore(abc);
    final i = s.indexAt(at);
    if (i < 0 || !s.tokens[i].isEvent) return AbcEdit(abc, at);
    final t = s.tokens[i];
    final unit = s.unit;
    final diff = duration - s.durationOf(t);
    final body = t.text.substring(0, t.text.length - _lengthOf(t.text).length);
    final replaced = '$body${(duration / unit).abcLength}';

    if (!diff.isPositive) {
      final pad = diff.n == 0 ? '' : rest(Frac(0) - diff, unit);
      return AbcEdit(_splice(abc, t.start, t.end, '$replaced$pad'), t.start);
    }
    var j = i + 1;
    while (j < s.tokens.length && s.tokens[j].kind == AbcKind.symbol) {
      j++;
    }
    final next = j < s.tokens.length ? s.tokens[j] : null;
    if (next != null && next.kind == AbcKind.rest) {
      final left = s.durationOf(next) - diff;
      final shrunk = left.isPositive ? rest(left, unit) : '';
      final out = _splice(abc, next.start, next.end, shrunk);
      return AbcEdit(_splice(out, t.start, t.end, replaced), t.start);
    }
    return AbcEdit(_splice(abc, t.start, t.end, replaced), t.start);
  }

  static String _lengthOf(String text) =>
      RegExp(r'\d*/*\d*$').firstMatch(text)?.group(0) ?? '';

  /// Symbole d'accord écrit au-dessus de l'élément ; vide ou null l'enlève.
  static AbcEdit setChordSymbol(String abc, int at, String? symbol) {
    final s = AbcScore(abc);
    final i = s.indexAt(at);
    if (i < 0) return AbcEdit(abc, at);
    final t = s.tokens[i];
    final prev = i > 0 ? s.tokens[i - 1] : null;
    final attached = prev != null &&
        prev.isChordSymbol &&
        abc.substring(prev.end, t.start).trim().isEmpty;
    final sym = symbol?.replaceAll('"', '').trim() ?? '';
    if (attached) {
      final out = _splice(abc, prev.start, prev.end, sym.isEmpty ? '' : '"$sym"');
      return AbcEdit(out, t.start - (prev.end - prev.start) + (sym.isEmpty ? 0 : sym.length + 2));
    }
    if (sym.isEmpty) return AbcEdit(abc, at);
    return AbcEdit(_splice(abc, t.start, t.start, '"$sym"'), t.start + sym.length + 2);
  }

  /// Symbole d'accord posé sur l'élément, ou null.
  static String? chordSymbolOf(String abc, int at) {
    final s = AbcScore(abc);
    final i = s.indexAt(at);
    if (i <= 0) return null;
    final prev = s.tokens[i - 1];
    if (!prev.isChordSymbol ||
        abc.substring(prev.end, s.tokens[i].start).trim().isNotEmpty) {
      return null;
    }
    return prev.text.substring(1, prev.text.length - 1);
  }

  /// Remplace (ou ajoute, juste avant `K:`) un champ d'en-tête ; une valeur
  /// vide l'enlève. `K:` reste le dernier champ, comme l'exige l'ABC.
  static String setField(String abc, String name, String? value) {
    final lines = abc.split('\n');
    final v = value?.trim() ?? '';
    final kIndex = lines.indexWhere((l) => l.startsWith('K:'));
    final headerEnd = kIndex < 0 ? lines.length : kIndex + 1;
    final i = lines
        .sublist(0, headerEnd)
        .indexWhere((l) => l.startsWith('$name:'));
    if (i >= 0) {
      if (v.isEmpty && name != 'K') {
        lines.removeAt(i);
      } else {
        lines[i] = '$name:$v';
      }
    } else if (v.isNotEmpty) {
      lines.insert(kIndex < 0 ? lines.length : kIndex, '$name:$v');
    }
    return lines.join('\n');
  }

  /// Change la clef de toutes les portées sans voix (`K:` … `clef=`).
  static String setClef(String abc, String clef) {
    final k = AbcScore(abc).field('K') ?? 'C';
    final key = k.split(RegExp(r'\s+')).first;
    final rest = k
        .split(RegExp(r'\s+'))
        .skip(1)
        .where((w) => !w.startsWith('clef='))
        .join(' ');
    return setField(abc, 'K',
        [key, if (rest.isNotEmpty) rest, if (clef != 'treble') 'clef=$clef'].join(' '));
  }
}

/// Partition vierge, prête à remplir : mesures de silences, avec les accords
/// de [chart] au-dessus si on en donne une. [piano] : deux portées (clef de
/// sol, clef de fa) liées par une accolade.
String abcTemplate({
  required String title,
  String? composer,
  ChordChart? chart,
  bool piano = false,
  String Function(Chord)? chordName,
}) {
  final time = chart?.time ?? const TimeSignature(4, 4);
  final km = RegExp(r'^([A-G][#b]?)(m|-)?$').firstMatch(chart?.key?.name.trim() ?? '');
  final keyName = km == null ? 'C' : '${km[1]}${km[2] != null ? 'm' : ''}';
  final eighth = Frac(1, 8);
  final fullBar = AbcEditing.rest(Frac(time.beats, time.unit), eighth);
  final name = chordName ?? (Chord c) => c.raw;

  final bars = <String>[];
  final labels = <int, String>{};
  final sections = chart?.sections ?? const <Section>[];
  for (final section in sections) {
    if (section.label != null && sections.length > 1) {
      labels[bars.length] = section.label!;
    }
    for (final bar in section.bars) {
      final beats = bar.beatsIn(time);
      bars.add([
        for (var c = 0; c < bar.chords.length; c++)
          '"${name(bar.chords[c])}"'
              '${AbcEditing.rest(Frac(beats[c], time.unit), eighth)}',
      ].join(' '));
    }
  }
  if (bars.isEmpty) bars.addAll(List.filled(8, fullBar));

  String lines(String voice, bool withChords) {
    final out = StringBuffer();
    for (var i = 0; i < bars.length; i += 4) {
      final row = bars.sublist(i, (i + 4).clamp(0, bars.length)).map((b) =>
          withChords ? b : fullBar);
      if (labels.containsKey(i) && withChords) out.writeln('P:${labels[i]}');
      out.writeln('$voice${row.join(' | ')} |');
    }
    return out.toString();
  }

  final header = StringBuffer()
    ..writeln('X:1')
    ..writeln('T:$title');
  if (composer != null && composer.isNotEmpty) header.writeln('C:$composer');
  header
    ..writeln('M:$time')
    ..writeln('L:1/8');
  if (!piano) {
    header.writeln('K:$keyName');
    return '$header${lines('', true)}';
  }
  header
    ..writeln('%%score {RH LH}')
    ..writeln('V:RH clef=treble')
    ..writeln('V:LH clef=bass')
    ..writeln('K:$keyName');
  final rh = lines('[V:RH] ', true).trimRight().split('\n');
  final lh = lines('[V:LH] ', false).trimRight().split('\n');
  final body = StringBuffer();
  var l = 0;
  for (final line in rh) {
    body.writeln(line);
    if (line.startsWith('[V:RH]') && l < lh.length) body.writeln(lh[l++]);
  }
  return '$header$body';
}

/// Tonalité lisible d'une partition (« Edor » → « Mi dorien » serait trop
/// bavard : on garde la tonique et le mode abrégé, « E dor »).
String? abcKeyLabel(String abc) {
  final k = AbcScore(abc).field('K');
  if (k == null || k.isEmpty) return null;
  final m = RegExp(r'^([A-G][#b]?)\s*([A-Za-z]*)').firstMatch(k);
  if (m == null) return null;
  final mode = m.group(2)!.toLowerCase();
  if (mode.isEmpty || mode.startsWith('maj') || mode.startsWith('ion')) {
    return m.group(1);
  }
  if (mode == 'm' || mode.startsWith('min') || mode.startsWith('aeo')) {
    return '${m.group(1)}m';
  }
  if (mode.startsWith('clef')) return m.group(1);
  return '${m.group(1)} ${mode.substring(0, mode.length.clamp(0, 3))}';
}
