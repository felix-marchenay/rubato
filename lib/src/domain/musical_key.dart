import 'chord_chart.dart';

/// Une tonalité (« F#m », « Bb », « E- » à la iReal).
class MusicalKey {
  final PitchClass tonic;
  final bool minor;

  const MusicalKey(this.tonic, {this.minor = false});

  static final _re = RegExp(r'^([A-G][#b]?)(m|-)?$');

  static MusicalKey? parse(String? text) {
    final m = _re.firstMatch(text?.trim() ?? '');
    final tonic = m == null ? null : PitchClass.parse(m.group(1)!);
    return tonic == null ? null : MusicalKey(tonic, minor: m!.group(2) != null);
  }

  /// Tonique du majeur relatif : deux relatifs (Em / G) ont la même armure.
  int get _signature => (tonic.value + (minor ? 3 : 0)) % 12;

  /// Écart en demi-tons (−5..+6) entre cette tonalité et [original], par
  /// armure : 0 pour la même tonalité ou son relatif, +2 un ton plus haut.
  int shiftFrom(MusicalKey original) {
    final d = (_signature - original._signature) % 12;
    return d > 6 ? d - 12 : d;
  }
}
