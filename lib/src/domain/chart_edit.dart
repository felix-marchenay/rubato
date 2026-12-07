import 'chord_chart.dart';

/// Opérations d'édition d'une grille. Toutes rendent une nouvelle grille
/// (le modèle est immuable, ce qui donne l'annulation pour rien).
extension ChartEdit on ChordChart {
  ChordChart withKey(MusicKey? key) =>
      ChordChart(key: key, time: time, sections: sections);

  ChordChart withTime(TimeSignature? time) =>
      ChordChart(key: key, time: time, sections: sections);

  ChordChart withSections(List<Section> sections) =>
      ChordChart(key: key, time: time, sections: sections);

  ChordChart _withBars(int s, List<Bar> Function(List<Bar> bars) edit) {
    final list = [...sections];
    list[s] = Section(label: list[s].label, bars: edit([...list[s].bars]));
    return withSections(list);
  }

  // --- Mesures -------------------------------------------------------------

  ChordChart replaceBar(int s, int b, Bar bar) =>
      _withBars(s, (bars) => bars..[b] = bar);

  ChordChart insertBar(int s, int at, Bar bar) =>
      _withBars(s, (bars) => bars..insert(at, bar));

  ChordChart removeBar(int s, int b) =>
      _withBars(s, (bars) => bars..removeAt(b));

  ChordChart duplicateBar(int s, int b) =>
      _withBars(s, (bars) => bars..insert(b + 1, bars[b]));

  /// Réunit la mesure et la suivante en une seule (temps répartis d'office).
  ChordChart mergeBarWithNext(int s, int b) => _withBars(s, (bars) {
    if (b + 1 >= bars.length) return bars;
    final merged = Bar([...bars[b].chords, ...bars[b + 1].chords]);
    return bars
      ..removeAt(b + 1)
      ..[b] = merged;
  });

  /// Une mesure par accord : l'inverse de [mergeBarWithNext].
  ChordChart splitBar(int s, int b) => _withBars(s, (bars) {
    final chords = bars[b].chords;
    if (chords.length < 2) return bars;
    return bars..replaceRange(b, b + 1, [
      for (final c in chords) Bar([c]),
    ]);
  });

  // --- Sections ------------------------------------------------------------

  ChordChart renameSection(int s, String? label) {
    final list = [...sections];
    final l = label?.trim();
    list[s] = Section(
      label: l == null || l.isEmpty ? null : l,
      bars: list[s].bars,
    );
    return withSections(list);
  }

  ChordChart insertSection(int at, Section section) =>
      withSections([...sections]..insert(at, section));

  ChordChart removeSection(int s) => withSections([...sections]..removeAt(s));

  ChordChart duplicateSection(int s) =>
      withSections([...sections]..insert(s + 1, sections[s]));

  /// Déplace la section de [delta] rangs (borné aux extrémités).
  ChordChart moveSection(int s, int delta) {
    final to = (s + delta).clamp(0, sections.length - 1);
    if (to == s) return this;
    final list = [...sections];
    list.insert(to, list.removeAt(s));
    return withSections(list);
  }

  /// Coupe la section avant la mesure [b] : la suite devient une section
  /// sans repère.
  ChordChart splitSectionAt(int s, int b) {
    final sec = sections[s];
    if (b <= 0 || b >= sec.bars.length) return this;
    final list = [...sections];
    list.replaceRange(s, s + 1, [
      Section(label: sec.label, bars: sec.bars.sublist(0, b)),
      Section(bars: sec.bars.sublist(b)),
    ]);
    return withSections(list);
  }

  /// Ajoute les mesures de la section suivante à celle-ci.
  ChordChart mergeSectionWithNext(int s) {
    if (s + 1 >= sections.length) return this;
    final list = [...sections];
    final next = list.removeAt(s + 1);
    list[s] = Section(
      label: list[s].label,
      bars: [...list[s].bars, ...next.bars],
    );
    return withSections(list);
  }
}

/// Mesure aux temps donnés, ramenée à la répartition d'office (`beats` nul)
/// quand ils y sont identiques : le JSON reste léger.
Bar barWithBeats(List<Chord> chords, List<int>? beats, TimeSignature? time) {
  if (beats == null || beats.length != chords.length) return Bar(chords);
  final auto = splitBeats(time?.beats ?? 4, chords.length);
  for (var i = 0; i < beats.length; i++) {
    if (beats[i] != auto[i]) return Bar(chords, beats: beats);
  }
  return Bar(chords);
}

/// Donne [value] temps à l'accord [i] en prenant (ou rendant) la différence
/// à son voisin — le suivant, ou le précédent pour le dernier — pour garder
/// le total de la mesure. Sans voisin assez long, le total change.
List<int> rebalanceBeats(List<int> beats, int i, int value) {
  final out = [...beats];
  final delta = value - out[i];
  out[i] = value;
  if (out.length < 2) return out;
  final j = i + 1 < out.length ? i + 1 : i - 1;
  if (out[j] - delta >= 1) out[j] -= delta;
  return out;
}
