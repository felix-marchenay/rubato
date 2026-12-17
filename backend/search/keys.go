package search

import (
	"encoding/json"
	"log"
	"regexp"
	"strings"
	"time"

	"rubato/chart"
)

// maxKeyLookups : tonalités d'origine cherchées au plus par recherche (un
// appel réseau chacune).
const maxKeyLookups = 10

// annotateKeys renseigne la tonalité de chaque grille : celle de la source,
// remise en graphie commune, sinon une estimation d'après les accords, alors
// écrite aussi dans le contenu (la grille l'affiche).
func annotateKeys(grids []ChordGridResult) {
	for i := range grids {
		g := &grids[i]
		var c chart.Chart
		if json.Unmarshal([]byte(g.Content), &c) != nil {
			continue
		}
		if k := chart.NormalizeKey(c.Key); k != "" {
			g.Key = k
			continue
		}
		k := chart.EstimateKey(c)
		if k == "" {
			continue
		}
		// Passage par une map : les champs que chart.Chart ne connaît pas
		// sont conservés.
		var doc map[string]json.RawMessage
		if json.Unmarshal([]byte(g.Content), &doc) != nil {
			continue
		}
		doc["key"], _ = json.Marshal(k)
		if b, err := json.Marshal(doc); err == nil {
			g.Content, g.Key, g.KeyEstimated = string(b), k, true
		}
	}
}

var (
	parenRe    = regexp.MustCompile(`\s*[(\[][^)\]]*[)\]]`)
	featRe     = regexp.MustCompile(`(?i)\s+(feat\.?|ft\.?|featuring)\s.*$`)
	titleTagRe = regexp.MustCompile(`(?i)(\s+-\s+(remaster|live|version|acoustic|radio edit).*|\s+acoustic)$`)
)

// songIdentity : titre et artiste réduits à l'essentiel (sans « (Live) »,
// « feat. … », ni la liste des compositeurs entre parenthèses).
func songIdentity(title, artist string) (string, string) {
	title = titleTagRe.ReplaceAllString(parenRe.ReplaceAllString(title, ""), "")
	artist = featRe.ReplaceAllString(parenRe.ReplaceAllString(artist, ""), "")
	if i := strings.IndexAny(artist, ",/"); i > 0 {
		artist = artist[:i]
	}
	return strings.TrimSpace(title), strings.TrimSpace(artist)
}

type pair struct{ title, artist string }

type keyGroup struct {
	pairs    []pair // (titre, artiste) tels que reçus, déjà servis ou en attente
	done     bool
	key      OriginalKey
	notFound bool
}

type keyResult struct {
	id  string
	key OriginalKey
	ok  bool
}

// keyTracker cherche la tonalité d'origine des morceaux au fil du flux. Seul
// run écrit dans le canal de sortie.
type keyTracker struct {
	finder  KeyFinder
	groups  map[string]*keyGroup
	pending int
	results chan keyResult
}

func newKeyTracker(f KeyFinder) *keyTracker {
	return &keyTracker{finder: f, groups: map[string]*keyGroup{},
		results: make(chan keyResult, maxKeyLookups)}
}

func (t *keyTracker) run(raw <-chan Update, out chan<- Update) {
	defer close(out)
	for raw != nil || t.pending > 0 {
		select {
		case u, open := <-raw:
			if !open {
				raw = nil
				continue
			}
			u.Keys = t.see(u.Grids)
			out <- u
		case r := <-t.results:
			t.pending--
			if keys := t.resolve(r); len(keys) > 0 {
				out <- Update{Source: t.finder.Name(), KeyLookup: true, Keys: keys}
			}
		}
	}
}

// see enregistre les grilles reçues, lance les recherches nécessaires et
// renvoie les tonalités déjà connues pour les nouveaux (titre, artiste).
func (t *keyTracker) see(grids []ChordGridResult) []OriginalKey {
	if t.finder == nil {
		return nil
	}
	var known []OriginalKey
	for _, g := range grids {
		title, artist := songIdentity(g.Title, g.Artist)
		if title == "" || artist == "" {
			continue
		}
		id := NormalizeKey(title) + "|" + NormalizeKey(artist)
		grp, seen := t.groups[id]
		if !seen {
			if len(t.groups) >= maxKeyLookups {
				continue
			}
			grp = &keyGroup{}
			t.groups[id] = grp
			t.pending++
			go t.lookup(id, title, artist)
		}
		p := pair{g.Title, g.Artist}
		if containsPair(grp.pairs, p) {
			continue
		}
		grp.pairs = append(grp.pairs, p)
		if grp.done && !grp.notFound {
			known = append(known, grp.key.forPair(p))
		}
	}
	return known
}

func (t *keyTracker) lookup(id, title, artist string) {
	start := time.Now()
	key, mode, url, err := t.finder.OriginalKey(title, artist)
	if err != nil {
		log.Printf("%s : tonalité de %q / %q : %v", t.finder.Name(), title, artist, err)
	} else if key != "" {
		log.Printf("%s : %q / %q en %s (%s)", t.finder.Name(), title, artist, key,
			time.Since(start).Round(time.Millisecond))
	}
	t.results <- keyResult{id: id, ok: err == nil && key != "",
		key: OriginalKey{Key: key, Mode: mode, Source: t.finder.Name(), URL: url}}
}

func (t *keyTracker) resolve(r keyResult) []OriginalKey {
	grp := t.groups[r.id]
	grp.done, grp.key, grp.notFound = true, r.key, !r.ok
	if grp.notFound {
		return nil
	}
	keys := make([]OriginalKey, 0, len(grp.pairs))
	for _, p := range grp.pairs {
		keys = append(keys, grp.key.forPair(p))
	}
	return keys
}

func (k OriginalKey) forPair(p pair) OriginalKey {
	k.Title, k.Artist = p.title, p.artist
	return k
}

func containsPair(ps []pair, p pair) bool {
	for _, q := range ps {
		if q == p {
			return true
		}
	}
	return false
}
