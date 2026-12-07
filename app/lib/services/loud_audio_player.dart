import 'dart:async';
import 'dart:typed_data';

/// Lecteur de vocal amplifié (version web uniquement).
abstract class LoudPlayer {
  Stream<Duration> get onPosition;
  Stream<Duration> get onDuration;
  Stream<void> get onComplete;

  /// Lance la lecture. Renvoie false si l'amplificateur n'est pas disponible (lecture classique alors).
  Future<bool> play(Uint8List bytes, String mime, double rate);
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> seek(Duration d);
  Future<void> setRate(double rate);
}
