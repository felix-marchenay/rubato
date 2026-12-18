/// Conversion **MusicXML → ABC** (le format de la vue Partition) : fichiers
/// `.musicxml` / `.xml`, ou `.mxl` (le MusicXML compressé que MuseScore
/// exporte par défaut).
///
/// Une voix ABC par portée et par voix MusicXML ; les voix d'une même portée
/// la partagent (`%%score (…)`), les portées d'une partie (piano) sont liées
/// par une accolade. Gère hauteurs et altérations (dans le contexte de
/// l'armure et de la mesure), durées, triolets, liaisons de prolongation,
/// accords plaqués, appoggiatures, silences, reprises et fins, changements
/// de mesure et de tonalité, clefs, tempo, symboles d'accord (`<harmony>`) et
/// paroles (premier couplet).
library;

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../domain/abc.dart';

class MusicXmlException implements Exception {
  final String message;
  const MusicXmlException(this.message);
  @override
  String toString() => message;
}

/// Lit un fichier (octets) : ZIP `.mxl` ou texte MusicXML.
String musicXmlBytesToAbc(List<int> bytes) {
  if (bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    return musicXmlToAbc(_unzip(bytes));
  }
  return musicXmlToAbc(_text(bytes));
}

/// UTF-8, ou UTF-16 signalé par son BOM (Finale exporte en UTF-16).
String _text(List<int> b) {
  if (b.length >= 2 && (b[0] == 0xFF && b[1] == 0xFE || b[0] == 0xFE && b[1] == 0xFF)) {
    final little = b[0] == 0xFF;
    final units = <int>[
      for (var i = 2; i + 1 < b.length; i += 2)
        little ? b[i] | (b[i + 1] << 8) : (b[i] << 8) | b[i + 1],
    ];
    return String.fromCharCodes(units);
  }
  final start = b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF ? 3 : 0;
  return utf8.decode(b.sublist(start), allowMalformed: true);
}

String _unzip(List<int> bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  String? read(String name) {
    final f = zip.findFile(name);
    return f == null ? null : _text(f.content);
  }

  final container = read('META-INF/container.xml');
  if (container != null) {
    final path = XmlDocument.parse(container)
        .findAllElements('rootfile')
        .firstOrNull
        ?.getAttribute('full-path');
    final root = path == null ? null : read(path);
    if (root != null) return root;
  }
  for (final f in zip.files) {
    if (f.isFile &&
        !f.name.startsWith('META-INF') &&
        (f.name.endsWith('.xml') || f.name.endsWith('.musicxml'))) {
      return _text(f.content);
    }
  }
  throw const MusicXmlException('Archive .mxl sans partition MusicXML.');
}

String musicXmlToAbc(String xml) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xml);
  } on XmlException catch (e) {
    throw MusicXmlException('MusicXML illisible : ${e.message}');
  }
  final score = doc.rootElement;
  if (score.name.local == 'score-timewise') {
    throw const MusicXmlException(
        'MusicXML « timewise » non pris en charge (exporter en partwise).');
  }
  if (score.name.local != 'score-partwise') {
    throw const MusicXmlException('Ce fichier n\'est pas une partition MusicXML.');
  }
  return _Converter(score).run();
}

const _steps = 'CDEFGAB';
const _sharpOrder = 'FCGDAEB';
const _majorKeys = [
  'Cb', 'Gb', 'Db', 'Ab', 'Eb', 'Bb', 'F', 'C', 'G', 'D', 'A', 'E', 'B', 'F#', 'C#', //
];
const _minorKeys = [
  'Ab', 'Eb', 'Bb', 'F', 'C', 'G', 'D', 'A', 'E', 'B', 'F#', 'C#', 'G#', 'D#', 'A#', //
];

String _keyName(int fifths, String mode) {
  final i = (fifths + 7).clamp(0, 14);
  return mode == 'minor' ? '${_minorKeys[i]}m' : _majorKeys[i];
}

