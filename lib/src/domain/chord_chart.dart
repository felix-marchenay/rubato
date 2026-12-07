/// Modèle de domaine de la représentation « grille d'accords » (style iReal Pro,
/// sans paroles). Indépendant de tout format de stockage : la (dé)sérialisation
/// est assurée par un [ChordChartCodec].
library;

/// Classe de hauteur (0..11, C = 0). Permet la transposition future,
/// indépendamment de l'orthographe (C# / Db).
class PitchClass {
  final int value;
  const PitchClass(this.value);

  static const Map<String, int> _byName = {
    'C': 0,
    'B#': 0,
    'C#': 1,
    'Db': 1,
    'D': 2,
    'D#': 3,
    'Eb': 3,
    'E': 4,
    'Fb': 4,
    'F': 5,
    'E#': 5,
    'F#': 6,
    'Gb': 6,
    'G': 7,
    'G#': 8,
    'Ab': 8,
    'A': 9,
    'A#': 10,
    'Bb': 10,
    'B': 11,
    'Cb': 11,
  };

  static PitchClass? parse(String note) {
    final v = _byName[note];
    return v == null ? null : PitchClass(v % 12);
  }

  PitchClass transpose(int semitones) => PitchClass((value + semitones) % 12);

  static const _sharpNames = [
    'C',
    'C#',
    'D',
    'D#',
    'E',
    'F',
    'F#',
    'G',
    'G#',
    'A',
    'A#',
    'B',
  ];
  static const _flatNames = [
    'C',
    'Db',
    'D',
    'Eb',
    'E',
    'F',
    'Gb',
    'G',
    'Ab',
    'A',
    'Bb',
    'B',
  ];

  String name({bool flats = true}) => (flats ? _flatNames : _sharpNames)[value];

  @override
  bool operator ==(Object other) => other is PitchClass && other.value == value;
  @override
  int get hashCode => value.hashCode;
}

/// Un accord. On conserve l'orthographe d'origine (affichage) tout en exposant
/// la classe de hauteur parsée (transposition future).
class Chord {
  /// "Bb", "C#", "N.C."…
  final String rootName;

  /// Qualité brute, vocabulaire aligné iReal Pro : "^7", "-7", "h7", "o7",
  /// "7b9", "sus", ""…
  final String quality;

  /// Basse d'un accord slash, ex. "E" dans C/E. Null sinon.
  final String? bassName;

  const Chord({required this.rootName, this.quality = '', this.bassName});

  bool get isNoChord => rootName == 'N.C.';

  PitchClass? get root => PitchClass.parse(rootName);
  PitchClass? get bass => bassName == null ? null : PitchClass.parse(bassName!);

  /// Symbole brut tel que saisi (proche iReal Pro).
  String get raw =>
      bassName == null ? '$rootName$quality' : '$rootName$quality/$bassName';
}

/// Une mesure : un ou plusieurs accords, chacun pour un certain nombre de temps.
class Bar {
  final List<Chord> chords;

  /// Temps de chaque accord. Null : répartition d'office (voir [beatsIn]).
  final List<int>? beats;

  const Bar(this.chords, {this.beats});

  /// Temps de chaque accord dans une mesure de [time] (4/4 si inconnue).
  List<int> beatsIn(TimeSignature? time) {
    final b = beats;
    if (b != null && b.length == chords.length && b.every((x) => x > 0)) {
      return b;
    }
    return splitBeats(time?.beats ?? 4, chords.length);
  }
}

/// Répartition d'office : parts égales, le reste aux premiers accords
/// (3 accords en 4/4 → 2 + 1 + 1). Au moins un temps par accord.
List<int> splitBeats(int total, int count) {
  if (count <= 0) return const [];
  if (count >= total) return List.filled(count, 1);
  final base = total ~/ count;
  final rest = total % count;
  return [for (var i = 0; i < count; i++) base + (i < rest ? 1 : 0)];
}

/// Une section (couplet/refrain/repère). Le label n'est pas rendu en v0 mais
/// sert déjà à regrouper les mesures.
class Section {
  final String? label;
  final List<Bar> bars;
  const Section({this.label, required this.bars});
}

/// Signature rythmique, ex. 4/4.
class TimeSignature {
  final int beats;
  final int unit;
  const TimeSignature(this.beats, this.unit);

  factory TimeSignature.parse(String s) {
    final parts = s.split('/');
    return TimeSignature(
      int.parse(parts[0].trim()),
      int.parse(parts[1].trim()),
    );
  }

  @override
  String toString() => '$beats/$unit';
}

/// Tonalité, ex. "Gm", "Bb", "C".
class MusicKey {
  final String name;
  const MusicKey(this.name);
  @override
  String toString() => name;
}

/// La grille d'accords complète.
class ChordChart {
  final MusicKey? key;
  final TimeSignature? time;
  final List<Section> sections;

  const ChordChart({this.key, this.time, required this.sections});

  /// Toutes les mesures, sections aplaties (pratique pour un rendu simple).
  Iterable<Bar> get allBars => sections.expand((s) => s.bars);
}
