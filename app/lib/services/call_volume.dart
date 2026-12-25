import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart' show AudioManager;

import 'loud_audio.dart';

/// Son et écran du téléphone pendant un appel.
///
/// Android : l'appli choisit elle-même la sortie du son (CallAudio.kt). Helper.setSpeakerphoneOn de flutter_webrtc
/// ne fait rien, car livekit_client (Lives) désactive sa gestion audio au démarrage.
/// Android utilise pendant un appel le volume « Appel » (pas le volume média), souvent réglé bas : on le remonte
/// au début de l'appel et à chaque passage écouteur / haut-parleur (un volume différent pour chacun).
class CallVolume {
  static const _ch = MethodChannel('axis/audio');
  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<T?> _call<T>(String method, [Map<String, dynamic>? args]) async {
    if (!_android) return null;
    try {
      return await _ch.invokeMethod<T>(method, args);
    } catch (e) {
      debugPrint('Son de l’appel ($method) : $e');
      return null;
    }
  }

  /// Début d'appel, micro déjà autorisé : écran allumé et micro gardé même écran éteint.
  static Future<void> start() async {
    if (kIsWeb) return keepScreenOn(true);
    await _call<void>('callStart');
  }

  /// Haut-parleur ou écouteur. [auto] : choix de départ, un casque branché reste prioritaire.
  /// Renvoie true si le son sort vraiment du haut-parleur.
  static Future<bool> speaker(bool on, {bool auto = false}) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        await AudioManager.instance.setSpeakerOutputPreferred(on, force: on && !auto);
        return on;
      } catch (e) {
        debugPrint('Haut-parleur : $e');
        return false;
      }
    }
    final loud = await _call<bool>('callSpeaker', {'on': on, 'auto': auto}) ?? false;
    await _louder();
    return loud;
  }

  /// L'autre a décroché.
  static Future<void> connected() => _call<void>('callConnected');

  /// Remonte le volume « Appel » s'il est bas (jamais baissé). Refait un peu après, le temps que la sortie change.
  static Future<void> _louder() async {
    if (!_android) return;
    await _call<bool>('callLouder');
    Future.delayed(const Duration(milliseconds: 700), () => _call<bool>('callLouder'));
  }

  static Future<void> end() async {
    if (kIsWeb) return keepScreenOn(false);
    await _call<void>('callEnd');
  }
}