/// Altération de chaque degré (C…B) imposée par l'armure.
List<int> _keyAlters(int fifths) {
  final alters = List.filled(7, 0);
  for (var i = 0; i < fifths.abs() && i < 7; i++) {
    final letter = fifths > 0 ? _sharpOrder[i] : _sharpOrder[6 - i];
    alters[_steps.indexOf(letter)] = fifths > 0 ? 1 : -1;
  }
  return alters;
}

String _clef(XmlElement clef) {
  final sign = clef.getElement('sign')?.innerText.trim();
  final line = clef.getElement('line')?.innerText.trim();
  final shift = clef.getElement('clef-octave-change')?.innerText.trim();
  switch (sign) {
    case 'F':
      return 'bass';
    case 'C':
      return line == '4' ? 'tenor' : 'alto';
    case 'percussion':
      return 'perc';
    default:
      return shift == '-1' ? 'treble-8' : 'treble';
  }
}

const _kinds = {
  'major': '', 'minor': 'm', 'augmented': '+', 'diminished': 'dim',
  'dominant': '7', 'major-seventh': 'maj7', 'minor-seventh': 'm7',
  'diminished-seventh': 'dim7', 'augmented-seventh': '+7',
  'half-diminished': 'm7b5', 'major-minor': 'm(maj7)', 'major-sixth': '6',
  'minor-sixth': 'm6', 'dominant-ninth': '9', 'major-ninth': 'maj9',
  'minor-ninth': 'm9', 'dominant-11th': '11', 'major-11th': 'maj11',
  'minor-11th': 'm11', 'dominant-13th': '13', 'major-13th': 'maj13',
  'minor-13th': 'm13', 'suspended-second': 'sus2', 'suspended-fourth': 'sus4',
  'power': '5',
};

String _alterSign(String? alter) => switch (double.tryParse(alter ?? '')) {
      1 => '#',
      -1 => 'b',
      2 => '##',
      -2 => 'bb',
      _ => '',
    };

String? _harmony(XmlElement h) {
  final kindEl = h.getElement('kind');
  final kind = kindEl?.innerText.trim() ?? 'major';
  if (kind == 'none') return 'N.C.';
  final root = h.getElement('root');
  if (root == null) return null;
  final step = root.getElement('root-step')?.innerText.trim() ?? '';
  if (step.isEmpty) return null;
  final text = kindEl?.getAttribute('text');
  var symbol = '$step${_alterSign(root.getElement('root-alter')?.innerText)}'
      '${text ?? _kinds[kind] ?? ''}';
  for (final d in h.findElements('degree')) {
    final value = d.getElement('degree-value')?.innerText.trim() ?? '';
    final alter = _alterSign(d.getElement('degree-alter')?.innerText);
    final type = d.getElement('degree-type')?.innerText.trim();
    if (text == null && value.isNotEmpty) {
      symbol += type == 'add' ? 'add$alter$value' : '$alter$value';
    }
  }
  final bass = h.getElement('bass');
  final bassStep = bass?.getElement('bass-step')?.innerText.trim();
  if (bassStep != null && bassStep.isNotEmpty) {
    symbol += '/$bassStep${_alterSign(bass!.getElement('bass-alter')?.innerText)}';
  }
  return symbol;
}

/// Valeurs écrivables en une note (puissance de 2, pointée, double
/// pointée) dont la somme fait [w] ; une seule si [w] l'est déjà.
List<Frac> musicXmlPieces(Frac w) {
  final out = <Frac>[];
  var left = w;
  while (left.isPositive) {
    var p = Frac(4);
    // En dessous de la quadruple croche, abcjs n'écrit plus : le reste tombe.
    while (p.compareTo(left) > 0 && p.compareTo(Frac(1, 64)) > 0) {
      p = p * Frac(1, 2);
    }
    if (p.compareTo(left) > 0) break;
    for (final dots in [Frac(7, 4), Frac(3, 2)]) {
      if ((p * dots).compareTo(left) <= 0) {
        p = p * dots;
        break;
      }
    }
    out.add(p);
    left = left - p;
  }
  return out;
}

