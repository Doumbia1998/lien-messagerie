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

  Future<void> wipe() async {
    await _secure.delete(key: _accountKey);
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

  Future<void> saveHistory(String convId, List<Map<String, dynamic>> messages) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('axis_hist_$convId', jsonEncode(messages));
  }
}
