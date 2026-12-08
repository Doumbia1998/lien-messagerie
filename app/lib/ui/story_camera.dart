// Caméra plein écran de la Story : photo (toucher), vidéo (appui long, ou mode Vidéo),
// caméra avant ou arrière, flash, retardateur, repères et zoom à deux doigts.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../services/story_edit.dart' show videoExtFor;
import 'scope.dart';
import 'story_editor.dart';

/// Durée maximale d'une vidéo filmée pour la Story.
const storyMaxRecord = Duration(seconds: 60);

/// Taille maximale d'un fichier choisi dans la galerie.
const storyMaxPick = 150 * 1024 * 1024;

/// Ouvre la caméra de la Story. Renvoie « text » si la personne a choisi une story texte.
Future<String?> openStoryCamera(BuildContext context) =>
    Navigator.push<String>(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => const StoryCameraScreen()));

/// Choisit une photo ou une vidéo dans la galerie puis ouvre l'éditeur.
/// Avec [replace], l'éditeur remplace l'écran actuel (la caméra).
Future<void> pickStoryMedia(BuildContext context, {bool replace = false}) async {
  final picked = await FilePicker.pickFiles(type: FileType.media);
  if (picked.isEmpty || !context.mounted) return;
  final f = picked.first;
  final size = await f.length();
  if (size != null && size > storyMaxPick) {
    if (context.mounted) showError(context, 'Fichier trop volumineux (150 Mo maximum)');
    return;
  }
  final bytes = await f.readAsBytes();
  if (!context.mounted) return;
  final ext = f.name.split('.').last.toLowerCase();
  final isVideo = const {'mp4', 'mov', 'webm', 'mkv', '3gp', 'm4v'}.contains(ext);
  final route = MaterialPageRoute<void>(builder: (_) => StoryEditorScreen(bytes: bytes, name: f.name, isVideo: isVideo));
  if (replace) {
    await Navigator.pushReplacement(context, route);
  } else {
    await Navigator.push(context, route);
  }
}

class StoryCameraScreen extends StatefulWidget {
  const StoryCameraScreen({super.key});
  @override
  State<StoryCameraScreen> createState() => _StoryCameraScreenState();
}

enum _Mode { photo, video }

class _StoryCameraScreenState extends State<StoryCameraScreen> with WidgetsBindingObserver {
  List<CameraDescription> _cams = [];
  int _camIndex = 0;
  CameraController? _c;
  Object? _error;
  bool _starting = false;

  FlashMode _flash = FlashMode.off;
  bool _flashSupported = true;
  int _timer = 0; // secondes : 0, 3 ou 10
  bool _grid = false;
  _Mode _mode = _Mode.photo;

  int? _countdown;
  Timer? _countdownTimer;
  bool _recording = false;
  DateTime? _recStart;
  Timer? _recTicker;
  bool _whiteScreen = false; // flash de l'écran pour les selfies
  bool _busy = false;

  double _zoom = 1, _zoomBase = 1, _zoomMin = 1, _zoomMax = 1;

