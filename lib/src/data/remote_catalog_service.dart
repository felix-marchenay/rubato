import 'dart:convert';

import 'package:http/http.dart' as http;

import '../domain/song.dart';
import 'sse.dart';
import 'sse_transport.dart';

/// URL de base du backend de recherche (**backend Go**, dossier `backend/`).
/// Surchargeable au build :
/// `--dart-define=RUBATO_API=http://192.168.1.20:8091`.
///
/// Par défaut le **backend déployé** (Fly.io) : c'est le seul qu'une app
/// installée sur un téléphone puisse joindre, `localhost` y désignant le
/// téléphone. En dev, le Makefile passe l'URL locale (`make web` →
/// `http://localhost:8091`, le backend de `make api-run`).
///
/// ⚠️ Le nom d'app vit dans `backend/fly.toml` ; `make apk` en dérive le
/// `--dart-define`, donc ce défaut-ci ne sert qu'à un `flutter build` lancé à la
/// main. Si le nom change là-bas, le changer ici aussi.
const String _apiBase = String.fromEnvironment(
  'RUBATO_API',
  defaultValue: 'https://rubato-backend.fly.dev',
);

/// Contenu d'une représentation renvoyé par la recherche, avec sa provenance.
///
/// Le backend embarque le contenu **directement dans les résultats** (au format
/// pivot : grille JSON, ChordPro ou ABC) : il n'y a pas d'aller-retour pour le
/// récupérer, et une fois en cache l'app n'a plus besoin du backend du tout.
class RemoteContent {
  final String source;
  final String content;

  /// Tonalité de cette grille (donnée par la source ou estimée d'après les
  /// accords : [keyEstimated]).
  final String? key;
  final bool keyEstimated;

  const RemoteContent({
    required this.source,
    required this.content,
    this.key,
    this.keyEstimated = false,
  });

  Map<String, dynamic> toJson() => {
        'source': source,
        'content': content,
        'key': ?key,
        if (keyEstimated) 'keyEstimated': true,
      };

  static RemoteContent? fromJson(Object? json) {
    if (json is! Map) return null;
    final content = json['content'];
    if (content is! String || content.isEmpty) return null;
    final key = json['key'];
    return RemoteContent(
      source: json['source'] as String? ?? '',
      content: content,
      key: key is String && key.isNotEmpty ? key : null,
      keyEstimated: json['keyEstimated'] == true,
    );
  }
}

/// Tonalité de l'enregistrement original d'un morceau (Hooktheory…).
class OriginalKey {
  final String key;
  final String? mode;
  final String source;
  final String? url;

  const OriginalKey({
    required this.key,
    this.mode,
    required this.source,
    this.url,
  });

  Map<String, dynamic> toJson() =>
      {'key': key, 'mode': ?mode, 'source': source, 'url': ?url};

  static OriginalKey? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key'];
    if (key is! String || key.isEmpty) return null;
    return OriginalKey(
      key: key,
      mode: json['mode'] as String?,
      source: json['source'] as String? ?? '',
      url: json['url'] as String?,
    );
  }
}

/// Un candidat de la recherche en ligne : un morceau et les représentations
/// trouvées (avec leur source et leur contenu).
class RemoteSong {
  final String id;
  final String title;
  final String? artist;
  final Map<RepresentationType, RemoteContent> contents;
  final OriginalKey? originalKey;

  const RemoteSong({
    required this.id,
    required this.title,
    this.artist,
    this.contents = const {},
    this.originalKey,
  });

  RemoteSong copyWith({
    Map<RepresentationType, RemoteContent>? contents,
    OriginalKey? originalKey,
  }) =>
      RemoteSong(
        id: id,
        title: title,
        artist: artist,
        contents: contents ?? this.contents,
        originalKey: originalKey ?? this.originalKey,
      );

  bool has(RepresentationType type) => contents.containsKey(type);
  Iterable<RepresentationType> get available => contents.keys;

