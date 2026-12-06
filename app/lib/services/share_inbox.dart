import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Fichiers partagés vers l'appli depuis une autre appli (Android, menu « Partager »).
class ShareInbox {
  static const _ch = MethodChannel('axis/share');
  static final _events = StreamController<void>.broadcast();
  static bool _init = false;

  /// Prévient quand un nouveau partage arrive alors que l'appli est déjà ouverte.
  static Stream<void> get onShared {
    if (!_init && !kIsWeb && Platform.isAndroid) {
      _init = true;
      _ch.setMethodCallHandler((call) async {
        if (call.method == 'shared') _events.add(null);
      });
    }
    return _events.stream;
  }

  /// Récupère (et vide) les fichiers en attente : (nom, contenu).
  static Future<List<(String, Uint8List)>> take() async {
    if (kIsWeb || !Platform.isAndroid) return const [];
    final raw = await _ch.invokeMethod<List<dynamic>>('take') ?? const [];
    final out = <(String, Uint8List)>[];
    for (final e in raw) {
      final m = Map<String, dynamic>.from(e as Map);
      final f = File(m['path'] as String);
      try {
        out.add((m['name'] as String, await f.readAsBytes()));
      } catch (_) {}
      try {
        await f.delete();
      } catch (_) {}
    }
    return out;
  }
}
