import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';

/// Cache des pièces jointes déjà déchiffrées :
/// - en mémoire (les plus récentes, taille limitée) pour un défilement instantané ;
/// - sur le disque, dans le dossier privé de l'appli, pour ne plus rien retélécharger
///   ni redéchiffrer après un redémarrage (comme WhatsApp).
/// Les fichiers restent sur l'appareil ; le serveur ne voit toujours que des données chiffrées.
class MediaCache {
  static const _memoryLimit = 80 * 1024 * 1024; // 80 Mo en mémoire vive
  static const _diskLimit = 500 * 1024 * 1024; // 500 Mo sur le disque, les plus anciens partent d'abord

  final _memory = <String, Uint8List>{}; // garde l'ordre d'insertion : le premier est le plus ancien
  int _memoryBytes = 0;
  Future<Directory?>? _dir;

  Future<Directory?> _folder() => _dir ??= () async {
        if (kIsWeb) return null;
        try {
          final d = Directory('${(await getApplicationCacheDirectory()).path}/axis-media');
          await d.create(recursive: true);
          unawaited(_prune(d)); // en arrière-plan
          return d;
        } catch (_) {
          return null;
        }
      }();

  String _safe(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');

  /// Lecture instantanée, sans attendre (mémoire seulement).
  Uint8List? peek(String id) {
    final b = _memory.remove(id);
    if (b != null) _memory[id] = b; // remis en tête : récemment utilisé
    return b;
  }

  Future<Uint8List?> get(String id) async {
    final hit = peek(id);
    if (hit != null) return hit;
    final d = await _folder();
    if (d == null) return null;
    try {
      final f = File('${d.path}/${_safe(id)}');
      if (!await f.exists()) return null;
      final b = await f.readAsBytes();
      _remember(id, b);
      unawaited(f.setLastModified(DateTime.now()).catchError((_) {}));
      return b;
    } catch (_) {
      return null;
    }
  }

  Future<void> put(String id, Uint8List bytes) async {
    _remember(id, bytes);
    final d = await _folder();
    if (d == null) return;
    try {
      final tmp = File('${d.path}/${_safe(id)}.part');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename('${d.path}/${_safe(id)}');
    } catch (_) {}
  }

  void _remember(String id, Uint8List b) {
    final old = _memory.remove(id);
    if (old != null) _memoryBytes -= old.length;
    if (b.length > _memoryLimit ~/ 4) return; // très gros fichier : disque seulement
    _memory[id] = b;
    _memoryBytes += b.length;
    while (_memoryBytes > _memoryLimit && _memory.isNotEmpty) {
      final first = _memory.keys.first;
      _memoryBytes -= _memory.remove(first)!.length;
    }
  }

  Future<void> _prune(Directory d) async {
    try {
      final files = <(File, FileStat)>[];
      var total = 0;
      await for (final e in d.list()) {
        if (e is! File) continue;
        final st = await e.stat();
        files.add((e, st));
        total += st.size;
      }
      if (total <= _diskLimit) return;
      files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final (f, st) in files) {
        if (total <= _diskLimit * 0.8) break;
        await f.delete();
        total -= st.size;
      }
    } catch (_) {}
  }

  /// Efface tout (déconnexion avec effacement de l'historique).
  Future<void> clear() async {
    _memory.clear();
    _memoryBytes = 0;
    final d = await _folder();
    try {
      if (d != null && await d.exists()) {
        await d.delete(recursive: true);
        await d.create(recursive: true);
      }
    } catch (_) {}
  }
}
