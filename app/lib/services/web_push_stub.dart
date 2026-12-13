/// État des notifications web : « unsupported » hors du web.
String webPushState() => 'unsupported';

/// true sur iPhone / iPad (version web).
bool webPushIsIos() => false;

/// Demande l'autorisation et renvoie l'abonnement (JSON), ou null.
Future<String?> webPushSubscribe(String publicKey) async => null;

/// Abonnement déjà autorisé, ou null.
Future<String?> webPushCurrent(String publicKey) async => null;
