import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Indicatif utilisé quand un numéro est saisi sans « + » (Mali par défaut).
const defaultCountryCode = '223';

/// Met un numéro au format international (+22374745758). Renvoie null si ce n'est pas un numéro.
String? normalizePhone(String raw, {String countryCode = defaultCountryCode}) {
  var s = raw.trim().replaceAll(RegExp(r'[\s\-().\/]'), '');
  if (s.startsWith('00')) s = '+${s.substring(2)}';
  if (!RegExp(r'^\+?\d{6,15}$').hasMatch(s)) return null;
  if (s.startsWith('+')) return s;
  if (s.startsWith(countryCode) && s.length > countryCode.length + 6) return '+$s';
  if (s.startsWith('0')) s = s.substring(1); // format national (ex. 06…)
  return '+$countryCode$s';
}

bool looksLikePhone(String s) => RegExp(r'^[+\d][\d\s\-().]{5,}$').hasMatch(s.trim());

/// Empreinte envoyée au serveur : il ne stocke jamais le numéro lui-même.
Future<String> phoneHash(String e164) async {
  final h = await Sha256().hash(utf8.encode('axis-phone-v1:$e164'));
  return h.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}
