import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../config.dart';

/// Notifications locales : nouveaux messages et appels entrants.
/// Le contenu est déchiffré sur l'appareil puis affiché ; rien ne passe par Google ou Apple.
class Notifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  void Function(String payload)? onTap;

  static const _callId = 1;
  static const _serviceId = 2;

  static const _messages = AndroidNotificationDetails('messages', 'Messages',
      channelDescription: 'Nouveaux messages', importance: Importance.high, priority: Priority.high,
      category: AndroidNotificationCategory.message, icon: 'ic_stat_axis', color: brandAccent);
  static const _calls = AndroidNotificationDetails('calls', 'Appels',
      channelDescription: 'Appels entrants', importance: Importance.max, priority: Priority.max,
      category: AndroidNotificationCategory.call, fullScreenIntent: true, ongoing: true, autoCancel: false,
      audioAttributesUsage: AudioAttributesUsage.notificationRingtone, icon: 'ic_stat_axis', color: brandAccent,
      timeoutAfter: 60000);
  /// Demandes d'achat de stockage (propriétaire) : sonnerie Axis Free.
  static const owner = AndroidNotificationDetails('owner_alerts', 'Demandes d’achat (propriétaire)',
      channelDescription: 'Un utilisateur demande un espace de stockage : à valider après paiement',
      importance: Importance.max, priority: Priority.max, category: AndroidNotificationCategory.reminder,
      playSound: true, sound: RawResourceAndroidNotificationSound('axis_ringtone'),
      audioAttributesUsage: AudioAttributesUsage.notificationRingtone, icon: 'ic_stat_axis', color: brandAccent,
      timeoutAfter: 3600000);
  static const _service = AndroidNotificationDetails('service', 'Connexion en arrière-plan',
      channelDescription: 'Garde Axis Free connecté pour recevoir messages et appels',
      importance: Importance.min, priority: Priority.min, ongoing: true, showWhen: false, icon: 'ic_stat_axis');

  bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> init() async {
    try {
      final ok = await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_axis'),
          iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
          macOS: DarwinInitializationSettings(),
          linux: LinuxInitializationSettings(defaultActionName: 'Ouvrir'),
          windows: WindowsInitializationSettings(
              appName: appName, appUserModelId: 'AxisFree.Chat', guid: '6f1d6d0e-7a4b-4c39-9a52-3b8f0c2a9e11'),
          web: WebInitializationSettings(),
        ),
        onDidReceiveNotificationResponse: (r) {
          final p = r.payload;
          if (p != null && p.isNotEmpty) onTap?.call(p);
        },
      );
      _ready = ok ?? false;
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final p = launch?.notificationResponse?.payload;
      if (launch?.didNotificationLaunchApp == true && p != null) {
        Future.delayed(const Duration(milliseconds: 500), () => onTap?.call(p));
      }
    } catch (e) {
      debugPrint('Notifications indisponibles : $e');
    }
  }

  /// Demande l'autorisation d'afficher des notifications.
  /// Sur le web, à appeler uniquement après un geste de l'utilisateur (bouton).
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      if (kIsWeb) {
        return await _plugin.resolvePlatformSpecificImplementation<WebFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission() ?? false;
      }
      switch (defaultTargetPlatform) {
        case TargetPlatform.android:
          final a = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
          final ok = await a?.requestNotificationsPermission() ?? false;
          await a?.requestFullScreenIntentPermission();
          return ok;
        case TargetPlatform.iOS:
          return await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
                  ?.requestPermissions(alert: true, badge: true, sound: true) ??
              false;
        case TargetPlatform.macOS:
          return await _plugin.resolvePlatformSpecificImplementation<MacOSFlutterLocalNotificationsPlugin>()
                  ?.requestPermissions(alert: true, badge: true, sound: true) ??
              false;
        default:
          return true;
      }
    } catch (e) {
      debugPrint('Autorisation de notification : $e');
      return false;
    }
  }

  /// Sur le web, l'autorisation doit être demandée par un bouton.
  bool get webNeedsPermission {
    if (!kIsWeb || !_ready) return false;
    final w = _plugin.resolvePlatformSpecificImplementation<WebFlutterLocalNotificationsPlugin>();
    return w != null && w.permissionStatus != WebNotificationPermission.granted;
  }

  int _idFor(String convId) => (convId.hashCode & 0x7ffffff) + 100;

  Future<void> showMessage({required String convId, required String title, required String body}) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: _idFor(convId),
        title: title,
        body: body,
        payload: 'conv:$convId',
        notificationDetails: const NotificationDetails(android: _messages, iOS: DarwinNotificationDetails(), macOS: DarwinNotificationDetails()),
      );
    } catch (e) {
      debugPrint('Notification non affichée : $e');
    }
  }

  /// Propriétaire : nouvelle demande d'achat de stockage (notification avec sonnerie).
  Future<void> showOwnerAlert({required String title, required String body}) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: 4,
        title: title,
        body: body,
        payload: 'owner',
        notificationDetails: const NotificationDetails(
          android: owner,
          iOS: DarwinNotificationDetails(presentSound: true, interruptionLevel: InterruptionLevel.timeSensitive),
          macOS: DarwinNotificationDetails(presentSound: true),
          web: WebNotificationDetails(requireInteraction: true),
        ),
      );
    } catch (e) {
      debugPrint('Alerte propriétaire non affichée : $e');
    }
  }

  /// Un contact commence un Live.
  Future<void> showLive({required String title, required String body}) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: 6,
        title: title,
        body: body,
        payload: 'lives',
        notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails('lives', 'Lives',
                channelDescription: 'Quand un contact commence un Live',
                importance: Importance.high, priority: Priority.high, icon: 'ic_stat_axis', color: brandAccent),
            iOS: DarwinNotificationDetails(),
            macOS: DarwinNotificationDetails()),
      );
    } catch (e) {
      debugPrint('Notification de Live non affichée : $e');
    }
  }

  /// Cotisations du grin : annonce, rappel avant le jour de l'événement, cotisation reçue.
  Future<void> showCotisation({required String id, required String title, required String body}) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: (id.hashCode & 0x7ffffff) + 200000000,
        title: title,
        body: body,
        payload: 'cotisation:$id',
        notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails('cotisations', 'Cotisations du grin',
                channelDescription: 'Baptêmes, mariages… : annonces et rappels de cotisation',
                importance: Importance.high, priority: Priority.high, category: AndroidNotificationCategory.reminder,
                styleInformation: BigTextStyleInformation(''), icon: 'ic_stat_axis', color: brandAccent),
            iOS: DarwinNotificationDetails(),
            macOS: DarwinNotificationDetails()),
      );
    } catch (e) {
      debugPrint('Notification de cotisation non affichée : $e');
    }
  }

  /// Espace de stockage presque plein ou plein.
  Future<void> showStorageAlert({required String title, required String body}) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: 5,
        title: title,
        body: body,
        payload: 'storage',
        notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails('storage', 'Espace de stockage',
                channelDescription: 'Alerte quand ton espace de stockage est presque plein',
                importance: Importance.high, priority: Priority.high, icon: 'ic_stat_axis', color: brandAccent),
            iOS: DarwinNotificationDetails(),
            macOS: DarwinNotificationDetails()),
      );
    } catch (e) {
      debugPrint('Alerte de stockage non affichée : $e');
    }
  }

  /// Notification d'essai (onglet Outils). Renvoie un message d'erreur lisible, ou null si tout va bien.
  Future<String?> test() async {
    if (!_ready) return 'Les notifications ne sont pas disponibles sur cet appareil.';
    try {
      if (_android) {
        final a = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        if (await a?.areNotificationsEnabled() == false) return 'Notifications désactivées pour Axis Free dans les réglages du téléphone.';
      }
      await _plugin.show(
        id: 99,
        title: appName,
        body: 'Les notifications fonctionnent ✔',
        notificationDetails: const NotificationDetails(android: _messages, iOS: DarwinNotificationDetails(), macOS: DarwinNotificationDetails()),
      );
      return null;
    } catch (e) {
      return 'Notification impossible : $e';
    }
  }

  Future<void> clearConversation(String convId) async {
    if (!_ready) return;
    try {
      await _plugin.cancel(id: _idFor(convId));
    } catch (_) {}
  }

  Future<void> showIncomingCall({required String callerName, required bool video}) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: _callId,
        title: callerName,
        body: video ? 'Appel vidéo entrant' : 'Appel audio entrant',
        payload: 'call',
        notificationDetails: const NotificationDetails(
          android: _calls,
          iOS: DarwinNotificationDetails(interruptionLevel: InterruptionLevel.timeSensitive),
          macOS: DarwinNotificationDetails(),
          web: WebNotificationDetails(requireInteraction: true),
        ),
      );
    } catch (e) {
      debugPrint('Notification d’appel non affichée : $e');
    }
  }

  Future<void> showMissedCall(String callerName) async {
    if (!_ready) return;
    await cancelCall();
    try {
      await _plugin.show(
        id: _callId + 10,
        title: 'Appel manqué',
        body: callerName,
        payload: 'calls',
        notificationDetails: const NotificationDetails(android: _messages, iOS: DarwinNotificationDetails(), macOS: DarwinNotificationDetails()),
      );
    } catch (_) {}
  }

  Future<void> cancelCall() async {
    if (!_ready) return;
    try {
      await _plugin.cancel(id: _callId);
    } catch (_) {}
  }

  /// Android : service au premier plan qui garde la connexion ouverte quand l'appli est en arrière-plan,
  /// pour que messages et appels arrivent sans passer par les serveurs de Google.
  Future<void> setBackgroundService(bool on) async {
    if (!_ready || !_android) return;
    final a = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    try {
      if (on) {
        await a?.startForegroundService(
          id: _serviceId,
          title: appName,
          body: 'Connecté : messages et appels activés',
          notificationDetails: _service,
          payload: 'home',
          foregroundServiceTypes: {AndroidServiceForegroundType.foregroundServiceTypeRemoteMessaging},
        );
      } else {
        await a?.stopForegroundService();
      }
    } catch (e) {
      debugPrint('Service d’arrière-plan : $e');
    }
  }
}
