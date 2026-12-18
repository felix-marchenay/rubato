package sources

import (
	"bytes"
	"compress/flate"
	_ "embed"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"strings"
	"sync"

	"rubato/search"
)

// Corpus de partitions **embarqué dans le binaire**, en ABC, construit par
// `scripts/build_score_corpus.py` à partir de deux fonds libres de droits :
//   - OpenScore Lieder (CC0) : ~1 500 lieder du XIXe siècle, voix + piano ;
//   - PDMX (CC BY 4.0) : les partitions marquées domaine public ou CC0 sur
//     musescore.com, mention à laquelle on fait confiance.
//
// Seul l'index est décodé. Les partitions restent dans le binaire, par blocs
// de ~64 Ko compressés (DEFLATE brut) : on ne décompresse que le bloc d'une
// partition renvoyée.

const (
	sourceOpenScore = "openscore"
	sourcePDMX      = "pdmx"
	scoreMaxResults = 8
)

//go:embed data/scores-index.json
var scoresIndexJSON []byte

//go:embed data/scores.bin
var scoresPacked []byte

// scoreEntry : une partition de l'index, sa place dans son bloc décompressé.
type scoreEntry struct {
	Title    string `json:"t"`
	Composer string `json:"c"`
	Source   string `json:"s"`
	Block    int    `json:"b"`
	Offset   int    `json:"o"`
	Length   int    `json:"n"`
}

type scoreCorpus struct {
	blocks     [][2]int // position et taille de chaque bloc dans scores.bin
	index      []scoreEntry
	normalized []string // titre + compositeur normalisés
	titles     []string
}

var (
	scoresOnce   sync.Once
	scoresLoaded *scoreCorpus
	scoresErr    error
)

// PreloadScoreCorpus décode l'index en arrière-plan.
func PreloadScoreCorpus() { go loadScoreCorpus() }

func loadScoreCorpus() (*scoreCorpus, error) {
	scoresOnce.Do(func() {
		var raw struct {
			Blocks [][2]int     `json:"blocks"`
			Scores []scoreEntry `json:"scores"`
		}
		if err := json.Unmarshal(scoresIndexJSON, &raw); err != nil {
			scoresErr = fmt.Errorf("partitions : index embarqué invalide : %w", err)
			return
		}
		c := &scoreCorpus{blocks: raw.Blocks, index: raw.Scores}
		for i, b := range c.blocks {
			if b[0] < 0 || b[0]+b[1] > len(scoresPacked) {
				scoresErr = fmt.Errorf("partitions : bloc %d hors du fichier", i)
				return
			}
		}
		c.normalized = make([]string, len(c.index))
		c.titles = make([]string, len(c.index))
		for i, e := range c.index {
			if e.Block < 0 || e.Block >= len(c.blocks) {
				scoresErr = fmt.Errorf("partitions : entrée %d dans un bloc inconnu", i)
				return
			}
			c.normalized[i] = search.NormalizeKey(e.Title + " " + e.Composer)
			c.titles[i] = search.NormalizeKey(e.Title)
		}
		log.Printf("partitions : corpus embarqué chargé (%d partitions)", len(c.index))
		scoresLoaded = c
	})
	return scoresLoaded, scoresErr
}

// ScoreCorpusSearcher cherche les partitions d'un des fonds du corpus
// (Source = "openscore" ou "pdmx") : une source par fonds, pour que l'appli
// affiche d'où vient chaque partition.
type ScoreCorpusSearcher struct{ Source string }

var _ search.Searcher = (*ScoreCorpusSearcher)(nil)

// Name identifie la source (logs, /health).
func (s ScoreCorpusSearcher) Name() string { return s.Source }

// Search renvoie les partitions dont titre + compositeur contiennent tous
// les mots de la requête ; celles dont le titre les porte tous d'abord
// (« ave maria » avant les œuvres d'un certain Maria), puis dans l'ordre du
// corpus (les plus appréciées sur MuseScore en tête).
func (s ScoreCorpusSearcher) Search(q search.Query) (grids []search.ChordGridResult, lyrics []search.LyricsResult, melodies []search.MelodyResult, err error) {
	corpus, err := loadScoreCorpus()
	if err != nil {
		return nil, nil, nil, err
	}
	words := strings.Fields(search.NormalizeKey(q.Text))
	if len(words) == 0 {
		return nil, nil, nil, nil
	}
	var byTitle, byComposer []int
	for i, e := range corpus.index {
		if e.Source != s.Source || !containsAll(corpus.normalized[i], words) {
			continue
		}
		if containsAll(corpus.titles[i], words) {
			byTitle = append(byTitle, i)
		} else {
			byComposer = append(byComposer, i)
		}
	}
	for _, i := range append(byTitle, byComposer...) {
		if len(melodies) == scoreMaxResults {
			break
		}
		e := corpus.index[i]
		abc, err := corpus.abc(e)
		if err != nil {
			return nil, nil, melodies, err
		}
		melodies = append(melodies, search.MelodyResult{
			Title:   e.Title,
			Artist:  e.Composer,
			Source:  s.Source,
			Content: abc,
		})
	}
	return nil, nil, melodies, nil
}

// abc décompresse le bloc de la partition et l'en extrait.
func (c *scoreCorpus) abc(e scoreEntry) (string, error) {
	b := c.blocks[e.Block]
	data, err := io.ReadAll(flate.NewReader(bytes.NewReader(scoresPacked[b[0] : b[0]+b[1]])))
	if err != nil {
		return "", fmt.Errorf("partitions : bloc %d illisible : %w", e.Block, err)
	}
	if e.Offset < 0 || e.Offset+e.Length > len(data) {
		return "", fmt.Errorf("partitions : %q hors de son bloc", e.Title)
	}
	return string(data[e.Offset : e.Offset+e.Length]), nil
}
