// Éditeur de Story : photo (recadrer, filtres, réglages) ou vidéo (couper, musique, son),
// avec textes, autocollants et dessin. Puis : publier dans Ma story, enregistrer sur le téléphone
// ou partager vers d'autres applis (avec le logo Axis Free, comme sur les réseaux sociaux).
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../config.dart';
import '../services/story_edit.dart';
import '../services/story_media.dart';
import 'scope.dart';

/// Taille maximale d'une story publiée (limite du serveur).
const _maxUpload = 50 * 1024 * 1024;

enum _Tool { none, draw, filters, adjust, trim }

class StoryEditorScreen extends StatefulWidget {
  final Uint8List bytes;
  final String name;
  final bool isVideo;
  const StoryEditorScreen({super.key, required this.bytes, required this.name, required this.isVideo});
  @override
  State<StoryEditorScreen> createState() => _StoryEditorScreenState();
}

class _StoryEditorScreenState extends State<StoryEditorScreen> {
  // Photo
  ui.Image? _original;
  ui.Image? _base;
  final _adjust = StoryAdjust();

  // Vidéo
  VideoPlayerController? _v;
  final _vedit = VideoEdit();
  AudioPlayer? _player;

  Object? _loadError;
  final _layers = <StoryLayer>[];
  final _strokes = <StoryStroke>[];
  final _caption = TextEditingController();
  _Tool _tool = _Tool.none;

  // Dessin
  int _penColor = storyColors[0];
  double _penWidth = 0.012;

  // Déplacement d'un calque
  int? _active;
  int? _editing; // calque masqué pendant la saisie du texte
  double _startSize = 0, _startRot = 0;
  bool _overTrash = false;
  Size _canvas = Size.zero;

  // Fichier final
  bool _busy = false;
  double? _progress;
  String _busyLabel = '';
  int _rev = 0;
  final _cache = <bool, ({int rev, Uint8List bytes, String name, String mime})>{};

  bool get _edited => _layers.isNotEmpty || _strokes.isNotEmpty || !_adjust.isNeutral || _base != _original || _vedit.trimmed || _vedit.music != null || !_vedit.keepSound;

  @override
  void initState() {
    super.initState();
    widget.isVideo ? _loadVideo() : _loadPhoto();
  }

  @override
  void dispose() {
    _v?.dispose();
    _player?.dispose();
    _caption.dispose();
    clearStoryTemp();
    super.dispose();
  }

  void _changed(VoidCallback f) => setState(() {
        f();
        _rev++;
      });