  bool get _front => _cams.isNotEmpty && _cams[_camIndex].lensDirection == CameraLensDirection.front;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdownTimer?.cancel();
    _recTicker?.cancel();
    _c?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    final c = _c;
    if (s == AppLifecycleState.inactive || s == AppLifecycleState.paused) {
      if (c == null || _busy) return;
      _c = null;
      _recTicker?.cancel();
      _recording = false;
      c.dispose();
      if (mounted) setState(() {});
    } else if (s == AppLifecycleState.resumed && _c == null && _cams.isNotEmpty) {
      _start();
    }
  }

  Future<void> _init() async {
    try {
      _cams = await availableCameras();
      if (_cams.isEmpty) throw Exception('Aucune caméra sur cet appareil');
      final back = _cams.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
      _camIndex = back < 0 ? 0 : back;
      await _start();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _start() async {
    if (_starting) return;
    _starting = true;
    final old = _c;
    _c = null;
    if (mounted) setState(() {});
    await old?.dispose();
    final c = CameraController(_cams[_camIndex], ResolutionPreset.high, enableAudio: true, videoBitrate: 4000000);
    try {
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      try {
        _zoomMin = await c.getMinZoomLevel();
        _zoomMax = math.min(8, await c.getMaxZoomLevel());
      } catch (_) {
        _zoomMin = _zoomMax = 1;
      }
      _zoom = _zoomMin;
      _flashSupported = true;
      if (!_front) {
        try {
          await c.setFlashMode(_flash);
        } catch (_) {
          _flashSupported = false;
        }
      } else {
        try {
          await c.setFlashMode(FlashMode.off);
        } catch (_) {}
      }
      setState(() {
        _c = c;
        _error = null;
      });
    } catch (e) {
      await c.dispose();
      if (mounted) setState(() => _error = e);
    } finally {
      _starting = false;
    }
  }

  void _flip() {
    if (_cams.length < 2 || _recording || _countdown != null) return;
    final dir = _cams[_camIndex].lensDirection;
    final other = _cams.indexWhere((c) => c.lensDirection != dir);
    _camIndex = other < 0 ? (_camIndex + 1) % _cams.length : other;
    _start();
  }

  Future<void> _cycleFlash() async {
    final next = switch (_flash) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.always,
      _ => FlashMode.off,
    };
    setState(() => _flash = next);
    if (_front) return; // selfie : l'écran s'allume en blanc au moment de la photo
    try {
      await _c?.setFlashMode(next);
    } catch (_) {
      if (mounted) setState(() => _flashSupported = false);
    }
  }

  // ---------- prise de vue ----------

  /// Lance [action] tout de suite, ou après le compte à rebours du retardateur.
  void _withTimer(Future<void> Function() action) {
    if (_timer == 0) {
      action();
      return;
    }
    setState(() => _countdown = _timer);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      final n = (_countdown ?? 1) - 1;
      if (n <= 0) {
        t.cancel();
        setState(() => _countdown = null);
        action();
      } else {
        HapticFeedback.selectionClick();
        setState(() => _countdown = n);
      }
    });
  }

  void _cancelCountdown() {
    _countdownTimer?.cancel();
    setState(() => _countdown = null);
  }

  Future<void> _takePhoto() async {
    final c = _c;
    if (c == null || _busy || c.value.isTakingPicture) return;
    setState(() => _busy = true);
    final screenFlash = _front && _flash != FlashMode.off;
    try {
      if (screenFlash) {
        setState(() => _whiteScreen = true);
        await Future.delayed(const Duration(milliseconds: 350));
      }
      final file = await c.takePicture();
      if (screenFlash && mounted) setState(() => _whiteScreen = false);
      final bytes = await file.readAsBytes();
      _openEditor(bytes, 'photo-${DateTime.now().millisecondsSinceEpoch}.jpg', false);
    } catch (e) {
      if (mounted) {
        setState(() => _whiteScreen = false);
        showError(context, 'Photo impossible : $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startRecording() async {
    final c = _c;
    if (c == null || _recording || _busy) return;
    try {
      if (!_front && _flash == FlashMode.always) {
        try {
          await c.setFlashMode(FlashMode.torch);
        } catch (_) {}
      }
      await c.startVideoRecording();
      HapticFeedback.mediumImpact();
      setState(() {
        _recording = true;
        _recStart = DateTime.now();
      });
      _recTicker = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!mounted) return;
        if (DateTime.now().difference(_recStart!) >= storyMaxRecord) {
          _stopRecording();
        } else {
          setState(() {});
        }
      });
    } catch (e) {
      if (mounted) showError(context, 'Vidéo impossible : $e');
    }
  }

  Future<void> _stopRecording() async {
    final c = _c;
    if (c == null || !_recording) return;
    _recTicker?.cancel();
    setState(() {
      _recording = false;
      _busy = true;
    });
    try {
      final file = await c.stopVideoRecording();
      if (!_front && _flash == FlashMode.always) {
        try {
          await c.setFlashMode(_flash);
        } catch (_) {}
      }
      final bytes = await file.readAsBytes();
      final ext = kIsWeb ? videoExtFor(file.mimeType) : (file.name.contains('.') ? file.name.split('.').last : 'mp4');
      _openEditor(bytes, 'video-${DateTime.now().millisecondsSinceEpoch}.$ext', true);
    } catch (e) {
      if (mounted) showError(context, 'Vidéo impossible : $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openEditor(Uint8List bytes, String name, bool isVideo) {
    if (!mounted) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => StoryEditorScreen(bytes: bytes, name: name, isVideo: isVideo)));
  }

  void _onShutterTap() {
    if (_countdown != null) return _cancelCountdown();
    if (_recording) {
      _stopRecording();
      return;
    }
    _withTimer(_mode == _Mode.photo ? _takePhoto : _startRecording);
  }

  // ---------- affichage ----------

  Widget _preview() {
    final c = _c;
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.no_photography_outlined, color: Colors.white70, size: 48),
            const SizedBox(height: 12),
            const Text('Caméra indisponible.\nAutorise l’accès à la caméra et au micro pour Axis Free, ou choisis une photo dans ta galerie.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
            const SizedBox(height: 16),
            FilledButton.icon(
                onPressed: () => pickStoryMedia(context, replace: true),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Ouvrir la galerie')),
            TextButton(onPressed: _init, child: const Text('Réessayer')),
          ]),
        ),
      );
    }
    if (c == null || !c.value.isInitialized) return const Center(child: CircularProgressIndicator(color: Colors.white));
    final ps = c.value.previewSize;
    return LayoutBuilder(builder: (context, box) {
      var pw = ps?.width ?? box.maxWidth, ph = ps?.height ?? box.maxHeight;
      // Sur téléphone, la taille est donnée « couchée » : on la redresse en portrait.
      final portrait = box.maxHeight >= box.maxWidth;
      if (!kIsWeb && portrait && pw > ph) (pw, ph) = (ph, pw);
      return ClipRect(
        child: OverflowBox(
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(width: pw, height: ph, child: CameraPreview(c)),
          ),
        ),
      );
    });
  }

  Widget _sideButton(IconData icon, String label, VoidCallback? onTap, {bool active = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Column(children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: active ? brandSeed : Colors.black38, shape: BoxShape.circle),
                child: Icon(icon, color: Colors.white, size: 22),
              ),
              const SizedBox(height: 3),
              Text(label,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600, shadows: [Shadow(blurRadius: 4, color: Colors.black54)])),
            ]),
          ),
        ),
      );

  Widget _shutter() {
    final rec = _recording;
    final elapsed = rec && _recStart != null ? DateTime.now().difference(_recStart!) : Duration.zero;
    final progress = (elapsed.inMilliseconds / storyMaxRecord.inMilliseconds).clamp(0.0, 1.0);
    return GestureDetector(
      onTap: _onShutterTap,
      onLongPressStart: _mode == _Mode.photo && _countdown == null ? (_) => _startRecording() : null,
      onLongPressEnd: _mode == _Mode.photo ? (_) => _stopRecording() : null,
      child: SizedBox(
        width: 92,
        height: 92,
        child: Stack(alignment: Alignment.center, children: [
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: rec ? progress : 0,
              strokeWidth: 5,
              color: brandAccent,
              backgroundColor: Colors.white,
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: rec ? 38 : 74,
            height: rec ? 38 : 74,
            decoration: BoxDecoration(
              color: rec || _mode == _Mode.video ? brandAccent : Colors.white24,
              borderRadius: BorderRadius.circular(rec ? 10 : 40),
            ),
          ),
          if (_busy && !rec) const CircularProgressIndicator(color: Colors.white),
        ]),
      ),
    );
  }

  String _fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final ready = c != null && c.value.isInitialized;
    final flashIcon = switch (_flash) {
      FlashMode.auto => Icons.flash_auto_rounded,
      FlashMode.always => Icons.flash_on_rounded,
      _ => Icons.flash_off_rounded,
    };
    final flashLabel = switch (_flash) {
      FlashMode.auto => 'Auto',
      FlashMode.always => 'Flash',
      _ => 'Sans flash',
    };
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        GestureDetector(
          onScaleStart: (_) => _zoomBase = _zoom,
          onScaleUpdate: (d) {
            if (!ready || _zoomMax <= _zoomMin || d.pointerCount < 2) return;
            final z = (_zoomBase * d.scale).clamp(_zoomMin, _zoomMax);
            if ((z - _zoom).abs() < 0.02) return;
            _zoom = z;
            c.setZoomLevel(z).catchError((_) {});
            setState(() {});
          },
          onDoubleTap: _flip,
          child: _preview(),
        ),
        if (_grid && ready) IgnorePointer(child: CustomPaint(painter: _GridPainter())),
        if (_whiteScreen) Container(color: Colors.white),
        if (_countdown != null)
          IgnorePointer(
            child: Center(
              child: Text('$_countdown',
                  style: const TextStyle(color: Colors.white, fontSize: 120, fontWeight: FontWeight.w800, shadows: [Shadow(blurRadius: 16)])),
            ),
          ),
        SafeArea(
          child: Stack(children: [
            // Haut : fermer, durée d'enregistrement.
            Positioned(
              left: 4,
              top: 4,
              child: IconButton(
                tooltip: 'Fermer',
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 30, shadows: [Shadow(blurRadius: 6)]),
                onPressed: () => Navigator.maybePop(context),
              ),
            ),
            if (_recording)
              Positioned(
                top: 14,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    decoration: BoxDecoration(color: brandAccent, borderRadius: BorderRadius.circular(16)),
                    child: Text(_fmt(DateTime.now().difference(_recStart!)),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  ),
                ),
              ),
            // Côté droit : réglages de la caméra.
            if (!_recording)
              Positioned(
                right: 6,
                top: 8,
                child: Column(children: [
                  if (_cams.length > 1) _sideButton(Icons.cameraswitch_rounded, 'Retourner', _flip),
                  if (_flashSupported || _front) _sideButton(flashIcon, flashLabel, _cycleFlash, active: _flash != FlashMode.off),
                  _sideButton(Icons.timer_outlined, _timer == 0 ? 'Minuteur' : '$_timer s',
                      () => setState(() => _timer = switch (_timer) { 0 => 3, 3 => 10, _ => 0 }),
                      active: _timer > 0),
                  _sideButton(Icons.grid_on_rounded, 'Repères', () => setState(() => _grid = !_grid), active: _grid),
                ]),
              ),
            if (ready && _zoom > _zoomMin + 0.05)
              Positioned(
                bottom: 190,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(12)),
                    child: Text('${_zoom.toStringAsFixed(1)}×', style: const TextStyle(color: Colors.white)),
                  ),
                ),
              ),
            // Bas : galerie, déclencheur, modes.
            Positioned(
              left: 0,
              right: 0,
              bottom: 8,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  _roundAction(Icons.photo_library_outlined, 'Galerie',
                      _recording ? null : () => pickStoryMedia(context, replace: true)),
                  _shutter(),
                  _roundAction(Icons.text_fields_rounded, 'Texte', _recording ? null : () => Navigator.pop(context, 'text')),
                ]),
                const SizedBox(height: 14),
                if (!_recording)
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    _modeChip('PHOTO', _Mode.photo),
                    const SizedBox(width: 8),
                    _modeChip('VIDÉO', _Mode.video),
                  ]),
                const SizedBox(height: 6),
                Text(
                  _recording
                      ? (_mode == _Mode.video ? 'Touche pour arrêter' : 'Relâche pour arrêter')
                      : (_mode == _Mode.photo ? 'Touche pour une photo, maintiens pour une vidéo' : 'Touche pour filmer (60 s maximum)'),
                  style: const TextStyle(color: Colors.white70, fontSize: 12, shadows: [Shadow(blurRadius: 4)]),
                ),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _roundAction(IconData icon, String label, VoidCallback? onTap) => SizedBox(
        width: 72,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                    color: Colors.black38, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white70, width: 1.5)),
                child: Icon(icon, color: onTap == null ? Colors.white30 : Colors.white),
              ),
              const SizedBox(height: 4),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, shadows: [Shadow(blurRadius: 4)])),
            ]),
          ),
        ),
      );

  Widget _modeChip(String label, _Mode m) {
    final on = _mode == m;
    return GestureDetector(
      onTap: () => setState(() => _mode = m),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(color: on ? Colors.white : Colors.black38, borderRadius: BorderRadius.circular(20)),
        child: Text(label,
            style: TextStyle(color: on ? Colors.black : Colors.white, fontWeight: FontWeight.w700, fontSize: 13, letterSpacing: 0.6)),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white54
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      canvas.drawLine(Offset(size.width * i / 3, 0), Offset(size.width * i / 3, size.height), p);
      canvas.drawLine(Offset(0, size.height * i / 3), Offset(size.width, size.height * i / 3), p);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => false;
}
