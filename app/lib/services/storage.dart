import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stockage local : les clés privées vont dans le coffre sécurisé du système
/// (Keychain, Keystore, Credential Manager, libsecret) ; l'historique reste sur l'appareil.
class LocalStore {
  static const _secure = FlutterSecureStorage();
  static const _accountKey = 'axis_account_v1';

  Future<Map<String, dynamic>?> loadAccount() async {
    final raw = await _secure.read(key: _accountKey);
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<void> saveAccount(Map<String, dynamic> account) => _secure.write(key: _accountKey, value: jsonEncode(account));

  // Secret du propriétaire du serveur (espace propriétaire), gardé dans le coffre de l'appareil.
  Future<String?> loadOwnerSecret() => _secure.read(key: 'axis_owner_secret');
  Future<void> saveOwnerSecret(String? v) =>
      v == null ? _secure.delete(key: 'axis_owner_secret') : _secure.write(key: 'axis_owner_secret', value: v);

  /// Déconnexion simple : retire les clés de l'appareil mais garde l'historique,
  /// retrouvé si le même compte se reconnecte ici.
  Future<void> signOut(String userId) async {
    await _secure.delete(key: _accountKey);
    await _secure.delete(key: 'axis_owner_secret');
    (await SharedPreferences.getInstance()).setString('axis_last_user', userId);
  }

  /// Avant de connecter un compte : si un AUTRE compte a laissé son historique ici, on l'efface.
  Future<void> prepareFor(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getString('axis_last_user');
    if (last != null && last != userId) await wipe();
    await prefs.setString('axis_last_user', userId);
  }

  Future<void> wipe() async {
    await _secure.delete(key: _accountKey);
    await _secure.delete(key: 'axis_owner_secret');
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys().where((k) => k.startsWith('axis_'))) {
      await prefs.remove(k);
    }
  }

  Future<List<Map<String, dynamic>>> loadHistory(String convId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('axis_hist_$convId');
    if (raw == null) return [];
    return (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
  }

  /// Identifiants des discussions dont l'historique est enregistré sur cet appareil.
  Future<List<String>> historyIds() async {
    final prefs = await SharedPreferences.getInstance();
    return [for (final k in prefs.getKeys()) if (k.startsWith('axis_hist_')) k.substring('axis_hist_'.length)];
  }

  Future<void> saveHistory(String convId, List<Map<String, dynamic>> messages) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('axis_hist_$convId', jsonEncode(messages));
  }
}
