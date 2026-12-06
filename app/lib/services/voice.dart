import 'dart:async';
import 'dart:io' show File, Directory;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Résultat d'un enregistrement vocal.
class VoiceClip {
  final Uint8List bytes;
  final String name;
  final String mime;
  final int durationMs;
  VoiceClip(this.bytes, this.name, this.mime, this.durationMs);
}

/// Enregistrement des messages vocaux (micro), sur toutes les plateformes.
class VoiceRecorder {
  final _rec = AudioRecorder();
  String? _path;
  String _ext = 'm4a';
  String _mime = 'audio/mp4';
  DateTime? _startedAt;

  bool get recording => _startedAt != null;
  Duration get elapsed => _startedAt == null ? Duration.zero : DateTime.now().difference(_startedAt!);

  /// Démarre l'enregistrement. Renvoie false si le micro est refusé.
  Future<bool> start() async {
    if (!await _rec.hasPermission()) return false;
    // AAC (m4a) se lit partout, y compris sur iPhone ; sinon Opus (navigateurs), sinon WAV.
    var encoder = AudioEncoder.aacLc;
    _ext = 'm4a';
    _mime = 'audio/mp4';
    if (!await _rec.isEncoderSupported(encoder)) {
      if (await _rec.isEncoderSupported(AudioEncoder.opus)) {
        encoder = AudioEncoder.opus;
        _ext = kIsWeb ? 'webm' : 'ogg';
        _mime = kIsWeb ? 'audio/webm' : 'audio/ogg';
      } else {
        encoder = AudioEncoder.wav;
        _ext = 'wav';
        _mime = 'audio/wav';
      }
    }
    String path = '';
    if (!kIsWeb) {
      final dir = await getTemporaryDirectory();
      path = '${dir.path}/axis-vocal-${DateTime.now().millisecondsSinceEpoch}.$_ext';
    }
    _path = path;
    await _rec.start(
      RecordConfig(encoder: encoder, bitRate: 64000, sampleRate: 44100, numChannels: 1, echoCancel: true, noiseSuppress: true),
      path: path,
    );
    _startedAt = DateTime.now();
    return true;
  }

  /// Arrête et renvoie l'enregistrement (null si trop court ou vide).
  Future<VoiceClip?> stop() async {
    final ms = elapsed.inMilliseconds;
    _startedAt = null;
    final out = await _rec.stop();
    Uint8List? bytes;
    if (kIsWeb) {
      if (out != null) bytes = (await http.get(Uri.parse(out))).bodyBytes;
    } else {
      final f = File(out ?? _path!);
      if (await f.exists()) {
        bytes = await f.readAsBytes();
        await f.delete().catchError((_) => f);
      }
    }
    if (bytes == null || bytes.isEmpty || ms < 700) return null;
    final stamp = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final name = 'vocal-${stamp.year}${two(stamp.month)}${two(stamp.day)}-${two(stamp.hour)}${two(stamp.minute)}${two(stamp.second)}.$_ext';
    return VoiceClip(bytes, name, _mime, ms);
  }

  Future<void> cancel() async {
    _startedAt = null;
    await _rec.cancel();
  }

  Future<void> dispose() => _rec.dispose();
}

/// Lecteur unique : lancer un vocal arrête celui en cours.
class VoicePlayer {
  VoicePlayer._();
  static final instance = VoicePlayer._();

  final player = AudioPlayer(playerId: 'axis-voice');
  final current = ValueNotifier<String?>(null); // identifiant du message en lecture
  final rate = ValueNotifier<double>(1.0); // vitesse : 1×, 1,5×, 2×
  bool _configured = false;

  Future<void> play(String id, Uint8List bytes, String name, String? mime) async {
    if (!_configured) {
      _configured = true;
      player.onPlayerComplete.listen((_) => current.value = null);
      await player.setReleaseMode(ReleaseMode.stop);
    }
    await player.stop();
    pausedId = null;
    current.value = id;
    if (kIsWeb) {
      await player.play(BytesSource(bytes, mimeType: mime ?? _mimeFor(name)));
      await _applyRate();
    } else {
      final dir = Directory('${(await getTemporaryDirectory()).path}/axis-voice');
      await dir.create(recursive: true);
      final ext = name.contains('.') ? name.split('.').last : 'm4a';
      final f = File('${dir.path}/$id.$ext');
      if (!await f.exists()) await f.writeAsBytes(bytes, flush: true);
      await player.play(DeviceFileSource(f.path, mimeType: mime ?? _mimeFor(name)));
      await _applyRate();
    }
  }

  String? pausedId;

  Future<void> pause() async {
    await player.pause();
    pausedId = current.value;
    current.value = null;
  }

  Future<void> resume(String id) async {
    current.value = id;
    pausedId = null;
    await player.resume();
    await _applyRate();
  }

  /// Passe à la vitesse suivante : 1× → 1,5× → 2× → 1×.
  Future<void> cycleRate() async {
    rate.value = switch (rate.value) { 1.0 => 1.5, 1.5 => 2.0, _ => 1.0 };
    if (current.value != null) await _applyRate();
  }

  Future<void> _applyRate() async {
    try {
      await player.setPlaybackRate(rate.value);
    } catch (_) {} // vitesse non prise en charge sur cette plateforme
  }

  Future<void> seek(Duration d) => player.seek(d);

  static String _mimeFor(String name) => switch (name.split('.').last.toLowerCase()) {
        'm4a' || 'aac' || 'mp4' => 'audio/mp4',
        'webm' => 'audio/webm',
        'ogg' || 'opus' => 'audio/ogg',
        'wav' => 'audio/wav',
        'mp3' => 'audio/mpeg',
        _ => 'audio/mp4',
      };
}