/// Rapport du n-olet d'une note, réduit (16:8 → 2:1) ; (1, 1) hors n-olet
/// et au-delà de 9, qu'abcjs n'écrit pas : la note garde alors sa durée réelle.
(int, int) _ratio(XmlElement e) {
  final tm = e.getElement('time-modification');
  final a = int.tryParse(tm?.getElement('actual-notes')?.innerText.trim() ?? '') ?? 1;
  final n = int.tryParse(tm?.getElement('normal-notes')?.innerText.trim() ?? '') ?? 1;
  if (a < 1 || n < 1) return (1, 1);
  final g = a.gcd(n);
  return a ~/ g > 9 ? (1, 1) : (a ~/ g, n ~/ g);
}

bool _tuplet(XmlElement e, String type) =>
    e.findAllElements('tuplet').any((t) => t.getAttribute('type') == type);

/// Nombre de notes du n-olet qui commence à [notes][i] présentes dans cette
/// voix : un n-olet à cheval sur deux portées n'en laisse qu'une partie.
int _tupletLength(List<_Note> notes, int i, int actual) {
  var count = 0;
  var end = notes[i].start;
  for (var j = i; j < notes.length; j++) {
    final e = notes[j].el;
    if (e.getElement('chord') != null || e.getElement('grace') != null) continue;
    if (_ratio(e).$1 != actual || notes[j].start != end) break;
    if (j > i && _tuplet(e, 'start')) break;
    count++;
    end = notes[j].start + notes[j].duration;
    if (_tuplet(e, 'stop')) break;
  }
  return count;
}

/// Une voix ABC : une portée d'une partie, une voix MusicXML.
class _Voice {
  final String id;
  final int part;
  final int staff;
  final String voice;
  String clef = 'treble';
  final bars = <String>[];
  final lyrics = <List<String>>[];
  bool hasLyrics = false;

  _Voice(this.id, this.part, this.staff, this.voice);
}

class _Note {
  final XmlElement el;
  final int start;
  final int duration;
  _Note(this.el, this.start, this.duration);
}

class _Converter {
  final XmlElement score;
  _Converter(this.score);

  final _unit = Frac(1, 8);

  /// Nom de la partie, porté par sa première voix.
  final _names = <_Voice, String>{};

