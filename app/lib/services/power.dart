import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// État du téléphone pour recevoir appels et messages quand l'appli est fermée (Android seulement).
class PowerStatus {
  final bool ignoringBattery; // Axis Free n'est pas « optimisée » (pas endormie par la batterie)
  final bool notifications;
  final bool fullScreen; // l'appel peut s'afficher en plein écran (Android 14 et plus)
  final String manufacturer;
  const PowerStatus({required this.ignoringBattery, required this.notifications, required this.fullScreen, required this.manufacturer});

  bool get allGood => ignoringBattery && notifications && fullScreen;
  bool get samsung => manufacturer.toLowerCase().contains('samsung');
  String get brand => manufacturer.toLowerCase();
}

class Power {
  static const _ch = MethodChannel('axis/power');
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<PowerStatus?> status() async {
    if (!supported) return null;
    try {
      final m = Map<String, dynamic>.from(await _ch.invokeMethod('status') as Map);
      return PowerStatus(
        ignoringBattery: m['ignoringBattery'] == true,
        notifications: m['notifications'] == true,
        fullScreen: m['fullScreen'] != false,
        manufacturer: (m['manufacturer'] ?? '').toString(),
      );
    } catch (e) {
      debugPrint('État de la batterie indisponible : $e');
      return null;
    }
  }

  static Future<void> _open(String method) async {
    if (!supported) return;
    try {
      await _ch.invokeMethod(method);
    } catch (e) {
      debugPrint('Réglage indisponible : $e');
    }
  }

  static Future<void> requestIgnoreBattery() => _open('requestIgnoreBattery');
  static Future<void> openFullScreen() => _open('openFullScreen');
  static Future<void> openNotifications() => _open('openNotifications');
  static Future<void> openAppSettings() => _open('openAppSettings');
}
