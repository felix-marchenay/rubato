#!/usr/bin/env python3
"""Construit le corpus iReal Pro servi par le backend (recherche de grilles).

Deux origines, toutes publiques :
  1. la page officielle des « main playlists » d'iReal Pro, qui embarque
     directement les liens `irealb://` (Jazz 1460, Brazilian 220, Latin 50,
     Blues 50, Pop 400, Country 50) ;
  2. des threads « playlist » du forum (manouche, dixieland, chanson
     française, bluegrass, choro, comédies musicales…), **toutes pages
     comprises** et **tous les liens** de chaque page ;
  3. **tout le forum** : chaque thread de chaque section de partage (environ
     10 000, un morceau ou une playlist chacun).

Les pages du forum sont mises en cache dans ~/.cache/rubato/ireal-forum
(listes de threads : 1 jour, threads : sans limite) : une relance ne
télécharge que les nouveautés. `--no-forum` saute l'étape 3.

Parse via `import_irealpro.parse_playlist`, dédoublonne par titre + auteur
(la première occurrence gagne : les playlists officielles, relues, passent
avant le forum) et écrit :

  backend/search/sources/data/ireal-index.json    [{id,title,artist,tags}]
  backend/search/sources/data/ireal-charts.json   {id: {key,time,sections}}

Ces fichiers sont **embarqués dans le binaire Go** (go:embed) par
`backend/search/sources/irealcorpus.go`.
Usage : python3 scripts/build_ireal_corpus.py
"""
import hashlib
import html
import json
import os
import re
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from import_irealpro import parse_playlist, slugify  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, "backend", "search", "sources", "data")
UA = ("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/125.0 Safari/537.36")
FORUM = "https://forums.irealpro.com/threads/"
SECTIONS_URL = "https://forums.irealpro.com/forums/"
DELAY = 0.7  # politesse entre deux pages du forum
WORKERS = 4
CACHE = os.path.expanduser("~/.cache/rubato/ireal-forum")
LIST_TTL = 86400

MAIN_PLAYLISTS = "https://www.irealpro.com/main-playlists"
MAIN_TAGS = {
    "jazz": ["jazz", "standard"],
    "brazilian": ["bresil"],
    "latin": ["latin"],
    "blues": ["blues"],
    "pop": ["pop"],
    "country": ["country"],
}

# Threads du forum : (slug.id, tags).
THREADS = [
    ("parking-lot-pickers-songbook-216-songs.12514", ["folk", "country"]),
    ("bluegrass-300.2486", ["bluegrass", "country"]),
    ("bob-dylan-songs.24482", ["folk"]),
    ("gypsy-jazz.215", ["jazz", "manouche"]),
    ("dixieland-trad-playlists.10591", ["jazz", "dixieland"]),
    ("contemporary-jazz.204", ["jazz"]),
    ("fusion-and-smooth-jazz.210", ["jazz", "fusion"]),
    ("choro-brasil.919", ["bresil", "choro"]),
    ("chansons-francaises-french-songs.13679", ["chanson"]),
    ("musical.9482", ["comedie-musicale"]),
    ("film-music.8481", ["film"]),
    ("christmas-music.8555", ["noel"]),
]


# Sections de partage du forum : (slug.id, tags).
SECTIONS = [
    ("jazz.6", ["jazz"]),
    ("pop-rock-blues-indie.7", ["pop"]),
    ("brazilian-latin.17", ["bresil", "latin"]),
    ("country-folk-bluegrass.12", ["country", "folk"]),
    ("holiday-film-worship-classical-world-other.13", []),
    ("legacy-archives.30", []),
]


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=90) as r:
        return r.read().decode("utf-8", "replace")


