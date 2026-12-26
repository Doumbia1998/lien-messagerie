import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'loud_audio_player.dart';

/// Gain appliqué avant le limiteur : environ +8 dB.
const double _voiceGain = 2.5;
const double _callGain = 2.5;

web.AudioContext? _ctx;

void unlockLoudAudio() {
  try {
    _ctx ??= web.AudioContext();
    if (_ctx!.state != 'running') _ctx!.resume();
  } catch (e) {
    debugPrint('Amplificateur audio indisponible : $e');
  }
}

bool get _ready => _ctx != null && _ctx!.state == 'running';

/// Chaîne gain → limiteur → haut-parleur. Le limiteur évite la saturation des voix déjà fortes.
web.AudioNode _chain(double gain) {
  final ctx = _ctx!;
  final g = ctx.createGain()..gain.value = gain;
  final lim = ctx.createDynamicsCompressor();
  lim.threshold.value = -14;
  lim.knee.value = 8;
  lim.ratio.value = 20;
  lim.attack.value = 0.003;
  lim.release.value = 0.25;
  g.connect(lim);
  lim.connect(ctx.destination);
  return g;
}

/// iPhone : « playback » fait sortir le vocal au volume média (et malgré le bouton silencieux).
/// On revient à « auto » ensuite pour que le micro (vocaux, appels) fonctionne normalement.
void _audioSession(String type) {
  try {
    final s = web.window.navigator.getProperty<JSObject?>('audioSession'.toJS);
    s?.setProperty('type'.toJS, type.toJS);
  } catch (_) {}
}

LoudPlayer? createLoudPlayer() => _WebLoudPlayer();

class _WebLoudPlayer implements LoudPlayer {
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _done = StreamController<void>.broadcast();
  web.HTMLAudioElement? _el;
  web.AudioNode? _src;
  web.AudioNode? _out;
  String? _url;
  Timer? _tick;
  final _subs = <StreamSubscription>[];

  @override
  Stream<Duration> get onPosition => _pos.stream;
  @override
  Stream<Duration> get onDuration => _dur.stream;
  @override
  Stream<void> get onComplete => _done.stream;

  static Duration _secs(num s) => s.isFinite ? Duration(milliseconds: (s * 1000).round()) : Duration.zero;

  @override
  Future<bool> play(Uint8List bytes, String mime, double rate) async {
    await stop();
    if (!_ready) return false;
    final ctx = _ctx!;
    final url = web.URL.createObjectURL(web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mime)));
    final el = web.HTMLAudioElement()
      ..preload = 'auto'
      ..src = url;
    el.setAttribute('playsinline', '');
    _url = url;
    _el = el;
    _subs.add(el.onEnded.listen((_) {
      _tick?.cancel();
      _audioSession('auto');
      _done.add(null);
    }));
    _subs.add(el.onDurationChange.listen((_) {
      final d = _secs(el.duration);
      if (d > Duration.zero) _dur.add(d);
    }));
    try {
      _src = ctx.createMediaElementSource(el);
      _out = _chain(_voiceGain);
      _src!.connect(_out!);
    } catch (e) {
      debugPrint('Amplificateur du vocal indisponible : $e');
      await stop();
      return false;
    }
    _audioSession('playback');
    el.playbackRate = rate;
    await el.play().toDart;
    _startTick();
    return true;
  }

  void _startTick() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final el = _el;
      if (el != null) _pos.add(_secs(el.currentTime));
    });
  }

  @override
  Future<void> pause() async {
    _el?.pause();
    _tick?.cancel();
    _audioSession('auto');
  }

  @override
  Future<void> resume() async {
    final el = _el;
    if (el == null) return;
    unlockLoudAudio();
    _audioSession('playback');
    await el.play().toDart;
    _startTick();
  }

  @override
  Future<void> stop() async {
    _tick?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    final el = _el;
    _el = null;
    if (el != null) {
      el.pause();
      el.removeAttribute('src');
      el.load();
    }
    try {
      _src?.disconnect();
      _out?.disconnect();
    } catch (_) {}
    _src = null;
    _out = null;
    if (_url != null) web.URL.revokeObjectURL(_url!);
    _url = null;
    _audioSession('auto');
  }

  @override
  Future<void> seek(Duration d) async {
    final el = _el;
    if (el == null) return;
    el.currentTime = d.inMilliseconds / 1000;
    _pos.add(d);
  }

  @override
  Future<void> setRate(double rate) async => _el?.playbackRate = rate;
}

web.AudioNode? _callSrc;
web.AudioNode? _callOut;
void Function()? _callLost;

