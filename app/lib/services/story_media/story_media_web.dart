import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';
import 'package:web/web.dart' as web;

import 'types.dart';

export 'types.dart';

/// Côté le plus long de la vidéo produite dans le navigateur (au-delà, l'iPhone peine en direct).
const _maxSide = 1280;

final _urls = <String>[];

String _url(Uint8List bytes, String mime) {
  final u = web.URL.createObjectURL(web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mime)));
  _urls.add(u);
  return u;
}

String? _recorderMime() {
  if (!globalContext.has('MediaRecorder')) return null;
  for (final t in const ['video/mp4;codecs=avc1,mp4a', 'video/mp4', 'video/webm;codecs=vp8,opus', 'video/webm']) {
    try {
      if (web.MediaRecorder.isTypeSupported(t)) return t;
    } catch (_) {}
  }
  return null;
}

bool get canEditVideo => _recorderMime() != null;

Future<VideoPlayerController> storyVideoController(Uint8List bytes, String name) async =>
    VideoPlayerController.networkUrl(Uri.parse(_url(bytes, _videoMime(name))));

Future<Source> storyAudioSource(Uint8List bytes, String name) async => UrlSource(_url(bytes, _audioMime(name)));

Future<void> clearStoryTemp() async {
  for (final u in _urls) {
    web.URL.revokeObjectURL(u);
  }
  _urls.clear();
}

String _videoMime(String name) => switch (name.split('.').last.toLowerCase()) {
      'mov' => 'video/quicktime',
      'webm' => 'video/webm',
      _ => 'video/mp4',
    };

String _audioMime(String name) => switch (name.split('.').last.toLowerCase()) {
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'ogg' || 'opus' => 'audio/ogg',
      'aac' => 'audio/aac',
      _ => 'audio/mp4',
    };

web.AudioContext? _ctx;

/// À appeler pendant le toucher du bouton (avant toute attente) : Safari n'autorise le son
/// qu'au moment où l'utilisateur touche l'écran.
void primeStoryExport() {
  try {
    _ctx ??= web.AudioContext();
    if (_ctx!.state != 'running') _ctx!.resume();
  } catch (_) {}
}

Future<web.AudioBuffer?> _decode(web.AudioContext ctx, Uint8List bytes) async {
  try {
    // Copie : decodeAudioData détache le tampon qu'on lui donne.
    final copy = Uint8List.fromList(bytes);
    return await ctx.decodeAudioData(copy.buffer.toJS).toDart;
  } catch (_) {
    return null; // pas de piste son, ou format non lu par ce navigateur
  }
}

Future<void> _once(web.EventTarget t, String type, {Duration timeout = const Duration(seconds: 20)}) {
  final c = Completer<void>();
  late JSFunction fn;
  fn = ((web.Event _) {
    t.removeEventListener(type, fn);
    if (!c.isCompleted) c.complete();
  }).toJS;
  t.addEventListener(type, fn);
  return c.future.timeout(timeout);
}

