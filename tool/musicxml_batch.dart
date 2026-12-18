// Conversion en lot MusicXML → ABC pour scripts/build_score_corpus.py.
// Entrée (stdin) : un chemin de fichier par ligne. Sortie (stdout) : une
// ligne JSON par fichier, {"path", "abc"} ou {"path", "error"}.
import 'dart:convert';
import 'dart:io';

import 'package:mscore/src/codec/musicxml_codec.dart';

Future<void> main() async {
  final lines = stdin.transform(utf8.decoder).transform(const LineSplitter());
  await for (final path in lines) {
    if (path.trim().isEmpty) continue;
    Map<String, String> out;
    try {
      out = {'path': path, 'abc': musicXmlBytesToAbc(File(path).readAsBytesSync())};
    } catch (e) {
      out = {'path': path, 'error': '$e'.split('\n').first};
    }
    stdout.writeln(jsonEncode(out));
  }
}
