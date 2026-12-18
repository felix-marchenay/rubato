import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../codec/musicxml_codec.dart';

/// Fait choisir un fichier de partition et le rend en ABC : MusicXML
/// (`.musicxml`, `.xml`, `.mxl` compressé, export MuseScore / Finale /
/// Sibelius…) ou ABC. Null si l'utilisateur annule ou si le fichier est
/// illisible (un message l'explique).
Future<String?> pickScoreFile(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final PlatformFile? file;
  try {
    // Tous types : Android ne connaît pas les types MIME de .musicxml / .mxl.
    file = await FilePicker.pickFile(dialogTitle: 'Importer une partition');
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Sélecteur de fichiers indisponible : $e')));
    return null;
  }
  if (file == null) return null;
  try {
    return scoreFileToAbc(file.name, await file.readAsBytes());
  } on MusicXmlException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('${file.name} : $e')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('${file.name} illisible : $e')));
  }
  return null;
}

/// Contenu d'un fichier de partition, en ABC.
String scoreFileToAbc(String name, List<int> bytes) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.abc')) {
    final text = utf8.decode(bytes, allowMalformed: true);
    if (!RegExp(r'^K:', multiLine: true).hasMatch(text)) {
      throw const MusicXmlException('fichier ABC sans ligne K: (tonalité).');
    }
    return text;
  }
  return musicXmlBytesToAbc(bytes);
}