/// Montage dans le navigateur : la vidéo est rejouée (sans son) dans un canvas avec le calque,
/// et enregistrée en direct avec le son mixé. Dure autant que l'extrait.
Future<ExportedVideo> exportStoryVideo(VideoJob job, {void Function(double)? onProgress}) async {
  final mime = _recorderMime();
  if (mime == null) throw UnsupportedError('Ce navigateur ne sait pas créer de vidéo');
  primeStoryExport();
  final ctx = _ctx!;
  if (ctx.state != 'running') {
    try {
      await ctx.resume().toDart.timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  final video = web.HTMLVideoElement()
    ..muted = true
    ..playsInline = true
    ..preload = 'auto'
    ..crossOrigin = 'anonymous';
  video.setAttribute('playsinline', '');
  final loaded = _once(video, 'loadeddata');
  video.src = _url(job.video, _videoMime(job.name));
  video.load();
  await loaded;

  final vw = video.videoWidth, vh = video.videoHeight;
  if (vw == 0 || vh == 0) throw Exception('Vidéo illisible');
  final k = math.min(1.0, _maxSide / math.max(vw, vh));
  // Dimensions paires : exigé par les encodeurs H.264.
  final w = ((vw * k) / 2).round() * 2, h = ((vh * k) / 2).round() * 2;

  final canvas = web.HTMLCanvasElement()
    ..width = w
    ..height = h;
  final g = canvas.getContext('2d') as web.CanvasRenderingContext2D;

  web.HTMLImageElement? overlay;
  if (job.overlayPng != null) {
    overlay = web.HTMLImageElement();
    final ok = _once(overlay, 'load');
    overlay.src = _url(job.overlayPng!, 'image/png');
    await ok;
  }

  final durationMs = (video.duration * 1000).round();
  final start = job.startMs.clamp(0, durationMs);
  final end = job.endMs <= 0 ? durationMs : job.endMs.clamp(start + 100, durationMs);

  // Son : piste d'origine et musique décodées puis mixées vers l'enregistreur.
  final dest = ctx.createMediaStreamDestination();
  final sources = <(web.AudioBufferSourceNode, double)>[];
  if (job.keepSound) {
    final b = await _decode(ctx, job.video);
    if (b != null) {
      final s = ctx.createBufferSource()..buffer = b;
      s.connect(dest);
      sources.add((s, start / 1000));
    }
  }
  if (job.music != null) {
    final b = await _decode(ctx, job.music!);
    if (b != null) {
      final gain = ctx.createGain()..gain.value = job.keepSound ? 0.7 : 1.0;
      gain.connect(dest);
      final s = ctx.createBufferSource()
        ..buffer = b
        ..loop = true;
      s.connect(gain);
      sources.add((s, 0));
    }
  }
  final stream = canvas.captureStream(30);
  if (sources.isNotEmpty) {
    for (final t in dest.stream.getAudioTracks().toDart) {
      stream.addTrack(t);
    }
  }

  final chunks = <web.Blob>[];
  final rec = web.MediaRecorder(stream, web.MediaRecorderOptions(mimeType: mime, videoBitsPerSecond: 4000000, audioBitsPerSecond: 128000));
  rec.ondataavailable = ((web.BlobEvent e) {
    if (e.data.size > 0) chunks.add(e.data);
  }).toJS;
  final stopped = Completer<void>();
  rec.onstop = ((web.Event _) {
    if (!stopped.isCompleted) stopped.complete();
  }).toJS;

  final seeked = _once(video, 'seeked');
  video.currentTime = start / 1000;
  await seeked;

  var done = false;
  void draw() {
    g.drawImage(video, 0, 0, w, h);
    if (overlay != null) g.drawImage(overlay, 0, 0, w, h);
  }

  void finish() {
    if (done) return;
    done = true;
    draw();
    for (final (s, _) in sources) {
      try {
        s.stop();
      } catch (_) {}
    }
    video.pause();
    if (rec.state != 'inactive') rec.stop();
  }

  void tick(JSNumber _) {
    if (done) return;
    draw();
    final t = video.currentTime * 1000;
    onProgress?.call(((t - start) / (end - start)).clamp(0, 1).toDouble());
    if (t >= end || video.ended) {
      finish();
    } else {
      web.window.requestAnimationFrame(tick.toJS);
    }
  }

  draw();
  rec.start(500);
  final playing = _once(video, 'playing', timeout: const Duration(seconds: 10));
  await video.play().toDart;
  await playing.catchError((_) {});
  final now = ctx.currentTime;
  for (final (s, offset) in sources) {
    s.start(now, offset);
  }
  video.addEventListener('ended', ((web.Event _) => finish()).toJS);
  web.window.requestAnimationFrame(tick.toJS);

  // Garde-fou si l'onglet est mis en pause par le système.
  final limit = Duration(milliseconds: (end - start) * 3 + 15000);
  await stopped.future.timeout(limit, onTimeout: () {
    finish();
    return stopped.future.timeout(const Duration(seconds: 5));
  });

  final blob = web.Blob(chunks.toJS, web.BlobPropertyBag(type: mime.split(';').first));
  final buf = await blob.arrayBuffer().toDart;
  final bytes = buf.toDart.asUint8List();
  for (final t in stream.getTracks().toDart) {
    t.stop();
  }
  video.removeAttribute('src');
  video.load();
  if (bytes.isEmpty) throw Exception('La vidéo n’a pas pu être créée');
  final ext = mime.contains('webm') ? 'webm' : 'mp4';
  if (kDebugMode) debugPrint('Montage web : ${bytes.length} octets ($mime)');
  return ExportedVideo(bytes, 'axisfree-${DateTime.now().millisecondsSinceEpoch}.$ext', mime.split(';').first);
}

/// Pas de galerie accessible depuis le navigateur : on passe par le partage.
Future<bool> saveToGallery(Uint8List bytes, String name, String mime) async => false;