  /// Source retenue pour un type (affichage : « Grille · echords »).
  String? sourceOf(RepresentationType type) => contents[type]?.source;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (artist != null) 'artist': artist,
        'contents': {
          for (final e in contents.entries)
            representationTypeToString(e.key): e.value.toJson(),
        },
        if (originalKey != null) 'originalKey': originalKey!.toJson(),
      };

  static RemoteSong? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'] as String? ?? '';
    final title = json['title'] as String? ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    final contents = <RepresentationType, RemoteContent>{};
    final raw = json['contents'];
    if (raw is Map) {
      raw.forEach((k, v) {
        final type = representationTypeFromString('$k');
        final content = RemoteContent.fromJson(v);
        if (type != RepresentationType.unknown && content != null) {
          contents[type] = content;
        }
      });
    }
    final artist = json['artist'] as String?;
    return RemoteSong(
      id: id,
      title: title,
      artist: (artist != null && artist.isNotEmpty) ? artist : null,
      contents: contents,
      originalKey: OriginalKey.fromJson(json['originalKey']),
    );
  }
}

/// Où en est une source pendant une recherche en flux (affiché sous la barre de
/// recherche : « echords ✓ 2 · cifraclub … »).
class SourceProgress {
  final String source;
  final int count;
  final int ms;
  final String? error;

  const SourceProgress({
    required this.source,
    required this.count,
    required this.ms,
    this.error,
  });

  bool get failed => error != null;
}

/// Ce que rend [RemoteCatalogService.searchStream] au fil de l'eau. Trois
/// natures d'événement, calquées sur celles du backend.
sealed class SearchEvent {
  const SearchEvent();
}

/// La liste des morceaux vient de changer (nouveau résultat fusionné).
class SearchSongs extends SearchEvent {
  final List<RemoteSong> songs;
  const SearchSongs(this.songs);
}

/// Une source a fini (ou échoué).
class SearchSourceDone extends SearchEvent {
  final SourceProgress progress;
  const SearchSourceDone(this.progress);
}

/// Le flux est terminé : plus rien n'arrivera.
class SearchDone extends SearchEvent {
  const SearchDone();
}

/// Client du backend Go.
///
/// Deux modes :
///  - [searchStream] — **le mode normal** : SSE, les résultats s'affichent au
///    fur et à mesure (le corpus iReal répond en millisecondes, un site scrapé
///    en secondes) ;
///  - [search] — batch d'un seul bloc, utilisé comme repli si la plateforme n'a
///    pas de transport SSE.
class RemoteCatalogService {
  const RemoteCatalogService({this.transport = const SseTransport()});

  final SseChannel transport;

  /// Correspondance entre le vocabulaire du backend et les types du domaine.
  static const _types = {
    'chordGrid': RepresentationType.chordGrid,
    'lyrics': RepresentationType.lyrics,
    'score': RepresentationType.score,
  };

  static final _typeNames = {for (final e in _types.entries) e.value: e.key};

  /// Listes de la réponse batch `/search`, même correspondance.
  static const _lists = {
    'chordGrids': RepresentationType.chordGrid,
    'lyrics': RepresentationType.lyrics,
    'melodies': RepresentationType.score,
  };

  Uri _uri(String path, Map<String, String> query) =>
      Uri.parse(_apiBase).replace(path: path, queryParameters: query);

