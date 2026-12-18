import 'package:flutter_test/flutter_test.dart';
import 'package:mscore/src/domain/abc.dart';
import 'package:mscore/src/domain/chord_chart.dart';

const _head = 'X:1\nT:Essai\nM:4/4\nL:1/8\nK:G\n';

String body(String abc) => abc.substring(abc.indexOf('K:G\n') + 4);

void main() {
  group('lecture', () {
    test('éléments du corps et positions', () {
      final s = AbcScore('$_head"G"G2 A/B/ [CEG]2 z4 |: c\'3/2 _B, :|1 x |]');
      final kinds = s.tokens.map((t) => t.kind).toList();
      expect(kinds, [
        AbcKind.symbol, AbcKind.note, AbcKind.note, AbcKind.note,
        AbcKind.chord, AbcKind.rest, AbcKind.bar, AbcKind.note,
        AbcKind.note, AbcKind.bar, AbcKind.rest, AbcKind.bar,
      ]);
      final g = s.tokens[1];
      expect(s.text.substring(g.start, g.end), 'G2');
      expect(s.durationOf(g), Frac(1, 4));
      expect(s.durationOf(s.tokens[2]), Frac(1, 16));
      expect(s.tokens[0].isChordSymbol, isTrue);
    });

    test('ignore en-têtes, commentaires, décorations et champs en ligne', () {
      final s = AbcScore('$_head%% commentaire A\n!trill!A [K:D] {g}B "^texte"c\nw: la la\n');
      expect(s.tokens.where((t) => t.kind == AbcKind.note).map((t) => t.text),
          ['A', 'B', 'c']);
      expect(s.tokens.where((t) => t.kind == AbcKind.symbol).single.isChordSymbol,
          isFalse);
    });

    test('hauteurs', () {
      expect(AbcNote.parse('C')!.step, 0);
      expect(AbcNote.parse('c')!.step, 7);
      expect(AbcNote.parse("c'")!.step, 14);
      expect(AbcNote.parse('B,')!.step, -1);
      expect(AbcNote.parse('^f/2')!.format(), '^f/2');
      expect(AbcNote(-8, length: Frac(1)).format(), 'B,,');
      expect(AbcNote.parse('G')!.octave, 4);
    });

    test('unité et tonalité', () {
      expect(AbcScore('X:1\nL:1/4\nK:C\n').unit, Frac(1, 4));
      expect(AbcScore('X:1\nK:C\n').unit, Frac(1, 8));
      expect(AbcScore('X:1\nM:2/4\nK:C\n').unit, Frac(1, 16));
      expect(AbcScore('X:1\nM:C|\nK:C\n').unit, Frac(1, 8));
      expect(abcKeyLabel('X:1\nK:Edor\n'), 'E dor');
      expect(abcKeyLabel('X:1\nK:Am\n'), 'Am');
      expect(abcKeyLabel('X:1\nK:Bb clef=bass\n'), 'Bb');
    });
  });

  group('édition', () {
    test('une note posée sur un silence le remplit sans déborder', () {
      final abc = '${_head}z8 | z8 |';
      final rest = AbcScore(abc).firstEvent!.start;
      var e = AbcEditing.insertNote(abc, rest, step: 4, duration: Frac(1, 4));
      expect(body(e.abc), 'G2z6 | z8 |');
      e = AbcEditing.insertNote(e.abc, e.selection, step: 5, duration: Frac(1, 2));
      expect(body(e.abc), 'G2A4z2 | z8 |');
      e = AbcEditing.insertNote(e.abc, e.selection, step: 6, duration: Frac(1, 4));
      expect(body(e.abc), 'G2A4B2 | z8 |');
      // mesure pleine : la note suivante va dans la mesure d'après
      e = AbcEditing.insertNote(e.abc, e.selection, step: 7, duration: Frac(1, 8));
      expect(body(e.abc), 'G2A4B2 | cz7 |');
      expect(AbcScore(e.abc).tokenAt(e.selection)!.text, 'c');
    });

    test('ajout en fin de partition quand rien n\'est sélectionné', () {
      final e = AbcEditing.insertNote('${_head}G2 |', null,
          step: 1, duration: Frac(1, 8));
      expect(body(e.abc), 'G2 | D');
    });

    test('supprimer : note → silence, silence → rien', () {
      final abc = '${_head}G2A2 z4 |';
      final a = AbcScore(abc).tokens[1].start;
      var e = AbcEditing.delete(abc, a);
      expect(body(e.abc), 'G2z2 z4 |');
      e = AbcEditing.delete(e.abc, e.selection!);
      expect(body(e.abc), 'G2 z4 |');
      expect(AbcScore(e.abc).tokenAt(e.selection)!.text, 'G2');
    });

    test('hauteur, altération, octave', () {
      final abc = '$_head^F2 [CEG]';
      final f = AbcScore(abc).firstEvent!.start;
      expect(body(AbcEditing.stepPitch(abc, f, 1).abc), 'G2 [CEG]');
      expect(body(AbcEditing.stepPitch(abc, f, 7).abc), 'f2 [CEG]');
      expect(body(AbcEditing.setAccidental(abc, f, '^').abc), 'F2 [CEG]');
      expect(body(AbcEditing.setAccidental(abc, f, '_').abc), '_F2 [CEG]');
      final chord = AbcScore(abc).tokens.last.start;
      expect(body(AbcEditing.stepPitch(abc, chord, -1).abc), '^F2 [B,DF]');
    });

    test('durée : raccourcir laisse un silence, allonger le reprend', () {
      final abc = '${_head}G4 z4 |';
      final g = AbcScore(abc).firstEvent!.start;
      expect(body(AbcEditing.setDuration(abc, g, Frac(1, 4)).abc), 'G2z2 z4 |');
      expect(body(AbcEditing.setDuration(abc, g, Frac(3, 4)).abc), 'G6 z2 |');
      expect(body(AbcEditing.setDuration(abc, g, Frac(1)).abc), 'G8  |');
    });

    test('symbole d\'accord', () {
      final abc = '$_head"C"G2 A2';
      final s = AbcScore(abc);
      final g = s.tokens[1].start;
      final a = s.tokens[2].start;
      expect(AbcEditing.chordSymbolOf(abc, g), 'C');
      var e = AbcEditing.setChordSymbol(abc, g, 'Am7');
      expect(body(e.abc), '"Am7"G2 A2');
      expect(AbcScore(e.abc).tokenAt(e.selection)!.text, 'G2');
      e = AbcEditing.setChordSymbol(abc, a, 'F');
      expect(body(e.abc), '"C"G2 "F"A2');
      expect(AbcScore(e.abc).tokenAt(e.selection)!.text, 'A2');
      e = AbcEditing.setChordSymbol(abc, g, '');
      expect(body(e.abc), 'G2 A2');
    });

    test('champs d\'en-tête et clé', () {
      var abc = AbcEditing.setField(_head, 'T', 'Autre');
      expect(AbcScore(abc).field('T'), 'Autre');
      abc = AbcEditing.setField(abc, 'Q', '1/4=90');
      expect(abc.indexOf('Q:'), lessThan(abc.indexOf('K:')));
      abc = AbcEditing.setClef(abc, 'bass');
      expect(AbcScore(abc).field('K'), 'G clef=bass');
      abc = AbcEditing.setClef(abc, 'treble');
      expect(AbcScore(abc).field('K'), 'G');
    });
  });

  group('modèle', () {
    test('mesures vides avec les accords de la grille', () {
      final chart = ChordChart(
        key: const MusicKey('E-'),
        time: const TimeSignature(3, 4),
        sections: [
          Section(label: 'A', bars: [
            Bar([const Chord(rootName: 'E', quality: '-')]),
            Bar(const [Chord(rootName: 'A', quality: '-'), Chord(rootName: 'B', quality: '7')],
                beats: const [2, 1]),
          ]),
        ],
      );
      final abc = abcTemplate(title: 'Valse', chart: chart);
      final s = AbcScore(abc);
      expect(s.field('K'), 'Em');
      expect(s.field('M'), '3/4');
      expect(body(abc.replaceFirst('K:Em', 'K:G')), '"E-"z6 | "A-"z4 "B7"z2 |\n');
    });

    test('piano : deux portées, la main gauche sans accords', () {
      final abc = abcTemplate(title: 'P', piano: true);
      expect(abc, contains('%%score {RH LH}'));
      expect(abc, contains('[V:LH] z8 | z8 | z8 | z8 |'));
      final s = AbcScore(abc);
      expect(s.tokens.where((t) => t.kind == AbcKind.rest), hasLength(16));
    });
  });
}
