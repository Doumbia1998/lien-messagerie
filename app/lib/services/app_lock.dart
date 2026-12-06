import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

import '../crypto/e2ee.dart' show backupKeysFor, openKeyBackup;
import 'api.dart';

/// Type de secret choisi pour verrouiller l'appli.
enum LockKind { pin, password }

/// Verrouillage de l'appli à l'ouverture (facultatif, désactivé par défaut).
///
/// Le code ne quitte jamais l'appareil : seule une empreinte (PBKDF2 + sel) est gardée
/// dans le coffre sécurisé du système. L'empreinte digitale ou le visage passent par le
/// système (local_auth) : l'appli ne voit jamais ces données.
class AppLock extends ChangeNotifier {
  AppLock._();
  static final AppLock instance = AppLock._();

  static const _secure = FlutterSecureStorage();
  static const _key = 'axis_app_lock_v1';
  static const _iterations = 20000;

  /// Délais proposés avant le verrouillage automatique (en secondes).
  static const delays = <int>[0, 60, 300, 1800, 3600];
  static String delayLabel(int s) => switch (s) {
        0 => 'Immédiatement',
        60 => 'Après 1 minute',
        300 => 'Après 5 minutes',
        1800 => 'Après 30 minutes',
        3600 => 'Après 1 heure',
        _ => 'Après ${s ~/ 60} minutes',
      };

  bool loaded = false;
  bool enabled = false;
  LockKind kind = LockKind.pin;
  int pinLength = 4;
  bool biometrics = false;
  int delaySeconds = 60;

  /// L'appli est actuellement verrouillée (écran de verrouillage affiché).
  bool locked = false;

  /// Empreinte digitale ou visage disponible et enregistré sur cet appareil.
  bool biometricAvailable = false;

  int failures = 0;
  int blockedUntil = 0; // ms depuis l'époque

  String? _hash;
  String? _salt;
  DateTime? _hiddenAt;
  bool _authenticating = false;
  AppLifecycleListener? _life;
  final _auth = LocalAuthentication();

