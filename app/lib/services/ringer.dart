import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// Sonnerie des appels entrants et tonalité d'attente des appels sortants.
class Ringer {
  AudioPlayer? _player;
  String? _playing;

  Future<void> _play(String asset, AndroidUsageType usage, {bool inCall = false, bool speaker = false}) async {
    if (_playing == asset) return;
    await stop();
    try {
      final p = AudioPlayer();
      _player = p;
      _playing = asset;
      await p.setAudioContext(AudioContext(
        android: AudioContextAndroid(
          usageType: usage,
          contentType: AndroidContentType.sonification,
          audioFocus: AndroidAudioFocus.gainTransientMayDuck,
          // Réglages globaux d'Android : la tonalité ne doit pas défaire ceux de l'appel en cours.
          audioMode: inCall ? AndroidAudioMode.inCommunication : AndroidAudioMode.normal,
          isSpeakerphoneOn: speaker,
        ),
        iOS: AudioContextIOS(category: AVAudioSessionCategory.playback, options: const {AVAudioSessionOptions.mixWithOthers}),
      ));
      await p.setReleaseMode(ReleaseMode.loop);
      await p.play(AssetSource(asset), volume: 1);
    } catch (e) {
      debugPrint('Sonnerie impossible : $e');
    }
  }

  /// Appel entrant : sonnerie forte, en boucle.
  Future<void> ring() => _play('sounds/ringtone.wav', AndroidUsageType.notificationRingtone);

  /// Appel sortant : tonalité « ça sonne chez l'autre ».
  Future<void> ringback({required bool speaker}) =>
      _play('sounds/ringback.wav', AndroidUsageType.voiceCommunicationSignalling, inCall: true, speaker: speaker);

  Future<void> stop() async {
    final p = _player;
    _player = null;
    _playing = null;
    if (p == null) return;
    try {
      await p.stop();
      await p.dispose();
    } catch (_) {}
  }
}
