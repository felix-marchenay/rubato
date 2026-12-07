import 'package:flutter_test/flutter_test.dart';
import 'package:mscore/src/codec/chord_parser.dart';
import 'package:mscore/src/codec/json_chord_chart_codec.dart';
import 'package:mscore/src/domain/chart_edit.dart';
import 'package:mscore/src/domain/chord_chart.dart';

Bar bar(String chords, [List<int>? beats]) => Bar([
  for (final c in chords.split(' ')) ChordParser.parse(c),
], beats: beats);

List<List<String>> shape(ChordChart c) => [
  for (final s in c.sections)
    [for (final b in s.bars) b.chords.map((c) => c.raw).join(' ')],
];

void main() {
  const fourFour = TimeSignature(4, 4);

  group('temps des accords', () {
    test('répartition d\'office', () {
      expect(splitBeats(4, 1), [4]);
      expect(splitBeats(4, 2), [2, 2]);
      expect(splitBeats(4, 3), [2, 1, 1]);
      expect(splitBeats(6, 2), [3, 3]);
      expect(splitBeats(3, 2), [2, 1]);
      expect(splitBeats(4, 5), [1, 1, 1, 1, 1]);
    });

    test('temps donnés, ou d\'office s\'ils sont incohérents', () {
      expect(bar('C G', [3, 1]).beatsIn(fourFour), [3, 1]);
      expect(bar('C G', [3]).beatsIn(fourFour), [2, 2]);
      expect(bar('C G', [4, 0]).beatsIn(fourFour), [2, 2]);
      expect(bar('C G').beatsIn(const TimeSignature(3, 4)), [2, 1]);
      expect(bar('C').beatsIn(null), [4]);
    });

    test(
      'barWithBeats oublie les temps identiques à la répartition d\'office',
      () {
        final chords = bar('C G').chords;
        expect(barWithBeats(chords, [2, 2], fourFour).beats, isNull);
        expect(barWithBeats(chords, [3, 1], fourFour).beats, [3, 1]);
      },
    );

    test('changer les temps d\'un accord garde le total si possible', () {
      expect(rebalanceBeats([2, 2], 0, 3), [3, 1]);
      expect(rebalanceBeats([2, 2], 1, 3), [1, 3]);
      expect(rebalanceBeats([3, 1], 0, 2), [2, 2]);
      expect(rebalanceBeats([2, 1, 1], 0, 1), [1, 2, 1]);
      expect(rebalanceBeats([3, 1], 0, 4), [4, 1]); // voisin déjà à 1
      expect(rebalanceBeats([4], 0, 2), [2]);
    });

    test('JSON : temps conservés, absents quand d\'office', () {
      const codec = JsonChordChartCodec();
      final chart = ChordChart(
        time: fourFour,
        sections: [
          Section(
            label: 'A',
            bars: [
              bar('C G', [3, 1]),
              bar('F'),
            ],
          ),
        ],
      );
      final json = codec.encode(chart);
      expect(json, contains('"beats":[3,1]'));
      expect('"beats"'.allMatches(json).length, 1);
      final back = codec.decode(json);
      expect(back.sections.first.bars.first.beats, [3, 1]);
      expect(back.sections.first.bars.last.beats, isNull);
    });
  });

  group('édition', () {
    final chart = ChordChart(
      time: fourFour,
      sections: [
        Section(
          label: 'A',
          bars: [
            bar('C'),
            bar('G'),
            bar('A- F', [3, 1]),
          ],
        ),
        Section(label: 'B', bars: [bar('D-7'), bar('G7')]),
      ],
    );

    test('mesures', () {
      expect(shape(chart.mergeBarWithNext(0, 0))[0], ['C G', 'A- F']);
      expect(chart.mergeBarWithNext(0, 0).sections[0].bars[0].beats, isNull);
      expect(shape(chart.splitBar(0, 2))[0], ['C', 'G', 'A-', 'F']);
      expect(shape(chart.insertBar(0, 1, bar('E7')))[0], [
        'C',
        'E7',
        'G',
        'A- F',
      ]);
      expect(shape(chart.duplicateBar(1, 0))[1], ['D-7', 'D-7', 'G7']);
      expect(shape(chart.removeBar(0, 0))[0], ['G', 'A- F']);
      expect(shape(chart.replaceBar(1, 1, bar('C^7')))[1], ['D-7', 'C^7']);
      // La grille d'origine n'est pas touchée.
      expect(shape(chart)[0], ['C', 'G', 'A- F']);
    });

    test('sections', () {
      final moved = chart.moveSection(1, -1);
      expect(moved.sections.map((s) => s.label), ['B', 'A']);
      expect(identical(chart.moveSection(0, -1), chart), isTrue);

      final cut = chart.splitSectionAt(0, 2);
      expect(shape(cut), [
        ['C', 'G'],
        ['A- F'],
        ['D-7', 'G7'],
      ]);
      expect(cut.sections[1].label, isNull);

      expect(shape(chart.mergeSectionWithNext(0)), [
        ['C', 'G', 'A- F', 'D-7', 'G7'],
      ]);
      expect(chart.renameSection(0, '  ').sections[0].label, isNull);
      expect(chart.renameSection(0, 'Intro').sections[0].label, 'Intro');
      expect(chart.duplicateSection(1).sections.length, 3);
      expect(chart.removeSection(0).sections.single.label, 'B');
      expect(chart.withKey(const MusicKey('Gm')).key?.name, 'Gm');
      expect(chart.withTime(null).time, isNull);
    });
  });
}