  String run() {
    final parts = score.findElements('part').toList();
    if (parts.isEmpty) throw const MusicXmlException('Partition vide.');
    final names = <String, String>{
      for (final sp in score.findAllElements('score-part'))
        sp.getAttribute('id') ?? '':
            (sp.getElement('part-name')?.innerText ?? '').split(RegExp(r'\s+')).join(' ').trim(),
    };

    final title = score.getElement('work')?.getElement('work-title')?.innerText.trim() ??
        score.getElement('movement-title')?.innerText.trim() ??
        'Sans titre';
    final composer = score
        .findAllElements('creator')
        .where((c) => c.getAttribute('type') == 'composer')
        .firstOrNull
        ?.innerText
        .trim();

    final voices = <_Voice>[];
    final staffGroups = <List<List<_Voice>>>[];
    String? meter;
    String? key;
    String? tempo;
    final globalPrefix = <int, String>{};

    for (var p = 0; p < parts.length; p++) {
      // Tablature (copie d'une autre portée) et percussions : rien à lire.
      final signs = parts[p].findAllElements('sign').map((e) => e.innerText.trim()).toSet();
      if (signs.isNotEmpty && signs.difference({'TAB', 'percussion'}).isEmpty) continue;
      final r = _PartReader(parts[p], p, _unit);
      r.read();
      meter ??= r.firstMeter;
      key ??= r.firstKey;
      tempo ??= r.tempo;
      if (p == 0) globalPrefix.addAll(r.prefixes);
      final byStaff = <List<_Voice>>[];
      for (final staff in r.voices.keys.toList()..sort()) {
        byStaff.add(r.voices[staff]!);
        voices.addAll(r.voices[staff]!);
      }
      final name = names[parts[p].getAttribute('id')];
      if (name != null && name.isNotEmpty && byStaff.isNotEmpty) {
        _names[byStaff.first.first] = name;
      }
      staffGroups.add(byStaff);
    }
    if (voices.isEmpty) throw const MusicXmlException('Aucune note trouvée.');

    final header = StringBuffer()
      ..writeln('X:1')
      ..writeln('T:$title');
    if (composer != null && composer.isNotEmpty) header.writeln('C:$composer');
    header
      ..writeln('M:${meter ?? '4/4'}')
      ..writeln('L:1/8');
    if (tempo != null) header.writeln('Q:1/4=$tempo');

    final single = voices.length == 1;
    if (!single) {
      final groups = <String>[];
      for (final part in staffGroups) {
        final staves = [
          for (final staff in part)
            staff.length == 1
                ? staff.first.id
                : '(${staff.map((v) => v.id).join(' ')})',
        ];
        if (staves.isEmpty) continue;
        groups.add(staves.length > 1 ? '{${staves.join(' ')}}' : staves.first);
      }
      header.writeln('%%score ${groups.join(' ')}');
      for (final v in voices) {
        final name = _names[v];
        header.writeln([
          'V:${v.id}',
          'clef=${v.clef}',
          if (name != null) 'name="${name.replaceAll('"', '')}"',
        ].join(' '));
      }
    }
    header.writeln(
        'K:${key ?? 'C'}${single && voices.first.clef != 'treble' ? ' clef=${voices.first.clef}' : ''}');

    final barCount = voices.map((v) => v.bars.length).reduce((a, b) => a > b ? a : b);
    final body = StringBuffer();
    const perLine = 4;
    for (var start = 0; start < barCount; start += perLine) {
      final end = (start + perLine).clamp(0, barCount);
      for (final v in voices) {
        // abcjs plante sur « [V:x] [M:…] » : la voix passe alors sur sa ligne.
        final line = StringBuffer(single
            ? ''
            : globalPrefix[start] != null
                ? 'V:${v.id}\n'
                : '[V:${v.id}] ');
        for (var b = start; b < end; b++) {
          final prefix = globalPrefix[b];
          if (prefix != null) line.write(prefix);
          line.write(b < v.bars.length ? v.bars[b] : '');
        }
        body.writeln(line.toString().trimRight());
        if (v.hasLyrics) {
          final words = [
            for (var b = start; b < end && b < v.lyrics.length; b++) ...v.lyrics[b],
          ];
          if (words.any((w) => w != '*' && w != '_')) {
            body.writeln('w:${words.join(' ')}');
          }
        }
      }
    }
    return '$header$body';
  }
}

/// Lit une `<part>` : ses voix ABC, mesure par mesure.
class _PartReader {
  final XmlElement part;
  final int index;
  final Frac unit;
  _PartReader(this.part, this.index, this.unit);

  /// Voix ABC par portée (dans l'ordre d'apparition).
  final voices = <int, List<_Voice>>{};
  String? firstMeter;
  String? firstKey;
  String? tempo;

  /// Préfixes de mesure communs (changement de mesure / tonalité) ; seuls ceux
  /// de la première partie sont utilisés.
  final prefixes = <int, String>{};

  int _divisions = 1;

  /// Mesure de silence invisible, pour une voix absente de la mesure m.
  final _emptyBars = <String>[];
  int _fifths = 0;
  final _clefs = <int, String>{};

  _Voice _voice(int staff, String voice) {
    final list = voices.putIfAbsent(staff, () => []);
    for (final v in list) {
      if (v.voice == voice) return v;
    }
    final v = _Voice('P${index + 1}S$staff${list.isEmpty ? '' : 'V$voice'}',
        index, staff, voice)
      ..clef = _clefs[staff] ?? 'treble';
    list.add(v);
    return v;
  }

