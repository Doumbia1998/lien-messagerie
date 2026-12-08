import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'types.dart';

export 'types.dart';

const _channel = MethodChannel('axis/story');

/// Montage vidéo disponible (Android seulement en dehors de la version web).
bool get canEditVideo => Platform.isAndroid;

int _seq = 0;

Future<File> _temp(Uint8List bytes, String name) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/story');
  await dir.create(recursive: true);
  final safe = name.replaceAll(RegExp(r'[^\w.\-]'), '_');
  final f = File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}-${_seq++}-$safe');
  await f.writeAsBytes(bytes, flush: true);
  return f;
}

/// Lecteur pour l'aperçu dans l'éditeur.
Future<VideoPlayerController> storyVideoController(Uint8List bytes, String name) async =>
    VideoPlayerController.file(await _temp(bytes, name));

/// Musique choisie, pour l'écouter dans l'éditeur.
Future<Source> storyAudioSource(Uint8List bytes, String name) async => DeviceFileSource((await _temp(bytes, name)).path);

/// Efface les fichiers temporaires de l'éditeur.
Future<void> clearStoryTemp() async {
  try {
    final dir = Directory('${(await getTemporaryDirectory()).path}/story');
    if (await dir.exists()) await dir.delete(recursive: true);
  } catch (_) {}
}

/// Monte la vidéo sur le téléphone (Media3 Transformer). [onProgress] reçoit 0..1.
Future<ExportedVideo> exportStoryVideo(VideoJob job, {void Function(double)? onProgress}) async {
  if (!canEditVideo) throw UnsupportedError('Montage vidéo indisponible sur cet appareil');
  final input = await _temp(job.video, job.name);
  final overlay = job.overlayPng == null ? null : await _temp(job.overlayPng!, 'overlay.png');
  final music = job.music == null ? null : await _temp(job.music!, job.musicName ?? 'musique.m4a');
  final out = '${input.parent.path}/axisfree-${DateTime.now().millisecondsSinceEpoch}.mp4';
  final timer = Timer.periodic(const Duration(milliseconds: 400), (_) async {
    try {
      final p = await _channel.invokeMethod<int>('progress');
      if (p != null && p >= 0) onProgress?.call(p / 100);
    } catch (_) {}
  });
  try {
    await _channel.invokeMethod<String>('exportVideo', {
      'input': input.path,
      'output': out,
      'startMs': job.startMs,
      'endMs': job.endMs,
      'overlay': overlay?.path,
      'music': music?.path,
      'keepSound': job.keepSound,
    });
  } on PlatformException catch (e) {
    throw Exception('Montage de la vidéo impossible : ${e.message ?? e.code}');
  } finally {
    timer.cancel();
  }
  final bytes = await File(out).readAsBytes();
  return ExportedVideo(bytes, out.split('/').last, 'video/mp4');
}

/// Enregistre dans la galerie du téléphone (album « Axis Free »). Renvoie false si impossible ici.
Future<bool> saveToGallery(Uint8List bytes, String name, String mime) async {
  if (!Platform.isAndroid) return false;
  final f = await _temp(bytes, name);
  try {
    return await _channel.invokeMethod<bool>('saveToGallery', {'path': f.path, 'name': name, 'mime': mime}) ?? false;
  } on PlatformException {
    return false;
  } finally {
    f.delete().catchError((_) => f);
  }
}

/// Rien à préparer hors du navigateur.
void primeStoryExport() {}
