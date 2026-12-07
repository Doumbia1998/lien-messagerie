/// Son plus fort : sur la version web (iPhone, navigateurs), les vocaux et les appels passent par un
/// amplificateur avec limiteur (Web Audio), car le navigateur plafonne le volume à 100 % et l'iPhone
/// baisse encore le son dès que le micro a servi. Ailleurs, ces fonctions ne font rien.
library;

export 'loud_audio_stub.dart' if (dart.library.js_interop) 'loud_audio_web.dart';
