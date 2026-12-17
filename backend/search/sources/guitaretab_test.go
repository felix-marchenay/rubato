package sources

import (
	"strings"
	"testing"
)

// Structure réelle d'une page de recherche, contenus bidon.
const guitareTabSearchPage = `
<div class="gt-list__row">
  <div class="gt-list__cell gt-list__cell-subtitle">
    <a href="/u/untel/" class="gt-link gt-link--secondary" title="Untel">Untel</a>
  </div>
  <div class="gt-list__cell gt-list__cell-title">
    <a href="/u/untel/1.html" class="gt-link gt-link--primary" title="Demo tab">Demo tab</a>
  </div>
</div>
<div class="gt-list__row">
  <div class="gt-list__cell gt-list__cell-subtitle">
    <a href="/u/untel/" class="gt-link gt-link--secondary" title="Untel">Untel</a>
  </div>
  <div class="gt-list__cell gt-list__cell-title">
    <a href="/u/untel/2.html" class="gt-link gt-link--primary" title="Demo chords">Demo chords</a>
  </div>
</div>
<div class="gt-list__row">
  <div class="gt-list__cell gt-list__cell-subtitle">
    <a href="/u/untel/" class="gt-link gt-link--secondary" title="Untel">Untel</a>
  </div>
  <div class="gt-list__cell gt-list__cell-title">
    <a href="/u/untel/3.html" class="gt-link gt-link--primary" title="Demo chords (ver 2)">Demo chords (ver 2)</a>
  </div>
</div>
<div class="gt-list__row">
  <div class="gt-list__cell gt-list__cell-subtitle">
    <a href="/a/autre/" class="gt-link gt-link--secondary" title="Autre">Autre</a>
  </div>
  <div class="gt-list__cell gt-list__cell-title">
    <a href="/a/autre/4.html" class="gt-link gt-link--primary" title="Sans Rapport chords">Sans Rapport chords</a>
  </div>
</div>`

func TestParseGuitareTabSearch(t *testing.T) {
	hits := parseGuitareTabSearch([]byte(guitareTabSearchPage), queryWords("demo"))
	if len(hits) != 1 {
		t.Fatalf("hits = %+v, want une seule grille de Demo", hits)
	}
	if h := hits[0]; h.Title != "Demo" || h.Artist != "Untel" || h.Path != "/u/untel/2.html" {
		t.Errorf("hit = %+v", h)
	}
}

const guitareTabSongPage = `<pre class="js-tab-fit-to-screen">` +
	`<span class="js-tab-row" style="display: inline-block">Demo chords</span>` +
	`<span class="js-tab-row" style="display: inline-block">[Verse]</span>` +
	`<div class="js-text-tab"><span class="js-tab-row" style="display: block">   <span class="gt-chord js-tab-ch">G</span>     <span class="gt-chord js-tab-ch">B7</span></span>` +
	`<span class="js-tab-row" style="display: block">blabla bla blabla</span></div>` +
	`<div class="js-text-tab"><span class="js-tab-row" style="display: block"><span class="gt-chord js-tab-ch">C</span>   <span class="gt-chord js-tab-ch">Cm</span></span>` +
	`<span class="js-tab-row" style="display: block">blabla encore</span></div></pre>`

func TestGuitareTabChart(t *testing.T) {
	c, ok := guitareTabChart([]byte(guitareTabSongPage))
	if !ok {
		t.Fatal("guitareTabChart = ok false")
	}
	if c.Bars() != 4 {
		t.Errorf("mesures = %d, want 4 (%+v)", c.Bars(), c.Sections)
	}
	js, _ := c.JSON()
	if strings.Contains(js, "blabla") {
		t.Errorf("la grille contient des paroles : %s", js)
	}
}
