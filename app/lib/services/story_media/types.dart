import 'dart:typed_data';

/// Vidéo produite par le montage.
class ExportedVideo {
  final Uint8List bytes;
  final String name;
  final String mime;
  const ExportedVideo(this.bytes, this.name, this.mime);
}

/// Montage demandé : extrait [startMs]..[endMs] de [video], calque PNG transparent [overlayPng]
/// posé sur toute l'image, musique [music] (en boucle sur la durée), son d'origine gardé ou non.
class VideoJob {
  final Uint8List video;
  final String name;
  final int startMs;
  final int endMs;
  final Uint8List? overlayPng;
  final Uint8List? music;
  final String? musicName;
  final bool keepSound;
  const VideoJob({
    required this.video,
    required this.name,
    required this.startMs,
    required this.endMs,
    this.overlayPng,
    this.music,
    this.musicName,
    this.keepSound = true,
  });
}
