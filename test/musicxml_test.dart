import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mscore/src/codec/musicxml_codec.dart';
import 'package:mscore/src/domain/abc.dart';
import 'package:mscore/src/ui/score_import.dart';

String _note(String step, int octave, int duration,
        {int alter = 0, String extra = '', String type = 'quarter'}) =>
    '<note><pitch><step>$step</step>${alter == 0 ? '' : '<alter>$alter</alter>'}'
    '<octave>$octave</octave></pitch><duration>$duration</duration>$extra'
    '<type>$type</type></note>';

String _score(String measures, {String parts = '<score-part id="P1"><part-name>Flûte</part-name></score-part>'}) => '''
<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <work><work-title>Essai</work-title></work>
  <identification><creator type="composer">Anonyme</creator></identification>
  <part-list>$parts</part-list>
  $measures
</score-partwise>''';

const _attrs = '<attributes><divisions>2</divisions><key><fifths>1</fifths></key>'
    '<time><beats>4</beats><beat-type>4</beat-type></time>'
    '<clef><sign>G</sign><line>2</line></clef></attributes>';

String _body(String abc) => abc.substring(abc.indexOf('\nK:') + 1).split('\n').skip(1).join('\n');

void main() {
  test('mélodie : en-tête, altérations dans l\'armure et dans la mesure', () {
    final abc = musicXmlToAbc(_score('''
<part id="P1">
  <measure number="1">$_attrs
    <direction><sound tempo="96"/></direction>
    ${_note('G', 4, 2)}${_note('F', 4, 2, alter: 1)}${_note('F', 4, 2)}${_note('F', 4, 2)}
  </measure>
  <measure number="2">
    ${_note('C', 5, 4, alter: 1, type: 'half')}<note><rest/><duration>4</duration><type>half</type></note>
    <barline location="right"><bar-style>light-heavy</bar-style></barline>
  </measure>
</part>'''));
    final s = AbcScore(abc);
    expect(s.field('T'), 'Essai');
    expect(s.field('C'), 'Anonyme');
    expect(s.field('M'), '4/4');
    expect(s.field('K'), 'G');
    expect(s.field('Q'), '1/4=96');
    // F# est dans l'armure ; le bécarre vaut jusqu'à la fin de la mesure.
    expect(_body(abc).trim(), 'G2 F2 =F2 F2 | ^c4 z4 |]');
  });

  test('accords, liaisons, triolets, appoggiatures, durée découpée', () {
    const tm = '<time-modification><actual-notes>3</actual-notes>'
        '<normal-notes>2</normal-notes></time-modification>';
    final abc = musicXmlToAbc(_score('''
<part id="P1">
  <measure number="1">${_attrs.replaceFirst('<divisions>2</divisions>', '<divisions>6</divisions>')}
    <harmony><root><root-step>E</root-step></root><kind>minor-seventh</kind></harmony>
    ${_note('E', 4, 6, extra: '<tie type="start"/>')}${_note('G', 4, 6, extra: '<chord/>')}
    <note><grace/><pitch><step>A</step><octave>4</octave></pitch><type>eighth</type></note>
    ${_note('B', 4, 2, extra: '$tm<notations><tuplet type="start"/></notations>', type: 'eighth')}
    ${_note('A', 4, 2, extra: tm, type: 'eighth')}
    ${_note('G', 4, 2, extra: tm, type: 'eighth')}
    <harmony><root><root-step>B</root-step><root-alter>-1</root-alter></root><kind text="7alt">dominant</kind></harmony>
    ${_note('D', 5, 15, type: 'half')}
  </measure>
</part>'''));
    // D sur 5 croches : une blanche liée à une croche.
    expect(_body(abc).trim(), '"Em7"[E-G]2 {A}(3B A G "Bb7alt"d4-d |');
  });

  test('piano : deux portées liées, clef de fa, voix secondaire invisible', () {
    final abc = musicXmlToAbc(_score('''
<part id="P1">
  <measure number="1">
    <attributes><divisions>1</divisions><key><fifths>-1</fifths><mode>minor</mode></key>
      <time><beats>2</beats><beat-type>4</beat-type></time><staves>2</staves>
      <clef number="1"><sign>G</sign><line>2</line></clef>
      <clef number="2"><sign>F</sign><line>4</line></clef></attributes>
    ${_note('A', 4, 2, extra: '<voice>1</voice><staff>1</staff>', type: 'half')}
    <backup><duration>2</duration></backup>
    ${_note('D', 3, 2, extra: '<voice>5</voice><staff>2</staff>', type: 'half')}
  </measure>
  <measure number="2">
    ${_note('B', 4, 2, alter: -1, extra: '<voice>1</voice><staff>1</staff>', type: 'half')}
    <backup><duration>2</duration></backup>
    ${_note('F', 4, 1, extra: '<voice>2</voice><staff>1</staff>')}
    <backup><duration>1</duration></backup>
    ${_note('D', 3, 2, extra: '<voice>5</voice><staff>2</staff>', type: 'half')}
  </measure>
</part>''', parts: '<score-part id="P1"><part-name>Piano</part-name></score-part>'));
    expect(abc, contains('%%score {(P1S1 P1S1V2) P1S2}'));
    expect(abc, contains('V:P1S2 clef=bass'));
    expect(AbcScore(abc).field('K'), 'Dm');
    expect(abc, contains('[V:P1S1] A4 | B4 |'));
    expect(abc, contains('[V:P1S1V2] x4 | F2 x2 |'));
    expect(abc, contains('[V:P1S2] D,4 | D,4 |'));
  });

  test('paroles et reprises', () {
    final abc = musicXmlToAbc(_score('''
<part id="P1">
  <measure number="1">$_attrs
    <barline location="left"><repeat direction="forward"/></barline>
    ${_note('G', 4, 4, type: 'half', extra: '<lyric number="1"><syllabic>begin</syllabic><text>Do</text></lyric>')}
    ${_note('A', 4, 4, type: 'half', extra: '<lyric number="1"><syllabic>end</syllabic><text>mi</text></lyric>')}
    <barline location="right"><repeat direction="backward"/></barline>
  </measure>
</part>'''));
    expect(_body(abc), '|: G4 A4 :|\nw:Do- mi\n');
  });

  test('.mxl : archive ZIP avec container.xml, et UTF-16', () {
    final xml = _score('<part id="P1"><measure number="1">$_attrs${_note('B', 4, 8, type: 'whole')}</measure></part>');
    final zip = Archive()
      ..addFile(ArchiveFile.string('META-INF/container.xml',
          '<container><rootfiles><rootfile full-path="score.xml"/></rootfiles></container>'))
      ..addFile(ArchiveFile.string('score.xml', xml));
    expect(_body(musicXmlBytesToAbc(ZipEncoder().encode(zip))).trim(), 'B8 |');

    final utf16 = [0xFF, 0xFE, for (final c in xml.codeUnits) ...[c & 0xFF, c >> 8]];
    expect(AbcScore(musicXmlBytesToAbc(utf16)).field('T'), 'Essai');
    expect(() => musicXmlBytesToAbc(utf8.encode('<html/>')),
        throwsA(isA<MusicXmlException>()));
  });

  test('valeurs découpées en notes écrivables', () {
    expect(musicXmlPieces(Frac(5, 16)), [Frac(1, 4), Frac(1, 16)]);
    expect(musicXmlPieces(Frac(3, 8)), [Frac(3, 8)]);
    expect(musicXmlPieces(Frac(7, 16)), [Frac(7, 16)]);
  });

  test('fichier importé : ABC tel quel, sinon MusicXML', () {
    const abc = 'X:1\nT:Air\nK:D\nDEF|';
    expect(scoreFileToAbc('air.ABC', utf8.encode(abc)), abc);
    expect(() => scoreFileToAbc('air.abc', utf8.encode('pas une partition')),
        throwsA(isA<MusicXmlException>()));
    final xml = _score('<part id="P1"><measure number="1">$_attrs${_note('B', 4, 8, type: 'whole')}</measure></part>');
    expect(AbcScore(scoreFileToAbc('essai.musicxml', utf8.encode(xml))).field('T'), 'Essai');
  });
}
