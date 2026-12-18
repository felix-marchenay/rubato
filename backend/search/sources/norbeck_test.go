package sources

import "testing"

func TestParseNorbeckSearch(t *testing.T) {
	body := `<a href="display.asp?rhythm=reel&amp;ref=464">Drowsy Maggie</a>
	<a href="display.asp?rhythm=reel&ref=18">Drowsy Maggie</a>
	<a href="display.asp?rhythm=reel&ref=18">Drowsy Maggie</a>
	<a href="display.asp?rhythm=slip+jig&ref=7">Maggie&#39;s Slip</a>
	<a href="display.asp?rhythm=jig&ref=9">Silver Spear</a>`

	got := parseNorbeckSearch(body, "drowsy maggie")
	if len(got) != 2 || got[0].ref != "464" || got[1].ref != "18" || got[0].rhythm != "reel" {
		t.Errorf("drowsy maggie = %+v, want 464 et 18 sans doublon", got)
	}
	got = parseNorbeckSearch(body, "maggie slip jig")
	if len(got) != 1 || got[0].rhythm != "slip jig" || got[0].title != "Maggie's Slip" {
		t.Errorf("maggie slip jig = %+v (le rythme compte comme un mot)", got)
	}
	if got := parseNorbeckSearch(body, "the silver spear"); len(got) != 1 {
		t.Errorf("the silver spear = %+v, want Silver Spear", got)
	}
}
