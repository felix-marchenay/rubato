# Rubato — guide projet

Appli **Flutter** de visualisation de partitions : un **morceau → N représentations**
(grille d'accords, paroles, partition…). Nom produit **Rubato** ; nom de package Dart
interne = `mscore` (ne pas renommer, casserait les imports `package:mscore/…` des tests).

## Environnement (tout via Docker)

Rien n'est installé sur l'hôte : Flutter tourne dans le conteneur
(`ghcr.io/cirruslabs/flutter:stable`, contient `curl` + `bash`).

```bash
make web        # serveur web (voir port ci-dessous)
make apk        # APK Android release (signé avec la clé stable, build n° croissant)
make apk-telegram   # build APK + envoi Telegram (config dans .env)
make release NOTES="…"   # publier une mise à jour : l'appli la propose d'elle-même
make api-run    # backend Go de recherche → http://localhost:8091
make search creep radiohead   # recherche via le backend Go, résumé lisible
make api-deploy # déployer le backend sur Fly.io (cf. backend/README.md)
make analyze / make test / make api-test   # ⚠️ demander avant de lancer (règle utilisateur)
```

- **Lancement web réel** (le port hôte 8080 est pris par un autre projet) :
  `docker compose run --rm -p 8090:8080 flutter flutter run -d web-server --web-hostname 0.0.0.0 --web-port 8080`
  → http://localhost:8090
- Device `web-server` : **pas de hot reload auto**. Après un changement de code
  **ou l'ajout de nouveaux assets**, il faut **redémarrer** le serveur (stop conteneur `mscore-flutter-run` + relancer).
- Hôte : Python 3.14 + Pillow dispo. Pas de navigateur/Chrome MCP →
  **le rendu visuel n'est pas vérifiable ici, c'est l'utilisateur qui teste**.

## Direction artistique « Encre & Papier »

Papier crème + encre profonde + **un seul accent laiton/ocre** (jamais de bleu Material).
Serif **Fraunces** (titres, accords) + sans **Manrope** (interface), via `google_fonts`.
Tout est centralisé dans `lib/src/ui/theme.dart` (`RubatoPalette`, `RubatoType`,
`RubatoTheme.light()/dark()`, extension `context.palette`). Réutiliser ces styles.

## Architecture

- `lib/src/domain/` : modèles purs — `song.dart` (Song, Representation,
  `RepresentationType {chordGrid, lyrics, score, …}`, getters `primaryChordGrid`
  `primaryLyrics` `primaryScore`), `chord_chart.dart`, `lyric_sheet.dart`.
- `lib/src/codec/` : (dé)sérialisation découplée du domaine —
  `json_chord_chart_codec.dart`, `chord_parser.dart` (vocabulaire iReal :
  `-`=min, `^`=maj7, `h`=ø, `o`=°), `chordpro_codec.dart`.
- `lib/src/data/` : `catalog_repository.dart` (charge assets), `library_repository.dart`
  (assets + biblio perso), `lrclib_service.dart` (paroles en ligne, appel direct),
  `remote_catalog_service.dart` (client du backend Go : flux SSE + repli batch),
  `sse.dart` + `sse_transport.dart` (+ `_io`/`_web`/`_stub`) pour le streaming,
  `search_cache.dart` sur `local_db.dart` (+ `_io`/`_web`/`_stub`) pour le cache,
  `key_value_store.dart` (contrat du stockage), `lyrics_store.dart` /
  `user_library_store.dart` (+ `_io`/`_web`/`_stub`, persistance locale).
- `lib/src/audio/` : reconnaissance d'accords au micro, **Dart pur** (testable
  sans micro) sauf `mic_input.dart` (paquet `record`). Cf. section dédiée.
- `lib/src/ui/` : `library_screen.dart`, `chart_screen.dart` (sélecteur 3 vues
  **Grille · Paroles · Partition**), `online_search_screen.dart` (recherche en ligne),
  `listen_screen.dart` (écoute au micro), `practice_view.dart` (entraînement
  sur la grille), `chart_editor_screen.dart` (édition de grille),
  `score_editor_screen.dart` (édition de partition), `widgets/` (`chord_grid_view`,
  `lyric_sheet_view`, `lyrics_pane`, `abc_view` + `abc_surface*`, `meta_chip`,
  `pill_toggle`, `listening_widgets`, `update_banner`).
