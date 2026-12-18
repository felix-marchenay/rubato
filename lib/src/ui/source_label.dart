import '../domain/song.dart';

const _names = {
  'irealpro': 'iReal Pro',
  'echords': 'E-Chords',
  'cifraclub': 'Cifra Club',
  'ultimateguitar': 'Ultimate Guitar',
  'songsterr': 'Songsterr',
  'boiteachansons': 'Boîte à chansons',
  'thesession': 'The Session',
  'lrclib': 'LRCLIB',
  'guitaretab': 'GuitareTab',
  'hooktheory': 'Hooktheory',
  'norbeck': 'Norbeck',
  'openscore': 'OpenScore',
  'pdmx': 'MuseScore (PDMX)',
  'import': 'fichier importé',
};

/// Nom lisible d'une source du backend (`irealpro` → « iReal Pro »).
String sourceLabel(String? source) => _names[source] ?? source ?? '';

/// Sources distinctes des représentations d'un morceau, lisibles, ou null.
String? songSources(Song song) {
  final names = {
    for (final r in song.representations)
      if (r.source != null) sourceLabel(r.source),
  };
  return names.isEmpty ? null : names.join(' · ');
}
