#!/usr/bin/env python3
"""Construit le corpus de partitions servi par le backend (recherche de partitions).

Deux origines, toutes deux libres de droits :
  1. **OpenScore Lieder** (github.com/OpenScore/Lieder, CC0) : ~1 300 lieder
     du XIXe siècle (Schubert, Schumann, Brahms, Mendelssohn, Fanny Hensel…),
     voix + piano, saisis par des bénévoles.
  2. **PDMX** (zenodo.org/records/15571083, Long et al., ICASSP 2025,
     CC BY 4.0) : 250 000 partitions MuseScore marquées domaine public ou
     CC0 sur musescore.com. On fait confiance à cette mention ; on écarte
     seulement les fichiers dont la licence interne la contredit
     (`license_conflict`, comme le recommandent les auteurs de PDMX), les
     doublons, et les pièces trop grosses pour un téléphone (> MAX_NOTES
     notes, > MAX_TRACKS instruments).

Les MusicXML sont convertis en ABC par le convertisseur de l'appli
(`lib/src/codec/musicxml_codec.dart`, via `tool/musicxml_batch.dart` dans le
conteneur Flutter), puis **rendus par abcjs** dans un Chromium headless
(image Docker CHROMIUM_IMAGE, piloté en WebDriver) : une partition qui lui
arrache le moindre avertissement est écartée. Résultat écrit dans :

  backend/search/sources/data/scores-index.json  {blocks: [[o, n]…],
      scores: [{t, c, s, b, o, n}…]} : titre, compositeur, source, bloc,
      position et longueur dans le bloc décompressé
  backend/search/sources/data/scores.bin          les partitions bout à bout,
      par blocs d'environ BLOCK octets compressés en DEFLATE brut

embarqués dans le binaire Go par `backend/search/sources/scorecorpus.go`.
Téléchargements en cache dans ~/.cache/rubato (PDMX : 2,1 Go une fois).
Usage : python3 scripts/build_score_corpus.py
"""
import csv
import json
import time
import os
import re
import shutil
import subprocess
import sys
import tarfile
import unicodedata
import zlib
import urllib.request
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, "backend", "search", "sources", "data")
WORK = os.path.join(ROOT, "build", "score-corpus")  # vu du conteneur : /app/build/…
CACHE = os.path.expanduser("~/.cache/rubato")

PDMX = "https://zenodo.org/api/records/15571083/files/{}/content"
LIEDER_TREE = "https://api.github.com/repos/OpenScore/Lieder/git/trees/main?recursive=1"
LIEDER_RAW = "https://raw.githubusercontent.com/OpenScore/Lieder/main/"

CHROMIUM_IMAGE = "selenium/node-chromium:4.51.0-20261010"
WEBDRIVER = "http://127.0.0.1:9516"
MAX_NOTES = 2500
MAX_TRACKS = 3
MAX_ABC = 60_000  # octets : au-delà, illisible sur téléphone
BLOCK = 64_000  # octets d'ABC par bloc compressé
PER_WORK = 2  # versions gardées d'un même titre + compositeur

csv.field_size_limit(1 << 24)

def fetch(url, dest):
    if os.path.exists(dest):
        return dest
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    print(f"  téléchargement {url}", flush=True)
    tmp = dest + ".part"
    subprocess.run(["curl", "-sSfL", "--retry", "3", "-C", "-", "-o", tmp, url],
                   check=True)
    os.replace(tmp, dest)
    return dest


def norm(s):
    s = unicodedata.normalize("NFKD", s.lower())
    s = "".join(c for c in s if not unicodedata.combining(c))
    return " ".join(re.sub(r"[^\w]+", " ", s).split())


def clean(s):
    return "" if s in ("NA", None) else " ".join(s.split())


# --- PDMX ------------------------------------------------------------------

def pdmx_selection():
    rows = csv.DictReader(open(fetch(PDMX.format("PDMX.csv"),
                                     os.path.join(CACHE, "pdmx", "PDMX.csv")),
                               newline="", encoding="utf-8"))
    picked = {}
    for r in rows:
        if not (r["subset:no_license_conflict"] == "True"
                and r["subset:deduplicated"] == "True"
                and r["subset:all_valid"] == "True"
                and r["license"] in ("publicdomain", "cc-zero")):
            continue
        composer = clean(r["composer_name"]) or clean(r["artist_name"])
        title = clean(r["song_name"]) or clean(r["title"])
        try:
            if float(r["n_notes"]) > MAX_NOTES or int(r["n_tracks"]) > MAX_TRACKS:
                continue
        except ValueError:
            continue
        if not title or not r["mxl"].endswith(".mxl"):
            continue
        score = (int(r["n_favorites"] or 0), float(r["rating"] or 0), int(r["n_views"] or 0))
        picked.setdefault((norm(title), norm(composer)), []).append(
            (score, title, composer, r["mxl"].lstrip("./")))
    out = []
    for versions in picked.values():
        versions.sort(reverse=True)
        out.extend(versions[:PER_WORK])
    out.sort(reverse=True)  # les plus appréciées d'abord : ordre des résultats
    return [(t, c, path) for _, t, c, path in out]


