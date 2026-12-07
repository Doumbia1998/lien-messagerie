import 'dart:async';
import 'dart:io' show File, Directory;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'loud_audio.dart';
import 'loud_audio_player.dart';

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
      // Gain automatique : la voix est remise à un bon niveau même si on parle loin du micro.
      // Pas d'annulation d'écho (inutile pour un vocal) : sur iPhone elle baisse fortement le niveau.
      RecordConfig(encoder: encoder, bitRate: 96000, sampleRate: 44100, numChannels: 1, autoGain: true, echoCancel: false, noiseSuppress: true),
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
/// Sur le web (iPhone), le son passe par un amplificateur ; sur Android, il sort au volume média.
class VoicePlayer {
  VoicePlayer._();
  static final instance = VoicePlayer._();

  final player = AudioPlayer(playerId: 'axis-voice');
  final LoudPlayer? _loud = createLoudPlayer();
  bool _usingLoud = false;
  final current = ValueNotifier<String?>(null); // identifiant du message en lecture
  final rate = ValueNotifier<double>(1.0); // vitesse : 1×, 1,5×, 2×
  bool _configured = false;
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();

  Stream<Duration> get onPositionChanged => _pos.stream;
  Stream<Duration> get onDurationChanged => _dur.stream;

  /// À appeler dès le toucher sur « lecture » : le navigateur n'autorise le son qu'à ce moment-là.
  void prepare() => unlockLoudAudio();

  Future<void> _configure() async {
    if (_configured) return;
    _configured = true;
    player.onPlayerComplete.listen((_) => current.value = null);
    player.onPositionChanged.listen((p) {
      if (!_usingLoud) _pos.add(p);
    });
    player.onDurationChanged.listen((d) {
      if (!_usingLoud) _dur.add(d);
    });
    final loud = _loud;
    if (loud != null) {
      loud.onComplete.listen((_) => current.value = null);
      loud.onPosition.listen((p) {
        if (_usingLoud) _pos.add(p);
      });
      loud.onDuration.listen((d) {
        if (_usingLoud) _dur.add(d);
      });
    }
    await player.setReleaseMode(ReleaseMode.stop);
    if (!kIsWeb) {
      // Haut-parleur au volume média, même juste après un appel ou un enregistrement
      // (sinon le son peut rester sur l'écouteur, très bas).
      try {
        await player.setAudioContext(AudioContext(
          android: const AudioContextAndroid(
            isSpeakerphoneOn: false,
            audioMode: AndroidAudioMode.normal,
            contentType: AndroidContentType.speech,
            usageType: AndroidUsageType.media,
            audioFocus: AndroidAudioFocus.gainTransient,
          ),
          iOS: AudioContextIOS(category: AVAudioSessionCategory.playback),
        ));
      } catch (e) {
        debugPrint('Réglage audio du lecteur : $e');
      }
    }
  }

  Future<void> play(String id, Uint8List bytes, String name, String? mime) async {
    await _configure();
    await _stopAll();
    pausedId = null;
    current.value = id;
    final type = mime ?? _mimeFor(name);
    final loud = _loud;
    if (loud != null) {
      try {
        _usingLoud = await loud.play(bytes, type, rate.value);
      } catch (e) {
        debugPrint('Lecture amplifiée impossible : $e');
        await loud.stop();
        _usingLoud = false;
      }
      if (_usingLoud) return;
    }
    if (kIsWeb) {
      await player.play(BytesSource(bytes, mimeType: type), volume: 1);
      await _applyRate();
    } else {
      final dir = Directory('${(await getTemporaryDirectory()).path}/axis-voice');
      await dir.create(recursive: true);
      final ext = name.contains('.') ? name.split('.').last : 'm4a';
      final f = File('${dir.path}/$id.$ext');
      if (!await f.exists()) await f.writeAsBytes(bytes, flush: true);
      await player.play(DeviceFileSource(f.path, mimeType: type), volume: 1);
      await _applyRate();
    }
  }

  Future<void> _stopAll() async {
    await player.stop();
    await _loud?.stop();
    _usingLoud = false;
  }

  String? pausedId;

  Future<void> pause() async {
    if (_usingLoud) {
      await _loud!.pause();
    } else {
      await player.pause();
    }
    pausedId = current.value;
    current.value = null;
  }

  Future<void> resume(String id) async {
    current.value = id;
    pausedId = null;
    if (_usingLoud) {
      await _loud!.resume();
    } else {
      await player.resume();
      await _applyRate();
    }
  }

  /// Passe à la vitesse suivante : 1× → 1,5× → 2× → 1×.
  Future<void> cycleRate() async {
    rate.value = switch (rate.value) { 1.0 => 1.5, 1.5 => 2.0, _ => 1.0 };
    if (current.value != null) await _applyRate();
  }

  Future<void> _applyRate() async {
    try {
      if (_usingLoud) {
        await _loud!.setRate(rate.value);
      } else {
        await player.setPlaybackRate(rate.value);
      }
    } catch (_) {} // vitesse non prise en charge sur cette plateforme
  }

  Future<void> seek(Duration d) => _usingLoud ? _loud!.seek(d) : player.seek(d);

  static String _mimeFor(String name) => switch (name.split('.').last.toLowerCase()) {
        'm4a' || 'aac' || 'mp4' => 'audio/mp4',
        'webm' => 'audio/webm',
        'ogg' || 'opus' => 'audio/ogg',
        'wav' => 'audio/wav',
        'mp3' => 'audio/mpeg',
        _ => 'audio/mp4',
      };
}
