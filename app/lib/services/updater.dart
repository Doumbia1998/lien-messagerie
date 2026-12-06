import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../config.dart';

/// Une version publiée plus récente que celle installée.
class AppRelease {
  final String version; // ex. 1.5.0
  final String notes;
  final String pageUrl;
  final String? apkUrl;
  final String? apkSha256;
  AppRelease(this.version, this.notes, this.pageUrl, this.apkUrl, this.apkSha256);
}

class Updater {
  static String? _installed;

  static Future<String> installedVersion() async {
    if (kIsWeb) return appVersion; // version compilée (version.json peut déjà être plus récent)
    if (_installed != null) return _installed!;
    final info = await PackageInfo.fromPlatform();
    return _installed = info.version;
  }

  /// Compare deux versions "1.4.10" / "1.5.0" : >0 si a est plus récente.
  static int compare(String a, String b) {
    List<int> parts(String v) => v.replaceFirst(RegExp(r'^v'), '').split(RegExp(r'[.+-]')).map((s) => int.tryParse(s) ?? 0).toList();
    final pa = parts(a), pb = parts(b);
    for (var i = 0; i < 3; i++) {
      final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
      if (x != y) return x - y;
    }
    return 0;
  }

  /// Renvoie la dernière version publiée si elle est plus récente, sinon null.
  /// D'abord l'API GitHub ; si elle refuse (limite de 60 demandes par heure et par réseau : erreur 403 ou 429),
  /// on lit la page publique des versions, qui n'a pas cette limite.
  static Future<AppRelease?> check() async {
    http.Response? r;
    try {
      r = await http
          .get(Uri.parse('https://api.github.com/repos/$releasesRepo/releases/latest'), headers: {'accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 15));
    } catch (_) {}
    if (r == null || r.statusCode != 200) return _checkWithoutApi();
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final latest = (j['tag_name'] as String? ?? '').replaceFirst('v', '');
    if (latest.isEmpty || compare(latest, await installedVersion()) <= 0) return null;
    String? apkUrl, sha;
    for (final a in (j['assets'] as List? ?? const [])) {
      if (a['name'] == 'AxisFree-android.apk') {
        apkUrl = a['browser_download_url'] as String?;
        final d = a['digest'] as String?;
        if (d != null && d.startsWith('sha256:')) sha = d.substring(7);
      }
    }
    return AppRelease(latest, (j['body'] as String? ?? '').trim(), j['html_url'] as String? ?? 'https://github.com/$releasesRepo/releases/latest', apkUrl, sha);
  }

  /// Sans l'API : « releases/latest » redirige vers « releases/tag/vX.Y.Z » ; l'APK a une adresse fixe,
  /// et le texte des nouveautés vient de docs/NOUVEAUTES.md.
  static Future<AppRelease?> _checkWithoutApi() async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse('https://github.com/$releasesRepo/releases/latest'))..followRedirects = false;
      final res = await client.send(req).timeout(const Duration(seconds: 15));
      await res.stream.drain<void>();
      final loc = res.headers['location'] ?? '';
      final m = RegExp(r'/releases/tag/v?([0-9][0-9A-Za-z.+-]*)').firstMatch(loc);
      if (m == null) throw 'Impossible de vérifier les mises à jour pour le moment (${res.statusCode}). Réessaie dans une heure.';
      final latest = m.group(1)!;
      if (compare(latest, await installedVersion()) <= 0) return null;
      var notes = '';
      try {
        final n = await client
            .get(Uri.parse('https://raw.githubusercontent.com/$releasesRepo/v$latest/docs/NOUVEAUTES.md'))
            .timeout(const Duration(seconds: 10));
        if (n.statusCode == 200) {
          final lines = n.body.split('\n');
          final start = lines.indexWhere((l) => l.trim() == '## $latest');
          if (start >= 0) {
            final rest = lines.skip(start + 1).takeWhile((l) => !l.startsWith('## '));
            notes = rest.join('\n').trim();
          }
        }
      } catch (_) {}
      return AppRelease(latest, notes, 'https://github.com/$releasesRepo/releases/tag/v$latest',
          'https://github.com/$releasesRepo/releases/download/v$latest/AxisFree-android.apk', null);
    } on String {
      rethrow;
    } catch (_) {
      throw 'Pas de connexion au serveur des mises à jour. Vérifie Internet et réessaie.';
    } finally {
      client.close();
    }
  }

  /// Version web (iPhone, navigateur) : le serveur a-t-il une version plus récente que celle chargée ?
  static Future<String?> checkWeb() async {
    final r = await http.get(Uri.base.resolve('version.json?t=${DateTime.now().millisecondsSinceEpoch}')).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return null;
    final v = (jsonDecode(r.body) as Map<String, dynamic>)['version'] as String?;
    return v != null && compare(v, appVersion) > 0 ? v : null;
  }

  static bool get canInstallInApp => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Télécharge l'APK puis ouvre l'installeur Android. Progression en pourcentage.
  static Stream<OtaEvent> downloadAndInstall(AppRelease rel) => OtaUpdate().execute(
        rel.apkUrl!,
        destinationFilename: 'AxisFree-${rel.version}.apk',
        sha256checksum: rel.apkSha256,
      );
}
