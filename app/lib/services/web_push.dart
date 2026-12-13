/// Notifications de la version web (iPhone avec Axis Free sur l'écran d'accueil, navigateurs).
/// Ailleurs, ces fonctions ne font rien (l'appli Android passe par Firebase).
library;

export 'web_push_stub.dart' if (dart.library.js_interop) 'web_push_web.dart';