  Future<void> _loadPhoto() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final im = (await codec.getNextFrame()).image;
      if (!mounted) return;
      setState(() => _original = _base = im);
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _loadVideo() async {
    try {
      final v = await storyVideoController(widget.bytes, widget.name);
      await v.initialize();
      if (!mounted) {
        v.dispose();
        return;
      }
      await v.setLooping(false);
      v.addListener(_onVideoTick);
      setState(() => _v = v);
      await v.play();
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  int get _durationMs => _v?.value.duration.inMilliseconds ?? 0;
  int get _endMs => _vedit.endMs <= 0 ? _durationMs : _vedit.endMs;

  /// L'aperçu tourne en boucle sur l'extrait choisi, musique comprise.
  void _onVideoTick() {
    final v = _v;
    if (v == null) return;
    final pos = v.value.position.inMilliseconds;
    if (_durationMs > 0 && (pos >= _endMs - 30 || (v.value.isCompleted))) {
      _restartPreview();
    }
  }

  bool _restarting = false;
  Future<void> _restartPreview() async {
    if (_restarting) return;
    _restarting = true;
    try {
      await _v?.seekTo(Duration(milliseconds: _vedit.startMs));
      await _player?.seek(Duration.zero);
      await _v?.play();
    } finally {
      _restarting = false;
    }
  }

  // ---------- calques ----------

  Offset _norm(Offset local) => Offset(local.dx / _canvas.width, local.dy / _canvas.height);

  Future<void> _editText([int? index]) async {
    final existing = index == null ? null : _layers[index];
    setState(() => _editing = index);
    final res = await Navigator.push<_TextResult>(
      context,
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black54,
        pageBuilder: (_, __, ___) => _TextInput(
          text: existing?.text ?? '',
          color: existing?.color ?? 0xFFFFFFFF,
          look: existing?.look ?? TextLook.plain,
        ),
      ),
    );
    if (!mounted) return;
    _changed(() {
      _editing = null;
      if (res == null) return;
      if (res.text.trim().isEmpty) {
        if (index != null) _layers.removeAt(index);
        return;
      }
      if (existing != null) {
        existing
          ..text = res.text
          ..color = res.color
          ..look = res.look;
      } else {
        _layers.add(StoryLayer.text(res.text, color: res.color, look: res.look));
      }
    });
  }

  Future<void> _pickSticker() async {
    final s = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 320,
          child: GridView.count(
            crossAxisCount: 6,
            padding: const EdgeInsets.all(12),
            children: [
              for (final e in storyStickers)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.pop(ctx, e),
                  child: Center(child: Text(e, style: const TextStyle(fontSize: 34))),
                ),
            ],
          ),
        ),
      ),
    );
    if (s != null) _changed(() => _layers.add(StoryLayer.sticker(s, x: 0.5, y: 0.45)));
  }

  void _onScaleStart(ScaleStartDetails d) {
    if (_tool == _Tool.draw) {
      _changed(() => _strokes.add(StoryStroke(_penColor, _penWidth)..points.add(_norm(d.localFocalPoint))));
      return;
    }
    final hit = hitLayer(_layers, _canvas, d.localFocalPoint);
    if (hit == null) return;
    // Le calque touché passe au premier plan.
    final l = _layers.removeAt(hit);
    _layers.add(l);
    setState(() {
      _active = _layers.length - 1;
      _startSize = l.size;
      _startRot = l.rotation;
    });
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (_tool == _Tool.draw) {
      if (_strokes.isEmpty) return;
      setState(() => _strokes.last.points.add(_norm(d.localFocalPoint)));
      return;
    }
    final i = _active;
    if (i == null) return;
    final l = _layers[i];
    setState(() {
      l.x = (l.x + d.focalPointDelta.dx / _canvas.width).clamp(-0.1, 1.1);
      l.y = (l.y + d.focalPointDelta.dy / _canvas.height).clamp(-0.1, 1.1);
      if (d.pointerCount > 1) {
        l.size = (_startSize * d.scale).clamp(0.02, 1.2);
        l.rotation = _startRot + d.rotation;
      }
      _overTrash = l.y > 0.88 && (l.x - 0.5).abs() < 0.15;
    });
  }

  void _onScaleEnd(ScaleEndDetails d) {
    final i = _active;
    if (i == null) return;
    _changed(() {
      if (_overTrash) _layers.removeAt(i);
      _active = null;
      _overTrash = false;
    });
  }

  void _onTapUp(TapUpDetails d) {
    if (_tool == _Tool.draw) return;
    if (_tool != _Tool.none) return setState(() => _tool = _Tool.none);
    final hit = hitLayer(_layers, _canvas, d.localPosition);
    if (hit != null && _layers[hit].kind == LayerKind.text) {
      _editText(hit);
    } else if (hit == null) {
      _editText();
    }
  }

  // ---------- photo : recadrage ----------

  Future<void> _crop() async {
    final base = _base;
    if (base == null) return;
    final res = await Navigator.push<ui.Image>(context, MaterialPageRoute(builder: (_) => _CropScreen(image: base)));
    if (res != null && mounted) {
      _changed(() {
        _base = res;
        // Les calques restent à la même place relative.
      });
    }
  }

  // ---------- vidéo : musique ----------

  Future<void> _musicMenu() async {
    if (_vedit.music == null) return _pickMusic();
    final r = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(title: Text(_vedit.musicName ?? 'Musique'), leading: const Icon(Icons.music_note_rounded)),
          ListTile(leading: const Icon(Icons.swap_horiz_rounded), title: const Text('Changer de musique'), onTap: () => Navigator.pop(ctx, 1)),
          ListTile(leading: const Icon(Icons.music_off_rounded), title: const Text('Retirer la musique'), onTap: () => Navigator.pop(ctx, 2)),
        ]),
      ),
    );
    if (r == 1) await _pickMusic();
    if (r == 2) await _removeMusic();
  }

  Future<void> _pickMusic() async {
    final picked = await FilePicker.pickFiles(type: FileType.audio);
    if (picked.isEmpty || !mounted) return;
    final f = picked.first;
    final size = await f.length();
    if (size != null && size > 25 * 1024 * 1024) {
      if (mounted) showError(context, 'Musique trop volumineuse (25 Mo maximum)');
      return;
    }
    final bytes = await f.readAsBytes();
    try {
      _player ??= AudioPlayer();
      await _player!.setReleaseMode(ReleaseMode.loop);
      await _player!.setSource(await storyAudioSource(bytes, f.name));
      await _player!.resume();
    } catch (_) {
      // Aperçu sans musique si ce format ne se lit pas ici ; elle sera quand même ajoutée au montage.
    }
    _changed(() {
      _vedit.music = bytes;
      _vedit.musicName = f.name;
    });
    await _restartPreview();
  }

  Future<void> _removeMusic() async {
    await _player?.stop();
    _changed(() {
      _vedit.music = null;
      _vedit.musicName = null;
    });
  }

  void _toggleSound() {
    _changed(() => _vedit.keepSound = !_vedit.keepSound);
    _v?.setVolume(_vedit.keepSound ? 1 : 0);
  }

  // ---------- fichier final ----------

  String get _handle {
    final s = AppScope.read(context);
    return s.myUsername ?? s.myName;
  }

  /// Photo ou vidéo finale ; avec le logo Axis Free si [watermark].
  Future<({Uint8List bytes, String name, String mime})> _produce({required bool watermark}) async {
    final cached = _cache[watermark];
    if (cached != null && cached.rev == _rev) return (bytes: cached.bytes, name: cached.name, mime: cached.mime);
    final ts = DateTime.now().millisecondsSinceEpoch;
    ({Uint8List bytes, String name, String mime}) out;
    if (!widget.isVideo) {
      setState(() => _busyLabel = 'Préparation de la photo…');
      final bytes = await renderStoryPhoto(_base!,
          adjust: _adjust, layers: _layers, strokes: _strokes, watermarkHandle: watermark ? _handle : null);
      out = (bytes: bytes, name: 'axisfree-$ts.jpg', mime: 'image/jpeg');
    } else {
      final v = _v!;
      final needs = watermark || _layers.isNotEmpty || _strokes.isNotEmpty || _vedit.trimmed || _vedit.music != null || !_vedit.keepSound;
      if (!needs) {
        out = (bytes: widget.bytes, name: widget.name, mime: _mimeOf(widget.name));
      } else if (!canEditVideo) {
        throw Exception('Le montage vidéo n’est pas disponible sur cet appareil. Publie la vidéo sans retouche.');
      } else {
        await v.pause();
        await _player?.pause();
        setState(() {
          _busyLabel = 'Montage de la vidéo…';
          _progress = 0;
        });
        final overlay = (watermark || _layers.isNotEmpty || _strokes.isNotEmpty)
            ? await renderVideoOverlay(v.value.size, layers: _layers, strokes: _strokes, watermarkHandle: watermark ? _handle : null)
            : null;
        final res = await exportStoryVideo(
          VideoJob(
            video: widget.bytes,
            name: widget.name,
            startMs: _vedit.startMs,
            endMs: _vedit.endMs >= _durationMs ? 0 : _vedit.endMs,
            overlayPng: overlay,
            music: _vedit.music,
            musicName: _vedit.musicName,
            keepSound: _vedit.keepSound,
          ),
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        );
        out = (bytes: res.bytes, name: res.name, mime: res.mime);
      }
    }
    _cache[watermark] = (rev: _rev, bytes: out.bytes, name: out.name, mime: out.mime);
    return out;
  }

  String _mimeOf(String name) => switch (name.split('.').last.toLowerCase()) {
        'mov' => 'video/quicktime',
        'webm' => 'video/webm',
        _ => 'video/mp4',
      };

  Future<T?> _run<T>(Future<T> Function() job) async {
    if (_busy) return null;
    primeStoryExport(); // pendant le toucher : nécessaire au son du montage dans Safari
    setState(() {
      _busy = true;
      _progress = null;
      _tool = _Tool.none;
    });
    try {
      return await job();
    } catch (e) {
      if (mounted) showError(context, e);
      return null;
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
        if (widget.isVideo) _restartPreview();
      }
    }
  }

  Future<void> _publish() async {
    final ok = await _run(() async {
      final f = await _produce(watermark: false);
      if (f.bytes.length > _maxUpload) {
        throw Exception('Vidéo trop lourde pour la Story (50 Mo maximum). Coupe-la pour la raccourcir.');
      }
      if (!mounted) return false;
      setState(() {
        _busyLabel = 'Publication…';
        _progress = null;
      });
      await AppScope.read(context).postMediaStatus(f.name, f.bytes, caption: _caption.text);
      return true;
    });
    if (ok == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Publié dans ta story')));
      Navigator.pop(context);
    }
  }

  Future<void> _save() async {
    final f = await _run(() => _produce(watermark: true));
    if (f == null || !mounted) return;
    final saved = await saveToGallery(f.bytes, f.name, f.mime);
    if (!mounted) return;
    if (saved) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enregistré dans ta galerie (album Axis Free)')));
    } else {
      // Navigateur (iPhone) : la feuille de partage propose « Enregistrer l'image / la vidéo ».
      await _shareFile(f, saveHint: true);
    }
  }

  Future<void> _share() async {
    final f = await _run(() => _produce(watermark: true));
    if (f == null || !mounted) return;
    await _shareFile(f);
  }

  Future<void> _shareFile(({Uint8List bytes, String name, String mime}) f, {bool saveHint = false}) async {
    // Dans le navigateur, le partage doit partir d'un toucher : après un long montage, on redemande.
    if (kIsWeb && widget.isVideo) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ta vidéo est prête'),
          content: Text(saveHint
              ? 'Touche « Continuer », puis « Enregistrer la vidéo ».'
              : 'Touche « Continuer » et choisis l’appli : TikTok, WhatsApp, Instagram, Facebook…'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continuer')),
          ],
        ),
      );
      if (go != true) return;
    }
    try {
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(f.bytes, name: f.name, mimeType: f.mime)],
        fileNameOverrides: [f.name],
        text: saveHint ? null : 'Créé avec Axis Free',
      ));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<bool> _confirmLeave() async {
    if (!_edited || _busy) return !_busy;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Abandonner les modifications ?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Continuer')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Abandonner')),
        ],
      ),
    );
    return ok == true;
  }

  // ---------- affichage ----------

  double get _aspect {
    if (widget.isVideo) {
      final a = _v?.value.aspectRatio ?? 0;
      return a > 0 ? a : 9 / 16;
    }
    final b = _base;
    return b == null ? 1 : b.width / b.height;
  }

  Widget _media() {
    if (_loadError != null) {
      return const Center(
          child: Text('Ce fichier ne peut pas être ouvert ici.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)));
    }
    if (widget.isVideo) {
      final v = _v;
      if (v == null) return const Center(child: CircularProgressIndicator(color: Colors.white));
      return VideoPlayer(v);
    }
    final b = _base;
    if (b == null) return const Center(child: CircularProgressIndicator(color: Colors.white));
    final image = RawImage(image: b, fit: BoxFit.fill);
    return _adjust.isNeutral ? image : ColorFiltered(colorFilter: ColorFilter.matrix(_adjust.matrix), child: image);
  }

  Widget _stage() {
    return Center(
      child: AspectRatio(
        aspectRatio: _aspect,
        child: LayoutBuilder(builder: (context, box) {
          _canvas = Size(box.maxWidth, box.maxHeight);
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: _busy ? null : _onScaleStart,
              onScaleUpdate: _busy ? null : _onScaleUpdate,
              onScaleEnd: _busy ? null : _onScaleEnd,
              onTapUp: _busy ? null : _onTapUp,
              child: Stack(fit: StackFit.expand, children: [
                _media(),
                CustomPaint(painter: _OverlayPainter(_layers, _strokes, _editing, _rev ^ _layers.length ^ _strokes.length)),
              ]),
            ),
          );
        }),
      ),
    );
  }

  Widget _toolButton(IconData icon, String label, VoidCallback onTap, {bool active = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: InkWell(
          onTap: _busy ? null : onTap,
          borderRadius: BorderRadius.circular(22),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(label,
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600, shadows: [Shadow(blurRadius: 4)])),
            const SizedBox(width: 6),
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: active ? brandSeed : const Color(0x33FFFFFF), shape: BoxShape.circle),
              child: Icon(icon, color: Colors.white, size: 21),
            ),
          ]),
        ),
      );

  List<Widget> _tools() => [
        _toolButton(Icons.title_rounded, 'Texte', () => _editText()),
        _toolButton(Icons.emoji_emotions_outlined, 'Autocollants', _pickSticker),
        _toolButton(Icons.brush_rounded, 'Dessin', () => setState(() => _tool = _tool == _Tool.draw ? _Tool.none : _Tool.draw),
            active: _tool == _Tool.draw),
        if (!widget.isVideo) ...[
          _toolButton(Icons.auto_awesome_rounded, 'Filtres', () => setState(() => _tool = _tool == _Tool.filters ? _Tool.none : _Tool.filters),
              active: _tool == _Tool.filters),
          _toolButton(Icons.tune_rounded, 'Réglages', () => setState(() => _tool = _tool == _Tool.adjust ? _Tool.none : _Tool.adjust),
              active: _tool == _Tool.adjust),
          _toolButton(Icons.crop_rotate_rounded, 'Recadrer', _crop),
        ] else ...[
          _toolButton(Icons.content_cut_rounded, 'Couper', () => setState(() => _tool = _tool == _Tool.trim ? _Tool.none : _Tool.trim),
              active: _tool == _Tool.trim),
          _toolButton(Icons.music_note_rounded, _vedit.music == null ? 'Musique' : 'Musique ✓', _musicMenu, active: _vedit.music != null),
          _toolButton(_vedit.keepSound ? Icons.volume_up_rounded : Icons.volume_off_rounded, _vedit.keepSound ? 'Son' : 'Muet', _toggleSound,
              active: !_vedit.keepSound),
        ],
      ];

  Widget _colorRow(int selected, ValueChanged<int> onPick) => SizedBox(
        height: 40,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
          for (final c in storyColors)
            GestureDetector(
              onTap: () => onPick(c),
              child: Container(
                width: 30,
                height: 30,
                margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                decoration: BoxDecoration(
                  color: Color(c),
                  shape: BoxShape.circle,
                  border: Border.all(color: selected == c ? Colors.white : Colors.white38, width: selected == c ? 3 : 1.5),
                ),
              ),
            ),
        ]),
      );

  Widget _slider(String label, double value, ValueChanged<double> onChanged) => Row(children: [
        SizedBox(width: 92, child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 13))),
        Expanded(
          child: Slider(value: value, min: -1, max: 1, divisions: 40, onChanged: (v) => _changed(() => onChanged(v))),
        ),
      ]);

  String _fmtMs(int ms) => '${ms ~/ 60000}:${((ms ~/ 1000) % 60).toString().padLeft(2, '0')}.${(ms % 1000) ~/ 100}';

  Widget _panel() {
    switch (_tool) {
      case _Tool.draw:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          _colorRow(_penColor, (c) => setState(() => _penColor = c)),
          Row(children: [
            const SizedBox(width: 12),
            const Icon(Icons.line_weight_rounded, color: Colors.white70),
            Expanded(
                child: Slider(value: _penWidth, min: 0.004, max: 0.05, onChanged: (v) => setState(() => _penWidth = v))),
            IconButton(
              tooltip: 'Annuler le dernier trait',
              icon: const Icon(Icons.undo_rounded, color: Colors.white),
              onPressed: _strokes.isEmpty ? null : () => _changed(() => _strokes.removeLast()),
            ),
            TextButton(onPressed: () => setState(() => _tool = _Tool.none), child: const Text('OK')),
          ]),
        ]);
      case _Tool.filters:
        return SizedBox(
          height: 104,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
            for (var i = 0; i < storyFilters.length; i++)
              GestureDetector(
                onTap: () => _changed(() => _adjust.filter = i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Column(children: [
                    Container(
                      width: 64,
                      height: 72,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _adjust.filter == i ? brandSeed : Colors.transparent, width: 3),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ColorFiltered(
                        colorFilter: ColorFilter.matrix(storyFilters[i].matrix),
                        child: RawImage(image: _base, fit: BoxFit.cover),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(storyFilters[i].name, style: const TextStyle(color: Colors.white, fontSize: 11)),
                  ]),
                ),
              ),
          ]),
        );
      case _Tool.adjust:
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _slider('Luminosité', _adjust.brightness, (v) => _adjust.brightness = v),
            _slider('Contraste', _adjust.contrast, (v) => _adjust.contrast = v),
            _slider('Couleurs', _adjust.saturation, (v) => _adjust.saturation = v),
            _slider('Chaleur', _adjust.warmth, (v) => _adjust.warmth = v),
          ]),
        );
      case _Tool.trim:
        final total = _durationMs.toDouble();
        if (total <= 0) return const SizedBox.shrink();
        final values = RangeValues(_vedit.startMs.toDouble(), _endMs.toDouble());
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Text('Début ${_fmtMs(_vedit.startMs)}', style: const TextStyle(color: Colors.white)),
              const Spacer(),
              Text('Durée ${_fmtMs(_endMs - _vedit.startMs)}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              const Spacer(),
              Text('Fin ${_fmtMs(_endMs)}', style: const TextStyle(color: Colors.white)),
            ]),
            RangeSlider(
              values: values,
              min: 0,
              max: total,
              onChanged: (r) {
                if (r.end - r.start < 1000) return; // au moins 1 seconde
                final startMoved = r.start.round() != _vedit.startMs;
                _changed(() {
                  _vedit.startMs = r.start.round();
                  _vedit.endMs = r.end.round() >= total - 50 ? 0 : r.end.round();
                });
                _v?.seekTo(Duration(milliseconds: startMoved ? _vedit.startMs : math.max(_vedit.startMs, _endMs - 1500)));
              },
              onChangeEnd: (_) => _restartPreview(),
            ),
          ]),
        );
      case _Tool.none:
        return _bottomBar();
    }
  }

  Widget _bottomBar() => Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: TextField(
            controller: _caption,
            maxLength: 300,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              counterText: '',
              hintText: 'Ajouter une légende…',
              hintStyle: const TextStyle(color: Colors.white60),
              filled: true,
              fillColor: Colors.white12,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 12, 4),
          child: Row(children: [
            _smallAction(Icons.download_rounded, 'Enregistrer', _save),
            _smallAction(Icons.ios_share_rounded, 'Partager', _share),
            const Spacer(),
            Material(
              color: Colors.white,
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: _busy || (_base == null && _v == null) ? null : _publish,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('Ma story', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 15)),
                    SizedBox(width: 8),
                    Icon(Icons.send_rounded, color: brandSeed, size: 20),
                  ]),
                ),
              ),
            ),
          ]),
        ),
      ]);

  Widget _smallAction(IconData icon, String label, VoidCallback onTap) => InkWell(
        onTap: _busy || (_base == null && _v == null) ? null : onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: Colors.white),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 11)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          child: Stack(children: [
            Column(children: [
              const SizedBox(height: 52),
              Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: _stage())),
              const SizedBox(height: 8),
              AnimatedSize(duration: const Duration(milliseconds: 150), child: _panel()),
              const SizedBox(height: 4),
            ]),
            Positioned(
              left: 4,
              top: 2,
              child: IconButton(
                tooltip: 'Fermer',
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
                onPressed: () => Navigator.maybePop(context),
              ),
            ),
            if (_edited && !_busy)
              Positioned(
                left: 52,
                top: 8,
                child: TextButton(
                  onPressed: () => _changed(() {
                    _layers.clear();
                    _strokes.clear();
                    _adjust
                      ..filter = 0
                      ..brightness = 0
                      ..contrast = 0
                      ..saturation = 0
                      ..warmth = 0;
                    _base = _original;
                  }),
                  child: const Text('Tout effacer', style: TextStyle(color: Colors.white70)),
                ),
              ),
            Positioned(right: 8, top: 4, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: _tools())),
            if (_active != null)
              Positioned(
                bottom: 150,
                left: 0,
                right: 0,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: _overTrash ? 64 : 52,
                    height: _overTrash ? 64 : 52,
                    decoration: BoxDecoration(color: _overTrash ? Colors.red : Colors.black54, shape: BoxShape.circle),
                    child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
                  ),
                ),
              ),
            if (_busy)
              Positioned.fill(
                child: Container(
                  color: Colors.black54,
                  alignment: Alignment.center,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox(
                      width: 56,
                      height: 56,
                      child: CircularProgressIndicator(value: _progress, color: Colors.white, strokeWidth: 4),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _progress == null ? _busyLabel : '$_busyLabel ${(_progress! * 100).round()} %',
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                    if (kIsWeb && _progress != null)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text('Garde l’écran allumé et l’appli ouverte.', style: TextStyle(color: Colors.white70)),
                      ),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class _OverlayPainter extends CustomPainter {
  final List<StoryLayer> layers;
  final List<StoryStroke> strokes;
  final int? hidden;
  final int stamp;
  _OverlayPainter(this.layers, this.strokes, this.hidden, this.stamp);

  @override
  void paint(Canvas canvas, Size size) {
    paintStrokes(canvas, size, strokes);
    paintLayers(canvas, size, layers, hidden: hidden);
  }

  // Les calques sont modifiés sur place : on redessine à chaque reconstruction.
  @override
  bool shouldRepaint(_OverlayPainter old) => true;
}

// ---------- saisie d'un texte ----------

class _TextResult {
  final String text;
  final int color;
  final TextLook look;
  const _TextResult(this.text, this.color, this.look);
}

class _TextInput extends StatefulWidget {
  final String text;
  final int color;
  final TextLook look;
  const _TextInput({required this.text, required this.color, required this.look});
  @override
  State<_TextInput> createState() => _TextInputState();
}

class _TextInputState extends State<_TextInput> {
  late final _ctrl = TextEditingController(text: widget.text);
  late int _color = widget.color;
  late TextLook _look = widget.look;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _TextResult(_ctrl.text, _color, _look));

  @override
  Widget build(BuildContext context) {
    final c = Color(_color);
    final textColor = _look == TextLook.filled ? (c.computeLuminance() > 0.6 ? Colors.black : Colors.white) : c;
    final bg = switch (_look) {
      TextLook.filled => c,
      TextLook.shaded => Colors.black54,
      TextLook.plain => Colors.transparent,
    };
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(children: [
          Row(children: [
            IconButton(
              tooltip: 'Style du texte',
              icon: Icon(
                  switch (_look) {
                    TextLook.plain => Icons.format_color_text_rounded,
                    TextLook.filled => Icons.format_color_fill_rounded,
                    TextLook.shaded => Icons.texture_rounded,
                  },
                  color: Colors.white),
              onPressed: () => setState(() => _look = TextLook.values[(_look.index + 1) % TextLook.values.length]),
            ),
            const Spacer(),
            TextButton(onPressed: _done, child: const Text('OK', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700))),
          ]),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
                  child: IntrinsicWidth(
                    child: TextField(
                      controller: _ctrl,
                      autofocus: true,
                      maxLines: null,
                      maxLength: 200,
                      textAlign: TextAlign.center,
                      cursorColor: Colors.white,
                      style: TextStyle(
                        color: textColor,
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        shadows: _look == TextLook.plain ? const [Shadow(blurRadius: 6, color: Colors.black54)] : null,
                      ),
                      decoration: const InputDecoration(
                          border: InputBorder.none, counterText: '', hintText: 'Écris ici', hintStyle: TextStyle(color: Colors.white54)),
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final col in storyColors)
                GestureDetector(
                  onTap: () => setState(() => _color = col),
                  child: Container(
                    width: 30,
                    height: 30,
                    margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
                    decoration: BoxDecoration(
                      color: Color(col),
                      shape: BoxShape.circle,
                      border: Border.all(color: _color == col ? Colors.white : Colors.white38, width: _color == col ? 3 : 1.5),
                    ),
                  ),
                ),
            ]),
          ),
          SizedBox(height: MediaQuery.viewInsetsOf(context).bottom + 8),
        ]),
      ),
    );
  }
}

