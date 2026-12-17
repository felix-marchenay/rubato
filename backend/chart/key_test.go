package chart

import (
	"encoding/json"
	"os"
	"slices"
	"testing"
)

func bars(chords ...string) []Bar {
	out := make([]Bar, len(chords))
	for i, c := range chords {
		out[i] = Bar{Chords: []string{c}}
	}
	return out
}

func TestEstimateKey(t *testing.T) {
	cases := []struct {
		name   string
		chords []string
		want   string
	}{
		{"I-vi-IV-V", []string{"G", "Em", "C", "D", "G"}, "G"},
		{"mineur", []string{"Am", "Dm", "E7", "Am"}, "Am"},
		{"ii-V-I jazz", []string{"D-7", "G7", "C^7", "A7", "D-7", "G7", "C^7"}, "C"},
		{"blues", []string{"F7", "Bb7", "F7", "F7", "Bb7", "Bb7", "F7", "D7", "G-7", "C7", "F7", "C7"}, "F"},
	}
	for _, c := range cases {
		got := EstimateKey(Chart{Sections: []Section{{Bars: bars(c.chords...)}}})
		if got != c.want {
			t.Errorf("%s : EstimateKey = %q, want %q", c.name, got, c.want)
		}
	}
	if got := EstimateKey(Chart{}); got != "" {
		t.Errorf("grille vide : %q, want \"\"", got)
	}
}

func TestParseAndNormalizeKey(t *testing.T) {
	cases := map[string]string{"F#m": "F#m", "Gb": "F#", "E-": "Em", "A#": "Bb", "G minor": "Gm", "Do": "", "": ""}
	for in, want := range cases {
		if got := NormalizeKey(in); got != want {
			t.Errorf("NormalizeKey(%q) = %q, want %q", in, got, want)
		}
	}
}

// Garde-fou de précision sur le Jazz 1460 officiel du corpus iReal (tag
// « standard ») : tonalités relues, contrairement à celles du forum.
func TestEstimateKeyOnIRealCorpus(t *testing.T) {
	raw, err := os.ReadFile("../search/sources/data/ireal-charts.json")
	rawIndex, ierr := os.ReadFile("../search/sources/data/ireal-index.json")
	if err != nil || ierr != nil {
		t.Skip("corpus absent")
	}
	var charts map[string]Chart
	var index []struct {
		ID   string   `json:"id"`
		Tags []string `json:"tags"`
	}
	if err := json.Unmarshal(raw, &charts); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(rawIndex, &index); err != nil {
		t.Fatal(err)
	}
	ok, total := 0, 0
	for _, e := range index {
		if !slices.Contains(e.Tags, "standard") {
			continue
		}
		c := charts[e.ID]
		want := NormalizeKey(c.Key)
		if want == "" {
			continue
		}
		total++
		if EstimateKey(c) == want {
			ok++
		}
	}
	if rate := float64(ok) / float64(total); rate < 0.72 {
		t.Errorf("précision = %.1f %% sur %d grilles, want ≥ 72 %%", rate*100, total)
	} else {
		t.Logf("précision = %.1f %% sur %d grilles", rate*100, total)
	}
}