def cached_fetch(url, ttl=None):
    """fetch avec cache disque ; ttl en secondes (None : pour toujours)."""
    path = os.path.join(CACHE, hashlib.sha1(url.encode()).hexdigest() + ".html")
    if os.path.exists(path) and (
            ttl is None or time.time() - os.path.getmtime(path) < ttl):
        with open(path, encoding="utf-8") as f:
            return f.read()
    for attempt in range(3):
        time.sleep(DELAY * (1 + 5 * attempt))
        try:
            page = fetch(url)
            break
        except Exception:  # noqa: BLE001
            if attempt == 2:
                raise
    os.makedirs(CACHE, exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(page)
    return page


def irealb_links(page):
    return [html.unescape(m)
            for m in re.findall(r'href="(irealb(?:ook)?://[^"]+)"', page)]


def playlist_name(link):
    """Nom de playlist = dernier segment d'un lien à plusieurs morceaux."""
    last = urllib.parse.unquote(link).rsplit("===", 1)
    return last[1].strip() if len(last) == 2 else ""


def nice_title(title):
    """« Girl From Ipanema, The » → « The Girl From Ipanema » ; retire la
    signature « dfb » de certains contributeurs du forum."""
    title = " ".join(re.sub(r"\s+dfb\b", "", title).split())
    m = re.match(r"^(.*?),\s*(The|A|An)$", title, re.IGNORECASE)
    return f"{m.group(2)} {m.group(1)}" if m else title


def key_of(title, artist):
    s = unicodedata.normalize("NFKD", f"{title}|{artist or ''}".lower())
    return re.sub(r"[^a-z0-9|]+", "", s.encode("ascii", "ignore").decode())


class Corpus:
    def __init__(self):
        self.taken, self.seen = set(), set()
        self.index, self.charts = [], {}

    def add_links(self, links, tags):
        added = 0
        for link in links:
            try:
                songs, _ = parse_playlist(link)
            except SystemExit:
                continue
            for s in songs:
                title = nice_title(s["title"])
                k = key_of(title, s.get("artist"))
                if not title or k in self.seen:
                    continue
                self.seen.add(k)
                sid = slugify(title, self.taken)
                self.index.append({"id": sid, "title": title,
                                   "artist": s.get("artist"), "tags": tags})
                self.charts[sid] = {"key": s.get("key"), "time": s.get("time"),
                                    "sections": s["sections"]}
                added += 1
        return added


def thread_pages(slug):
    """Toutes les pages d'un thread (la 1re donne le nombre de pages)."""
    first = cached_fetch(f"{FORUM}{slug}/")
    yield first
    for n in range(2, max_page(first, f"/threads/{slug}/") + 1):
        try:
            yield cached_fetch(f"{FORUM}{slug}/page-{n}")
        except Exception as e:  # noqa: BLE001
            print(f"    ⚠️  page {n} : {e}")


def max_page(page, prefix):
    pages = re.findall(rf"{re.escape(prefix)}page-(\d+)", page)
    return max(map(int, pages), default=1)


def section_threads(section):
    """Slugs des threads d'une section, dans l'ordre du forum."""
    base = f"/forums/{section}/"
    first = cached_fetch(SECTIONS_URL + section + "/", LIST_TTL)
    urls = [SECTIONS_URL + f"{section}/page-{n}"
            for n in range(2, max_page(first, base) + 1)]
    with ThreadPoolExecutor(WORKERS) as pool:
        pages = [first, *pool.map(lambda u: cached_fetch(u, LIST_TTL), urls)]
    slugs = []
    for page in pages:
        for slug in re.findall(r'href="/threads/([^"/]+\.\d+)/"', page):
            if slug not in slugs:
                slugs.append(slug)
    return slugs


def thread_links(slug):
    """Tous les liens irealb:// d'un thread, toutes pages comprises."""
    try:
        first = cached_fetch(f"{FORUM}{slug}/")
        links = irealb_links(first)
        for n in range(2, max_page(first, f"/threads/{slug}/") + 1):
            links += irealb_links(cached_fetch(f"{FORUM}{slug}/page-{n}"))
        return links
    except Exception as e:  # noqa: BLE001
        print(f"    ⚠️  {slug} : {e}")
        return []


def crawl_forum(corpus):
    for section, tags in SECTIONS:
        slugs = section_threads(section)
        with ThreadPoolExecutor(WORKERS) as pool:
            all_links = list(pool.map(thread_links, slugs))
        added = sum(corpus.add_links(links, tags) for links in all_links)
        print(f"✓ forum {section} ({len(slugs)} threads) → +{added}")


def main():
    corpus = Corpus()

    try:
        links = irealb_links(fetch(MAIN_PLAYLISTS))
    except Exception as e:  # noqa: BLE001
        sys.exit(f"⚠️  {MAIN_PLAYLISTS} : {e}")
    for link in links:
        name = playlist_name(link)
        tags = next((t for k, t in MAIN_TAGS.items() if k in name.lower()), [])
        print(f"✓ {name or '?'} → +{corpus.add_links([link], tags)}")

    for slug, tags in THREADS:
        links = []
        try:
            for page in thread_pages(slug):
                links += irealb_links(page)
        except Exception as e:  # noqa: BLE001
            print(f"⚠️  {slug} : {e}")
        print(f"✓ {slug} ({len(links)} liens) → +{corpus.add_links(links, tags)}")

    if "--no-forum" not in sys.argv:
        crawl_forum(corpus)

    os.makedirs(OUT_DIR, exist_ok=True)
    idx_path = os.path.join(OUT_DIR, "ireal-index.json")
    charts_path = os.path.join(OUT_DIR, "ireal-charts.json")
    with open(idx_path, "w", encoding="utf-8") as f:
        json.dump(corpus.index, f, ensure_ascii=False, separators=(",", ":"))
    with open(charts_path, "w", encoding="utf-8") as f:
        json.dump(corpus.charts, f, ensure_ascii=False, separators=(",", ":"))

    print(f"\n{len(corpus.index)} morceaux au total.")
    print(f"  {idx_path}  ({os.path.getsize(idx_path)//1024} Ko)")
    print(f"  {charts_path}  ({os.path.getsize(charts_path)//1024} Ko)")


if __name__ == "__main__":
    main()
