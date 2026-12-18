import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

class AbcSurface {
  final WebViewController _controller = WebViewController();
  final void Function(Map<String, dynamic>) onMessage;
  bool _ready = false;
  Map<String, Object?>? _pending;

  AbcSurface({
    required String page,
    required Color background,
    required this.onMessage,
  }) {
    try {
      _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      _controller.setBackgroundColor(background);
    } catch (_) {}
    _controller.addJavaScriptChannel('Rubato', onMessageReceived: (m) {
      final Object? msg;
      try {
        msg = jsonDecode(m.message);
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
    _controller.loadHtmlString(page);
  }

  Widget build(BuildContext context) => WebViewWidget(controller: _controller);

  void send(Map<String, Object?> command) {
    _pending = command;
    if (_ready) _flush();
  }

  void _flush() {
    final cmd = _pending;
    _pending = null;
    if (cmd != null) {
      _controller.runJavaScript('rubatoHandle(${jsonEncode(cmd)})');
    }
  }

  void dispose() {}
}