  /// Recherche **en flux**. Émet une liste de morceaux enrichie à chaque
  /// résultat reçu (l'app n'a qu'à afficher la dernière), l'avancement de chaque
  /// source, puis [SearchDone].
  ///
  /// En cas d'absence de transport SSE (plateforme sans `EventSource` ni
  /// `dart:io`), retombe automatiquement sur [search].
  Stream<SearchEvent> searchStream(String query) async* {
    final agg = _Aggregator();
    final Stream<SseFrame> frames;
    try {
      frames = transport.connect(_uri('/search/stream', {'q': query}));
    } on UnsupportedError {
      // Repli : une seule salve, mais le même résultat.
      yield SearchSongs(await search(query));
      yield const SearchDone();
      return;
    }

    await for (final frame in frames) {
      final data = _decode(frame.data);
      if (data == null) continue;
      switch (frame.event) {
        case SseEvents.result:
          if (agg.addResult(data)) yield SearchSongs(agg.songs);
        case SseEvents.key:
          if (agg.addKey(data)) yield SearchSongs(agg.songs);
        case SseEvents.source:
          yield SearchSourceDone(SourceProgress(
            source: data['source'] as String? ?? '?',
            count: (data['count'] as num?)?.toInt() ?? 0,
            ms: (data['ms'] as num?)?.toInt() ?? 0,
            error: data['error'] as String?,
          ));
        case SseEvents.done:
          yield const SearchDone();
      }
    }
  }

  /// Recherche batch (un seul aller-retour). Lève en cas d'erreur réseau/HTTP.
  Future<List<RemoteSong>> search(String query) async {
    final resp = await http
        .get(_uri('/search', {'q': query}))
        .timeout(const Duration(minutes: 3));
    if (resp.statusCode != 200) {
      throw Exception('Recherche indisponible (HTTP ${resp.statusCode})');
    }
    final data = jsonDecode(utf8.decode(resp.bodyBytes));
    if (data is! Map) return const [];

    final agg = _Aggregator();
    for (final entry in _lists.entries) {
      final items = data[entry.key];
      if (items is! List) continue;
      for (final item in items.whereType<Map>()) {
        agg.addResult({...item, 'type': _typeNames[entry.value]});
      }
    }
    final keys = data['originalKeys'];
    if (keys is List) {
      for (final k in keys.whereType<Map>()) {
        agg.addKey(k);
      }
    }
    return agg.songs;
  }

  static Map<String, dynamic>? _decode(String data) {
    try {
      final json = jsonDecode(data);
      return json is Map<String, dynamic> ? json : null;
    } catch (_) {
      return null; // trame illisible : ignorée, le flux continue
    }
  }

  /// Slug ASCII simple, aussi utilisé comme identifiant local du morceau ajouté
  /// à la bibliothèque perso (doit rester stable d'une recherche à l'autre).
  static String slug(String text) {
    const from = 'àáâãäåāèéêëēìíîïīòóôõöøōùúûüūçñß';
    const to = 'aaaaaaaeeeeeiiiiiooooooouuuuucns';
    var s = text.toLowerCase();
    for (var i = 0; i < from.length; i++) {
      s = s.replaceAll(from[i], to[i]);
    }
    s = s.replaceAll(RegExp(r'[^a-z0-9\s-]'), '');
    s = s.replaceAll(RegExp(r'[\s_-]+'), '-');
    s = s.replaceAll(RegExp(r'^-+|-+$'), '');
    return s.isEmpty ? 'untitled' : s;
  }
}

/// Regroupe les résultats par morceau (titre + artiste), au fil de leur arrivée.
///
/// Le backend ne dédoublonne pas : chaque grille ou partition est une
/// **version** du morceau (une grille et une partition peuvent partager la
/// même), et les paroles se rattachent à toutes ses versions.
class _Aggregator {
  final Map<String, List<RemoteSong>> _byKey = {};
  final Map<String, OriginalKey> _originals = {};

  static String _groupKey(String title, String artist) {
    const slug = RemoteCatalogService.slug;
    return '${slug(title.trim())}|${slug(artist.trim())}';
  }

  List<RemoteSong> get songs =>
      List.unmodifiable(_byKey.values.expand((versions) => versions));

