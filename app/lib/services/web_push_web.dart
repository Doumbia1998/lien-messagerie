import 'dart:js_interop';

@JS('axisPushState')
external JSString? _state();

@JS('axisPushIsIos')
external JSBoolean? _isIos();

@JS('axisPushSubscribe')
external JSPromise<JSString?> _subscribe(JSString publicKey);

@JS('axisPushCurrent')
external JSPromise<JSString?> _current(JSString publicKey);

/// « ios-install » (iPhone dans Safari : ajouter à l'écran d'accueil d'abord), « unsupported »,
/// ou l'autorisation du navigateur : « default », « granted », « denied ».
String webPushState() {
  try {
    return _state()?.toDart ?? 'unsupported';
  } catch (_) {
    return 'unsupported'; // axis-push.js absent
  }
}

bool webPushIsIos() {
  try {
    return _isIos()?.toDart ?? false;
  } catch (_) {
    return false;
  }
}

Future<String?> webPushSubscribe(String publicKey) async {
  try {
    return (await _subscribe(publicKey.toJS).toDart)?.toDart;
  } catch (_) {
    return null;
  }
}

Future<String?> webPushCurrent(String publicKey) async {
  try {
    return (await _current(publicKey.toJS).toDart)?.toDart;
  } catch (_) {
    return null;
  }
}
