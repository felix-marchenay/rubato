package search

import (
	"errors"
	"strings"
	"unicode"
)

// Engine orchestre plusieurs Searcher. Les implémentations lui sont injectées
// (c'est main qui les câble) : ainsi le package search ne dépend pas de
// search/sources, et il n'y a aucun cycle d'import.
type Engine struct {
	searchers []Searcher
	keyFinder KeyFinder
}

// NewEngine crée l'orchestrateur à partir des sources fournies.
func NewEngine(searchers ...Searcher) *Engine {
	return &Engine{searchers: searchers}
}

// WithKeyFinder branche la recherche des tonalités d'origine.
func (e *Engine) WithKeyFinder(k KeyFinder) *Engine {
	e.keyFinder = k
	return e
}

// Sources liste les noms des sources câblées (endpoint /health).
func (e *Engine) Sources() []string {
	names := make([]string, 0, len(e.searchers))
	for _, s := range e.searchers {
		names = append(names, s.Name())
	}
	return names
}

// Search : recherche **batch** (endpoint /search). Elle consomme le flux de
// SearchStream jusqu'au bout, donc elle interroge toutes les sources en
// parallèle, sans dédoublonner ni plafonner, exactement comme le mode flux.
//
// Politique d'erreur : best-effort. Une source qui échoue est loguée et ignorée
// — les autres répondent quand même (c'était déjà le comportement du backend JS
// remplacé, indispensable avec des sources scrapées). L'erreur n'est remontée
// que si **toutes** les sources échouent : là, c'est le backend qui a un
// problème, pas une source.
func (e *Engine) Search(q Query) (Results, error) {
	agg := NewAggregator()
	out := Results{
		ChordGrids:   []ChordGridResult{},
		Lyrics:       []LyricsResult{},
		Melodies:     []MelodyResult{},
		OriginalKeys: []OriginalKey{},
	}

	var errs []error
	for u := range e.SearchStream(q) {
		out.OriginalKeys = append(out.OriginalKeys, u.Keys...)
		if u.KeyLookup {
			continue
		}
		kept := agg.Accept(u)
		if u.Err != nil {
			errs = append(errs, u.Err)
			continue
		}
		out.ChordGrids = append(out.ChordGrids, kept.Grids...)
		out.Lyrics = append(out.Lyrics, kept.Lyrics...)
		out.Melodies = append(out.Melodies, kept.Melodies...)
	}
	if len(errs) > 0 && len(errs) == len(e.searchers) {
		return out, errors.Join(errs...)
	}
	return out, nil
}

// NormalizeKey réduit un libellé à sa forme comparable : minuscules, sans
// accents, sans ponctuation, espaces normalisés. Exporté parce que les sources
// en ont besoin aussi (recherche dans le corpus iReal embarqué, par exemple) —
// une seule implémentation pour tout le backend.
func NormalizeKey(s string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(s) {
		r = foldAccent(r)
		switch {
		case unicode.Is(unicode.Mn, r): // diacritique combinant → ignoré
		case unicode.IsLetter(r) || unicode.IsDigit(r):
			b.WriteRune(r)
		case unicode.IsSpace(r):
			b.WriteRune(' ')
		}
	}
	return strings.Join(strings.Fields(b.String()), " ")
}

// accentGroups : lettres accentuées repliées sur leur lettre de base. Table
// maison plutôt que golang.org/x/text : le backend tient à **zéro dépendance**
// (go.sum vide), et les titres de morceaux ne sortent guère du latin étendu.
var accentGroups = map[rune]string{
	'a': "àáâãäåāăą",
	'e': "èéêëēĕėęě",
	'i': "ìíîïĩīĭįı",
	'o': "òóôõöøōŏő",
	'u': "ùúûüũūŭůűų",
	'c': "çćĉċč",
	'n': "ñńņň",
	'y': "ýÿŷ",
	's': "śşšß",
	'z': "źżž",
	'd': "đð",
	'l': "ł",
	'g': "ğ",
}

var accentFolds = func() map[rune]rune {
	m := make(map[rune]rune)
	for base, accents := range accentGroups {
		for _, r := range accents {
			m[r] = base
		}
	}
	return m
}()

func foldAccent(r rune) rune {
	if base, ok := accentFolds[r]; ok {
		return base
	}
	return r
}
