import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  /// APK pour tous les téléphones (plus lourde), si la première échoue.
  final String? fallbackApkUrl;
  AppRelease(this.version, String notes, this.pageUrl, this.apkUrl, this.apkSha256, {this.fallbackApkUrl})
      : ownerOnly = isOwnerOnlyNotes(notes),
        notes = visibleNotes(notes);
}

/// Noms des APK publiées avec chaque version.
const apkUniversal = 'AxisFree-android.apk';
/// Seulement pour les téléphones 64 bits (presque tous) : deux à trois fois plus légère.
const apkArm64 = 'AxisFree-android-arm64.apk';

/// Choisit l'APK à télécharger : la légère si le téléphone est en 64 bits et qu'elle est publiée.
({String? url, String? sha, String? fallback}) pickApk(Map<String, ({String url, String? sha})> assets, List<String> abis) {
  final universal = assets[apkUniversal];
  final arm64 = assets[apkArm64];
  if (arm64 != null && abis.contains('arm64-v8a')) {
    return (url: arm64.url, sha: arm64.sha, fallback: universal?.url);
  }
  return (url: universal?.url, sha: universal?.sha, fallback: null);
}

/// État du téléchargement de la mise à jour.
class UpdateProgress {
  /// downloading, waiting-network, retrying, verifying, installing, permission, failed
  final String state;
  final int bytes;
  final int total;
  final String? error;
  const UpdateProgress(this.state, {this.bytes = 0, this.total = 0, this.error});
  double? get fraction => total > 0 ? (bytes / total).clamp(0, 1).toDouble() : null;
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
    // Version Play Store : c'est le Play Store qui met l'appli à jour.
    if (playStoreBuild) return null;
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
    final assets = <String, ({String url, String? sha})>{};
    for (final a in (j['assets'] as List? ?? const [])) {
      final url = a['browser_download_url'] as String?;
      if (url == null) continue;
      final d = a['digest'] as String?;
      assets[a['name'] as String] = (url: url, sha: d != null && d.startsWith('sha256:') ? d.substring(7) : null);
    }
    final apk = pickApk(assets, await _abis());
    return AppRelease(latest, (j['body'] as String? ?? '').trim(), j['html_url'] as String? ?? 'https://github.com/$releasesRepo/releases/latest',
        apk.url, apk.sha, fallbackApkUrl: apk.fallback);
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
      final base = 'https://github.com/$releasesRepo/releases/download/v$latest';
      // La version légère existe depuis la 1.15.3.
      final light = compare(latest, '1.15.3') >= 0 ? {apkArm64: (url: '$base/$apkArm64', sha: null)} : const <String, ({String url, String? sha})>{};
      final apk = pickApk({apkUniversal: (url: '$base/$apkUniversal', sha: null), ...light}, await _abis());
      return AppRelease(latest, notes, 'https://github.com/$releasesRepo/releases/tag/v$latest', apk.url, apk.sha, fallbackApkUrl: apk.fallback);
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

  static bool get canInstallInApp => !kIsWeb && !playStoreBuild && defaultTargetPlatform == TargetPlatform.android;

  static const _ch = MethodChannel('axis/update');

  static Future<List<String>> _abis() async {
    if (!canInstallInApp) return const [];
    try {
      return List<String>.from(await _ch.invokeMethod<List>('abis') ?? const []);
    } catch (_) {
      return const [];
    }
  }

  static const _prefKey = 'update.download';

  /// Télécharge l'APK par le gestionnaire de téléchargements d'Android (reprise automatique après une
  /// coupure de réseau, continue appli réduite), vérifie le fichier, puis ouvre l'installeur.
  /// Un téléchargement déjà commencé pour la même version est repris, pas recommencé.
  static Stream<UpdateProgress> download(AppRelease rel) async* {
    final prefs = await SharedPreferences.getInstance();
    final urls = [rel.apkUrl!, if (rel.fallbackApkUrl != null) rel.fallbackApkUrl!];
    var attempt = 0;
    int? id;
    var url = urls.first;
    final saved = prefs.getString(_prefKey)?.split('|');
    if (saved != null && saved.length == 3 && saved[0] == rel.version) {
      id = int.tryParse(saved[1]);
      url = saved[2];
    }
    while (true) {
      if (id == null) {
        id = await _ch.invokeMethod<int>('start', {'url': url, 'file': 'AxisFree-${rel.version}.apk', 'title': 'Axis Free ${rel.version}'});
        await prefs.setString(_prefKey, '${rel.version}|$id|$url');
      }
      final q = Map<String, dynamic>.from(await _ch.invokeMethod<Map>('query', {'id': id}) ?? const {});
      final status = q['status'] as String? ?? 'missing';
      final bytes = (q['bytes'] as num?)?.toInt() ?? 0, total = (q['total'] as num?)?.toInt() ?? 0;
      switch (status) {
        case 'pending':
        case 'running':
          yield UpdateProgress('downloading', bytes: bytes, total: total);
        case 'waiting-network':
        case 'retrying':
          yield UpdateProgress(status, bytes: bytes, total: total);
        case 'done':
          yield UpdateProgress('verifying', bytes: total, total: total);
          // Somme de contrôle seulement pour le fichier qu'elle décrit (pas pour l'APK de secours).
          final sha = url == rel.apkUrl ? rel.apkSha256 : null;
          final r = await _ch.invokeMethod<String>('install', {'path': q['path'], 'sha256': sha});
          if (r == 'ok') {
            await prefs.remove(_prefKey);
            yield const UpdateProgress('installing');
            return;
          }
          if (r == 'permission') {
            yield const UpdateProgress('permission'); // le fichier reste prêt : « Installer » relance cette étape
            return;
          }
          id = null; // fichier abîmé ou disparu : on le retélécharge
          if (++attempt > 3) {
            await prefs.remove(_prefKey);
            yield const UpdateProgress('failed', error: 'Le fichier téléchargé est abîmé.');
            return;
          }
          continue;
        default: // échec ou téléchargement disparu : nouvelle tentative, puis l'APK de secours
          if (id != null) await _ch.invokeMethod('cancel', {'id': id}).catchError((_) => null);
          id = null;
          attempt++;
          if (attempt > 4) {
            await prefs.remove(_prefKey);
            yield const UpdateProgress('failed', error: 'Le téléchargement n’a pas abouti.');
            return;
          }
          if (attempt >= 2 && urls.length > 1) url = urls.last;
          yield UpdateProgress('retrying', bytes: bytes, total: total);
          await Future.delayed(Duration(seconds: 3 * attempt));
          continue;
      }
      await Future.delayed(const Duration(milliseconds: 700));
    }
  }

  /// Arrête et efface le téléchargement en cours.
  static Future<void> cancelDownload() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefKey)?.split('|');
    await prefs.remove(_prefKey);
    final id = saved != null && saved.length == 3 ? int.tryParse(saved[1]) : null;
    if (id != null) await _ch.invokeMethod('cancel', {'id': id}).catchError((_) => null);
  }

  /// Ancienne méthode (si le gestionnaire de téléchargements d'Android est indisponible).
  static Stream<OtaEvent> downloadWithOta(AppRelease rel) => OtaUpdate().execute(
        rel.apkUrl!,
        destinationFilename: 'AxisFree-${rel.version}.apk',
        sha256checksum: rel.apkSha256,
      );
}
