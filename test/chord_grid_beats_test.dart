import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mscore/src/codec/chord_parser.dart';
import 'package:mscore/src/domain/chord_chart.dart';
import 'package:mscore/src/ui/theme.dart';
import 'package:mscore/src/ui/widgets/chord_grid_view.dart';

Bar bar(String chords, [List<int>? beats]) =>
    Bar([for (final c in chords.split(' ')) ChordParser.parse(c)], beats: beats);

void main() {
  testWidgets('téléphone étroit : mesures chargées et 12/8 sans débordement',
      (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    for (final time in [const TimeSignature(4, 4), const TimeSignature(12, 8)]) {
      await tester.pumpWidget(MaterialApp(
        theme: RubatoTheme.light(),
        home: Scaffold(
          body: ChordGridView(
            chart: ChordChart(time: time, sections: [
              Section(label: 'Refrain', bars: [
                bar('Bb^7#11 Eb7b9#5 F#-7b5/C# Ab7alt'),
                bar('C G', [3, 1]),
                bar('D-7'),
                bar('G7 C^7 A7'),
              ]),
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$time');
    }
  });
}
