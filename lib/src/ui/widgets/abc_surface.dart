/// Hôte de la page abcjs ([abcPage]) : WebView en natif, iframe sur le web.
///
/// ```dart
/// AbcSurface({required String page, required Color background,
///             required void Function(Map<String, dynamic>) onMessage})
/// Widget build(BuildContext context)
/// void send(Map<String, Object?> command)   // gardé jusqu'à « ready »
/// void dispose()
/// ```
library;

export 'abc_surface_stub.dart'
    if (dart.library.io) 'abc_surface_io.dart'
    if (dart.library.html) 'abc_surface_web.dart';
