// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
//
// Compilé seulement pour le web (import conditionnel `dart.library.html`),
// comme les autres fichiers `_web` du projet.

import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';

class AbcSurface {
  static int _seq = 0;

  final String _id = 'rubato-abc-${_seq++}';
  late final html.IFrameElement _frame;
  late final StreamSubscription<html.MessageEvent> _sub;
  bool _ready = false;
  Map<String, Object?>? _pending;

  AbcSurface({
    required String page,
    required Color background,
    required void Function(Map<String, dynamic>) onMessage,
  }) {
    // Identifiant propre à l'instance : deux partitions ouvertes ne mélangent
    // pas leurs messages.
    _frame = html.IFrameElement()
      ..srcdoc = page.replaceFirst('var ID = "";', 'var ID = ${jsonEncode(_id)};')
      ..style.border = 'none'
      ..style.width = '100%'
      ..style.height = '100%';
    ui_web.platformViewRegistry.registerViewFactory(_id, (int _) => _frame);
    final prefix = 'rubato:$_id:';
    _sub = html.window.onMessage.listen((e) {
      final data = e.data;
      if (data is! String || !data.startsWith(prefix)) return;
      final Object? msg;
      try {
        msg = jsonDecode(data.substring(prefix.length));
      } catch (_) {
        return;
      }
      if (msg is! Map<String, dynamic>) return;
      if (msg['type'] == 'ready') {
        _ready = true;
        _flush();
      }
      onMessage(msg);
    });
  }

  Widget build(BuildContext context) => HtmlElementView(viewType: _id);

  void send(Map<String, Object?> command) {
    _pending = command;
    if (_ready) _flush();
  }

  void _flush() {
    final cmd = _pending;
    _pending = null;
    if (cmd != null) {
      _frame.contentWindow?.postMessage('rubato-cmd:${jsonEncode(cmd)}', '*');
    }
  }

  void dispose() => _sub.cancel();
}
