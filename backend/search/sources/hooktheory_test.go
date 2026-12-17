package sources

import "testing"

func TestParseHooktheoryKey(t *testing.T) {
	page := `<p class="sr-only">Intro chords, key of Bb major, 4/4: I</p>
<p class="sr-only">Verse chords, key of Eb major, 4/4: I</p>
<p class="sr-only">Chorus chords, key of Eb major, 4/4: I</p>`
	if key, mode := parseHooktheoryKey([]byte(page)); key != "Eb" || mode != "major" {
		t.Errorf("= %q, %q ; want Eb, major", key, mode)
	}
	if key, _ := parseHooktheoryKey([]byte(`Verse chords, key of B Dorian, 4/4`)); key != "Bm" {
		t.Errorf("dorien = %q, want Bm", key)
	}
	if key, _ := parseHooktheoryKey([]byte(`rien`)); key != "" {
		t.Errorf("page sans tonalité = %q", key)
	}
}

func TestHooktheorySlug(t *testing.T) {
	cases := map[string]string{
		"Don't Stop Me Now": "dont-stop-me-now",
		"Simon & Garfunkel": "simon-and-garfunkel",
		"Édith Piaf":        "edith-piaf",
	}
	for in, want := range cases {
		if got := hooktheorySlug(in); got != want {
			t.Errorf("hooktheorySlug(%q) = %q, want %q", in, got, want)
		}
	}
}
