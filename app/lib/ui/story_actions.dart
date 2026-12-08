// Colonne d'actions de la Story (à droite pendant la lecture) : profil, j'aime, commentaires,
// enregistrer et partager, avec leurs nombres. Style propre à Axis Free : une capsule en verre
// dépoli, anneau aux couleurs du logo, boutons qui s'allument en dégradé.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../config.dart';
import '../services/story_edit.dart';
import '../services/story_media.dart';
import '../state/app_state.dart';
import 'scope.dart';

const _teal = Color(0xFF00B3A6);
const _likeGradient = [Color(0xFFFF7A45), Color(0xFFFF3D7F)];
const _saveGradient = [_teal, brandSeed];
const _shareGradient = [brandSeed, Color(0xFF6A5AE0)];

/// 1234 → « 1,2 k », 2 500 000 → « 2,5 M ».
String compactCount(int n) {
  String one(double v) {
    final s = v >= 10 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    return (s.endsWith('.0') ? s.substring(0, s.length - 2) : s).replaceAll('.', ',');
  }

  if (n < 1000) return '$n';
  if (n < 1000000) return '${one(n / 1000)} k';
  return '${one(n / 1000000)} M';
}

class StoryActionRail extends StatelessWidget {
  final String ownerId;
  final bool mine;
  final StatusItem item;
  final VoidCallback onProfile;
  final VoidCallback onLike;
  final VoidCallback onLikeLong;
  final VoidCallback onComment;
  final VoidCallback? onViews;
  final VoidCallback onSave;
  final VoidCallback onShare;

  const StoryActionRail({
    super.key,
    required this.ownerId,
    required this.mine,
    required this.item,
    required this.onProfile,
    required this.onLike,
    required this.onLikeLong,
    required this.onComment,
    required this.onSave,
    required this.onShare,
    this.onViews,
  });

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final reaction = item.myReaction;
    return ClipRRect(
      borderRadius: BorderRadius.circular(34),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          width: 68,
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(34),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.white.withValues(alpha: 0.20), Colors.white.withValues(alpha: 0.06)],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _ProfileBubble(
              name: state.nameOf(ownerId),
              userId: ownerId,
              badge: mine ? null : Icons.chat_bubble_rounded,
              onTap: onProfile,
            ),
            const SizedBox(height: 14),
            RailButton(
              icon: mine ? Icons.favorite_rounded : (reaction == null ? Icons.favorite_border_rounded : Icons.favorite_rounded),
              emoji: reaction != null && reaction != '❤️' ? reaction : null,
              label: compactCount(item.likes),
              active: mine ? item.likes > 0 : reaction != null,
              gradient: _likeGradient,
              tooltip: mine ? 'J’aime : qui a réagi' : 'J’aime (appui long : autres réactions)',
              onTap: onLike,
              onLongPress: onLikeLong,
            ),
            RailButton(
              icon: Icons.mode_comment_rounded,
              label: mine ? compactCount(item.comments) : 'Écrire',
              gradient: _shareGradient,
              tooltip: mine ? 'Commentaires reçus' : 'Commenter',
              onTap: onComment,
            ),
            if (mine && onViews != null)
              RailButton(
                icon: Icons.visibility_rounded,
                label: compactCount(item.views),
                gradient: _saveGradient,
                tooltip: 'Qui a vu',
                onTap: onViews!,
              ),
            RailButton(
              icon: item.saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
              label: compactCount(item.saves),
              active: item.saved,
              gradient: _saveGradient,
              tooltip: 'Enregistrer sur le téléphone',
              onTap: onSave,
            ),
            RailButton(
              icon: Icons.near_me_rounded,
              label: compactCount(item.shares),
              gradient: _shareGradient,
              tooltip: 'Partager',
              onTap: onShare,
            ),
          ]),
        ),
      ),
    );
  }
}

class _ProfileBubble extends StatelessWidget {
  final String name;
  final String userId;
  final IconData? badge;
  final VoidCallback onTap;
  const _ProfileBubble({required this.name, required this.userId, required this.badge, required this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: badge == null ? name : 'Écrire à $name',
        child: GestureDetector(
          onTap: onTap,
          child: SizedBox(
            width: 54,
            height: 60,
            child: Stack(clipBehavior: Clip.none, alignment: Alignment.topCenter, children: [
              Container(
                width: 54,
                height: 54,
                padding: const EdgeInsets.all(2.5),
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: SweepGradient(colors: [brandSeed, _teal, brandAccent, Color(0xFFFF3D7F), brandSeed]),
                ),
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black),
                  child: Avatar(name, userId: userId, radius: 22),
                ),
              ),
              if (badge != null)
                Positioned(
                  bottom: 0,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(colors: _likeGradient),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: Icon(badge, size: 11, color: Colors.white),
                  ),
                ),
            ]),
          ),
        ),
      );
}

