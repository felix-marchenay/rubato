package search

import (
	"strings"
	"sync/atomic"
	"testing"
)

type stubFinder struct{ calls atomic.Int32 }

func (*stubFinder) Name() string { return "stub" }
func (f *stubFinder) OriginalKey(title, artist string) (string, string, string, error) {
	f.calls.Add(1)
	if title == "Creep" && artist == "Radiohead" {
		return "G", "major", "u", nil
	}
	return "", "", "", nil
}

// Une recherche par morceau (variantes d'artiste comprises), et la tonalité
// renvoyée pour chaque (titre, artiste) tel que reçu.
func TestSearchStreamFindsOriginalKeys(t *testing.T) {
	f := &stubFinder{}
	e := NewEngine(
		stub{name: "a", grids: []ChordGridResult{grid("Creep", "Radiohead", "a")}},
		stub{name: "b", grids: []ChordGridResult{
			grid("Creep (Acoustic)", "Radiohead (Yorke, Greenwood)", "b"),
			grid("Inconnu", "Personne", "b"),
		}},
	).WithKeyFinder(f)

	res, err := e.Search(Query{Text: "creep"})
	if err != nil {
		t.Fatal(err)
	}
	if n := f.calls.Load(); n != 2 {
		t.Errorf("recherches = %d, want 2 (Creep, Inconnu)", n)
	}
	if len(res.OriginalKeys) != 2 {
		t.Fatalf("tonalités = %+v, want 2 (une par variante de Creep)", res.OriginalKeys)
	}
	for _, k := range res.OriginalKeys {
		if k.Key != "G" || !strings.HasPrefix(k.Title, "Creep") {
			t.Errorf("tonalité = %+v", k)
		}
	}
}

func TestAnnotateKeys(t *testing.T) {
	grids := []ChordGridResult{
		{Content: `{"key":"E-","sections":[{"bars":[{"chords":["E-"]}]}]}`},
		{Content: `{"sections":[{"bars":[{"chords":["G"]},{"chords":["C"]},{"chords":["D7"]},{"chords":["G"]}]}],"extra":1}`},
	}
	annotateKeys(grids)
	if grids[0].Key != "Em" || grids[0].KeyEstimated {
		t.Errorf("déclarée : %+v", grids[0])
	}
	g := grids[1]
	if g.Key != "G" || !g.KeyEstimated || !strings.Contains(g.Content, `"key":"G"`) ||
		!strings.Contains(g.Content, `"extra":1`) {
		t.Errorf("estimée : %+v", g)
	}
}

func TestSongIdentity(t *testing.T) {
	cases := [][4]string{
		{"Creep (Acoustic)", "Radiohead (Radiohead, Hammond)", "Creep", "Radiohead"},
		{"Get Lucky - Radio Edit", "Daft Punk feat. Pharrell Williams", "Get Lucky", "Daft Punk"},
		{"Imagine", "Lennon John, Ono Yoko", "Imagine", "Lennon John"},
		{"Wonderwall Acoustic", "Oasis", "Wonderwall", "Oasis"},
	}
	for _, c := range cases {
		if title, artist := songIdentity(c[0], c[1]); title != c[2] || artist != c[3] {
			t.Errorf("songIdentity(%q, %q) = %q, %q", c[0], c[1], title, artist)
		}
	}
}
