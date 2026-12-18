import 'package:flutter/widgets.dart';

class AbcSurface {
  AbcSurface({
    required String page,
    required Color background,
    required void Function(Map<String, dynamic>) onMessage,
  });

  Widget build(BuildContext context) =>
      const Center(child: Text('Partition indisponible sur cette plateforme.'));

  void send(Map<String, Object?> command) {}

  void dispose() {}
}
