package sources

import (
	"strings"
	"testing"

	"rubato/search"
)

// Sur les vraies données embarquées : vérifie aussi qu'elles sont bien formées.
func TestScoreCorpusSearch(t *testing.T) {
	for _, tc := range []struct {
		source, query string
		inTitle       bool
	}{
		{sourceOpenScore, "schubert", false},
		{sourceOpenScore, "erlkonig", true},
		{sourcePDMX, "bach", false},
		{sourcePDMX, "frere jacques", true},
	} {
		_, _, melodies, err := ScoreCorpusSearcher{Source: tc.source}.Search(search.Query{Text: tc.query})
		if err != nil {
			t.Fatalf("%s : %v", tc.query, err)
		}
		if len(melodies) == 0 || len(melodies) > scoreMaxResults {
			t.Fatalf("%s / %s : %d partitions", tc.source, tc.query, len(melodies))
		}
		for _, m := range melodies {
			if m.Source != tc.source {
				t.Errorf("%s : source %q", tc.query, m.Source)
			}
			if !strings.HasPrefix(m.Content, "X:") || !strings.Contains(m.Content, "\nK:") {
				t.Errorf("%s : pas de l'ABC : %.60q", tc.query, m.Content)
			}
			if !strings.Contains(m.Content, "\nT:"+m.Title+"\n") {
				t.Errorf("%s : titre %q absent de l'en-tête", tc.query, m.Title)
			}
		}
		if tc.inTitle && !strings.Contains(search.NormalizeKey(melodies[0].Title), tc.query) {
			t.Errorf("%s : premier résultat %q", tc.query, melodies[0].Title)
		}
	}
}

// Le titre qui porte tous les mots passe devant le compositeur qui les porte.
func TestScoreCorpusPrefersTitle(t *testing.T) {
	_, _, melodies, err := ScoreCorpusSearcher{Source: sourcePDMX}.Search(search.Query{Text: "ave maria"})
	if err != nil || len(melodies) == 0 {
		t.Fatalf("ave maria : %v, %d", err, len(melodies))
	}
	if !strings.Contains(search.NormalizeKey(melodies[0].Title), "ave maria") {
		t.Errorf("premier résultat %q", melodies[0].Title)
	}
}