  static bool get _bioPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<void> load() async {
    try {
      final raw = await _secure.read(key: _key);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        _hash = j['hash'] as String?;
        _salt = j['salt'] as String?;
        enabled = _hash != null && _salt != null;
        kind = j['kind'] == 'password' ? LockKind.password : LockKind.pin;
        pinLength = (j['pinLength'] as int?) ?? 4;
        biometrics = j['bio'] == true;
        delaySeconds = (j['delay'] as int?) ?? 60;
        failures = (j['failures'] as int?) ?? 0;
        blockedUntil = (j['blockedUntil'] as int?) ?? 0;
      }
    } catch (e) {
      debugPrint('Verrouillage : lecture impossible ($e)');
    }
    locked = enabled;
    _life ??= AppLifecycleListener(onStateChange: _onState);
    loaded = true;
    notifyListeners();
    await refreshBiometricAvailability();
  }

  Future<void> refreshBiometricAvailability() async {
    var ok = false;
    if (_bioPlatform) {
      try {
        ok = await _auth.isDeviceSupported() && (await _auth.getAvailableBiometrics()).isNotEmpty;
      } catch (_) {}
    }
    if (ok != biometricAvailable) {
      biometricAvailable = ok;
      notifyListeners();
    }
  }

  bool get useBiometrics => enabled && biometrics && biometricAvailable;

  void _onState(AppLifecycleState st) {
    if (!enabled || _authenticating) return;
    if (st == AppLifecycleState.hidden || st == AppLifecycleState.paused) {
      _hiddenAt ??= DateTime.now();
    } else if (st == AppLifecycleState.resumed) {
      final at = _hiddenAt;
      _hiddenAt = null;
      if (!locked && at != null && DateTime.now().difference(at).inSeconds >= delaySeconds) lock();
    }
  }

  void lock() {
    if (!enabled || locked) return;
    locked = true;
    FocusManager.instance.primaryFocus?.unfocus();
    notifyListeners();
  }

  /// Temps d'attente restant après trop d'essais ratés.
  Duration get waitLeft {
    final ms = blockedUntil - DateTime.now().millisecondsSinceEpoch;
    return ms > 0 ? Duration(milliseconds: ms) : Duration.zero;
  }

  /// Vérifie le code saisi. Renvoie vrai et déverrouille s'il est bon.
  Future<bool> unlockWithCode(String code) async {
    if (!enabled || waitLeft > Duration.zero) return false;
    final ok = await _matches(code);
    if (ok) {
      failures = 0;
      blockedUntil = 0;
      locked = false;
      _hiddenAt = null;
    } else {
      failures++;
      // Après 5 essais ratés : 30 s d'attente, puis le double à chaque erreur (1 h au plus).
      if (failures >= 5) {
        final wait = min(30 * pow(2, failures - 5).toInt(), 3600);
        blockedUntil = DateTime.now().millisecondsSinceEpoch + wait * 1000;
      }
    }
    await _save();
    notifyListeners();
    return ok;
  }

  /// Vérifie le code sans changer l'état (avant de désactiver ou de modifier le verrouillage).
  Future<bool> checkCode(String code) => _matches(code);

  /// Demande l'empreinte ou le visage au système. Renvoie vrai si l'appli est déverrouillée.
  Future<bool> unlockWithBiometrics() async {
    if (!useBiometrics || _authenticating) return false;
    _authenticating = true;
    try {
      final ok = await _auth.authenticate(
        localizedReason: 'Déverrouiller Axis Free',
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
      if (ok) {
        failures = 0;
        blockedUntil = 0;
        locked = false;
        _hiddenAt = null;
        await _save();
        notifyListeners();
      }
      return ok;
    } catch (e) {
      debugPrint('Verrouillage biométrique : $e');
      return false;
    } finally {
      _authenticating = false;
    }
  }

  /// Teste l'empreinte ou le visage (avant d'activer l'option dans les réglages).
  Future<bool> confirmBiometrics() async {
    if (!biometricAvailable) return false;
    _authenticating = true;
    try {
      return await _auth.authenticate(localizedReason: 'Utiliser ton empreinte ou ton visage pour Axis Free', biometricOnly: true);
    } catch (_) {
      return false;
    } finally {
      _authenticating = false;
    }
  }

  /// Active le verrouillage, ou change le code s'il est déjà actif.
  Future<void> setCode(LockKind k, String code) async {
    final salt = _randomBytes(16);
    _salt = base64Encode(salt);
    _hash = await _derive(code, salt);
    kind = k;
    pinLength = code.length;
    enabled = true;
    locked = false;
    failures = 0;
    blockedUntil = 0;
    await _save();
    notifyListeners();
  }

  Future<void> setBiometrics(bool v) async {
    biometrics = v;
    await _save();
    notifyListeners();
  }

  Future<void> setDelay(int seconds) async {
    delaySeconds = seconds;
    await _save();
    notifyListeners();
  }

  /// Retire le verrouillage et efface le code de l'appareil.
  Future<void> disable() async {
    enabled = false;
    locked = false;
    biometrics = false;
    failures = 0;
    blockedUntil = 0;
    _hash = null;
    _salt = null;
    await _secure.delete(key: _key);
    notifyListeners();
  }

  /// Code oublié : le mot de passe de reconnexion du compte prouve qu'on en est le titulaire.
  /// En cas de succès, le verrouillage est retiré (on peut ensuite choisir un nouveau code).
  /// Lève une [ApiException] si le serveur est injoignable.
  Future<bool> recoverWithAccountPassword({
    required String server,
    required String username,
    required String userId,
    required String password,
  }) async {
    final a = Api(server);
    final who = {'username': username};
    final params = Map<String, dynamic>.from(await a.post('/api/backup/params', who));
    final (key, auth) = await backupKeysFor(password, params);
    final Map<String, dynamic> backup;
    try {
      backup = Map<String, dynamic>.from(await a.post('/api/backup/fetch', {...who, 'auth': auth}));
    } on ApiException catch (e) {
      if (e.status == 401 || e.status == 403) return false;
      rethrow;
    }
    try {
      await openKeyBackup(key, backup);
    } catch (_) {
      return false;
    }
    if (backup['userId'] != userId) return false;
    await disable();
    return true;
  }

  // ---------- interne ----------
  Future<bool> _matches(String code) async {
    final salt = _salt, hash = _hash;
    if (salt == null || hash == null) return false;
    final h = await _derive(code, base64Decode(salt));
    // Comparaison à temps constant.
    if (h.length != hash.length) return false;
    var diff = 0;
    for (var i = 0; i < h.length; i++) {
      diff |= h.codeUnitAt(i) ^ hash.codeUnitAt(i);
    }
    return diff == 0;
  }

  static Future<String> _derive(String code, List<int> salt) async {
    final k = await Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: _iterations, bits: 256)
        .deriveKey(secretKey: SecretKey(utf8.encode(code)), nonce: salt);
    return base64Encode(await k.extractBytes());
  }

  static List<int> _randomBytes(int n) {
    final r = Random.secure();
    return List<int>.generate(n, (_) => r.nextInt(256));
  }

  Future<void> _save() async {
    if (_hash == null || _salt == null) return;
    await _secure.write(
      key: _key,
      value: jsonEncode({
        'hash': _hash,
        'salt': _salt,
        'kind': kind.name,
        'pinLength': pinLength,
        'bio': biometrics,
        'delay': delaySeconds,
        'failures': failures,
        'blockedUntil': blockedUntil,
      }),
    );
  }
}