bool boostCallAudio(Object stream, {void Function()? onLost}) {
  stopCallBoost();
  if (!_ready) return false;
  try {
    final js = (stream as dynamic).jsStream as web.MediaStream;
    if (js.getAudioTracks().toDart.isEmpty) return false;
    final ctx = _ctx!;
    _callSrc = ctx.createMediaStreamSource(js);
    _callOut = _chain(_callGain);
    _callSrc!.connect(_callOut!);
    _callLost = onLost;
    // Si l'iPhone interrompt le moteur audio, on rend la main à la sortie normale : jamais de silence.
    ctx.onstatechange = (web.Event _) {
      if (_callSrc != null && ctx.state != 'running') {
        final lost = _callLost;
        stopCallBoost();
        lost?.call();
      }
    }.toJS;
    return true;
  } catch (e) {
    debugPrint('Amplificateur d’appel indisponible : $e');
    stopCallBoost();
    return false;
  }
}

void stopCallBoost() {
  try {
    _callSrc?.disconnect();
    _callOut?.disconnect();
  } catch (_) {}
  _callSrc = null;
  _callOut = null;
  _callLost = null;
}

// ---------- haut-parleur / écouteur (version web sur téléphone) ----------

bool get speakerChoiceOnWeb {
  final nav = web.window.navigator;
  final ua = nav.userAgent;
  if (RegExp(r'iPhone|iPad|iPod|Android', caseSensitive: false).hasMatch(ua)) return true;
  return ua.contains('Macintosh') && nav.maxTouchPoints > 1; // iPad qui se présente comme un Mac
}

List<web.MediaDeviceInfo> _outputs = const [];
bool _watchingOutputs = false;

/// La liste est lue à l'avance : le changement de sortie doit partir tout de suite après le toucher,
/// sinon Safari le refuse (« geste de l'utilisateur requis »).
Future<void> prepareAudioOutputs() async {
  try {
    final md = web.window.navigator.mediaDevices;
    final all = (await md.enumerateDevices().toDart).toDart;
    _outputs = all.where((d) => d.kind == 'audiooutput').toList();
    if (!_watchingOutputs) {
      _watchingOutputs = true;
      md.ondevicechange = (web.Event _) {
        prepareAudioOutputs();
      }.toJS;
    }
  } catch (e) {
    debugPrint('Sorties audio : $e');
  }
}

final _speakerName = RegExp(r'speaker|haut.?parleur|altavoz|lautsprecher|alto.?falante|altoparlante', caseSensitive: false);
final _earpieceName =
    RegExp(r'receiver|r[ée]cepteur|[ée]couteur|earpiece|auricular|h[öo]rer|iphone|ipad|t[ée]l[ée]phone', caseSensitive: false);
final _otherName = RegExp(r'headphone|headset|casque|bluetooth|airpods|airplay|usb|hdmi|\bcar\b|voiture', caseSensitive: false);

String? audioOutputFor(bool speaker) {
  // Le casque ou les écouteurs Bluetooth ne sont ni l'un ni l'autre : on cherche les sorties du téléphone lui-même.
  for (final d in _outputs) {
    final name = d.label;
    if (name.isEmpty || d.deviceId.isEmpty || d.deviceId == 'default') continue;
    if (_otherName.hasMatch(name)) continue;
    final isSpeaker = _speakerName.hasMatch(name);
    if (speaker ? isSpeaker : (!isSpeaker && _earpieceName.hasMatch(name))) return d.deviceId;
  }
  return null;
}

// ---------- écran allumé pendant l'appel ----------

web.WakeLockSentinel? _screenLock;
bool _wantScreen = false;
bool _watchingPage = false;

/// Quand l'iPhone se verrouille tout seul, Safari suspend la page et l'appel se coupe : on garde l'écran allumé.
/// Le navigateur retire ce verrou si on change d'appli ; on le redemande au retour.
Future<void> keepScreenOn(bool on) async {
  _wantScreen = on;
  if (!on) {
    final lock = _screenLock;
    _screenLock = null;
    try {
      await lock?.release().toDart;
    } catch (_) {}
    return;
  }
  if (!_watchingPage) {
    _watchingPage = true;
    web.document.addEventListener('visibilitychange', ((web.Event _) {
      if (_wantScreen && web.document.visibilityState == 'visible') keepScreenOn(true);
    }).toJS);
  }
  try {
    // Absent des iPhone avant iOS 16.4.
    if (!web.window.navigator.has('wakeLock')) return;
    final lock = await web.window.navigator.wakeLock.request('screen').toDart;
    if (!_wantScreen) {
      await lock.release().toDart; // appel fini entre-temps
      return;
    }
    _screenLock = lock;
  } catch (e) {
    debugPrint('Écran allumé : $e');
  }
}
