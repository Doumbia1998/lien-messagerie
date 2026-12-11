import 'package:material_ui/material_ui.dart';

/// Identité visuelle d'Axis Free : à modifier ici uniquement.
const appName = 'Axis Free';
const brandSeed = Color(0xFF0A8FD0); // bleu turquoise du logo
const brandAccent = Color(0xFFFF7A45); // corail

/// Dernière APK Android publiée (dépôt public).
const androidApkUrl = 'https://github.com/Doumbia1998/lien-messagerie/releases/latest/download/AxisFree-android.apk';

/// Dépôt GitHub public où sont publiées les versions (mises à jour dans l'appli).
const releasesRepo = 'Doumbia1998/lien-messagerie';

/// Version Play Store (construite avec --dart-define=PLAY_STORE=true) : les mises à jour passent
/// par le Play Store, jamais par une APK téléchargée dans l'appli (interdit par Google Play).
const playStoreBuild = bool.fromEnvironment('PLAY_STORE');

/// Page de l'appli sur le Play Store.
const playStoreUrl = 'https://play.google.com/store/apps/details?id=app.axisfree.chat';

/// Version de l'appli (identique à pubspec.yaml, vérifié par test/version_test.dart).
const appVersion = '1.26.0';
