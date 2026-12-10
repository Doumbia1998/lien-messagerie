import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android : volume des appels. Pendant un appel, Android utilise le volume « Appel » (pas le volume média),
/// souvent réglé bas : on le remonte au début de l'appel et à chaque passage écouteur / haut-parleur
/// (Android garde un volume différent pour chacun), et les boutons de volume règlent ce volume-là.
class CallVolume {
  static const _ch = MethodChannel('axis/audio');
  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> start() async {
    if (!_android) return;
    try {
      await _ch.invokeMethod('callStart');
    } catch (e) {
      debugPrint('Volume d’appel : $e');
    }
    await louder();
  }

  /// Remonte le volume « Appel » s'il est bas (jamais baissé). Refait un peu après, le temps que la sortie change.
  static Future<void> louder() async {
    if (!_android) return;
    Future<void> go() async {
      try {
        await _ch.invokeMethod('callLouder');
      } catch (e) {
        debugPrint('Volume d’appel : $e');
      }
    }
    await go();
    Future.delayed(const Duration(milliseconds: 700), go);
  }

  static Future<void> end() async {
    if (!_android) return;
    try {
      await _ch.invokeMethod('callEnd');
    } catch (_) {}
  }
}
