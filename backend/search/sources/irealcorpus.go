package sources

import (
	"embed"
	"encoding/json"
	"fmt"
	"log"
	"sort"
	"strings"
	"sync"

	"rubato/search"
)

// Corpus iReal Pro **embarqué dans le binaire** (go:embed) : ~42 000 grilles
// (jazz, pop, Brésil, latin, blues, country, manouche, chanson…) pré-parsées
// depuis les playlists officielles et tout le forum iReal Pro par
// `scripts/build_ireal_corpus.py`. ~46 Mo de tas une fois chargé.
//
// C'est la source de grilles la plus fiable et la seule instantanée :
//   - pas d'appel réseau, donc jamais en échec ni bloquée par un anti-bot ;
//   - de **vraies mesures** (plusieurs accords par mesure quand c'est le cas),
//     là où les sources scrapées retombent sur « une mesure = un accord » ;
//   - déjà au format pivot → le contenu est renvoyé tel quel, sans conversion.
//
// D'où sa position en tête dans main.go. Pour rafraîchir le corpus : `python3 scripts/build_ireal_corpus.py`.

const sourceIRealCorpus = "irealpro"

// irealMaxSongs : plafond de résultats renvoyés (la recherche est locale, donc
// on pourrait en renvoyer plus ; le plafond garde des réponses lisibles).
const irealMaxSongs = 8

//go:embed data/ireal-index.json data/ireal-charts.json
var irealFS embed.FS

// PreloadIRealCorpus charge le corpus en arrière-plan (~0,4 s, 42 000
// grilles) pour que la première recherche n'attende pas.
func PreloadIRealCorpus() { go loadIRealCorpus() }

// IRealCorpusSearcher cherche dans le corpus embarqué.
type IRealCorpusSearcher struct{}

var _ search.Searcher = (*IRealCorpusSearcher)(nil)

// Name identifie la source (logs, /health).
func (IRealCorpusSearcher) Name() string { return sourceIRealCorpus }

// irealEntry : une entrée de l'index (`data/ireal-index.json`).
type irealEntry struct {
	ID     string   `json:"id"`
	Title  string   `json:"title"`
	Artist string   `json:"artist"`
	Tags   []string `json:"tags"`
}

// irealCorpus : l'index + les grilles, chargés une seule fois. Les grilles
// restent du JSON brut (json.RawMessage) : elles sont déjà au format pivot, donc
// les décoder puis les ré-encoder ne servirait qu'à risquer d'y perdre quelque
// chose.
type irealCorpus struct {
	index  []irealEntry
	charts map[string]json.RawMessage
	// normalized[i] = titre + auteur normalisés de index[i], titles[i] le
	// titre seul (comparaison).
	normalized []string
	titles     []string
}

var (
	irealOnce   sync.Once
	irealLoaded *irealCorpus
	irealErr    error
)

// loadIRealCorpus décode les fichiers embarqués au premier appel. Une erreur ici
// est une erreur de build (fichier absent ou corrompu), pas un incident réseau.
func loadIRealCorpus() (*irealCorpus, error) {
	irealOnce.Do(func() {
		c := &irealCorpus{}

		raw, err := irealFS.ReadFile("data/ireal-index.json")
		if err != nil {
			irealErr = fmt.Errorf("irealpro: index embarqué illisible : %w", err)
			return
		}
		if err := json.Unmarshal(raw, &c.index); err != nil {
			irealErr = fmt.Errorf("irealpro: index embarqué invalide : %w", err)
			return
		}

		raw, err = irealFS.ReadFile("data/ireal-charts.json")
		if err != nil {
			irealErr = fmt.Errorf("irealpro: grilles embarquées illisibles : %w", err)
			return
		}
		if err := json.Unmarshal(raw, &c.charts); err != nil {
			irealErr = fmt.Errorf("irealpro: grilles embarquées invalides : %w", err)
			return
		}

		c.normalized = make([]string, len(c.index))
		c.titles = make([]string, len(c.index))
		for i, e := range c.index {
			c.normalized[i] = search.NormalizeKey(e.Title + " " + e.Artist)
			c.titles[i] = search.NormalizeKey(e.Title)
		}
		log.Printf("irealpro: corpus embarqué chargé (%d morceaux, %d grilles)",
			len(c.index), len(c.charts))
		irealLoaded = c
	})
	return irealLoaded, irealErr
}

// Search cherche d'abord les entrées dont titre + auteur contiennent **tous
// les mots** de la requête, dans n'importe quel ordre (« so what miles » trouve
// « So What » de « Davis Miles ») ; le titre qui porte tous les mots passe
// devant l'auteur (« monk » → « Monk's Mood » avant les autres Monk).
//
// Si rien ne sort, la requête nomme sans doute un **interprète** absent du
// corpus (iReal note le compositeur : « autumn leaves chet baker » n'a pas de
// Chet Baker). On cherche alors les titres contenus tels quels dans la requête.
func (IRealCorpusSearcher) Search(q search.Query) (grids []search.ChordGridResult, lyrics []search.LyricsResult, melodies []search.MelodyResult, err error) {
	corpus, err := loadIRealCorpus()
	if err != nil {
		return nil, nil, nil, err
	}
	words := strings.Fields(search.NormalizeKey(q.Text))
	if len(words) == 0 {
		return nil, nil, nil, nil
	}

	var byTitle, byArtist []int
	for i := range corpus.index {
		if !containsAll(corpus.normalized[i], words) {
			continue
		}
		if containsAll(corpus.titles[i], words) {
			byTitle = append(byTitle, i)
		} else {
			byArtist = append(byArtist, i)
		}
	}
	hits := append(byTitle, byArtist...)
	if len(hits) == 0 {
		hits = corpus.titlesWithin(words)
	}

	for _, i := range hits {
		if len(grids) == irealMaxSongs {
			break
		}
		e := corpus.index[i]
		raw, ok := corpus.charts[e.ID]
		if !ok || len(raw) == 0 {
			continue // entrée d'index sans grille : ignorée
		}
		grids = append(grids, search.ChordGridResult{
			Title:   e.Title,
			Artist:  e.Artist,
			Source:  sourceIRealCorpus,
			Content: string(raw),
		})
	}
	return grids, nil, nil, nil
}

// titlesWithin : les entrées dont le titre (article initial omis) apparaît
// d'un bloc dans la requête, les titres les plus longs d'abord. Un titre d'un
// seul mot n'est retenu qu'en tête de requête : « lost » ne doit pas sortir
// pour « paradise lost ».
func (c *irealCorpus) titlesWithin(words []string) []int {
	query := " " + strings.Join(words, " ") + " "
	var hits []int
	for i, t := range c.titles {
		t = strings.TrimSpace(strings.TrimPrefix(strings.TrimPrefix(
			strings.TrimPrefix(t, "the "), "a "), "an "))
		if t == "" {
			continue
		}
		if strings.Contains(t, " ") {
			if strings.Contains(query, " "+t+" ") {
				hits = append(hits, i)
			}
		} else if words[0] == t {
			hits = append(hits, i)
		}
	}
	sort.SliceStable(hits, func(a, b int) bool {
		return len(c.titles[hits[a]]) > len(c.titles[hits[b]])
	})
	return hits
}

// containsAll dit si haystack (déjà normalisé) contient tous les mots donnés.
func containsAll(haystack string, words []string) bool {
	for _, w := range words {
		if !strings.Contains(haystack, w) {
			return false
		}
	}
	return true
}