// ---------- recadrage ----------

class _CropScreen extends StatefulWidget {
  final ui.Image image;
  const _CropScreen({required this.image});
  @override
  State<_CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<_CropScreen> {
  late ui.Image _img = widget.image;
  Rect _rect = const Rect.fromLTRB(0, 0, 1, 1); // fractions de l'image
  double? _ratio; // largeur / hauteur, null = libre
  bool _busy = false;

  static const _ratios = <(String, double?)>[('Libre', null), ('9:16', 9 / 16), ('1:1', 1), ('4:5', 4 / 5), ('16:9', 16 / 9)];

  double get _imgAspect => _img.width / _img.height;

  /// Plus grand cadre centré au format [r] (en pixels de l'image).
  void _setRatio(double? r) {
    setState(() {
      _ratio = r;
      if (r == null) {
        _rect = const Rect.fromLTRB(0, 0, 1, 1);
        return;
      }
      // r en pixels → en fractions : largeur fraction / hauteur fraction = r / imgAspect
      final fr = r / _imgAspect;
      double w = 1, h = 1;
      if (fr > 1) {
        h = 1 / fr;
      } else {
        w = fr;
      }
      _rect = Rect.fromCenter(center: const Offset(0.5, 0.5), width: w, height: h);
    });
  }

  Future<void> _rotate() async {
    setState(() => _busy = true);
    final r = await cropAndRotate(_img, const Rect.fromLTRB(0, 0, 1, 1), 1);
    if (!mounted) return;
    setState(() {
      _img = r;
      _busy = false;
    });
    _setRatio(_ratio);
  }

  Future<void> _done() async {
    setState(() => _busy = true);
    final out = _rect == const Rect.fromLTRB(0, 0, 1, 1) ? _img : await cropAndRotate(_img, _rect, 0);
    if (mounted) Navigator.pop(context, out);
  }

  void _dragCorner(int corner, Offset delta, Size size) {
    final dx = delta.dx / size.width, dy = delta.dy / size.height;
    var r = _rect;
    const min = 0.08;
    double l = r.left, t = r.top, ri = r.right, b = r.bottom;
    switch (corner) {
      case 0:
        l = (l + dx).clamp(0, ri - min);
        t = (t + dy).clamp(0, b - min);
      case 1:
        ri = (ri + dx).clamp(l + min, 1);
        t = (t + dy).clamp(0, b - min);
      case 2:
        ri = (ri + dx).clamp(l + min, 1);
        b = (b + dy).clamp(t + min, 1);
      case 3:
        l = (l + dx).clamp(0, ri - min);
        b = (b + dy).clamp(t + min, 1);
    }
    r = Rect.fromLTRB(l, t, ri, b);
    if (_ratio != null) {
      // Garde le format : la hauteur suit la largeur.
      final fr = _ratio! / _imgAspect;
      var h = r.width / fr;
      var w = r.width;
      if (h > 1) {
        h = 1;
        w = fr;
      }
      final top = corner < 2 ? r.bottom - h : r.top;
      final left = (corner == 0 || corner == 3) ? r.right - w : r.left;
      r = Rect.fromLTWH(left.clamp(0, 1 - w), top.clamp(0, 1 - h), w, h);
    }
    setState(() => _rect = r);
  }

  void _move(Offset delta, Size size) {
    final dx = delta.dx / size.width, dy = delta.dy / size.height;
    setState(() => _rect = _rect.shift(Offset(
          dx.clamp(-_rect.left, 1 - _rect.right),
          dy.clamp(-_rect.top, 1 - _rect.bottom),
        )));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Recadrer'),
        actions: [
          IconButton(tooltip: 'Tourner', icon: const Icon(Icons.rotate_90_degrees_ccw_rounded), onPressed: _busy ? null : _rotate),
          TextButton(onPressed: _busy ? null : _done, child: const Text('OK', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: AspectRatio(
                  aspectRatio: _imgAspect,
                  child: LayoutBuilder(builder: (context, box) {
                    final size = Size(box.maxWidth, box.maxHeight);
                    final px = Rect.fromLTRB(_rect.left * size.width, _rect.top * size.height, _rect.right * size.width, _rect.bottom * size.height);
                    Widget handle(int i, Offset at) => Positioned(
                          left: at.dx - 18,
                          top: at.dy - 18,
                          child: GestureDetector(
                            onPanUpdate: (d) => _dragCorner(i, d.delta, size),
                            child: Container(
                              width: 36,
                              height: 36,
                              alignment: Alignment.center,
                              child: Container(
                                width: 18,
                                height: 18,
                                decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: brandSeed, width: 3)),
                              ),
                            ),
                          ),
                        );
                    return Stack(clipBehavior: Clip.none, children: [
                      Positioned.fill(child: RawImage(image: _img, fit: BoxFit.fill)),
                      Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _CropShade(px)))),
                      Positioned.fromRect(
                        rect: px,
                        child: GestureDetector(onPanUpdate: (d) => _move(d.delta, size), child: Container(color: Colors.transparent)),
                      ),
                      handle(0, px.topLeft),
                      handle(1, px.topRight),
                      handle(2, px.bottomRight),
                      handle(3, px.bottomLeft),
                    ]);
                  }),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 56,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final (label, r) in _ratios)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                  child: ChoiceChip(label: Text(label), selected: _ratio == r, onSelected: (_) => _setRatio(r)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _CropShade extends CustomPainter {
  final Rect rect;
  _CropShade(this.rect);
  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(rect);
    canvas.drawPath(outside, Paint()..color = Colors.black54);
    final line = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRect(rect, line);
    line
      ..strokeWidth = 0.7
      ..color = Colors.white60;
    for (var i = 1; i < 3; i++) {
      final x = rect.left + rect.width * i / 3, y = rect.top + rect.height * i / 3;
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), line);
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), line);
    }
  }

  @override
  bool shouldRepaint(_CropShade old) => old.rect != rect;
}
