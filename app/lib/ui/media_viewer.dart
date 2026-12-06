import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../state/app_state.dart';
import 'scope.dart';

String videoMime(String name) => switch (name.split('.').last.toLowerCase()) {
      'mov' => 'video/quicktime',
      'webm' => 'video/webm',
      '3gp' => 'video/3gpp',
      'mkv' => 'video/x-matroska',
      _ => 'video/mp4',
    };

/// Plein écran : photo (zoom) ou vidéo (lecture), avec bouton Enregistrer.
class MediaViewerScreen extends StatefulWidget {
  final ChatMessage message;
  final Future<void> Function() onSave;
  const MediaViewerScreen({super.key, required this.message, required this.onSave});
  @override
  State<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends State<MediaViewerScreen> {
  Uint8List? _bytes;
  VideoPlayerController? _video;
  Object? _error;
  File? _tmp;

  bool get _isVideo => widget.message.type == 'video';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await AppScope.read(context).fetchAttachment(widget.message.content);
      if (!_isVideo) {
        if (mounted) setState(() => _bytes = bytes);
        return;
      }
      final name = widget.message.content['name'] as String? ?? 'video.mp4';
      VideoPlayerController v;
      if (kIsWeb) {
        v = VideoPlayerController.networkUrl(Uri.dataFromBytes(bytes, mimeType: videoMime(name)));
      } else {
        final dir = await getTemporaryDirectory();
        final safe = name.replaceAll(RegExp(r'[^\w.\-]'), '_');
        _tmp = File('${dir.path}/axis-${widget.message.id.hashCode}-$safe');
        await _tmp!.writeAsBytes(bytes, flush: true);
        v = VideoPlayerController.file(_tmp!);
      }
      await v.initialize();
      if (!mounted) {
        v.dispose();
        return;
      }
      v.addListener(() {
        if (mounted) setState(() {});
      });
      setState(() => _video = v);
      await v.play();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _video?.dispose();
    final t = _tmp;
    if (t != null) t.delete().catchError((_) => t);
    super.dispose();
  }

  Future<void> _toggle() async {
    final v = _video!;
    if (v.value.isPlaying) return v.pause();
    if (v.value.position >= v.value.duration) await v.seekTo(Duration.zero);
    await v.play();
  }

  Future<void> _share() async {
    try {
      final c = widget.message.content;
      final bytes = _bytes ?? await AppScope.read(context).fetchAttachment(c);
      final name = c['name'] as String? ?? (_isVideo ? 'video.mp4' : 'photo.jpg');
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(bytes, name: name, mimeType: _isVideo ? videoMime(name) : 'image/${name.split('.').last.toLowerCase() == 'png' ? 'png' : 'jpeg'}')],
        fileNameOverrides: [name],
      ));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  String _fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Widget _body() {
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.error_outline, color: Colors.white70, size: 48),
          const SizedBox(height: 12),
          Text(
            _isVideo ? 'Cette vidéo ne peut pas être lue ici. Touche « Enregistrer » pour l’ouvrir avec une autre appli.' : 'Image illisible.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ]),
      );
    }
    if (!_isVideo) {
      return _bytes == null
          ? const CircularProgressIndicator()
          : InteractiveViewer(maxScale: 5, child: Image.memory(_bytes!, fit: BoxFit.contain));
    }
    final v = _video;
    if (v == null) {
      return const Column(mainAxisSize: MainAxisSize.min, children: [
        CircularProgressIndicator(),
        SizedBox(height: 12),
        Text('Déchiffrement de la vidéo…', style: TextStyle(color: Colors.white70)),
      ]);
    }
    final val = v.value;
    final total = val.duration.inMilliseconds.toDouble();
    return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Expanded(
        child: GestureDetector(
          onTap: _toggle,
          child: Center(
            child: Stack(alignment: Alignment.center, children: [
              AspectRatio(aspectRatio: val.aspectRatio == 0 ? 16 / 9 : val.aspectRatio, child: VideoPlayer(v)),
              if (!val.isPlaying)
                Container(
                  decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                  padding: const EdgeInsets.all(12),
                  child: const Icon(Icons.play_arrow, color: Colors.white, size: 48),
                ),
            ]),
          ),
        ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 16, 8),
          child: Row(children: [
            IconButton(
              icon: Icon(val.isPlaying ? Icons.pause : Icons.play_arrow, color: Colors.white),
              onPressed: _toggle,
            ),
            Text(_fmt(val.position), style: const TextStyle(color: Colors.white70, fontSize: 12)),
            Expanded(
              child: Slider(
                value: total <= 0 ? 0 : val.position.inMilliseconds.clamp(0, total).toDouble(),
                max: total <= 0 ? 1 : total,
                onChanged: total <= 0 ? null : (x) => v.seekTo(Duration(milliseconds: x.round())),
              ),
            ),
            Text(_fmt(val.duration), style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ]),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.message.content;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(c['name'] as String? ?? '', style: const TextStyle(fontSize: 15), overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: 'Partager', icon: const Icon(Icons.share_outlined), onPressed: _share),
          IconButton(tooltip: 'Enregistrer', icon: const Icon(Icons.download), onPressed: widget.onSave),
        ],
      ),
      body: Column(children: [
        Expanded(child: Center(child: _body())),
        if ((c['caption'] as String?)?.isNotEmpty == true)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(c['caption'], style: const TextStyle(color: Colors.white)),
            ),
          ),
      ]),
    );
  }
}