/// Bouton rond de la colonne : rebondit au toucher, se remplit d'un dégradé quand il est actif.
class RailButton extends StatefulWidget {
  final IconData icon;
  final String? emoji;
  final String label;
  final bool active;
  final List<Color> gradient;
  final String tooltip;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const RailButton({
    super.key,
    required this.icon,
    required this.label,
    required this.gradient,
    required this.tooltip,
    required this.onTap,
    this.emoji,
    this.active = false,
    this.onLongPress,
  });
  @override
  State<RailButton> createState() => _RailButtonState();
}

class _RailButtonState extends State<RailButton> with SingleTickerProviderStateMixin {
  late final _bounce = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));

  @override
  void didUpdateWidget(RailButton old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _bounce.forward(from: 0);
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.active;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Tooltip(
        message: widget.tooltip,
        child: GestureDetector(
          onTap: () {
            HapticFeedback.lightImpact();
            _bounce.forward(from: 0);
            widget.onTap();
          },
          onLongPress: widget.onLongPress,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AnimatedBuilder(
              animation: _bounce,
              builder: (_, child) {
                // Petit rebond : 1 → 1,25 → 1.
                final t = _bounce.value;
                final s = 1 + 0.25 * math.sin(t * math.pi) * (1 - t * 0.4);
                return Transform.scale(scale: s, child: child);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: on ? LinearGradient(colors: widget.gradient, begin: Alignment.topLeft, end: Alignment.bottomRight) : null,
                  color: on ? null : Colors.black.withValues(alpha: 0.25),
                  boxShadow: on ? [BoxShadow(color: widget.gradient.last.withValues(alpha: 0.55), blurRadius: 14)] : null,
                ),
                alignment: Alignment.center,
                child: widget.emoji != null
                    ? Text(widget.emoji!, style: const TextStyle(fontSize: 22))
                    : Icon(widget.icon, color: Colors.white, size: 23),
              ),
            ),
            const SizedBox(height: 3),
            Text(widget.label,
                style: const TextStyle(
                    color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 4, color: Colors.black54)])),
          ]),
        ),
      ),
    );
  }
}

/// Grand cœur qui apparaît puis s'envole au double toucher.
class HeartBurst extends StatefulWidget {
  final Offset at;
  final VoidCallback onDone;
  const HeartBurst({super.key, required this.at, required this.onDone});
  @override
  State<HeartBurst> createState() => _HeartBurstState();
}

