import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mscore/src/codec/chord_parser.dart';
import 'package:mscore/src/domain/chord_chart.dart';
import 'package:mscore/src/ui/chart_editor_screen.dart';
import 'package:mscore/src/ui/theme.dart';

void main() {
  testWidgets('éditer une mesure : accords, temps, puis enregistrer', (
    tester,
  ) async {
    final chart = ChordChart(
      time: const TimeSignature(4, 4),
      sections: [
        Section(
          label: 'A',
          bars: [
            for (final c in ['C', 'G', 'F']) Bar([ChordParser.parse(c)]),
          ],
        ),
      ],
    );
    ChordChart? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: RubatoTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              saved = await Navigator.of(context).push<ChordChart>(
                MaterialPageRoute(
                  builder: (_) =>
                      ChartEditorScreen(chart: chart, title: 'Essai'),
                ),
              );
            },
            child: const Text('ouvrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('G'));
    await tester.pumpAndSettle();
    expect(find.text('Mesure 2 · A'), findsOneWidget);

    final sheet = find.byType(BottomSheet);
    await tester.enterText(
      find.descendant(of: sheet, matching: find.byType(TextField)),
      'G7',
    );
    await tester.tap(find.text('Ajouter un accord'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: sheet, matching: find.byType(TextField)).last,
      'Db7',
    );
    // 2 + 2 temps d'office → 3 + 1.
    await tester.tap(
      find.descendant(of: sheet, matching: find.byIcon(Icons.add)).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('4 temps sur 4'), findsOneWidget);

    await tester.tapAt(const Offset(20, 20)); // ferme la feuille
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();

    final b = saved!.sections.single.bars[1];
    expect(b.chords.map((c) => c.raw), ['G7', 'Db7']);
    expect(b.beats, [3, 1]);
  });
}
