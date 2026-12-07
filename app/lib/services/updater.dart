import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../config.dart';

/// Marque d'une version qui ne change que l'Espace propriétaire : à écrire sous « ## x.y.z » dans
/// docs/NOUVEAUTES.md (au lieu d'une liste de nouveautés). Les utilisateurs ne voient alors ni nouveautés,
/// ni fenêtre de mise à jour automatique ; ils l'auront avec la prochaine vraie version.
const ownerOnlyMarker = '<!-- propriétaire seulement -->';

bool isOwnerOnlyNotes(String notes) => notes.contains(ownerOnlyMarker);

/// Notes sans les commentaires HTML (invisibles sur GitHub, à ne pas montrer dans l'appli).
String visibleNotes(String notes) => notes.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '').trim();

/// Section « ## x.y.z » de docs/NOUVEAUTES.md (vide si absente).
String notesSection(String markdown, String version) {
  final lines = markdown.split('\n');
  final start = lines.indexWhere((l) => l.trim() == '## $version');
  if (start < 0) return '';
  return lines.skip(start + 1).takeWhile((l) => !l.startsWith('## ')).join('\n').trim();
}

/// Une version publiée plus récente que celle installée.
class AppRelease {
  final String version; // ex. 1.5.0
  final String notes;
  final bool ownerOnly; // seulement l'Espace propriétaire : pas proposée d'office aux utilisateurs
  final String pageUrl;
  final String? apkUrl;
  final String? apkSha256;
  AppRelease(this.version, String notes, this.pageUrl, this.apkUrl, this.apkSha256)
      : ownerOnly = isOwnerOnlyNotes(notes),
        notes = visibleNotes(notes);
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
        if (n.statusCode == 200) notes = notesSection(n.body, latest);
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

  /// Version web : la version [v] présente sur le serveur ne concerne-t-elle que l'Espace propriétaire ?
  /// (docs/NOUVEAUTES.md est copié à côté de la version web, sous le nom nouveautes.md.)
  static Future<bool> webOwnerOnly(String v) async {
    try {
      final r = await http.get(Uri.base.resolve('nouveautes.md?t=${DateTime.now().millisecondsSinceEpoch}')).timeout(const Duration(seconds: 10));
      return r.statusCode == 200 && isOwnerOnlyNotes(notesSection(r.body, v));
    } catch (_) {
      return false;
    }
  }

  static bool get canInstallInApp => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Télécharge l'APK puis ouvre l'installeur Android. Progression en pourcentage.
  static Stream<OtaEvent> downloadAndInstall(AppRelease rel) => OtaUpdate().execute(
        rel.apkUrl!,
        destinationFilename: 'AxisFree-${rel.version}.apk',
        sha256checksum: rel.apkSha256,
      );
}
