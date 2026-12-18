# Backend Rubato (Go)

Backend de recherche en ligne en **Go, stdlib pure (`net/http`)** — pas de
framework, **aucune dépendance externe** (`go.sum` vide). Le routage par méthode
(`GET /path`) est natif depuis Go 1.22, donc Gin/Echo/… ne sont pas nécessaires.
Rien n'est installé sur l'hôte : tout passe par Docker.

C'est **le seul backend** : il a remplacé l'ancienne fonction Netlify en Node
(`netlify/functions/*.mjs`, supprimée) et c'est lui que l'app Flutter interroge
via `RUBATO_API` (par défaut `http://localhost:8091`).

## Structure

```
backend/
  main.go            point d'entrée, routeur (newRouter), handlers, CORS, mode CLI
  stream_handler.go  l'endpoint SSE /search/stream
  Dockerfile         image de production (déploiement uniquement, pas le dev)
  fly.toml           config de déploiement Fly.io
  chart/             format pivot des grilles (= JSON des assets et du codec Dart)
    chart.go         modèle Chart/Section/Bar + sérialisation
    text.go          détection d'accords, libellés, assemblage (Builder, TaggedSource)
  search/
    query.go         la requête
    result.go        les résultats par nature (grilles / paroles / mélodies)
    searcher.go      l'interface d'une source
    search.go        recherche batch + normalisation des titres
    stream.go        le flux (SearchStream) et l'agrégateur incrémental
    sources/         une source = un fichier
      fetch.go       récupération HTTP commune (via curl, cf. plus bas)
      html.go        utilitaires de scraping (entités, strip tags)
      irealcorpus.go corpus iReal Pro embarqué (go:embed data/ireal-*.json)
      echords.go     e-chords.com
      cifraclub.go   cifraclub.com.br
      ultimateguitar.go  Ultimate Guitar
      songsterr.go   Songsterr
      boiteachansons.go  La Boîte à chansons
      thesession.go  The Session (airs trad : partition ABC + accords lus dedans)
      norbeck.go     collection Norbeck (airs trad, partitions ABC)
      scorecorpus.go corpus de partitions embarqué (OpenScore Lieder + PDMX)
      match.go       filtre « tous les mots de la requête » (recherches floues)
      lrclib.go      LRCLIB (paroles)
      data/          corpus iReal pré-parsé et corpus de partitions (ABC),
                     embarqués dans le binaire
```

`newRouter()` est isolé de `main()` pour être testable sans démarrer de serveur.
Le `Dockerfile` ne sert **qu'au déploiement** : en dev, le service `backend` du
`docker-compose.yml` monte la source dans l'image officielle `golang` et fait
`go run` — rien à builder.

## Les sources

| Source           | Nature   | Comment                                                        |
|------------------|----------|----------------------------------------------------------------|
| `irealpro`       | grilles  | **corpus embarqué** (go:embed), ~42 000 grilles (jazz, pop, Brésil, latin, blues, country, manouche, chanson…), hors-ligne, vraies mesures — répond en millisecondes |
| `echords`        | grilles  | API JSON d'e-chords, feuille « accords entre crochets »        |
| `cifraclub`      | grilles  | index Solr public + page `imprimir.html`, accords en `<b>`      |
| `ultimateguitar` | grilles  | JSON embarqué `js-store` de la page, accords `[ch]…[/ch]`       |
| `guitaretab`     | grilles  | guitaretab.com, HTML simple ; pages « chords » seules, une ligne = un `<span class="js-tab-row">` |
| `songsterr`      | grilles  | API JSON de recherche + état JSON de la page « chords » : accords **structurés** (fondamentale, type, basse) |
| `boiteachansons` | grilles  | répertoire **francophone** ; recherche en POST (JSON), accords dans `data-a` |
| `thesession`     | grilles, partitions | airs trad irlandais, API JSON ouverte ; la partition ABC (en-tête reconstitué) et, si une version est harmonisée, ses accords en **vraies mesures** |
| `norbeck`        | partitions | collection de Henrik Norbeck (plus de 3 000 airs irlandais, suédois…) : recherche approchée en POST, puis l'ABC brut de chaque air (`getabc.asp`) |
| `openscore`      | partitions | **embarqué** : ~1 500 lieder du XIXe siècle (Schubert, Schumann, Brahms, Fanny Hensel…), OpenScore Lieder, CC0 |
| `pdmx`           | partitions | **embarqué** : les partitions marquées domaine public ou CC0 sur MuseScore (PDMX) : classique, pop, musiques de film et de jeu, airs trad… |
| `lrclib`         | paroles  | API JSON ouverte, paroles → ChordPro, un seul appel            |

