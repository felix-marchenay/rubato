import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../theme.dart';
import 'abc_surface.dart';

/// Partition ABC rendue par **abcjs** (embarqué, hors-ligne). La même page
/// sert partout : WebView sur Android, iframe sur le web ([AbcSurface]).
///
/// En mode [editable], toucher un élément le signale par [onSelect] (offset
/// de début dans le texte, comme `AbcScore.tokenAt`), et glisser une note
/// verticalement donne en plus le nombre de degrés (`step`, positif vers le
/// haut). [selection] est surligné en laiton.
class AbcView extends StatefulWidget {
  final String abc;
  final int? selection;
  final bool editable;
  final void Function(int start, int step)? onSelect;

  const AbcView({
    super.key,
    required this.abc,
    this.selection,
    this.editable = false,
    this.onSelect,
  });

  @override
  State<AbcView> createState() => _AbcViewState();
}

class _AbcViewState extends State<AbcView> {
  static final Future<String> _abcjs =
      rootBundle.loadString('assets/abcjs/abcjs-basic-min.js');

  AbcSurface? _surface;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _abcjs.then((js) {
      if (!mounted) return;
      setState(() {
        _surface = AbcSurface(
          page: abcPage(js, context.palette),
          background: context.palette.paper,
          onMessage: _onMessage,
        );
      });
      _render();
    }, onError: (Object e) {
      if (mounted) setState(() => _error = e);
    });
  }

  void _onMessage(Map<String, dynamic> msg) {
    if (msg['type'] == 'select') {
      final start = (msg['start'] as num?)?.toInt();
      if (start != null) {
        widget.onSelect?.call(start, -((msg['step'] as num?)?.toInt() ?? 0));
      }
    }
  }

  void _render() => _surface?.send({
        'type': 'render',
        'abc': widget.abc,
        'sel': widget.selection,
        'editable': widget.editable,
      });

  @override
  void didUpdateWidget(AbcView old) {
    super.didUpdateWidget(old);
    if (old.abc != widget.abc ||
        old.selection != widget.selection ||
        old.editable != widget.editable) {
      _render();
    }
  }

  @override
  void dispose() {
    _surface?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(child: Text('Moteur de partition indisponible : $_error'));
    }
    final surface = _surface;
    if (surface == null) return const Center(child: CircularProgressIndicator());
    return surface.build(context);
  }
}