  Frac _whole(int duration, {int actual = 1, int normal = 1}) =>
      Frac(duration * actual, _divisions * 4 * normal);

  void read() {
    final measures = part.findElements('measure').toList();
    for (var m = 0; m < measures.length; m++) {
      _readMeasure(measures[m], m);
    }
    for (final v in voices.values.expand((l) => l)) {
      _pad(v, measures.length);
    }
  }

  void _pad(_Voice v, int upTo) {
    while (v.bars.length < upTo) {
      v.bars.add(_emptyBars[v.bars.length]);
      v.lyrics.add(const []);
    }
  }

  void _readMeasure(XmlElement measure, int m) {
    var pos = 0;
    var maxPos = 0;
    var lastStart = 0;
    final notes = <(int, String), List<_Note>>{};
    final harmonies = <(int, String)>[];
    var left = '';
    var right = ' |';
    final prefix = StringBuffer();

    for (final el in measure.childElements) {
      switch (el.name.local) {
        case 'attributes':
          final div = int.tryParse(el.getElement('divisions')?.innerText.trim() ?? '');
          if (div != null && div > 0) _divisions = div;
          final keyEl = el.getElement('key');
          final fifths = int.tryParse(keyEl?.getElement('fifths')?.innerText.trim() ?? '');
          if (fifths != null) {
            _fifths = fifths;
            final name = _keyName(fifths, keyEl?.getElement('mode')?.innerText.trim() ?? 'major');
            if (firstKey == null) {
              firstKey = name;
            } else if (m > 0) {
              prefix.write('[K:$name] ');
            }
          }
          final time = el.getElement('time');
          if (time != null) {
            final symbol = time.getAttribute('symbol');
            final beats = time.getElement('beats')?.innerText.trim();
            final type = time.getElement('beat-type')?.innerText.trim();
            final meterText = symbol == 'common'
                ? 'C'
                : symbol == 'cut'
                    ? 'C|'
                    : '$beats/$type';
            if (firstMeter == null) {
              firstMeter = meterText;
            } else if (m > 0) {
              prefix.write('[M:$meterText] ');
            }
          }
          for (final c in el.findElements('clef')) {
            final staff = int.tryParse(c.getAttribute('number') ?? '1') ?? 1;
            _clefs[staff] = _clef(c);
            for (final v in voices[staff] ?? const <_Voice>[]) {
              if (m == 0) v.clef = _clefs[staff]!;
            }
          }
        case 'backup':
          pos -= int.tryParse(el.getElement('duration')?.innerText.trim() ?? '') ?? 0;
          if (pos < 0) pos = 0;
        case 'forward':
          pos += int.tryParse(el.getElement('duration')?.innerText.trim() ?? '') ?? 0;
          if (pos > maxPos) maxPos = pos;
        case 'harmony':
          final h = _harmony(el);
          final offset = int.tryParse(el.getElement('offset')?.innerText.trim() ?? '') ?? 0;
          if (h != null) harmonies.add((pos + offset, h));
        case 'direction':
          final t = el.getElement('sound')?.getAttribute('tempo');
          if (t != null && tempo == null) {
            tempo = double.tryParse(t)?.round().toString();
          }
        case 'barline':
          final loc = el.getAttribute('location') ?? 'right';
          final repeat = el.getElement('repeat')?.getAttribute('direction');
          final ending = el.getElement('ending');
          final style = el.getElement('bar-style')?.innerText.trim();
          if (loc == 'left') {
            if (repeat == 'forward') left = '|: ';
            if (ending != null && ending.getAttribute('type') == 'start') {
              left += '[${(ending.getAttribute('number') ?? '1').replaceAll(' ', '')} ';
            }
          } else {
            if (repeat == 'backward') {
              right = ' :|';
            } else if (style == 'light-heavy') {
              right = ' |]';
            } else if (style == 'light-light') {
              right = ' ||';
            }
          }
        case 'note':
          final isChord = el.getElement('chord') != null;
          final isGrace = el.getElement('grace') != null;
          final duration = isGrace
              ? 0
              : int.tryParse(el.getElement('duration')?.innerText.trim() ?? '') ?? 0;
          final start = isChord ? lastStart : pos;
          final staff = int.tryParse(el.getElement('staff')?.innerText.trim() ?? '1') ?? 1;
          final voice = el.getElement('voice')?.innerText.trim() ?? '1';
          notes.putIfAbsent((staff, voice), () => []).add(_Note(el, start, duration));
          if (!isChord && !isGrace) {
            lastStart = pos;
            pos += duration;
            if (pos > maxPos) maxPos = pos;
          }
      }
    }
    if (prefix.isNotEmpty) prefixes[m] = prefix.toString();
    _emptyBars.add('${musicXmlPieces(_whole(maxPos)).map((p) => 'x${(p / unit).abcLength}').join(' ')}$right ');

    for (final entry in notes.entries) {
      _voice(entry.key.$1, entry.key.$2);
    }
    final all = voices.values.expand((l) => l).toList();
    final top = all.isEmpty ? null : all.first;
    for (final v in all) {
      final list = notes[(v.staff, v.voice)] ?? const <_Note>[];
      final secondary = voices[v.staff]!.first != v;
      final (text, words) = _bar(list, maxPos,
          v == top ? harmonies : const [], invisible: secondary);
      if (words.any((w) => w != '*' && w != '_')) v.hasLyrics = true;
      _pad(v, m);
      var open = left;
      // « |: » en début de mesure remplace la barre de la mesure d'avant.
      if (open.startsWith('|: ') && v.bars.isNotEmpty) {
        final prev = v.bars.last;
        if (prev.endsWith(' | ')) {
          v.bars.last = '${prev.substring(0, prev.length - 3)} |: ';
          open = open.substring(3);
        } else if (prev.endsWith(' :| ')) {
          v.bars.last = '${prev.substring(0, prev.length - 4)} :: ';
          open = open.substring(3);
        }
      }
      v.bars.add('$open$text$right ');
      v.lyrics.add(words);
    }
  }