- `backend/` : **backend Go** de recherche en ligne (stdlib pure, zéro dépendance).
  Voir [`backend/README.md`](backend/README.md).

### Pièges connus
- Dans un `SingleChildScrollView` vertical, un `Row` avec
  `CrossAxisAlignment.stretch` doit être enveloppé d'`IntrinsicHeight` (sinon
  hauteur infinie → écran blanc). Cf. `_BarRow`.

## Recherche en ligne : backend Go + flux + cache

Le backend est en **Go** (`backend/`) et a **remplacé** l'ancienne fonction
Netlify en Node (supprimée : plus de `netlify/`, plus de `scripts/backend_cli.mjs`).
Détails complets dans [`backend/README.md`](backend/README.md) ; l'essentiel :

- **Endpoints** : `GET /health`, `GET /search/stream?q=…` (**SSE**, ce que l'app
  utilise), `GET /search?q=…` (même recherche d'un bloc, pour curl/CLI et comme
  repli). **Pas de `/representation`** : le contenu est **embarqué dans les
  résultats** (`{title,artist,source,content}` au format pivot), un seul
  aller-retour.
- **Sources** : corpus **iReal Pro embarqué** (go:embed,
  ~42 000 grilles : jazz, pop, Brésil, latin, blues, country, manouche, chanson…,
  instantané, vraies mesures), **e-chords**, **Cifra Club**,
  **Ultimate Guitar**, **GuitareTab**, **Songsterr** (accords structurés), **La Boîte à
  chansons** (répertoire francophone), **The Session** (airs trad, vraies
  mesures lues dans l'ABC) pour les grilles ; **LRCLIB** pour les paroles ;
  **The Session** et la **collection Norbeck** pour les partitions (ABC, airs
  traditionnels), plus un **corpus de partitions embarqué** (~53 700, ABC) :
  **OpenScore Lieder** (CC0) et **PDMX** (partitions marquées domaine public
  ou CC0 sur MuseScore : **on fait confiance à cette mention**, décision de
  l'utilisateur, pas de filtre par compositeur ni par genre), sources
  `openscore` / `pdmx`, compressé par blocs dans le binaire. Une source = un fichier dans `backend/search/sources/`.
  Sources de partitions écartées (robots.txt, Cloudflare, PDF) : voir
  `backend/README.md`.
- **Aucun dédoublonnage ni plafond global** : un morceau trouvé par trois
  sources donne trois grilles, que l'app affiche comme trois versions du morceau
  (id `<titre>-<artiste>-<source>`), les paroles étant rattachées à chacune.
  Une partition fait aussi sa propre version (une grille et une partition du
  même air et de la même source partagent la leur).
- **Filtre par type** sur l'écran de recherche : Tout · Grilles · Paroles ·
  Partitions, avec le nombre de résultats de chacun.
- **Source persistée** : à l'ajout, l'index de la bibliothèque perso garde
  `sources: {<type>: <source>}` (`Representation.source`) ; la liste et l'écran
  morceau affichent « via iReal Pro » (`ui/source_label.dart`). Une grille
  modifiée garde sa source d'origine.
- **Tonalités** : chaque grille a sa tonalité (`key`, déclarée ou estimée
  d'après les accords → `keyEstimated`, affichée « ≈G ») ; la tonalité de
  l'**enregistrement original** vient de **Hooktheory** (KeyFinder, URL
  déduite artiste/titre), événement SSE `key`. L'écran de recherche affiche
  « Original : F#m (Hooktheory) — grille 2 demi-tons plus bas »
  (`domain/musical_key.dart`, comparaison par armure : relatifs = même ton).
- Les sources de grilles renvoient accords **+ paroles** ; le backend n'extrait
  que l'harmonie (package `chart`) — aucune parole ne sort de ces sources.
- **Flux côté app** : `RemoteCatalogService.searchStream()` rend des `SearchEvent`
  (`SearchSongs` / `SearchSourceDone` / `SearchDone`) et l'écran affiche au
  compte-gouttes. Transport SSE par import conditionnel : `EventSource` sur le
  web, réponse HTTP lue en flux (`Client.send`) sur natif. ⚠️ `EventSource`
  **reconnecte tout seul** : il faut la fermer sur `done`.
- **Cache local** (`search_cache.dart`) : une requête déjà faite est relue en
  local (contenus compris) → instantané, hors-ligne, et le backend n'est pas
  re-sollicité. 7 jours de validité, 30 requêtes gardées, bouton « actualiser »
  pour forcer le réseau. Les requêtes en cache sont proposées sur l'écran vide.
- `RUBATO_API` : **`make web` → `http://localhost:8091`** (le backend local, pour
  développer contre le code qu'on modifie) mais **`make apk` → le backend déployé
  `https://<app>.fly.dev`** (sur un téléphone, `localhost` = le téléphone, et
  l'IP LAN ne marche que sur le même WiFi). Le défaut APK est une variable
  spécifique à la cible dans le Makefile, dérivée du nom d'app de `fly.toml` ;
  une surcharge en ligne de commande gagne toujours
  (`make apk RUBATO_API=http://<ip-lan>:8091`). Le défaut Dart de `_apiBase`
  pointe aussi sur Fly (à changer si le nom d'app change).
- **Déploiement** : `backend/Dockerfile` + `backend/fly.toml` → **Fly.io**
  (Netlify n'exécute pas de Go, et il faut un conteneur pour avoir `curl`).
  `make api-login` / `api-create` une fois, puis `make api-deploy` ; `api-status`,
  `api-logs`, `api-url` pour vérifier, `api-image-run` pour tester l'image de prod
  en local. Machine en veille automatique (démarrage à froid ~1 s).
  **Un push sur `develop` touchant `backend/` redéploie tout seul**
  (`.github/workflows/deploy-backend.yml`, secret `FLY_API_TOKEN`, jeton créé par
  `make api-token`). Détails, coûts et limites :
  [`backend/README.md`](backend/README.md).

## Écouter : accord joué reconnu au micro

Écran `listen_screen.dart` (icône « onde » dans la barre de la Bibliothèque),
et mode entraînement sur la grille d'un morceau (voir plus bas).
Chaîne dans `lib/src/audio/`, sans dépendance native hors capture :

- `mic_input.dart` : `record` en flux PCM 16 bits mono (44,1 kHz Android, 48 kHz
  web), **AGC / anti-écho / anti-bruit coupés** (ils abîment la musique), source
  Android `unprocessed`. `pcm.dart` : décodage + sous-échantillonnage filtré.
- `chord_detector.dart` : ramène à ~11 kHz, fenêtre 4096 (~0,37 s) **asymétrique**
  (sommet à 85 % : le son récent pèse le plus), pas de 30 ms ; seuil de niveau
  (dBFS, réglable) ; stabilisation (3 trames d'affilée + marge) et accord gardé
  pendant les silences. **Latence** mesurée sur des enchaînements grattés :
  ~205 ms (contre ~320 ms en Hann symétrique / pas de 46 ms), sans perte de
  précision. Essais écartés : fenêtre de 0,19 s (précision en baisse), raccourci
  « accord très net » et analyse calée sur l'attaque (clignotement ou plus lent).
  Côté capture, `streamBufferSize` ≈ 20 ms (Android envoyait 80–170 ms).
- `chroma.dart` : FFT (`fftea`) → pics nets (plancher = **médiane** locale) →
  **NNLS** (notes × modèle d'harmoniques, à la Chordino) → chroma 12 classes +
  basse (note la plus grave présente) + accordage estimé (`TuningTracker`).
- **Pas d'accord sans 3 notes** : `summarize` compte les classes de hauteur
  au-dessus de `noteFloor` (6 % de la note la plus forte), sans compter les
  résidus probables d'harmoniques 5, 7 et 9 d'une note plus grave (un Sol seul
  laisse un peu de Ré et de Si : Sol-Ré-Si ferait un accord). La quinte
  (harmonique 3) ne se tranche pas : un power chord peut se lire « sus2 ».
- **Note seule** (`ChromaFrame.soloNote`) : la note la plus forte, si toutes
  les autres notes entendues peuvent être ses harmoniques (à un niveau de
  résidu : octaves sans limite, quinte aiguë ≤ 50 %, autres ≤ 30 % — au-delà,
  c'est un vrai accord, ex. Do grave + Sol3 + Do4 + Mi4). Stabilisée comme un
  accord (`ListeningFrame.note`) ; accord et note s'excluent, le dernier
  confirmé reste affiché. Affichée en français avec l'octave en indice
  (`ui/note_format.dart`, `widgets/note_label.dart`) : **Do3 = do central,
  La3 = 440 Hz** (C4/A4 en notation anglo-saxonne), Mi grave de guitare = Mi1.
- **Rémanence** (`NoteRemanence`, réglable 0,15–4 s, défaut 1,2 s) : chaque
  note pèse `exp(−âge/τ)`, l'âge courant depuis sa dernière attaque (remontée
  ×1,25 de **sa fondamentale** au-dessus de son creux : les harmoniques d'une
  nouvelle note ne « rajeunissent » pas une ancienne). Les notes de l'accord d'avant qui résonnent
  s'effacent devant les nouvelles ; une rémanence longue sert aux arpèges.
- Réglages (sensibilité, rémanence, vocabulaire) : feuille commune
  `widgets/listening_settings_sheet.dart`, mémorisés via `LocalDb`
  (`data/listening_settings_store.dart`, clé `listening.settings`).
- `chord_matcher.dart` / `chord_vocabulary.dart` : corrélation à des gabarits
  (12 fondamentales × qualités au vocabulaire iReal), bonus basse = fondamentale,
  renversements (`C/E`). Vocabulaires Simple / Standard / Jazz.
- **Tests** (`test/audio/`) sur signaux **synthétiques** (piano additif, guitare
  Karplus-Strong à pente réaliste) : pas d'enregistrement réel dans le dépôt.
  Limite connue : une 7e portée par une seule corde est parfois lue comme la
  triade. Réglages issus d'un balayage sur ce corpus ; à revoir sur vrais sons.
- `listening_controller.dart` : micro + détecteur + cycle de vie (autorisation,
  wakelock, coupure en arrière-plan), partagé par l'écran Écouter et le mode
  entraînement ; widgets communs dans `ui/widgets/listening_widgets.dart`.
- **Mode entraînement** (bouton « onde » de l'écran morceau, vue Grille) :
  `practice.dart` (Dart pur) + `ui/practice_view.dart`. Les accords de la grille
  deviennent des étapes (doublons consécutifs fusionnés, N.C. sautés) ; une
  étape est validée quand l'accord attendu est entendu ~5 trames d'affilée, puis
  on passe à la suivante. Jugement **exact, note à note** (`chordTones` lit le
  symbole iReal ou usuel) : les notes exigées (fondamentale, tierce ou sus,
  7e/6te notée, quinte altérée) doivent être dans `ListeningFrame.pitchClasses`,
  et aucune note qui en ferait un autre accord (autre tierce, 7e ou 6te non
  notée, autre 7e) ne doit sonner nettement (chroma ≥ 0,25). Extensions (9,
  11, 13, altérations) et quinte juste permises sans être exigées ; basse des
  slash non exigée. Mesuré : 78/78 bonnes positions validées, 55/57 accords
  « presque bons » (triade ↔ 7e) refusés ; restent les 7e portées par une
  seule corde à peine audible. Deux étapes identiques à l'oreille (C puis C/E)
  exigent une **nouvelle attaque** (remontée de niveau). La grille surligne
  l'accord courant, estompe les joués, défile seule ; toucher un accord y saute.
- Le web n'a le micro qu'en **https ou localhost** (`make web` sur
  localhost:8090 : OK ; IP LAN : non). `wakelock_plus` garde l'écran allumé.

## Guide des styles

Icône « livre » de la Bibliothèque → `ui/guide_screen.dart` (sommaire par
famille + recherche) → `ui/style_guide_screen.dart` (fiche antisèche : tempo
avec jauge, mesure, placement, tonalités, progressions, gammes, conseils
accompagnement / mélodie / basse-batterie, son, pièges, références).
- Modèle `domain/style_guide.dart`, contenu statique `data/style_guides.dart`
  (27 styles). Progressions au vocabulaire iReal, écrites dans la tonique de
  référence de la fiche (`tonic`) ; une chaîne = une mesure.
- **Transposition** par la tonique choisie : `transposeNote` garde la fonction
  de la note (un ♭VII reste un ♭VII), simplifie Fb/Cb/E#/B#.
- Chaque progression lance le **mode entraînement** (`PracticeView`) dans la
  tonique choisie. `test/style_guide_test.dart` vérifie que tous les accords
  sont lisibles et jouables.
- Rendu d'accord gravé partagé : `widgets/chord_symbol.dart` (aussi utilisé
  par la grille).

## Mises à jour de l'appli Android (hors Play Store)

- **Clé de signature stable** : `android/app/rubato-release.jks` +
  `android/key.properties` (git-ignorés, créés une fois par `make keystore`,
  copie de secours dans `~/.config/rubato/signing/`). ⚠️ **Ne jamais la
  régénérer ni la perdre** : Android refuse une mise à jour signée par une autre
  clé (il faudrait désinstaller, données locales perdues). Sans `key.properties`,
  Gradle retombe sur la clé de debug, régénérée à chaque conteneur.
- **N° de build** = minutes depuis 2024-01-01 UTC (`BUILD_NUMBER` du Makefile),
  toujours croissant ; la version affichée reste celle de `pubspec.yaml`.
- **`make release NOTES="…"`** : build + `scripts/publish-release.sh` (sur
  l'hôte, via `gh`) → release GitHub unique **`android-latest`** dont on remplace
  l'APK et `latest.json` (`{version, build, url, sha256, notes}`).
- **Côté appli** : `app_update_service.dart` lit `latest.json` au lancement
  (Android seulement, échec silencieux) ; `widgets/update_banner.dart` en haut de
  la Bibliothèque → téléchargement (`ota_update`, sha256 vérifié) → installeur
  d'Android, qui demande **toujours** une confirmation (impossible autrement hors
  Play Store). Manifest : `REQUEST_INSTALL_PACKAGES` + `FileProvider`
  (`res/xml/filepaths.xml`). URL surchargeable par `--dart-define=RUBATO_UPDATE_URL`.

## Représentations & contenu

- **Grille** : `assets/charts/<id>.json` (`{key,time,sections:[{label,bars:[{chords:[…],beats:[…]}]}]}`).
  `beats` (temps de chaque accord) est facultatif : absent, `Bar.beatsIn` répartit
  d'office (parts égales, reste aux premiers : 3 accords en 4/4 → 2+1+1). La
  grille donne à chaque accord une largeur proportionnelle à ses temps, un trait
  par temps dessous (laiton si la mesure n'a pas le compte de la signature).
  Les sources texte du backend (UG, e-chords…) n'ont pas de barres de mesure :
  **un accord = une mesure** ; seuls iReal / The Session ont de vraies mesures.

## Édition de grille

Crayon de l'écran morceau (vue Grille) → `ui/chart_editor_screen.dart`, qui
réutilise `ChordGridView` en mode `GridEditing` (tout se touche). Feuilles :
mesure (accords, temps ± qui gardent le total via `rebalanceBeats`, insérer,
dupliquer, fusionner, un accord par mesure, couper la section, supprimer),
section (repère, monter/descendre, dupliquer, fusionner, supprimer), tonalité,
signature. Annuler/rétablir (modèle immuable, opérations pures dans
`domain/chart_edit.dart`). L'enregistrement passe par
`LibraryRepository.saveChart` → bibliothèque perso ; pour un morceau du
catalogue, la grille perso passe devant l'asset. Pas encore de « revenir à
l'original ». « Créer une grille » sur un morceau qui n'en a pas.
- **Paroles** : `assets/lyrics/<id>.pro` (**ChordPro**, accords entre crochets).
  Récupérables via **LRCLIB** (bouton dans la vue) et **conservées en local**
  (fichier `.pro` sur Android, `localStorage` sur web). Permission INTERNET dans le
  manifest principal.
- **Partition** : `assets/scores/<id>.abc` ou bibliothèque perso (**notation
  ABC** : une mélodie, ou plusieurs portées via `V:`), rendue par **abcjs**
  embarqué hors-ligne (`assets/abcjs/`). Voir « Partitions » plus bas.

## Partitions (vue Partition, édition)

- **Rendu** : `widgets/abc_view.dart` génère une page HTML autonome (abcjs +
  petit protocole JSON : l'app envoie `render {abc, sel, editable}`, la page
  répond `ready` puis `select {start, end, step}`). Hôte par import
  conditionnel `abc_surface*.dart` : **WebView** + canal `Rubato` en natif,
  **iframe** + `postMessage` sur le web. Mise en page par `wrap` d'abcjs
  (2 mesures par ligne sur téléphone, 3–4 au-delà). Vérifiable hors appareil :
  la page tourne dans l'image Docker `selenium/node-chromium` (chromium
  headless, `--dump-dom` / `--screenshot`).
- **Modèle** : `domain/abc.dart`, Dart pur et testé (`test/abc_test.dart`).
  `AbcScore` découpe le corps en éléments (note, silence, accord plaqué,
  barre, symbole) avec leur offset, **le même que le `startChar` d'abcjs** :
  une sélection = l'offset d'un élément. `AbcEditing` réécrit le texte :
  insérer (une note posée sur un silence le **remplit** sans déborder la
  mesure, puis passe au silence suivant), supprimer (note → silence de même
  durée, silence → rien), degré ±, octave, altération, durée (raccourcir
  laisse un silence, allonger prend sur le suivant), symbole d'accord,
  champs d'en-tête, clef. Unité par défaut selon la norme (1/16 sous 3/4).
- **Éditeur** (`score_editor_screen.dart`) : toucher un élément le
  sélectionne, **glisser une note** la monte/descend (drag abcjs) ; palette
  durées · notes Do…Si (octave la plus proche de la note précédente) ·
  silence · ♯♭♮ · degré/octave · accord · barre · supprimer ; une durée
  choisie juste après une saisie vaut pour la note suivante, sinon elle
  modifie l'élément touché. Fiche titre / compositeur / mesure / tonalité /
  tempo / clef ; mode **Code ABC** avec aperçu (plusieurs voix, paroles…).
- **Lecture audio** : barre en bas de la page (▶/pause, retour au début,
  progression, tempo 40–200 %, accords joués ou non, instrument : piano,
  guitare, violon, flûte, saxo), synthé abcjs (`CreateSynth` +
  `TimingCallbacks`, la note jouée passe en laiton et la page suit). La barre
  est **dans la page** car un navigateur n'ouvre le son que sur un geste fait
  dans la page. Sons (un MP3 par note, ~80 Ko) téléchargés à la demande
  depuis `paulrosen.github.io/midi-js-soundfonts/abcjs/` (CORS ouvert), donc
  **réseau nécessaire** à la première lecture. Dans l'éditeur, toucher une
  note la fait entendre. Testé dans chromium headless piloté par
  `chromedriver` (WebDriver en HTTP, même image Docker).
- **Import** (`ui/score_import.dart`, `file_picker`) : MusicXML (`.musicxml`,
  `.xml`, `.mxl` compressé, UTF-8 ou UTF-16) ou ABC, depuis la Bibliothèque
  (nouveau morceau `import-<titre>`, source « fichier importé ») ou la vue
  Partition (ouvre l'éditeur, remplace à l'enregistrement). Conversion en
  Dart pur, `codec/musicxml_codec.dart` (`test/musicxml_test.dart`) : une
  voix ABC par portée × voix MusicXML (voix d'une portée groupées entre
  parenthèses dans `%%score`, portées d'une partie entre accolades), armure
  et altérations dans la mesure, triolets, liaisons, appoggiatures, durées
  non écrivables découpées en notes liées, reprises / fins, changements de
  mesure et de tonalité, clefs, tempo, `<harmony>` → accords, paroles du 1er
  couplet (`w:`). Validé sur le jeu d'exemples officiel MusicXML
  (musicxml.com : Schubert, Mozart, Beethoven…) : rendu abcjs sans
  avertissement. Non géré : `score-timewise`, nuances, ornements.
- **Créer** une partition sur un morceau qui n'en a pas : modèle Mélodie
  (clef de sol) ou Piano (`%%score {RH LH}`, deux portées), avec en option
  la grille du morceau (une mesure de silence par mesure, accords au-dessus).
  Enregistrée par `LibraryRepository.saveScore` (garde la source d'origine).

## Droit d'auteur — RÈGLE IMPORTANTE

**Ne jamais reproduire de paroles ni de mélodies sous droits** (Claude ne peut pas
en être la source). Les grilles d'accords (harmonie) sont OK. Les démos embarquées
(blues `blues-in-c`) sont **originales / domaine public**. L'utilisateur ajoute
lui-même ses paroles/mélodies (fichier `.pro`/`.abc` déposé, saisi, ou récupéré via
LRCLIB) — c'est lui la source.

## Scripts (`scripts/`)

- `seed_catalog.py` : génère les 100 morceaux (jazz corrects ; soul/pop = boucles
  approximatives à affiner). ⚠️ **réécrit `catalog.json` en entier** → écrase les
  imports iReal. Détecte auto les `.pro`/`.abc` déposés. Champs `lyrics=`/`melody=`.
- `import_irealpro.py` : convertit `irealb://…` → JSON Rubato (dé-brouillage type
  pyRealParser), fusionne dans `catalog.json` en conservant paroles/mélodie
  existantes. Reprises `{ }` non dépliées. Usage : `python3 scripts/import_irealpro.py <fichier> [--dry-run] [--tags a,b]`.
- `build_ireal_corpus.py` : construit le corpus iReal Pro pré-parsé
  (`backend/search/sources/data/`), **embarqué dans le binaire Go** (go:embed) et
  servi par la source `irealpro`. Sources : page officielle des « main
  playlists » + threads playlist du forum + **tout le forum** (chaque thread
  des sections de partage), dédoublonnés par titre + auteur. Pages du forum en
  cache dans `~/.cache/rubato/ireal-forum` : une relance ne télécharge que les
  nouveautés (`--no-forum` pour sauter l'aspiration complète).
  ⚠️ iReal note le **compositeur**, pas l'interprète (sauf la Pop 400) : si
  tous les mots ne collent pas, la recherche retombe sur les titres contenus
  dans la requête (« autumn leaves chet baker » → Autumn Leaves).
- `build_score_corpus.py` : construit le corpus de partitions embarqué
  (`backend/search/sources/data/scores.bin` + `scores-index.json`) depuis PDMX
  (2,1 Go en cache dans `~/.cache/rubato/pdmx`) et OpenScore Lieder ; convertit
  avec le convertisseur de l'appli (`tool/musicxml_batch.dart`) et ne garde que
  ce qu'abcjs rend sans avertissement (Chromium headless en Docker). Détails :
  `backend/README.md`.
- `send-telegram.sh` : envoie l'APK sur Telegram (`.env` = `TELEGRAM_BOT_TOKEN`,
  `TELEGRAM_CHAT_ID`, git-ignoré).
- `make_branding.py` : génère icône + splash (`assets/branding/`, monogramme « R »
  laiton). Régénérer ensuite `dart run flutter_launcher_icons` +
  `dart run flutter_native_splash:create`.

## Réconciliation à faire (dette connue)

`seed_catalog.py` et `import_irealpro.py` écrivent tous deux `catalog.json` de façon
concurrente. Quand l'utilisateur bascule sur les vraies grilles iReal, arrêter
d'utiliser le seed pour le catalogue (ou fusionner proprement les deux flux).