  /// Ajoute un résultat du flux (`{type,title,artist,source,content}`).
  /// Retourne `false` si le résultat était inexploitable ou déjà connu.
  bool addResult(Map data) {
    final type = RemoteCatalogService._types[data['type']];
    if (type == null) return false;
    final key = data['key'];
    return add(
      type: type,
      title: data['title'] as String? ?? '',
      artist: data['artist'] as String? ?? '',
      remote: RemoteContent(
        source: data['source'] as String? ?? '',
        content: data['content'] as String? ?? '',
        key: key is String && key.isNotEmpty ? key : null,
        keyEstimated: data['keyEstimated'] == true,
      ),
    );
  }

  /// Rattache une tonalité d'origine (`{title,artist,key,mode,source,url}`)
  /// aux versions du morceau, et à celles qui arriveront ensuite.
  bool addKey(Map data) {
    final original = OriginalKey.fromJson(data);
    if (original == null) return false;
    final group = _groupKey(
        data['title'] as String? ?? '', data['artist'] as String? ?? '');
    _originals[group] = original;
    final versions = _byKey[group];
    if (versions == null) return false;
    for (var i = 0; i < versions.length; i++) {
      versions[i] = versions[i].copyWith(originalKey: original);
    }
    return true;
  }

  bool add({
    required RepresentationType type,
    required String title,
    required String artist,
    required RemoteContent remote,
  }) {
    title = title.trim();
    artist = artist.trim();
    if (title.isEmpty || remote.content.isEmpty) return false;

    final group = _groupKey(title, artist);
    final versions = _byKey.putIfAbsent(group, () => []);
    final original = _originals[group];

    if (!_primary.contains(type)) {
      if (versions.isEmpty) {
        versions.add(_song(versions, title, artist, {type: remote}, original));
        return true;
      }
      var changed = false;
      for (var i = 0; i < versions.length; i++) {
        final v = versions[i];
        if (v.has(type)) continue;
        versions[i] =
            v.copyWith(contents: Map.unmodifiable({...v.contents, type: remote}));
        changed = true;
      }
      return changed;
    }

    final i = versions.indexWhere((v) => !v.has(type));
    if (i >= 0) {
      final v = versions[i];
      final contents = {...v.contents, type: remote};
      versions[i] = type == RepresentationType.chordGrid
          ? _song([...versions]..removeAt(i), v.title, v.artist ?? '',
              contents, original)
          : v.copyWith(contents: Map.unmodifiable(contents));
    } else {
      final shared = {
        for (final e in versions.firstOrNull?.contents.entries ??
            const <MapEntry<RepresentationType, RemoteContent>>[])
          if (!_primary.contains(e.key)) e.key: e.value,
      };
      versions.add(
          _song(versions, title, artist, {...shared, type: remote}, original));
    }
    return true;
  }

  /// Types qui font une version à eux seuls : deux grilles ou deux partitions
  /// d'un même morceau sont deux versions ; les paroles vont à toutes.
  static const _primary = {
    RepresentationType.chordGrid,
    RepresentationType.score,
  };

  static String? _primarySource(Map<RepresentationType, RemoteContent> c) =>
      c[RepresentationType.chordGrid]?.source ??
      c[RepresentationType.score]?.source;

  /// L'identifiant sert de clé dans la bibliothèque perso : il porte la source
  /// de la grille (ou de la partition) pour que deux versions ajoutées ne
  /// s'écrasent pas.
  static RemoteSong _song(
      List<RemoteSong> versions,
      String title,
      String artist,
      Map<RepresentationType, RemoteContent> contents,
      OriginalKey? original) {
    const slug = RemoteCatalogService.slug;
    final grid = _primarySource(contents);
    final rank = grid == null
        ? 0
        : versions.where((v) => _primarySource(v.contents) == grid).length;
    return RemoteSong(
      id: [
        slug(title),
        if (artist.isNotEmpty) slug(artist),
        if (grid != null && grid.isNotEmpty) slug(grid),
        if (rank > 0) '${rank + 1}',
      ].join('-'),
      title: title,
      artist: artist.isEmpty ? null : artist,
      contents: Map.unmodifiable(contents),
      originalKey: original,
    );
  }
}