class _HeartBurstState extends State<HeartBurst> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))
    ..forward().whenComplete(() => widget.onDone());

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, __) {
          final t = _c.value;
          final scale = t < 0.25 ? Curves.easeOutBack.transform(t / 0.25) * 1.2 : 1.2 - (t - 0.25) * 0.4;
          final opacity = t < 0.6 ? 1.0 : (1 - (t - 0.6) / 0.4);
          return Positioned(
            left: widget.at.dx - 60,
            top: widget.at.dy - 60 - t * 70,
            child: IgnorePointer(
              child: Opacity(
                opacity: opacity.clamp(0, 1),
                child: Transform.rotate(
                  angle: -0.15 + t * 0.1,
                  child: Transform.scale(
                    scale: scale,
                    child: ShaderMask(
                      shaderCallback: (r) => const LinearGradient(colors: _likeGradient).createShader(r),
                      child: const Icon(Icons.favorite_rounded, size: 120, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}

// ---------- fichier avec le logo, pour enregistrer ou partager ----------

/// Photo ou vidéo de la story avec le logo Axis Free et le @nom de l'auteur.
/// Une story texte devient une image. [media] : photo ou vidéo déjà déchiffrée.
Future<({Uint8List bytes, String name, String mime})> storyFileWithLogo(
  AppState state,
  StatusItem item,
  Uint8List? media, {
  void Function(double)? onProgress,
}) async {
  String handle;
  try {
    handle = (await state.peer(item.ownerId)).username;
  } catch (_) {
    handle = state.nameOf(item.ownerId);
  }
  final ts = DateTime.now().millisecondsSinceEpoch;
  if (!item.isMedia) {
    const w = 1080, h = 1920;
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 1080, 1920), Paint()..color = Color((item.content['bg'] as int?) ?? 0xFF0A8FD0));
    final bg = await rec.endRecording().toImage(w, h);
    final bytes = await renderStoryPhoto(bg,
        adjust: StoryAdjust(),
        layers: [StoryLayer.text(item.content['text'] as String? ?? '', y: 0.5, size: 0.07)],
        strokes: [],
        watermarkHandle: handle);
    return (bytes: bytes, name: 'axisfree-$ts.jpg', mime: 'image/jpeg');
  }
  final bytes = media ?? await state.fetchAttachment(item.content);
  if (item.type == 'image') {
    final codec = await ui.instantiateImageCodec(bytes);
    final im = (await codec.getNextFrame()).image;
    final out = await renderStoryPhoto(im, adjust: StoryAdjust(), layers: [], strokes: [], watermarkHandle: handle);
    return (bytes: out, name: 'axisfree-$ts.jpg', mime: 'image/jpeg');
  }
  final name = item.content['name'] as String? ?? 'video.mp4';
  final mime = switch (name.split('.').last.toLowerCase()) { 'webm' => 'video/webm', 'mov' => 'video/quicktime', _ => 'video/mp4' };
  if (!canEditVideo) return (bytes: bytes, name: name, mime: mime);
  // Taille de la vidéo, pour poser le logo au bon endroit.
  final v = await storyVideoController(bytes, name);
  Size size;
  try {
    await v.initialize();
    size = v.value.size;
  } finally {
    await v.dispose();
  }
  if (size.isEmpty) return (bytes: bytes, name: name, mime: mime);
  final overlay = await renderVideoOverlay(size, layers: [], strokes: [], watermarkHandle: handle);
  final res = await exportStoryVideo(VideoJob(video: bytes, name: name, startMs: 0, endMs: 0, overlayPng: overlay), onProgress: onProgress);
  return (bytes: res.bytes, name: res.name, mime: res.mime);
}

/// Prépare le fichier (avec une fenêtre de progression), puis l'enregistre ou le partage.
Future<void> saveOrShareStory(BuildContext context, StatusItem item, Uint8List? media, {required bool share}) async {
  final state = AppScope.read(context);
  primeStoryExport();
  final progress = ValueNotifier<double?>(null);
  final nav = Navigator.of(context);
  var open = true;
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: ValueListenableBuilder<double?>(
          valueListenable: progress,
          builder: (_, p, __) => Row(children: [
            SizedBox(width: 28, height: 28, child: CircularProgressIndicator(value: p)),
            const SizedBox(width: 16),
            Expanded(child: Text(p == null ? 'Préparation…' : 'Ajout du logo… ${(p * 100).round()} %')),
          ]),
        ),
      ),
    ),
  ));
  void close() {
    if (open) {
      open = false;
      nav.pop();
    }
  }

  try {
    final f = await storyFileWithLogo(state, item, media, onProgress: (p) => progress.value = p);
    close();
    if (!context.mounted) return;
    if (!share) {
      final ok = await saveToGallery(f.bytes, f.name, f.mime);
      if (ok) {
        unawaited(state.recordStatusAction(item, 'save'));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enregistré dans ta galerie (album Axis Free)')));
        }
        return;
      }
    }
    // Navigateur : le partage doit partir d'un toucher ; après une attente, on redemande.
    if (kIsWeb && f.mime.startsWith('video/')) {
      if (!context.mounted) return;
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('C’est prêt'),
          content: Text(share ? 'Touche « Continuer » et choisis l’appli.' : 'Touche « Continuer », puis « Enregistrer la vidéo ».'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continuer')),
          ],
        ),
      );
      if (go != true) return;
    }
    final r = await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(f.bytes, name: f.name, mimeType: f.mime)],
      fileNameOverrides: [f.name],
      text: share ? 'Vu sur Axis Free' : null,
    ));
    if (r.status != ShareResultStatus.dismissed) unawaited(state.recordStatusAction(item, share ? 'share' : 'save'));
  } catch (e) {
    close();
    if (context.mounted) showError(context, e);
  } finally {
    progress.dispose();
  }
}
