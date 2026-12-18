package sources

import (
	"fmt"
	"log"
	"net/url"
	"regexp"
	"slices"
	"strings"

	"rubato/search"
)

// Henrik Norbeck's ABC Tunes (norbeck.nu/abc) — plus de 3 000 airs
// traditionnels (irlandais, suédois…) transcrits en ABC, robots.txt ouvert.
//
//  1. recherche → POST `search.asp` (titre, recherche approchée)
//  2. partition → `getabc.asp?rhythm=…&ref=…` (ABC brut)
//
// L'auteur demande de ne pas republier ses fichiers en téléchargement : on
// les lit à la demande, air par air, jamais en corpus.

const sourceNorbeck = "norbeck"

const (
	norbeckSearchURL = "https://www.norbeck.nu/abc/search.asp"
	norbeckABCURL    = "https://www.norbeck.nu/abc/getabc.asp?rhythm=%s&ref=%s"
	norbeckMaxTunes  = 3
)

// NorbeckSearcher interroge la collection de Henrik Norbeck.
type NorbeckSearcher struct{}

var _ search.Searcher = (*NorbeckSearcher)(nil)

func (NorbeckSearcher) Name() string { return sourceNorbeck }

func (NorbeckSearcher) Search(q search.Query) (grids []search.ChordGridResult, lyrics []search.LyricsResult, melodies []search.MelodyResult, err error) {
	form := url.Values{}
	form.Set("text", q.Text)
	form.Set("cat", "a")
	form.Set("field", "title")
	form.Set("type", "fuzzy")
	form.Set("results", "tunes")
	body, err := curlPost(norbeckSearchURL, form)
	if err != nil {
		return nil, nil, nil, fmt.Errorf("norbeck: recherche : %w", err)
	}
	for _, tune := range parseNorbeckSearch(string(body), q.Text) {
		abc, ferr := curlGet(fmt.Sprintf(norbeckABCURL, url.QueryEscape(tune.rhythm), tune.ref))
		if ferr != nil {
			log.Printf("norbeck: %q ignoré : %v", tune.title, ferr)
			continue
		}
		content := strings.TrimSpace(strings.ReplaceAll(string(abc), "\r\n", "\n"))
		if !strings.Contains(content, "K:") {
			continue
		}
		melodies = append(melodies, search.MelodyResult{
			Title:   tune.title,
			Artist:  tune.rhythm,
			Source:  sourceNorbeck,
			Content: content + "\n",
		})
	}
	return nil, nil, melodies, nil
}

type norbeckTune struct{ title, rhythm, ref string }

var norbeckLinkRe = regexp.MustCompile(`href="display\.asp\?rhythm=([^"&]+)&(?:amp;)?ref=(\d+)"[^>]*>([^<]+)<`)

// parseNorbeckSearch garde les airs dont le titre (ou le rythme) contient
// tous les mots de la requête : la recherche approchée du site ratisse large.
// Norbeck retire « the » des titres, la requête aussi.
func parseNorbeckSearch(body, q string) []norbeckTune {
	words := slices.DeleteFunc(queryWords(q), func(w string) bool { return w == "the" })
	var out []norbeckTune
	seen := map[string]bool{}
	for _, m := range norbeckLinkRe.FindAllStringSubmatch(body, -1) {
		rhythm, err := url.QueryUnescape(m[1])
		if err != nil {
			rhythm = m[1]
		}
		title := strings.TrimSpace(decodeEntities(m[3]))
		key := rhythm + "/" + m[2]
		if seen[key] || !matchesWords(words, title, rhythm) {
			continue
		}
		seen[key] = true
		out = append(out, norbeckTune{title: title, rhythm: rhythm, ref: m[2]})
		if len(out) == norbeckMaxTunes {
			break
		}
	}
	return out
}