def pdmx_extract(selection):
    """Extrait de l'archive (1,9 Go) les seuls fichiers retenus."""
    want = {path: i for i, (_, _, path) in enumerate(selection)}
    dest = os.path.join(WORK, "pdmx")
    os.makedirs(dest, exist_ok=True)
    archive = fetch(PDMX.format("mxl.tar.gz"), os.path.join(CACHE, "pdmx", "mxl.tar.gz"))
    found = {}
    with tarfile.open(archive, "r|gz") as tar:
        for m in tar:
            name = m.name.lstrip("./")
            if name in want and m.isfile():
                f = os.path.join(dest, f"{want[name]}.mxl")
                with tar.extractfile(m) as src, open(f, "wb") as dst:
                    shutil.copyfileobj(src, dst)
                found[want[name]] = f
    print(f"  PDMX : {len(found)}/{len(selection)} fichiers extraits")
    return [(t, c, "pdmx", found[i]) for i, (t, c, _) in enumerate(selection) if i in found]


# --- OpenScore Lieder ------------------------------------------------------

def lieder():
    cache = os.path.join(CACHE, "openscore-lieder")
    os.makedirs(cache, exist_ok=True)
    tree = json.load(urllib.request.urlopen(LIEDER_TREE, timeout=60))["tree"]
    paths = [e["path"] for e in tree if e["path"].endswith(".mxl")]

    def get(path):
        dest = os.path.join(cache, path.replace("/", "__"))
        if not os.path.exists(dest):
            url = LIEDER_RAW + urllib.request.quote(path)
            with urllib.request.urlopen(url, timeout=60) as r, open(dest + ".part", "wb") as f:
                f.write(r.read())
            os.replace(dest + ".part", dest)
        # scores/<Nom,_Prénom>/<Recueil>/<n_Titre>/lcXXXX.mxl
        parts = path.split("/")
        last, _, first = parts[1].replace("_", " ").partition(",")
        title = re.sub(r"^\d+[a-z]?_", "", parts[3]).replace("_", " ")
        return title.strip(), f"{first.strip()} {last.strip()}".strip(), "openscore", dest

    with ThreadPoolExecutor(8) as ex:
        out = list(ex.map(get, paths))
    print(f"  OpenScore Lieder : {len(out)} fichiers")
    return out


# --- Conversion ------------------------------------------------------------

def convert(items):
    staged = os.path.join(WORK, "in")
    shutil.rmtree(staged, ignore_errors=True)
    os.makedirs(staged)
    paths = []
    for i, (_, _, _, src) in enumerate(items):
        dst = os.path.join(staged, f"{i}.mxl")
        shutil.copyfile(src, dst)
        paths.append(f"/app/build/score-corpus/in/{i}.mxl")
    proc = subprocess.run(
        ["docker", "compose", "run", "--rm", "-T", "flutter",
         "dart", "run", "tool/musicxml_batch.dart"],
        cwd=ROOT, input="\n".join(paths) + "\n", capture_output=True, text=True, check=True)
    results = {}
    for line in proc.stdout.splitlines():
        if line.startswith("{"):
            d = json.loads(line)
            results[int(os.path.basename(d["path"]).split(".")[0])] = d
    return results