Ajouter une source = un fichier dans `search/sources/` qui implémente
`search.Searcher` (`Name()` + `Search()`), plus une ligne dans `main.go`. Les
formats de feuille se partagent deux lecteurs dans `chart` : `TaggedSource`
(accords balisés : e-chords, Cifra Club, La Boîte à chansons) et
`SectionsFromChordLines` (lignes d'accords pures : Ultimate Guitar). Songsterr
(feuille déjà structurée) et The Session (ABC) alimentent directement un
`chart.Builder` / des sections.

### Tonalités

- **Chaque grille** porte sa tonalité (`key`) : celle de la source, remise en
  graphie commune (`chart.NormalizeKey`), sinon **estimée** d'après les accords
  (`chart.EstimateKey` : profils de Krumhansl + premier/dernier accord +
  cadences V7 → I ; `keyEstimated: true`, écrite aussi dans le contenu).
  Mesuré sur le corpus iReal : ~77 % exact en jazz, ~93 % en country, erreurs
  surtout entre relatifs (Do / La m). Les sources texte donnent souvent la
  grille **avec capo** (Wonderwall en Em au lieu de F#m).
- **Tonalité de l'original** : `search.KeyFinder`, branché par
  `Engine.WithKeyFinder`. Implémentation `hooktheory` : les TheoryTab sont
  relevés sur l'enregistrement, et chaque section y est écrite « key of F#
  minor ». L'URL se déduit de l'artiste et du titre
  (`/theorytab/view/oasis/wonderwall`, `songIdentity` retire « (Live) »,
  « feat. … », les compositeurs entre parenthèses) ; 404 = inconnu. Au plus
  10 morceaux par recherche, cache mémoire (hits et ratés). Les recherches
  partent au fil des grilles reçues, en parallèle des sources lentes.

Certaines recherches sont floues ou trop strictes, d'où quelques ajustements :

- **Songsterr** et **The Session** ne gardent que les morceaux dont titre +
  artiste contiennent tous les mots de la requête (`matchesWords`) : sinon
  « la boheme aznavour » ramène les autres titres d'Aznavour, et « creep
  radiohead » le hornpipe « The Creep ».
- **La Boîte à chansons** cherche la requête telle quelle dans le titre *ou*
  l'artiste : « la boheme aznavour » n'y trouve rien. La source relance donc
  en retirant des mots (« la boheme », puis « boheme aznavour »…, 4 requêtes
  au plus) et ne garde que les morceaux qui contiennent les mots retirés.
- **The Session** : beaucoup de versions d'un air n'ont pas d'accords ; la
  grille vient de la première qui en a. Une mesure sans accord reprend le
  précédent (convention du corpus iReal), une partie sans aucun accord est
  écartée. La partition est cette même version (accords au-dessus), à défaut
  la première ; l'API ne donne que le corps de l'ABC, l'en-tête (`T:`, `R:`,
  `M:`, `L:1/8`, `K:` en graphie ABC, « Edorian » → `Edor`) est reconstitué et
  les sauts de ligne « ! » du site redeviennent des sauts de ligne.
- **Norbeck** : recherche approchée (50 résultats au plus) filtrée par
  `matchesWords` sur titre + rythme, « the » retiré (Norbeck l'enlève de ses
  titres). L'auteur demande de ne pas republier ses fichiers en
  téléchargement : ils sont lus à la demande, air par air, jamais mis en
  corpus. L'interprète des deux sources trad est le rythme (« reel ») : un air
  trouvé des deux côtés tombe dans le même groupe de l'app.

## Contrat d'API

- `GET /health` → `{"ok":true,"sources":["irealpro","echords",…]}`
- `GET /search/stream?q=…` → **le flux** (SSE), voir plus bas : c'est ce que
  l'app utilise.
- `GET /search?q=…` → la même recherche d'un seul bloc, JSON, **contenu
  embarqué** (pratique en curl / CLI ; sert aussi de repli à l'app) :

```json
{
  "chordGrids": [
    { "title": "Creep", "artist": "Radiohead", "source": "echords",
      "content": "{\"key\":\"G\",\"time\":\"4/4\",\"sections\":[…]}" }
  ],
  "lyrics": [],
  "melodies": []
}
```

Le champ `content` porte directement la représentation au **format pivot** —
grille JSON (package `chart`), ChordPro pour des paroles, ABC pour une mélodie.
Il n'y a donc **pas d'endpoint `/representation`** (contrairement au backend JS) :
un seul aller-retour suffit, l'app ajoute le morceau à sa bibliothèque sans
re-appeler le backend. En contrepartie chaque source plafonne le nombre de
morceaux dont elle récupère le contenu (3 pour les sites scrapés, un appel HTTP
chacun ; 5 pour LRCLIB et 8 pour le corpus, qui n'en coûtent aucun). Il n'y a
pas d'autre plafond : tout ce que les sources rapportent est renvoyé.

### `GET /search/stream` — résultats au compte-gouttes (SSE)

Les sources ne répondent pas à la même vitesse : le corpus embarqué en ~15 ms, un
site scrapé en 1 à 5 s. Attendre la plus lente pour tout afficher gâche cette
différence, d'où un flux **Server-Sent Events** : chaque source publie dès
qu'elle a fini.

```
event: result   data: {"type":"chordGrid","title":…,"artist":…,"source":…,"content":…,"key":"G","keyEstimated":true}
event: key      data: {"title":…,"artist":…,"key":"F#m","mode":"minor","source":"hooktheory","url":…}
event: source   data: {"source":"echords","count":2,"ms":5032}
event: done     data: {"chordGrids":4,"lyrics":2,"melodies":0}
```

- `result` — un résultat de plus (`type` = `chordGrid` | `lyrics` | `score`) ;
- `key` — la tonalité de l'**enregistrement original** d'un (titre, artiste)
  déjà envoyé (le batch `/search` les rend dans `originalKeys`) ;
- `source` — une source vient de finir : combien de résultats (`count`), en
  combien de temps, et `error` si elle a échoué ;
- `done` — fin du flux, le serveur ferme. **Le client doit fermer aussi** :
  côté navigateur, `EventSource` se reconnecte sinon en boucle.

Pourquoi SSE plutôt que du NDJSON : c'est le seul format que le navigateur lit en
flux sans dépendance (`EventSource` est natif), et il se relit tout aussi bien
depuis Dart natif. Un seul format pour les deux plateformes.

Vu en vrai (`curl -N`), une recherche « creep radiohead » :

```
 0.00s  source   irealpro       count=0 13ms
 0.75s  result   chordGrid  Creep                        ultimateguitar
 1.02s  result   chordGrid  Creep (Acoustic)             cifraclub
 1.98s  result   lyrics     Creep                        lrclib
 5.02s  result   chordGrid  Creep (ver. 2)               echords
 5.02s  done     {"chordGrids":4,"lyrics":2,"melodies":0}
```

Le mode batch et le mode flux partagent le **même** code : `Search()` consomme
`SearchStream()` jusqu'au bout. Pas de risque de dérive entre les deux endpoints.

Autres règles du contrat :
- `q` de moins de 2 caractères → `400 {"error":"q trop court"}`.
- Une source qui échoue est **loguée et ignorée** (best-effort) ; l'erreur n'est
  remontée (`502`) que si **toutes** les sources échouent.
- Un résultat sans contenu exploitable n'est pas renvoyé (l'app n'en ferait rien).
- **Aucun dédoublonnage** : un morceau trouvé par plusieurs sources donne une
  grille par source. L'app en fait autant de versions du morceau, auxquelles
  elle rattache les paroles.
- **CORS ouvert** (`Access-Control-Allow-Origin: *`) + réponse aux préflights
  `OPTIONS` : sans ça, le web Flutter (servi sur le port 8090) ne peut pas lire
  les réponses.

### Droit d'auteur

Les sources de **grilles** renvoient des feuilles complètes (accords **+
paroles**). Le backend n'en extrait que l'**harmonie** : aucune parole ne sort de
ces sources-là. Le format pivot le garantit structurellement (une grille n'a pas
de champ pour des paroles), et les tests le vérifient.

Les **partitions** viennent de The Session et de Norbeck (airs traditionnels,
transmis tels quels à la demande de l'utilisateur) et du corpus embarqué :
OpenScore Lieder (CC0) et PDMX (CC BY 4.0 pour le jeu de données, chaque
partition marquée domaine public ou CC0 sur musescore.com). **Choix
assumé** : on fait confiance à cette mention, sans filtrer par compositeur ni
par genre ; seuls sont écartés les fichiers dont la licence interne contredit
la mention affichée (`license_conflict`). PDMX : Long et al., « PDMX: A Large-Scale
Public Domain MusicXML Dataset for Symbolic Music Processing », ICASSP 2025,
zenodo.org/records/15571083.

Les **paroles** ne viennent que de LRCLIB, en relais direct de ce que
l'utilisateur demande — comme le fait déjà le bouton « récupérer les paroles » de
la vue Paroles, qui interroge LRCLIB depuis l'app. La source, c'est LRCLIB ;
Claude n'écrit ni paroles ni mélodie (règle projet).

## Les appels sortants passent par `curl` (contournement Cloudflare)

`search/sources/fetch.go` appelle les sites via le binaire **`curl`**, pas via
`net/http`. Cloudflare bloque sur un **challenge de fingerprint TLS (JA3/JA4)** :
le ClientHello de la stdlib Go est reconnu comme bot (HTTP 403 « Just a
moment… », même en HTTP/2 et avec des en-têtes de navigateur), alors que celui de
curl (OpenSSL) passe. D'où l'image **`golang:1.24`** (Debian, embarque curl) et
non `-alpine` dans le `docker-compose.yml`.

## Commandes (depuis la racine du repo)

| Make                          | Effet                                                  |
|-------------------------------|--------------------------------------------------------|
| `make api-run`                | lance le serveur → http://localhost:8091/search        |
| `make search creep radiohead` | recherche unique, résultats affichés **au fil de l'eau** |
| `make api-search q='…'`       | recherche unique, JSON complet + trace des appels API  |
| `make api-test`               | `go test ./...`                                        |
| `make api-tidy`               | `go mod tidy`                                          |
| `make api-image-run`          | builder + lancer l'**image de prod** en local          |
| `make api-deploy`             | déployer sur Fly.io (cf. « Déploiement »)              |
| `make api-token`              | jeton de déploiement pour le secret GitHub `FLY_API_TOKEN` |
| `make api-status` / `api-logs` / `api-url` | état, logs, vérification du déployé       |

### Tester une recherche + voir les appels API

```bash
make search creep radiohead            # résumé : une ligne par résultat
make api-search q='creep radiohead'    # JSON complet (contenus inclus)
```

Les deux tournent en mode CLI (`-q`, sans démarrer le serveur) et **tracent dans
les logs du conteneur chaque requête sortante**. C'est `curlGet` (dans
`fetch.go`) qui log chaque appel :

```
→ API GET https://www.e-chords.com/api/search?only%5B%5D=songs&q=creep+radiohead&songs_take=3
← API GET https://www.e-chords.com/api/search?… → 200 (412ms)
→ API GET https://www.e-chords.com/api/song/123456/chords
← API GET https://www.e-chords.com/api/song/123456/chords → 200 (188ms)
```

Le même traçage s'applique au serveur (`make api-run`). Le serveur écoute sur
`:8080` dans le conteneur, exposé sur `8091` côté hôte (8080 pris, 8090 = web
Flutter).

## Brancher l'app dessus

`RUBATO_API` vaut `http://localhost:8091` par défaut → le web Flutter
(`make web`) marche sans rien faire, à condition que `make api-run` tourne à côté.

Pour l'**APK**, `localhost` désigne le téléphone : le défaut est donc le
**backend déployé**, seul joignable depuis un téléphone qui n'est pas sur le
WiFi de la machine.

```bash
make apk                                       # → https://<app>.fly.dev (défaut)
make apk RUBATO_API=http://192.168.1.20:8091   # backend local, même WiFi
```

`make apk` dérive l'URL du nom d'app lu dans `fly.toml` ; une surcharge en ligne
de commande gagne toujours. Le manifest Android autorise le trafic en clair
(`usesCleartextTraffic`) : inutile pour le défaut en HTTPS, nécessaire pour la
seconde forme (le backend local n'a pas de TLS).

## Déploiement (Fly.io)

Netlify n'exécute pas de Go ; le backend part donc sur **Fly.io**, qui déploie un
conteneur — ce qui tombe bien, il en faut un : le backend a besoin du binaire
`curl` à l'exécution (cf. plus haut).

Deux fichiers, et rien à installer sur l'hôte (flyctl tourne aussi en conteneur) :

- **`Dockerfile`** — image de prod : compilation dans `golang:1.24` puis binaire
  statique posé sur `debian:trixie-slim` + `curl` + certificats racine (~150 Mo).
  `trixie` est épinglé exprès : c'est la base de `golang:1.24`, donc le **même
  curl** que celui qui passe Cloudflare en dev.
- **`fly.toml`** — une machine `shared-cpu-1x` / 256 Mo à Paris (`cdg`), TLS
  forcé, **mise en veille automatique** (`auto_stop_machines`,
  `min_machines_running = 0`) et plafond de 25 requêtes simultanées.

### La première fois

```bash
make api-login     # ouvre une URL à coller dans le navigateur (jeton dans ~/.fly)
make api-create    # crée l'app « rubato-backend » (nom global → cf. plus bas)
make api-deploy    # build distant + déploiement
make api-url       # vérifie : /health puis une vraie recherche
```

Ensuite, un `make api-deploy` suffit. `make api-status` montre l'état des
machines (dont « stopped » quand ça dort), `make api-logs` suit les logs — y
compris les appels sortants tracés par `curlGet`.

`make api-login` ouvre le navigateur depuis un conteneur, ce qui peut être
pénible : un jeton créé sur le site marche aussi, `export FLY_API_TOKEN=…` avant
la commande (le Makefile le fait passer dans le conteneur).

### Déploiement automatique (push sur `develop`)

`.github/workflows/deploy-backend.yml` redéploie le backend à chaque push sur
`develop` **qui touche à `backend/`** — un commit purement Dart ne redéploie
rien. Le job vérifie le formatage, `go vet`, `go test ./...`, déploie, puis
appelle `/health` pour ne pas déclarer un succès sur un backend muet. Un
déploiement à la main reste possible depuis l'onglet Actions
(`workflow_dispatch`).

Il faut un secret **`FLY_API_TOKEN`** dans les réglages du repo GitHub. Le créer
avec un jeton de **déploiement** (portée limitée à cette app), pas un jeton de
compte :

```bash
make api-token     # affiche le jeton à copier dans les secrets GitHub
```

Trois pièges sur ce secret, tous rendant le même `no access token available` :

- **où il est posé.** Le workflow déclare `environment: prod`, donc il lit les
  secrets de l'environnement GitHub nommé `prod` — nom **sensible à la casse**,
  à garder aligné avec la ligne `environment:` du workflow. Un secret posé au
  niveau du dépôt (*Repository secret*) marche aussi, et sans environnement ;
  l'inverse — secret d'environnement et job qui ne déclare rien — donne un
  `secrets.FLY_API_TOKEN` vide. Si l'environnement a une règle *Deployment
  branches*, elle doit autoriser `develop` ;
- le nom du secret doit être exactement `FLY_API_TOKEN` ;
- la valeur est le jeton **entier**, `FlyV1 ` et son espace compris. C'est le
  piège le plus fréquent : on ne copie que la partie `fm2_…`.

Pour valider un jeton avant de le coller (sans volume monté, donc sans le
`~/.fly` local qui masquerait le problème) :

```bash
docker run --rm -e HOME=/ -e FLY_API_TOKEN='FlyV1 fm2_…' \
  flyio/flyctl:latest apps list
```

Le job commence de toute façon par vérifier que le secret est non vide et
explique quoi corriger.

À savoir : ce workflow **déploie**, il ne crée pas l'app — `make api-create` reste
à faire une fois en local. Et un jeton dans les secrets GitHub donne le droit de
déployer sur ton compte facturable : `fly tokens list` / `fly tokens revoke` pour
faire le ménage.

Le nom d'app vit dans un espace de noms **global à tout Fly** — c'est lui qui
donne l'URL `https://<nom>.fly.dev`. Un `api-create` peut donc échouer sur
`Name has already been taken`, y compris quand c'est **soi-même** qui a déjà créé
l'app : `make api-list` avant de conclure que le nom est pris par un inconnu.
`api-create` n'est à faire qu'une fois ; ensuite, seul `api-deploy` compte.

Le nom se change dans `fly.toml` (ligne `app = …`), d'où le Makefile le relit ;
le défaut Dart de `_apiBase` doit suivre, et `make apk` prévient s'il a divergé.

### Ce qu'il faut savoir avant de déployer

- **Ce n'est pas gratuit-gratuit.** Fly a supprimé son offre gratuite pour les
  nouveaux comptes : carte bancaire à l'inscription, ~5 $ de crédit d'essai,
  facturation à la seconde. Avec la mise en veille, une machine qui ne sert que
  tes recherches coûte des centimes par mois (une machine 256 Mo *toujours*
  allumée ≈ 2 $/mois) — mais ce n'est pas zéro, et il n'y a pas de plafond dur
  côté Fly. Les alternatives sans carte (Render free, Koyeb…) endorment aussi les
  services, avec des démarrages à froid nettement plus longs.
- **Démarrage à froid** : la première recherche après une période d'inactivité
  attend le réveil de la machine (~1 s, le binaire Go démarre instantanément).
  Le cache local de l'app masque ça pour les recherches déjà faites.
- **L'API est publique et anonyme** : n'importe qui connaissant l'URL peut faire
  scraper le backend. Le plafond de concurrence limite les dégâts, mais si tu
  veux vraiment fermer la porte il faudra un jeton partagé (en-tête vérifié côté
  backend + `--dart-define` côté app). Pas fait pour l'instant.
- **IP de datacenter** : Cloudflare est plus dur avec les IP de cloud qu'avec une
  IP résidentielle. `irealpro` (embarqué), `lrclib` et `thesession` (API
  ouverte) sont insensibles ; `echords`, `cifraclub`, `ultimateguitar`,
  `songsterr` et `boiteachansons` peuvent se faire bloquer là où ils passent
  depuis chez toi. À vérifier avec `make api-url` / `make api-logs` après
  le premier déploiement — une source bloquée est loguée et ignorée, la recherche
  continue avec les autres.

### Tester l'image de prod sans déployer

```bash
make api-image-run      # build + run l'image finale → http://localhost:8091
```

Utile parce que le dev tourne en `go run` dans une image complète : c'est le seul
moyen de vérifier que le binaire statique et `curl` cohabitent bien dans l'image
réduite. Le backend lit `PORT` (injecté par Fly et compagnie) et retombe sur
8080.

## Le corpus iReal embarqué

`search/sources/data/ireal-{index,charts}.json` (~36 Mo, ~46 Mo de tas une fois chargés) sont **compilés dans le
binaire** par `go:embed`. Ils sont produits par
`python3 scripts/build_ireal_corpus.py` (page officielle des « main playlists »
+ threads playlist du forum iReal Pro, toutes pages → parser `irealb://` de `scripts/import_irealpro.py`). Relancer le script
suffit à rafraîchir le corpus.

Avec `thesession` (barres de mesure de l'ABC), c'est la seule source qui donne
de **vraies mesures** (plusieurs accords dans une mesure) : les autres sources
scrapées retombent sur la convention « une mesure = un accord », faute de barres
de mesure dans leurs feuilles.

## Le corpus de partitions embarqué

`search/sources/data/scores.bin` (les partitions bout à bout, par blocs de
~64 Ko compressés en DEFLATE brut) et `scores-index.json` (titre,
compositeur, source, bloc, position) sont compilés dans le binaire. Seul
l'index est décodé ; une recherche ne décompresse que les blocs des
partitions qu'elle renvoie. Produits par
`python3 scripts/build_score_corpus.py` :

1. **PDMX** (2,1 Go téléchargés une fois dans `~/.cache/rubato/pdmx`) :
   partitions domaine public ou CC0, sans conflit de licence, dédoublonnées,
   ≤ 2 500 notes et ≤ 3 instruments (lisibles sur téléphone), deux versions
   au plus d'une même œuvre, les plus appréciées sur MuseScore d'abord ;
2. **OpenScore Lieder** (fichiers `.mxl` du dépôt GitHub, en cache) ;
3. conversion MusicXML → ABC par le convertisseur **de l'appli**
   (`tool/musicxml_batch.dart`, conteneur Flutter) ;
4. **rendu de chaque partition par abcjs** dans Chromium headless (image
   `selenium/node-chromium`, WebDriver) : toute partition qui donne un
   avertissement est écartée (~2 %).

## Sources non portées (dette assumée)

Du backend JS, il reste une chose non portée :

- **Forum iReal Pro en direct** (grilles) — le corpus embarqué couvre le même
  besoin sans réseau ni anti-bot ; le scraping live du forum n'a pas été repris.

## Partitions : sources écartées

Recherchées pour la vue Partition, non retenues :

- **abcnotation.com** (le grand moteur de recherche ABC) : son robots.txt
  interdit `/searchTunes` et le téléchargement des fichiers.
- **Traditional Tune Archive**, **Folk Tune Finder**, **CPDL** : derrière un
  défi Cloudflare (403), et tunearch interdit tout dans son robots.txt.
- **Mutopia**, **IMSLP** : du classique libre de droits, mais en PDF, MIDI ou
  LilyPond, pas en ABC ni MusicXML ; le corpus PDMX couvre le même répertoire.
- **Base Essen** (chansons populaires allemandes et chinoises) : statut
  juridique incertain, usage non commercial seulement.
- **Tune finder de John Chambers** : son robots.txt interdit le CGI de recherche.
- **musescore.com** directement : connexion exigée, conditions d'utilisation
  hostiles au téléchargement automatisé (PDMX en est un instantané libre).
- Mélodies de jazz ou de pop : sous droits, aucune source libre.