  /// Une mesure d'une voix : texte ABC et syllabes (une par note).
  (String, List<String>) _bar(
      List<_Note> notes, int length, List<(int, String)> harmonies,
      {bool invisible = false}) {
    final out = StringBuffer();
    final words = <String>[];
    final alters = _keyAlters(_fifths);
    final barAlters = <int, int>{};
    var cursor = 0;
    var grace = <String>[];
    var pendingHarmony = List.of(harmonies);
    var held = false;
    var tupletLeft = 0;
    var plainLeft = 0;

    void chordSymbols(int at) {
      final due = pendingHarmony.where((h) => h.$1 <= at).toList();
      for (final h in due) {
        out.write('"${h.$2.replaceAll('"', '')}"');
      }
      pendingHarmony.removeWhere(due.contains);
    }

    void rest(int duration) {
      if (duration <= 0) return;
      chordSymbols(cursor);
      for (final piece in musicXmlPieces(_whole(duration))) {
        out.write('${invisible ? 'x' : 'z'}${(piece / unit).abcLength} ');
      }
      cursor += duration;
    }

    String pitch(XmlElement n) {
      final p = n.getElement('pitch')!;
      final step = _steps.indexOf(p.getElement('step')!.innerText.trim());
      final octave = int.tryParse(p.getElement('octave')?.innerText.trim() ?? '4') ?? 4;
      final alter = double.tryParse(p.getElement('alter')?.innerText.trim() ?? '0')?.round() ?? 0;
      final abcStep = step + 7 * (octave - 4);
      final current = barAlters[abcStep] ?? alters[step];
      var acc = '';
      if (alter != current) {
        acc = switch (alter) { 2 => '^^', 1 => '^', -1 => '_', -2 => '__', _ => '=' };
        barAlters[abcStep] = alter;
      }
      return AbcNote(abcStep, accidental: acc, length: Frac(1)).format();
    }

    for (var i = 0; i < notes.length; i++) {
      final n = notes[i];
      final el = n.el;
      if (el.getElement('chord') != null) continue;
      if (el.getElement('grace') != null) {
        if (el.getElement('pitch') != null) grace.add(pitch(el));
        continue;
      }
      if (n.start > cursor) rest(n.start - cursor);
      chordSymbols(n.start);

      var (actual, normal) = _ratio(el);
      final tuplet = el.findAllElements('tuplet').where((t) => t.getAttribute('type') == 'start');
      if (grace.isNotEmpty) {
        out.write('{${grace.join()}}');
        grace = [];
      }
      if (actual > 1 && (tupletLeft == 0 && plainLeft == 0 || tuplet.isNotEmpty)) {
        final count = _tupletLength(notes, i, actual);
        // Plus de 9 notes : abcjs ne sait pas, elles gardent leur durée réelle.
        if (count > 9) {
          plainLeft = count;
        } else {
          tupletLeft = count;
          out.write(count == 3 && actual == 3 && normal == 2 ? '(3' : '($actual:$normal:$count');
        }
      }
      if (plainLeft > 0) {
        plainLeft--;
        (actual, normal) = (1, 1);
      } else if (tupletLeft > 0) {
        tupletLeft--;
      }
      final lens = [
        for (final piece in musicXmlPieces(_whole(n.duration, actual: actual, normal: normal)))
          (piece / unit).abcLength,
      ];
      if (lens.isEmpty) continue;
      final group = [
        el,
        for (var j = i + 1; j < notes.length && notes[j].el.getElement('chord') != null; j++)
          notes[j].el,
      ];
      bool tied(XmlElement e) =>
          e.findElements('tie').any((t) => t.getAttribute('type') == 'start');
      if (el.getElement('rest') != null) {
        // abcjs plante sur un silence invisible dans un n-olet.
        final hidden = el.getAttribute('print-object') == 'no' && actual == 1;
        for (final len in lens) {
          out.write('${hidden ? 'x' : 'z'}$len ');
        }
        cursor = n.start + n.duration;
        continue;
      }
      if (el.getElement('pitch') == null) {
        out.write('${lens.map((l) => 'z$l').join(' ')} ');
        cursor = n.start + n.duration;
        continue;
      }
      // Une durée non écrivable devient des notes liées.
      for (var k = 0; k < lens.length; k++) {
        final more = k < lens.length - 1;
        String one(XmlElement e) => '${pitch(e)}${more || tied(e) ? '-' : ''}';
        out.write(group.length == 1
            ? '${pitch(el)}${lens[k]}${more || tied(el) ? '-' : ''}'
            : '[${group.map(one).join()}]${lens[k]}');
      }
      final beam = el.getElement('beam')?.innerText.trim();
      out.write(beam == 'begin' || beam == 'continue' ? '' : ' ');
      cursor = n.start + n.duration;

      final lyric = el
          .findElements('lyric')
          .where((l) => (l.getAttribute('number') ?? '1') == '1')
          .firstOrNull;
      final wasHeld = held;
      held = tied(el);
      if (lyric != null && lyric.getElement('text') != null) {
        final text = lyric.getElement('text')!.innerText.trim().replaceAll(' ', '~');
        final syllabic = lyric.getElement('syllabic')?.innerText.trim();
        words.add(syllabic == 'begin' || syllabic == 'middle' ? '$text-' : text);
      } else {
        words.add(wasHeld || words.isNotEmpty ? '_' : '*');
      }
      for (var k = 1; k < lens.length; k++) {
        words.add('_');
      }
    }
    if (cursor < length) rest(length - cursor);
    for (final h in pendingHarmony) {
      out.write('"${h.$2}"');
    }
    return (out.toString().trim(), words);
  }
}
