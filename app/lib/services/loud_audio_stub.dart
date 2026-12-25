import 'loud_audio_player.dart';

/// Réveille le moteur audio : à appeler pendant un toucher de l'utilisateur.
void unlockLoudAudio() {}

/// Lecteur amplifié, null hors du web.
LoudPlayer? createLoudPlayer() => null;

/// Amplifie le son reçu pendant un appel. Renvoie true si l'amplificateur a pris le relais
/// (il faut alors couper la sortie normale pour ne pas entendre le son en double).
/// [onLost] est appelé si le navigateur coupe l'amplificateur en cours d'appel (remettre la sortie normale).
bool boostCallAudio(Object stream, {void Function()? onLost}) => false;

/// Arrête l'amplification de l'appel.
void stopCallBoost() {}

/// Version web sur téléphone (iPhone, Android) : le bouton Haut-parleur est proposé.
bool get speakerChoiceOnWeb => false;

/// Lit la liste des sorties audio (haut-parleur, écouteur) une fois le micro autorisé.
Future<void> prepareAudioOutputs() async {}

/// Identifiant de la sortie haut-parleur ([speaker] vrai) ou écouteur, null si le navigateur ne la donne pas.
String? audioOutputFor(bool speaker) => null;

/// Version web : garde l'écran allumé pendant l'appel.
Future<void> keepScreenOn(bool on) async {}
