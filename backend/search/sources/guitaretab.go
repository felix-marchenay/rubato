package sources

import (
	"fmt"
	"log"
	"net/url"
	"regexp"

	"rubato/chart"
	"rubato/search"
)

// GuitareTab (guitaretab.com) — gros catalogue anglophone, pages HTML simples
// (pas de JSON d'état, pas d'anti-bot). La recherche mêle titres et artistes,
// tabs et grilles : on ne garde que les pages « chords ». Comme ailleurs,
// seule l'harmonie est extraite, jamais les paroles. Le site ne donne pas la
// tonalité : elle est estimée ensuite à partir des accords.

const sourceGuitareTab = "guitaretab"

const (
	guitareTabBase      = "https://www.guitaretab.com"
	guitareTabSearchURL = guitareTabBase + "/fetch/"
	guitareTabMaxSongs  = 3
)

// GuitareTabSearcher interroge guitaretab.com.
type GuitareTabSearcher struct{}

var _ search.Searcher = (*GuitareTabSearcher)(nil)

func (GuitareTabSearcher) Name() string { return sourceGuitareTab }

func (g GuitareTabSearcher) Search(q search.Query) (grids []search.ChordGridResult, lyrics []search.LyricsResult, melodies []search.MelodyResult, err error) {
	params := url.Values{}
	params.Set("type", "tab")
	params.Set("query", q.Text)
	page, err := curlGet(guitareTabSearchURL + "?" + params.Encode())
	if err != nil {
		return nil, nil, nil, fmt.Errorf("guitaretab: recherche : %w", err)
	}

	hits := parseGuitareTabSearch(page, queryWords(q.Text))
	if len(hits) > guitareTabMaxSongs {
		hits = hits[:guitareTabMaxSongs]
	}
	for _, h := range hits {
		body, ferr := curlGet(guitareTabBase + h.Path)
		if ferr != nil {
			log.Printf("guitaretab: %q ignoré : %v", h.Title, ferr)
			continue
		}
		c, ok := guitareTabChart(body)
		if !ok {
			log.Printf("guitaretab: %q ignoré : aucune mesure exploitable", h.Title)
			continue
		}
		content, jerr := c.JSON()
		if jerr != nil {
			continue
		}
		grids = append(grids, search.ChordGridResult{
			Title: h.Title, Artist: h.Artist, Source: sourceGuitareTab, Content: content,
		})
	}
	return grids, nil, nil, nil
}

type guitareTabHit struct {
	Title, Artist, Path string
}

var (
	guitareTabRowRe = regexp.MustCompile(`(?s)gt-list__cell-subtitle">\s*<a href="[^"]*"[^>]*title="([^"]*)".*?` +
		`gt-list__cell-title">\s*<a href="(/[a-z0-9]/[^"]+\.html)"[^>]*title="([^"]*)"`)
	// « Wonderwall chords », « Creep Acoustic chords (ver 2) ».
	guitareTabChordsRe = regexp.MustCompile(`(?i)^(.+?)\s+chords(?:\s*\(ver \d+\))?$`)
)

// parseGuitareTabSearch garde les grilles (« … chords ») dont titre + artiste
// contiennent les mots de la requête, une par morceau, dans l'ordre du site
// (par popularité).
func parseGuitareTabSearch(page []byte, words []string) []guitareTabHit {
	var out []guitareTabHit
	seen := map[string]bool{}
	for _, m := range guitareTabRowRe.FindAllSubmatch(page, -1) {
		artist := decodeEntities(string(m[1]))
		t := guitareTabChordsRe.FindStringSubmatch(decodeEntities(string(m[3])))
		if t == nil || !matchesWords(words, t[1], artist) {
			continue
		}
		key := search.NormalizeKey(t[1] + "|" + artist)
		if seen[key] {
			continue
		}
		seen[key] = true
		out = append(out, guitareTabHit{Title: t[1], Artist: artist, Path: string(m[2])})
	}
	return out
}

var (
	guitareTabPreRe      = regexp.MustCompile(`(?s)<pre[^>]*>(.*?)</pre>`)
	guitareTabRowStartRe = regexp.MustCompile(`<span class="js-tab-row[^"]*"[^>]*>`)
)

// guitareTabChart : chaque ligne de la feuille est un `<span class="js-tab-row">`
// (accords au-dessus des paroles) ; on en refait du texte ligne à ligne.
func guitareTabChart(page []byte) (chart.Chart, bool) {
	m := guitareTabPreRe.FindSubmatch(page)
	if m == nil {
		return chart.Chart{}, false
	}
	text := stripTags(guitareTabRowStartRe.ReplaceAllString(string(m[1]), "\n"))
	return chart.New(chart.SectionsFromChordLines(text), "", chart.DefaultTime)
}
