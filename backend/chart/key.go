package chart

import (
	"math"
	"regexp"
	"strings"
)

// Tonalités : lecture d'une tonalité notée (« F#m », « Bb », « E- »), et
// estimation à partir des accords quand la source n'en donne pas.

var noteNames = map[byte]int{'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}

// Graphie des tonalités : bémols sauf F# (et C#m, F#m, G#m en mineur).
var (
	majorNames = [12]string{"C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"}
	minorNames = [12]string{"Cm", "C#m", "Dm", "Ebm", "Em", "Fm", "F#m", "Gm", "G#m", "Am", "Bbm", "Bm"}
)

// KeyName : tonique (0 = Do) + mode → « F#m ».
func KeyName(tonic int, minor bool) string {
	tonic = ((tonic % 12) + 12) % 12
	if minor {
		return minorNames[tonic]
	}
	return majorNames[tonic]
}

var keyRe = regexp.MustCompile(`^([A-G])([#b♯♭]?)\s*(?:(m|min|minor|-)|maj|major)?$`)

// ParseKey lit une tonalité notée (« F#m », « Bb », « E- », « G minor »).
func ParseKey(s string) (tonic int, minor bool, ok bool) {
	m := keyRe.FindStringSubmatch(strings.TrimSpace(s))
	if m == nil {
		return 0, false, false
	}
	tonic = noteNames[m[1][0]]
	switch m[2] {
	case "#", "♯":
		tonic++
	case "b", "♭":
		tonic--
	}
	return (tonic + 12) % 12, m[3] != "", true
}

// NormalizeKey réécrit une tonalité notée sous la graphie commune, ou "".
func NormalizeKey(s string) string {
	t, minor, ok := ParseKey(s)
	if !ok {
		return ""
	}
	return KeyName(t, minor)
}

var (
	chordRootRe = regexp.MustCompile(`^([A-G])([#b]?)(.*)$`)
	majorQualRe = regexp.MustCompile(`^(maj|\^|M|Δ)`)
	halfDimRe   = regexp.MustCompile(`^(m7b5|h|ø|-7b5|min7b5)`)
	dimRe       = regexp.MustCompile(`^(dim|o|°)`)
	minorQualRe = regexp.MustCompile(`^(m|-|min)`)
	augRe       = regexp.MustCompile(`^(aug|\+)`)
	dominantRe  = regexp.MustCompile(`^(7|9|11|13)`)
)

// chordTones : fondamentale et intervalles d'un accord, ok=false si illisible.
func chordTones(symbol string) (root int, tones []int, dominant, minor bool, ok bool) {
	m := chordRootRe.FindStringSubmatch(symbol)
	if m == nil {
		return 0, nil, false, false, false
	}
	root = noteNames[m[1][0]]
	switch m[2] {
	case "#":
		root++
	case "b":
		root--
	}
	root = (root + 12) % 12
	q, _, _ := strings.Cut(m[3], "/")
	switch {
	case majorQualRe.MatchString(q):
		tones = []int{0, 4, 7}
		if strings.ContainsAny(q, "79^Δ") {
			tones = append(tones, 11)
		}
	case halfDimRe.MatchString(q):
		tones, minor = []int{0, 3, 6, 10}, true
	case dimRe.MatchString(q):
		tones = []int{0, 3, 6}
	case minorQualRe.MatchString(q):
		tones, minor = []int{0, 3, 7}, true
		if strings.ContainsAny(q, "79") {
			tones = append(tones, 10)
		}
	case augRe.MatchString(q):
		tones = []int{0, 4, 8}
	case strings.HasPrefix(q, "sus2"):
		tones = []int{0, 2, 7}
	case strings.HasPrefix(q, "sus"), strings.HasPrefix(q, "7sus"):
		tones = []int{0, 5, 7}
	case strings.HasPrefix(q, "5"):
		tones = []int{0, 7}
	default:
		tones = []int{0, 4, 7}
		if dominantRe.MatchString(q) {
			tones, dominant = append(tones, 10), true
		}
	}
	return root, tones, dominant, minor, true
}

// Profils de Krumhansl-Kessler (poids de chaque degré dans une tonalité).
var (
	kkMajor = [12]float64{6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88}
	kkMinor = [12]float64{6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17}
)

// Bonus réglés sur le corpus iReal (tonalités connues) : ~77 % de tonalités
// exactes en jazz, ~93 % en country ; les erreurs restantes sont surtout des
// confusions entre relatifs (Do / La m).
const (
	firstChordBonus = 0.05
	lastChordBonus  = 0.1
	cadenceBonus    = 0.2
)

// EstimateKey devine la tonalité d'une grille : profil des notes des accords
// (pondérées par leur part de mesure) corrélé aux profils de Krumhansl, plus
// des bonus pour le premier et le dernier accord et pour les cadences V7 → I.
// "" si aucun accord lisible.
func EstimateKey(c Chart) string {
	type chord struct {
		root     int
		minor    bool
		dominant bool
		weight   float64
	}
	var chords []chord
	var profile [12]float64
	for _, s := range c.Sections {
		for _, b := range s.Bars {
			var bar []chord
			for _, sym := range b.Chords {
				if r, tones, dom, minor, ok := chordTones(sym); ok {
					bar = append(bar, chord{r, minor, dom, 0})
					for _, t := range tones {
						profile[(r+t)%12] += 1 / float64(len(b.Chords))
					}
				}
			}
			chords = append(chords, bar...)
		}
	}
	if len(chords) == 0 {
		return ""
	}

	var cadences [12]float64
	total := 0.0
	for i := 0; i+1 < len(chords); i++ {
		if chords[i].dominant && (chords[i].root-chords[i+1].root+12)%12 == 7 {
			cadences[chords[i+1].root]++
			total++
		}
	}
	if total == 0 {
		total = 1
	}

	first, last := chords[0], chords[len(chords)-1]
	bonus := func(c chord, k int, minor bool, w float64) float64 {
		if c.root != k {
			return 0
		}
		if c.minor == minor {
			return w
		}
		return w / 2
	}
	best, bestKey, bestMinor := math.Inf(-1), 0, false
	for k := 0; k < 12; k++ {
		for _, minor := range []bool{false, true} {
			p := kkMajor
			if minor {
				p = kkMinor
			}
			var rotated [12]float64
			for i := range rotated {
				rotated[i] = p[(i-k+12)%12]
			}
			score := correlation(profile, rotated) +
				bonus(first, k, minor, firstChordBonus) +
				bonus(last, k, minor, lastChordBonus) +
				cadenceBonus*cadences[k]/total
			if score > best {
				best, bestKey, bestMinor = score, k, minor
			}
		}
	}
	return KeyName(bestKey, bestMinor)
}

func correlation(a, b [12]float64) float64 {
	var ma, mb float64
	for i := range a {
		ma += a[i] / 12
		mb += b[i] / 12
	}
	var num, da, db float64
	for i := range a {
		num += (a[i] - ma) * (b[i] - mb)
		da += (a[i] - ma) * (a[i] - ma)
		db += (b[i] - mb) * (b[i] - mb)
	}
	if da == 0 || db == 0 {
		return 0
	}
	return num / math.Sqrt(da*db)
}