String _hex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// Page HTML autonome : abcjs + un petit protocole JSON. L'app envoie
/// `{type:'render', abc, sel, editable}` ; la page répond `ready`, puis
/// `select` au toucher. Le canal est `window.Rubato` (WebView) ou
/// `postMessage` vers le parent (iframe).
///
/// La lecture audio (synthé abcjs, sons d'instruments téléchargés à la
/// demande depuis [soundFontUrl]) est pilotée par une barre **dans la page** :
/// un navigateur n'ouvre le son que sur un geste fait dans la page elle-même.
String abcPage(String abcjs, RubatoPalette p, {String id = ''}) {
  final bg = _hex(p.paper);
  final surface = _hex(p.surface);
  final ink = _hex(p.ink);
  final brass = _hex(p.brass);
  final onBrass = _hex(p.onBrass);
  final muted = _hex(p.inkMuted);
  final line = _hex(p.line);
  return '''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
<style>
  html, body { margin:0; padding:0; background:$bg; }
  body { font-family: sans-serif; -webkit-tap-highlight-color: transparent; }
  #paper { padding:12px 12px 120px; }
  #paper svg { display:block; }
  #paper svg .abcjs-chord, #paper svg .abcjs-annotation { fill:$brass !important; }
  #paper svg .abcjs-title { font-weight:600; }
  #paper svg .abcjs-playing, #paper svg .abcjs-playing path { fill:$brass !important; }
  #err { color:$muted; padding:0 12px; font-size:13px; }
  .abcjs-dragging-in-progress { cursor:grabbing; }
  #player { position:fixed; left:8px; right:8px; bottom:8px; display:none;
    align-items:center; flex-wrap:wrap; gap:6px; padding:6px 8px; border-radius:14px;
    background:$surface; border:1px solid $line; box-shadow:0 2px 10px rgba(0,0,0,.12);
    color:$ink; font-size:13px; }
  #player.on { display:flex; }
  #player button, #player select { font:inherit; color:$ink; background:transparent;
    border:1px solid $line; border-radius:9px; height:34px; min-width:34px; padding:0 8px; }
  #player button.main { background:$brass; border-color:$brass; color:$onBrass; min-width:44px; font-size:15px; }
  #player button.off { color:$muted; text-decoration:line-through; }
  #progress { flex:1 1 110px; height:6px; background:$line; border-radius:3px; position:relative; }
  #bar { position:absolute; left:0; top:0; bottom:0; width:0; background:$brass; border-radius:3px; }
  #tempo { min-width:40px; text-align:center; font-variant-numeric:tabular-nums; }
  #status { color:$muted; font-size:12px; }
</style>
</head>
<body>
<div id="err"></div>
<div id="paper"></div>
<div id="player">
  <button id="play" class="main" title="Lecture">&#9654;</button>
  <button id="restart" title="Revenir au début">&#8634;</button>
  <div id="progress"><div id="bar"></div></div>
  <span id="status"></span>
  <button id="slower" title="Plus lent">&minus;</button>
  <span id="tempo">100&nbsp;%</span>
  <button id="faster" title="Plus vite">+</button>
  <button id="chords" title="Jouer les accords">Acc.</button>
  <select id="instrument" title="Instrument">
    <option value="0">Piano</option>
    <option value="24">Guitare</option>
    <option value="40">Violon</option>
    <option value="73">Flûte</option>
    <option value="65">Saxo</option>
  </select>
</div>
<script>$abcjs</script>
<script>
(function(){
  var ID = ${jsonEncode(id)};
  var SOUNDS = ${jsonEncode(soundFontUrl)};
  var state = { abc: "", sel: null, editable: false, tune: null };
  var audio = { synth: null, timer: null, ready: false, playing: false, loading: false,
                warp: 100, chords: true, program: 0, lit: [] };
  function byId(id) { return document.getElementById(id); }
  function send(o) {
    var s = JSON.stringify(o);
    if (window.Rubato && window.Rubato.postMessage) window.Rubato.postMessage(s);
    else if (window.parent !== window) window.parent.postMessage("rubato:" + ID + ":" + s, "*");
  }

  // --- Lecture ------------------------------------------------------------
  function ctx() {
    var c = ABCJS.synth.activeAudioContext();
    if (!c) {
      c = new (window.AudioContext || window.webkitAudioContext)();
      ABCJS.synth.registerAudioContext(c);
    }
    return c;
  }
  function msPerMeasure() { return 100 * state.tune.millisecondsPerMeasure() / audio.warp; }
  function unlight() {
    audio.lit.forEach(function(e) { e.classList.remove("abcjs-playing"); });
    audio.lit = [];
  }
  function onEvent(ev) {
    unlight();
    if (!ev) { finished(); return; }
    (ev.elements || []).forEach(function(group) {
      group.forEach(function(e) { e.classList.add("abcjs-playing"); audio.lit.push(e); });
    });
    var first = audio.lit[0];
    if (first && first.getBoundingClientRect) {
      var r = first.getBoundingClientRect();
      if (r.top < 0 || r.bottom > window.innerHeight - 110) window.scrollBy(0, r.top - window.innerHeight / 3);
    }
  }
  function onBeat(beat, total) {
    byId("bar").style.width = (total ? Math.min(100, 100 * beat / total) : 0) + "%";
  }
  function ui() {
    byId("play").innerHTML = audio.playing ? "&#10074;&#10074;" : "&#9654;";
    byId("tempo").innerHTML = audio.warp + "&nbsp;%";
    byId("chords").className = audio.chords ? "" : "off";
    byId("status").textContent = audio.loading ? "Chargement…" : "";
  }
  function reset() {
    if (audio.synth) { try { audio.synth.stop(); } catch (e) {} }
    if (audio.timer) { try { audio.timer.stop(); } catch (e) {} }
    audio.synth = null; audio.timer = null; audio.ready = false; audio.playing = false;
    unlight(); byId("bar").style.width = "0";
    ui();
  }
  function finished() {
    reset();
  }
  function prepare() {
    var tune = state.tune;
    var synth = new ABCJS.synth.CreateSynth();
    var mpm = msPerMeasure();
    audio.loading = true; ui();
    return ctx().resume().then(function() {
      return synth.init({ audioContext: ctx(), visualObj: tune, millisecondsPerMeasure: mpm,
        options: { soundFontUrl: SOUNDS, program: audio.program, chordsOff: !audio.chords } });
    }).then(function() { return synth.prime(); }).then(function() {
      if (state.tune !== tune) throw new Error("partition changée");
      audio.synth = synth;
      audio.timer = new ABCJS.TimingCallbacks(tune, {
        qpm: Math.round(tune.getBeatsPerMeasure() / mpm * 60000),
        beatSubdivisions: 16, eventCallback: onEvent, beatCallback: onBeat });
      audio.ready = true; audio.loading = false; ui();
    }, function(e) {
      audio.loading = false; ui();
      byId("status").textContent = "Son indisponible (réseau ?)";
      throw e;
    });
  }
  function toggle() {
    if (!state.tune || audio.loading) return;
    if (audio.playing) {
      audio.synth.pause(); audio.timer.pause(); audio.playing = false; ui(); return;
    }
    var go = audio.ready ? ctx().resume() : prepare();
    go.then(function() {
      if (audio.synth.pausedTimeSec) { audio.synth.resume(); } else { audio.synth.start(); }
      audio.timer.start(); audio.playing = true; ui();
      send({ type: "playing" });
    }).catch(function() {});
  }
  function changed() { var was = audio.playing; reset(); if (was) toggle(); }
  byId("play").onclick = toggle;
  byId("restart").onclick = changed;
  byId("slower").onclick = function() { audio.warp = Math.max(40, audio.warp - 10); changed(); };
  byId("faster").onclick = function() { audio.warp = Math.min(200, audio.warp + 10); changed(); };
  byId("chords").onclick = function() { audio.chords = !audio.chords; changed(); };
  byId("instrument").onchange = function(e) { audio.program = parseInt(e.target.value, 10); changed(); };

  // Une note touchée dans l'éditeur se fait entendre.
  function preview(el) {
    try {
      if (!state.tune || !el.pitches) return;
      if (!el.midiPitches) state.tune.setUpAudio({ program: audio.program });
      if (!el.midiPitches) return;
      ctx().resume();
      ABCJS.synth.playEvent(el.midiPitches.map(function(p) {
        return { pitch: p.pitch, volume: p.volume, start: 0, duration: Math.min(p.duration, 0.5), instrument: audio.program };
      }), [], state.tune.millisecondsPerMeasure(), SOUNDS).catch(function() {});
    } catch (e) {}
  }

  // --- Rendu --------------------------------------------------------------
  function onClick(el, tune, classes, analysis, drag) {
    if (!state.editable || !el || el.startChar === undefined) return;
    if (!(drag && drag.step)) preview(el);
    send({ type: "select", start: el.startChar, end: el.endChar, step: drag && drag.step ? drag.step : 0 });
  }
  function draw() {
    reset();
    var w = Math.max(260, document.documentElement.clientWidth - 24);
    var opts = {
      add_classes: true,
      staffwidth: w - 8,
      wrap: { minSpacing: 1, maxSpacing: 2, preferredMeasuresPerLine: w < 520 ? 2 : w < 800 ? 3 : 4 },
      foregroundColor: "$ink",
      selectionColor: "$brass",
      dragColor: "$brass",
      paddingtop: 4, paddingbottom: 8, paddingleft: 0, paddingright: 0
    };
    if (state.editable) { opts.clickListener = onClick; opts.dragging = true; opts.selectTypes = ["note", "bar"]; }
    else { opts.selectTypes = false; }
    var err = byId("err");
    err.textContent = "";
    state.tune = null;
    try {
      var tunes = ABCJS.renderAbc("paper", state.abc, opts);
      var t = tunes && tunes[0];
      state.tune = t || null;
      if (t && t.warnings && t.warnings.length && !state.editable) {
        err.textContent = t.warnings.length + " passage(s) mal formé(s) ignoré(s).";
      }
      if (t && state.sel !== null && state.sel !== undefined) {
        var el = t.getElementFromChar(state.sel);
        if (el && el.abselem) {
          el.abselem.highlight(undefined, "$brass");
          var node = el.abselem.elemset && el.abselem.elemset[0];
          if (node && node.getBoundingClientRect) {
            var r = node.getBoundingClientRect();
            if (r.top < 0 || r.bottom > window.innerHeight - 110) {
              window.scrollBy(0, r.top - window.innerHeight / 3);
            }
          }
        }
      }
    } catch (e) {
      err.textContent = "Partition illisible : " + e;
    }
    byId("player").className = state.tune && ABCJS.synth.supportsAudio() ? "on" : "";
  }
  window.rubatoHandle = function(cmd) {
    if (cmd.type === "render") {
      state.abc = cmd.abc || ""; state.sel = cmd.sel; state.editable = !!cmd.editable;
      draw();
    }
  };
  window.addEventListener("message", function(e) {
    if (typeof e.data === "string" && e.data.indexOf("rubato-cmd:") === 0) {
      window.rubatoHandle(JSON.parse(e.data.substring(11)));
    }
  });
  var lastW = 0;
  window.addEventListener("resize", function() {
    var w = document.documentElement.clientWidth;
    if (Math.abs(w - lastW) > 20) { lastW = w; draw(); }
  });
  lastW = document.documentElement.clientWidth;
  send({ type: "ready" });
})();
</script>
</body>
</html>
''';
}

/// Sons d'instruments d'abcjs (un MP3 par note et par instrument, ~80 Ko),
/// servis avec CORS ouvert ; le cache du navigateur les garde.
const soundFontUrl = 'https://paulrosen.github.io/midi-js-soundfonts/abcjs/';
