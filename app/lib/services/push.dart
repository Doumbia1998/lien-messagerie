import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../config.dart';
import '../firebase_config.dart';
import 'notifier.dart' show Notifier;

/// Réveil par Firebase quand l'appli est fermée (Android).
/// Google ne transmet qu'un signal sans contenu ; l'appli affiche une notification générique,
/// puis récupère et déchiffre les vrais messages sur ton serveur dès qu'on l'ouvre.
bool get pushSupported => firebaseConfigured && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

FirebaseOptions get _options => const FirebaseOptions(
      apiKey: firebaseApiKey,
      appId: firebaseAppId,
      messagingSenderId: firebaseSenderId,
      projectId: firebaseProjectId,
    );

/// Canal des appels réveillés par Firebase : sonnerie Axis Free répétée jusqu'à ce qu'on réponde.
const _callChannel = AndroidNotificationDetails('calls_ring', 'Appels (appli fermée)',
    channelDescription: 'Appels entrants quand l’appli est fermée',
    importance: Importance.max,
    priority: Priority.max,
    category: AndroidNotificationCategory.call,
    fullScreenIntent: true,
    ongoing: true,
    autoCancel: true,
    playSound: true,
    sound: RawResourceAndroidNotificationSound('axis_ringtone'),
    audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
    icon: 'ic_stat_axis',
    color: brandAccent,
    timeoutAfter: 60000);

const _msgChannel = AndroidNotificationDetails('messages', 'Messages',
    channelDescription: 'Nouveaux messages',
    importance: Importance.high,
    priority: Priority.high,
    category: AndroidNotificationCategory.message,
    icon: 'ic_stat_axis',
    color: brandAccent);

@pragma('vm:entry-point')
Future<void> axisPushBackgroundHandler(RemoteMessage m) async {
  WidgetsFlutterBinding.ensureInitialized();
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings('ic_stat_axis')));
  if (m.data['type'] == 'call') {
    await plugin.show(
      id: 1,
      title: appName,
      body: 'Appel entrant : touche pour répondre',
      payload: 'call',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(_callChannel.channelId, _callChannel.channelName,
            channelDescription: _callChannel.channelDescription,
            importance: _callChannel.importance,
            priority: _callChannel.priority,
            category: _callChannel.category,
            fullScreenIntent: true,
            ongoing: true,
            playSound: true,
            sound: _callChannel.sound,
            audioAttributesUsage: _callChannel.audioAttributesUsage,
            icon: 'ic_stat_axis',
            color: brandAccent,
            timeoutAfter: 60000,
            additionalFlags: Int32List.fromList([4])), // FLAG_INSISTENT : la sonnerie se répète
      ),
    );
  } else if (m.data['type'] == 'missed') {
    // L'appel s'est arrêté avant que ce téléphone ne se réveille. Google ne sait pas qui a appelé :
    // le nom s'affiche dans l'onglet Appels à l'ouverture.
    await plugin.cancel(id: 1);
    await plugin.show(
      id: 11, // même numéro que « Appel manqué » dans l'appli : remplacé par la version avec le nom
      title: 'Appel manqué',
      body: 'Quelqu’un t’a appelé sur $appName : touche pour voir qui',
      payload: 'calls',
      notificationDetails: const NotificationDetails(android: _msgChannel),
    );
  } else if (m.data['type'] == 'owner') {
    // Propriétaire : une demande d'achat de stockage attend sa validation (détails à l'ouverture).
    await plugin.show(
      id: 4,
      title: appName,
      body: 'Nouvelle demande d’achat de stockage : touche pour valider',
      payload: 'owner',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(Notifier.owner.channelId, Notifier.owner.channelName,
            channelDescription: Notifier.owner.channelDescription,
            importance: Importance.max,
            priority: Priority.max,
            playSound: true,
            sound: Notifier.owner.sound,
            audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
            icon: 'ic_stat_axis',
            color: brandAccent,
            additionalFlags: Int32List.fromList([4])), // FLAG_INSISTENT : sonne jusqu'à ce qu'on la regarde
      ),
    );
  } else if (m.data['type'] == 'cotisation') {
    // Cotisation du grin (annonce ou rappel) : les détails s'affichent à l'ouverture.
    await plugin.show(
      id: 7,
      title: appName,
      body: 'Cotisation du grin : touche pour voir le rappel',
      payload: 'cotisations',
      notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails('cotisations', 'Cotisations du grin',
              channelDescription: 'Baptêmes, mariages… : annonces et rappels de cotisation',
              importance: Importance.high, priority: Priority.high, icon: 'ic_stat_axis', color: brandAccent)),
    );
  } else {
    await plugin.show(
      id: 3,
      title: appName,
      body: 'Nouveau message',
      payload: 'home',
      notificationDetails: const NotificationDetails(android: _msgChannel),
    );
  }
}

class Push {
  /// Prépare Firebase et renvoie le jeton de l'appareil (null si indisponible).
  static Future<String?> init() async {
    if (!pushSupported) return null;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: _options);
      FirebaseMessaging.onBackgroundMessage(axisPushBackgroundHandler);
      // Jeton d'enregistrement classique (accepté par l'API HTTP v1 utilisée par le serveur).
      // ignore: deprecated_member_use
      return await FirebaseMessaging.instance.getToken();
    } catch (e) {
      debugPrint('Firebase indisponible : $e');
      return null;
    }
  }

  /// Réveils reçus pendant que l'appli est ouverte ou réduite (type : call, message, owner, cotisation).
  static Stream<String> get wakeUps =>
      pushSupported && Firebase.apps.isNotEmpty ? FirebaseMessaging.onMessage.map((m) => m.data['type']?.toString() ?? '') : const Stream.empty();

  // ignore: deprecated_member_use
  static Stream<String> get tokenRefresh => pushSupported ? FirebaseMessaging.instance.onTokenRefresh : const Stream.empty();
}
