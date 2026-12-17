package sources

import (
	"fmt"
	"regexp"
	"strings"
	"sync"

	"rubato/chart"
	"rubato/search"
)

// Hooktheory (TheoryTab) : analyses de morceaux relevées sur l'enregistrement
// original, donc dans sa **vraie tonalité**. Chaque section de la page le dit
// en clair (« Verse chords, key of F# minor ») ; l'adresse se déduit de
// l'artiste et du titre (/theorytab/view/oasis/wonderwall). Sert de
// KeyFinder : on n'en tire que la tonalité.

const sourceHooktheory = "hooktheory"

const hooktheoryViewURL = "https://www.hooktheory.com/theorytab/view/"

// hooktheoryCacheMax : au-delà, le cache est vidé (simple, et la machine Fly
// redémarre de toute façon souvent).
const hooktheoryCacheMax = 5000

type HooktheoryKeys struct{}

var _ search.KeyFinder = HooktheoryKeys{}

func (HooktheoryKeys) Name() string { return sourceHooktheory }

type hooktheoryEntry struct{ key, mode, url string }

var (
	hooktheoryMu    sync.Mutex
	hooktheoryCache = map[string]hooktheoryEntry{}
)

// OriginalKey essaie /artiste/titre, puis sans « the » devant l'artiste. Un
// morceau absent (404) n'est pas une erreur : key == "". Les réponses, même
// négatives, sont gardées en cache.
func (HooktheoryKeys) OriginalKey(title, artist string) (string, string, string, error) {
	id := hooktheorySlug(artist) + "/" + hooktheorySlug(title)
	hooktheoryMu.Lock()
	e, ok := hooktheoryCache[id]
	hooktheoryMu.Unlock()
	if ok {
		return e.key, e.mode, e.url, nil
	}

	paths := []string{id}
	if a := hooktheorySlug(artist); strings.HasPrefix(a, "the-") {
		paths = append(paths, strings.TrimPrefix(a, "the-")+"/"+hooktheorySlug(title))
	}
	for _, p := range paths {
		page, err := curlGet(hooktheoryViewURL + p)
		if err != nil {
			if strings.Contains(err.Error(), "statut inattendu 404") {
				continue
			}
			return "", "", "", fmt.Errorf("hooktheory: %w", err)
		}
		if key, mode := parseHooktheoryKey(page); key != "" {
			e = hooktheoryEntry{key, mode, hooktheoryViewURL + p}
			break
		}
	}
	hooktheoryMu.Lock()
	if len(hooktheoryCache) >= hooktheoryCacheMax {
		hooktheoryCache = map[string]hooktheoryEntry{}
	}
	hooktheoryCache[id] = e
	hooktheoryMu.Unlock()
	return e.key, e.mode, e.url, nil
}

// hooktheorySlug : « Don't Stop Me Now » → « dont-stop-me-now »,
// « Simon & Garfunkel » → « simon-and-garfunkel ».
func hooktheorySlug(s string) string {
	s = strings.ReplaceAll(s, "&", " and ")
	return strings.ReplaceAll(search.NormalizeKey(s), " ", "-")
}

var hooktheoryKeyRe = regexp.MustCompile(`chords, key of ([A-G](?:#|b|♯|♭)?) ([A-Za-z]+)`)

var hooktheoryMinorModes = map[string]bool{
	"minor": true, "dorian": true, "phrygian": true, "aeolian": true,
	"locrian": true, "harmonic": true,
}

// parseHooktheoryKey : la tonalité la plus citée par les sections (la
// première à égalité), en graphie commune (« F#m »), et le mode noté.
func parseHooktheoryKey(page []byte) (key, mode string) {
	count := map[string]int{}
	var order []string
	for _, m := range hooktheoryKeyRe.FindAllSubmatch(page, -1) {
		k := string(m[1]) + " " + strings.ToLower(string(m[2]))
		if count[k] == 0 {
			order = append(order, k)
		}
		count[k]++
	}
	best := ""
	for _, k := range order {
		if best == "" || count[k] > count[best] {
			best = k
		}
	}
	if best == "" {
		return "", ""
	}
	tonic, mode, _ := strings.Cut(best, " ")
	t, _, ok := chart.ParseKey(tonic)
	if !ok {
		return "", ""
	}
	return chart.KeyName(t, hooktheoryMinorModes[mode]), mode
}