def webdriver(method, path, body=None):
    req = urllib.request.Request(
        WEBDRIVER + path, method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={"Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(req, timeout=300))["value"]


def abcjs_rejects(abcs):
    """Indices des partitions qu'abcjs rend avec avertissement ou erreur."""
    page = os.path.join(WORK, "abcjs")
    os.makedirs(page, exist_ok=True)
    shutil.copy(os.path.join(ROOT, "assets", "abcjs", "abcjs-basic-min.js"), page)
    with open(os.path.join(page, "page.html"), "w") as f:
        f.write('<html><body><div id="p"></div><script src="abcjs-basic-min.js"></script></body></html>')
    name = "rubato-abcjs-check"
    subprocess.run(["docker", "rm", "-f", name], capture_output=True)
    subprocess.run(["docker", "run", "-d", "--rm", "--name", name,
                    "-p", "127.0.0.1:9516:9516", "-v", f"{page}:/w:ro",
                    "--entrypoint", "chromedriver", CHROMIUM_IMAGE,
                    "--port=9516", "--allowed-ips=", "--allowed-origins=*"],
                   check=True, capture_output=True)
    try:
        for _ in range(30):
            try:
                webdriver("GET", "/status")
                break
            except OSError:
                time.sleep(1)
        sid = webdriver("POST", "/session", {"capabilities": {"alwaysMatch": {
            "browserName": "chrome", "goog:chromeOptions": {
                "binary": "/usr/bin/chromium",
                "args": ["--headless=new", "--no-sandbox", "--disable-gpu"]}}}})["sessionId"]
        webdriver("POST", f"/session/{sid}/url", {"url": "file:///w/page.html"})
        rejected = set()
        keys = list(abcs)
        for start in range(0, len(keys), 100):
            chunk = keys[start:start + 100]
            verdicts = webdriver("POST", f"/session/{sid}/execute/sync", {
                "script": """return arguments[0].map(function (a) {
                    try { var t = ABCJS.renderAbc('p', a, {})[0];
                          return !t || (t.warnings || []).length > 0; }
                    catch (e) { return true; } });""",
                "args": [[abcs[k] for k in chunk]]})
            rejected.update(k for k, bad in zip(chunk, verdicts) if bad)
            print(f"  abcjs : {start + len(chunk)}/{len(keys)}", end="\r", flush=True)
        print()
        return rejected
    finally:
        subprocess.run(["docker", "rm", "-f", name], capture_output=True)


def set_field(abc, field, value):
    line = f"{field}:{value}"
    if re.search(rf"^{field}:", abc, re.M):
        return re.sub(rf"^{field}:.*$", lambda _: line, abc, count=1, flags=re.M)
    return abc.replace("\n", f"\n{line}\n", 1)


def main():
    print("PDMX…", flush=True)
    items = pdmx_extract(pdmx_selection())
    print("OpenScore Lieder…", flush=True)
    items = lieder() + items  # les lieder d'abord : saisie la plus soignée
    print(f"Conversion de {len(items)} partitions…", flush=True)
    results = convert(items)

    abcs = {}
    for i, (title, composer, _, _) in enumerate(items):
        d = results.get(i)
        if d and "abc" in d:
            abc = set_field(d["abc"], "T", title)
            abcs[i] = set_field(abc, "C", composer) if composer else abc
    errors = len(items) - len(abcs)
    print(f"Vérification par abcjs de {len(abcs)} partitions…", flush=True)
    rejected = abcjs_rejects(abcs)

    scores, blocks, seen = [], [], set()
    packed = open(os.path.join(OUT_DIR, "scores.bin"), "wb")
    block, size = bytearray(), 0

    def flush():
        nonlocal block, size
        if block:
            data = zlib.compress(bytes(block), 9, wbits=-15)
            blocks.append([size, len(data)])
            packed.write(data)
            size += len(data)
            block = bytearray()

    for i, (title, composer, source, _) in enumerate(items):
        if i not in abcs or i in rejected:
            continue
        data = abcs[i].strip().encode("utf-8") + b"\n"
        if len(data) > MAX_ABC or (title, composer, data) in seen:
            continue
        seen.add((title, composer, data))
        if len(block) + len(data) > BLOCK:
            flush()
        scores.append({"t": title, "c": composer, "s": source,
                       "b": len(blocks), "o": len(block), "n": len(data)})
        block += data
    flush()
    packed.close()
    old = os.path.join(OUT_DIR, "scores.abc")
    if os.path.exists(old):
        os.remove(old)
    with open(os.path.join(OUT_DIR, "scores-index.json"), "w", encoding="utf-8") as f:
        json.dump({"blocks": blocks, "scores": scores}, f, ensure_ascii=False,
                  separators=(",", ":"))
    index, offset = scores, size
    by_source = {}
    for e in index:
        by_source[e["s"]] = by_source.get(e["s"], 0) + 1
    print(f"✅ {len(index)} partitions {by_source}, {offset / 1e6:.1f} Mo compressés, "
          f"{errors} conversions en échec, {len(rejected)} écartées par abcjs")


if __name__ == "__main__":
    sys.exit(main())
