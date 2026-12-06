// Onglet Story : texte, photo ou vidéo visibles 24 h par les contacts (chiffrés de bout en bout),
// avec réactions (❤️, 👍…), commentaires pour l'auteur et liste des vues.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../config.dart';
import '../state/app_state.dart';
import 'live_screens.dart';
import 'media_viewer.dart' show videoMime;
import 'scope.dart';

/// Couleurs de fond proposées pour une story texte.
/// Réactions proposées (identiques côté serveur).
const storyReactions = ['❤️', '👍', '😂', '😮', '😢', '🔥', '👏', '🙏'];

const statusBackgrounds = [
  0xFF0A8FD0, // bleu Axis
  0xFFFF7A45, // corail
  0xFF6A4C93,
  0xFF2E7D32,
  0xFFC62828,
  0xFF37474F,
  0xFFAD1457,
  0xFFEF6C00,
];

/// « Aujourd'hui à 14:04 », « Hier à 21:10 ».
String statusTime(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final hm = '${two(d.hour)}:${two(d.minute)}';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  if (day == today) return 'Aujourd’hui à $hm';
  if (day == today.subtract(const Duration(days: 1))) return 'Hier à $hm';
  return '${two(d.day)}/${two(d.month)} à $hm';
}

class StatusTab extends StatelessWidget {
  const StatusTab({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final mine = state.myStatuses;
    final groups = state.contactStatuses;
    final recent = groups.where((g) => g.$2.any((s) => !s.seen)).toList();
    final seen = groups.where((g) => g.$2.every((s) => s.seen)).toList();

    Widget section(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
          child: Text(title.toUpperCase(),
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 0.4)),
        );

    Widget contact((String, List<StatusItem>) g) {
      final name = state.nameOf(g.$1);
      return ListTile(
        leading: StatusRing(
          count: g.$2.length,
          seenCount: g.$2.where((s) => s.seen).length,
          child: Avatar(name, userId: g.$1, radius: 24),
        ),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(statusTime(g.$2.last.createdAt)),
        onTap: () => openStatuses(context, g.$1),
      );
    }

    return RefreshIndicator(
      onRefresh: () => Future.wait([state.refreshStatuses(), state.refreshLives()]),
      child: ListView(children: [
        ListTile(
          contentPadding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          leading: Stack(clipBehavior: Clip.none, children: [
            mine.isEmpty
                ? Avatar(state.myName, userId: state.myId, radius: 26)
                : StatusRing(count: mine.length, seenCount: mine.length, child: Avatar(state.myName, userId: state.myId, radius: 24)),
            Positioned(
              right: -2,
              bottom: -2,
              child: GestureDetector(
                onTap: () => addStatus(context),
                child: Container(
                  decoration: BoxDecoration(color: cs.onSurface, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)),
                  child: Icon(Icons.add, size: 18, color: cs.surface),
                ),
              ),
            ),
          ]),
          title: const Text('Ma story', style: TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(
              mine.isEmpty ? 'Appuie pour publier une photo ou une vidéo' : '${statusTime(mine.last.createdAt)} · ${mine.length} en ligne'),
          trailing: IconButton(tooltip: 'Story texte', icon: const Icon(Icons.edit_outlined), onPressed: () => _openTextComposer(context)),
          onTap: () => mine.isEmpty ? addStatus(context) : openStatuses(context, state.myId!),
        ),
        section(state.lives.isEmpty ? 'Lives' : 'En direct'),
        const LivesSection(),
        if (recent.isNotEmpty) section('Récents'),
        for (final g in recent) contact(g),
        if (seen.isNotEmpty) section('Vus'),
        for (final g in seen) contact(g),
        if (groups.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              'Aucune story de tes contacts pour l’instant.\n\nTes stories sont chiffrées de bout en bout, visibles par les personnes avec qui tu as une discussion privée, et disparaissent au bout de 24 heures.',
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
        const SizedBox(height: 88),
      ]),
    );
  }
}

/// Bouton flottant de l'onglet Story : story texte (petit) et photo ou vidéo (grand).
class StatusFab extends StatelessWidget {
  const StatusFab({super.key});
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        FloatingActionButton.small(
          heroTag: 'status-text',
          tooltip: 'Story texte',
          onPressed: () => _openTextComposer(context),
          child: const Icon(Icons.edit),
        ),
        const SizedBox(height: 12),
        FloatingActionButton(
          heroTag: 'status-media',
          tooltip: 'Photo ou vidéo',
          onPressed: () => _pickMedia(context),
          child: const Icon(Icons.photo_camera_rounded),
        ),
      ]);
}

/// Choix du type de story à ajouter.
Future<void> addStatus(BuildContext context) => showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Photo ou vidéo'),
            onTap: () {
              Navigator.pop(ctx);
              _pickMedia(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.text_fields),
            title: const Text('Texte'),
            onTap: () {
              Navigator.pop(ctx);
              _openTextComposer(context);
            },
          ),
        ]),
      ),
    );

void _openTextComposer(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => const TextStatusComposer()));

Future<void> _pickMedia(BuildContext context) async {
  final picked = await FilePicker.pickFiles(type: FileType.media);
  if (picked.isEmpty || !context.mounted) return;
  final f = picked.first;
  final size = await f.length();
  if (size != null && size > 50 * 1024 * 1024) {
    if (context.mounted) showError(context, 'Fichier trop volumineux (50 Mo maximum)');
    return;
  }
  final bytes = await f.readAsBytes();
  if (!context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => MediaStatusComposer(name: f.name, bytes: bytes)));
}

/// Ouvre les stories d'une personne, en commençant par le premier pas encore vu.
Future<void> openStatuses(BuildContext context, String ownerId) {
  final state = AppScope.read(context);
  final items = state.statuses.where((s) => s.ownerId == ownerId).toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  if (items.isEmpty) return Future.value();
  final first = items.indexWhere((s) => !s.seen);
  return Navigator.push(
      context, MaterialPageRoute(builder: (_) => StatusViewerScreen(ownerId: ownerId, items: items, start: first < 0 ? 0 : first)));
}

/// Anneau autour de la photo : un segment par story, coloré tant qu'il n'est pas vu.
class StatusRing extends StatelessWidget {
  final int count;
  final int seenCount;
  final Widget child;
  const StatusRing({super.key, required this.count, required this.seenCount, required this.child});
  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _RingPainter(count, seenCount, brandSeed, Theme.of(context).colorScheme.outlineVariant),
        child: Padding(padding: const EdgeInsets.all(4), child: child),
      );
}

class _RingPainter extends CustomPainter {
  final int count, seen;
  final Color fresh, old;
  _RingPainter(this.count, this.seen, this.fresh, this.old);
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(1.5, 1.5, size.width - 3, size.height - 3);
    final n = math.max(1, count);
    final gap = n == 1 ? 0.0 : 0.12;
    final sweep = 2 * math.pi / n;
    for (var i = 0; i < n; i++) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..color = i < seen ? old : fresh;
      canvas.drawArc(rect, -math.pi / 2 + i * sweep + gap / 2, sweep - gap, false, p);
    }
  }

  @override
  bool shouldRepaint(_RingPainter o) => o.count != count || o.seen != seen || o.fresh != fresh || o.old != old;
}

// ---------- création ----------
class TextStatusComposer extends StatefulWidget {
  const TextStatusComposer({super.key});
  @override
  State<TextStatusComposer> createState() => _TextStatusComposerState();
}

class _TextStatusComposerState extends State<TextStatusComposer> {
  final _ctrl = TextEditingController();
  int _bg = 0;
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await AppScope.read(context).postTextStatus(text, statusBackgrounds[_bg]);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = Color(statusBackgrounds[_bg]);
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Changer la couleur',
            icon: const Icon(Icons.palette_outlined),
            onPressed: () => setState(() => _bg = (_bg + 1) % statusBackgrounds.length),
          ),
        ],
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: TextField(
            controller: _ctrl,
            autofocus: true,
            maxLength: 700,
            maxLines: null,
            textAlign: TextAlign.center,
            cursorColor: Colors.white,
            style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w600),
            decoration: const InputDecoration(
              border: InputBorder.none,
              counterText: '',
              hintText: 'Écris ta story',
              hintStyle: TextStyle(color: Colors.white60, fontSize: 28),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
      ),
      floatingActionButton: _ctrl.text.trim().isEmpty
          ? null
          : FloatingActionButton(
              onPressed: _send,
              backgroundColor: Colors.white,
              foregroundColor: bg,
              child:
                  _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send),
            ),
    );
  }
}

class MediaStatusComposer extends StatefulWidget {
  final String name;
  final Uint8List bytes;
  const MediaStatusComposer({super.key, required this.name, required this.bytes});
  @override
  State<MediaStatusComposer> createState() => _MediaStatusComposerState();
}

class _MediaStatusComposerState extends State<MediaStatusComposer> {
  final _caption = TextEditingController();
  bool _busy = false;

  bool get _isVideo => const {'mp4', 'mov', 'webm', 'mkv', '3gp'}.contains(widget.name.split('.').last.toLowerCase());

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await AppScope.read(context).postMediaStatus(widget.name, widget.bytes, caption: _caption.text);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: const Text('Nouvelle story')),
      body: Column(children: [
        Expanded(
          child: Center(
            child: _isVideo
                ? _StatusVideo(bytes: widget.bytes, name: widget.name, id: 'draft', onEnded: null)
                : Image.memory(widget.bytes, fit: BoxFit.contain),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Row(children: [
              Expanded(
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
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Publier',
                onPressed: _send,
                icon: _busy
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send_rounded),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ---------- lecture ----------
class StatusViewerScreen extends StatefulWidget {
  final String ownerId;
  final List<StatusItem> items;
  final int start;
  const StatusViewerScreen({super.key, required this.ownerId, required this.items, this.start = 0});
  @override
  State<StatusViewerScreen> createState() => _StatusViewerScreenState();
}

class _StatusViewerScreenState extends State<StatusViewerScreen> with SingleTickerProviderStateMixin {
  late int _index = widget.start;
  late final AnimationController _progress = AnimationController(vsync: this, duration: const Duration(seconds: 6))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });
  final _reply = TextEditingController();
  final _replyFocus = FocusNode();
  Uint8List? _bytes;
  Object? _error;
  int _loadToken = 0;

  StatusItem get _item => widget.items[_index];
  bool get _mine => widget.ownerId == AppScope.read(context).myId;

  @override
  void initState() {
    super.initState();
    _replyFocus.addListener(() => _replyFocus.hasFocus ? _progress.stop() : _resume());
    WidgetsBinding.instance.addPostFrameCallback((_) => _show());
  }

  @override
  void dispose() {
    _progress.dispose();
    _reply.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  void _resume() {
    if (_item.type != 'video' && (_bytes != null || !_item.isMedia)) _progress.forward();
  }

  Future<void> _show() async {
    final state = AppScope.read(context);
    final item = _item;
    final token = ++_loadToken;
    _progress.stop();
    _progress.value = 0;
    setState(() {
      _bytes = null;
      _error = null;
    });
    unawaited(state.markStatusSeen(item));
    if (!item.isMedia) {
      _progress.duration = Duration(milliseconds: (4000 + (item.content['text'] as String? ?? '').length * 40).clamp(4000, 12000));
      _progress.forward();
      return;
    }
    try {
      final bytes = await state.fetchAttachment(item.content);
      if (!mounted || token != _loadToken) return;
      setState(() => _bytes = bytes);
      if (item.type != 'video') {
        _progress.duration = const Duration(seconds: 6);
        _progress.forward();
      }
    } catch (e) {
      if (mounted && token == _loadToken) setState(() => _error = e);
    }
  }

  void _next() {
    if (_index + 1 < widget.items.length) {
      setState(() => _index++);
      _show();
    } else {
      Navigator.maybePop(context);
    }
  }

  void _previous() {
    if (_index > 0) {
      setState(() => _index--);
    }
    _show();
  }

  Future<void> _sendComment() async {
    final text = _reply.text.trim();
    if (text.isEmpty) return;
    final state = AppScope.read(context);
    try {
      await state.commentOnStatus(_item, text);
      _reply.clear();
      _replyFocus.unfocus();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Commentaire envoyé')));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _react(String? emoji) async {
    try {
      await AppScope.read(context).reactToStatus(_item, emoji == _item.myReaction ? null : emoji);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _pickReaction() async {
    _progress.stop();
    final emoji = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
            for (final e in storyReactions)
              InkWell(
                borderRadius: BorderRadius.circular(28),
                onTap: () => Navigator.pop(ctx, e),
                child: Padding(padding: const EdgeInsets.all(8), child: Text(e, style: const TextStyle(fontSize: 32))),
              ),
          ]),
        ),
      ),
    );
    if (emoji != null) await _react(emoji);
    if (mounted) _resume();
  }

  /// Pour l'auteur : qui a vu la story (avec sa réaction) et les commentaires reçus.
  Future<void> _showViewers({int initialTab = 0}) async {
    _progress.stop();
    final state = AppScope.read(context);
    final id = _item.id;
    final viewers = state.statusViewers(id);
    final comments = state.statusComments(id);
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.6,
        child: DefaultTabController(
          length: 2,
          initialIndex: initialTab,
          child: Column(children: [
            TabBar(tabs: [
              Tab(text: 'Vues (${_item.views})'),
              Tab(text: 'Commentaires (${_item.comments})'),
            ]),
            Expanded(
              child: TabBarView(children: [
                FutureBuilder<List<Map<String, dynamic>>>(
                  future: viewers,
                  builder: (ctx, snap) {
                    if (snap.hasError) return Center(child: Text('${snap.error}'));
                    if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                    final list = snap.data!;
                    if (list.isEmpty) return const Center(child: Text('Personne n’a encore vu cette story'));
                    return ListView(children: [
                      for (final v in list)
                        ListTile(
                          leading: Avatar(v['displayName'] ?? v['username'] ?? '?', userId: v['id'] as String?),
                          title: Text(v['displayName'] ?? v['username'] ?? ''),
                          subtitle: Text(statusTime(v['at'] as int)),
                          trailing: v['reaction'] == null ? null : Text(v['reaction'] as String, style: const TextStyle(fontSize: 22)),
                        ),
                    ]);
                  },
                ),
                FutureBuilder(
                  future: comments,
                  builder: (ctx, snap) {
                    if (snap.hasError) return Center(child: Text('${snap.error}'));
                    if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                    final list = snap.data!;
                    if (list.isEmpty) return const Center(child: Text('Aucun commentaire pour l’instant'));
                    return ListView(children: [
                      for (final c in list)
                        ListTile(
                          leading: Avatar(c.name, userId: c.authorId),
                          title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(c.text),
                          trailing: Text(statusTime(c.at), style: Theme.of(ctx).textTheme.bodySmall),
                        ),
                    ]);
                  },
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
    if (mounted) {
      unawaited(state.refreshStatuses());
      _resume();
    }
  }

  Future<void> _delete() async {
    _progress.stop();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer cette story ?'),
        content: const Text('Elle disparaîtra pour tous tes contacts.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer')),
        ],
      ),
    );
    if (!mounted) return;
    if (ok != true) return _resume();
    try {
      await AppScope.read(context).deleteStatus(_item.id);
      widget.items.removeAt(_index);
      if (widget.items.isEmpty) {
        if (mounted) Navigator.pop(context);
        return;
      }
      if (_index >= widget.items.length) _index = widget.items.length - 1;
      if (mounted) setState(() {});
      _show();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Widget _content() {
    final item = _item;
    if (!item.isMedia) {
      return Container(
        color: Color((item.content['bg'] as int?) ?? statusBackgrounds.first),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(32),
        child: Text(item.content['text'] as String? ?? '',
            textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w600)),
      );
    }
    if (_error != null) {
      return const Center(child: Text('Story illisible ou expirée.', style: TextStyle(color: Colors.white70)));
    }
    if (_bytes == null) return const Center(child: CircularProgressIndicator());
    if (item.type == 'video') {
      return Center(
        child: _StatusVideo(
          key: ValueKey(item.id),
          bytes: _bytes!,
          name: item.content['name'] as String? ?? 'video.mp4',
          id: item.id,
          onEnded: _next,
          onProgress: (p) => _progress.value = p,
        ),
      );
    }
    return Center(child: Image.memory(_bytes!, fit: BoxFit.contain));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final item = _item;
    final caption = item.content['caption'] as String?;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(children: [
          // Barres de progression, une par story.
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: AnimatedBuilder(
              animation: _progress,
              builder: (_, __) => Row(children: [
                for (var i = 0; i < widget.items.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: LinearProgressIndicator(
                        value: i < _index ? 1 : (i == _index ? _progress.value : 0),
                        minHeight: 2.5,
                        backgroundColor: Colors.white30,
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
          Row(children: [
            const BackButton(color: Colors.white),
            Avatar(state.nameOf(widget.ownerId), userId: widget.ownerId, radius: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_mine ? 'Moi' : state.nameOf(widget.ownerId),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                Text(statusTime(item.createdAt), style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ]),
            ),
            if (_mine) IconButton(tooltip: 'Supprimer', icon: const Icon(Icons.delete_outline, color: Colors.white), onPressed: _delete),
          ]),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPressStart: (_) => _progress.stop(),
              onLongPressEnd: (_) => _resume(),
              onTapUp: (d) {
                final w = MediaQuery.sizeOf(context).width;
                if (d.localPosition.dx < w / 3) {
                  _previous();
                } else {
                  _next();
                }
              },
              child: _content(),
            ),
          ),
          if (caption != null && caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(caption, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
            ),
          if (_mine)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                TextButton.icon(
                  onPressed: _showViewers,
                  icon: const Icon(Icons.visibility_outlined, color: Colors.white),
                  label: Text('${item.views}', style: const TextStyle(color: Colors.white)),
                ),
                TextButton.icon(
                  onPressed: _showViewers,
                  icon: const Icon(Icons.favorite, color: Colors.redAccent),
                  label: Text('${item.reactions}', style: const TextStyle(color: Colors.white)),
                ),
                TextButton.icon(
                  onPressed: () => _showViewers(initialTab: 1),
                  icon: const Icon(Icons.mode_comment_outlined, color: Colors.white),
                  label: Text('${item.comments}', style: const TextStyle(color: Colors.white)),
                ),
              ]),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _reply,
                    focusNode: _replyFocus,
                    maxLength: 500,
                    style: const TextStyle(color: Colors.white),
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendComment(),
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: 'Commenter…',
                      hintStyle: const TextStyle(color: Colors.white60),
                      filled: true,
                      fillColor: Colors.white12,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      suffixIcon: IconButton(
                          tooltip: 'Envoyer', icon: const Icon(Icons.send_rounded, color: Colors.white), onPressed: _sendComment),
                    ),
                  ),
                ),
                // J'aime (cœur) d'un geste ; appui long pour choisir une autre réaction.
                GestureDetector(
                  onLongPress: _pickReaction,
                  child: IconButton(
                    tooltip: 'J’aime (appui long : autres réactions)',
                    onPressed: () => _react('❤️'),
                    icon: item.myReaction == null
                        ? const Icon(Icons.favorite_border, color: Colors.white, size: 28)
                        : Text(item.myReaction!, style: const TextStyle(fontSize: 26)),
                  ),
                ),
                IconButton(
                  tooltip: 'Réactions',
                  onPressed: _pickReaction,
                  icon: const Icon(Icons.add_reaction_outlined, color: Colors.white),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// Vidéo d'une story, lue une fois du début à la fin.
class _StatusVideo extends StatefulWidget {
  final Uint8List bytes;
  final String name;
  final String id;
  final VoidCallback? onEnded;
  final void Function(double progress)? onProgress;
  const _StatusVideo({super.key, required this.bytes, required this.name, required this.id, required this.onEnded, this.onProgress});
  @override
  State<_StatusVideo> createState() => _StatusVideoState();
}

class _StatusVideoState extends State<_StatusVideo> {
  VideoPlayerController? _v;
  File? _tmp;
  bool _ended = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      VideoPlayerController v;
      if (kIsWeb) {
        v = VideoPlayerController.networkUrl(Uri.dataFromBytes(widget.bytes, mimeType: videoMime(widget.name)));
      } else {
        final dir = await getTemporaryDirectory();
        final safe = widget.name.replaceAll(RegExp(r'[^\w.\-]'), '_');
        _tmp = File('${dir.path}/axis-status-${widget.id.hashCode}-$safe');
        await _tmp!.writeAsBytes(widget.bytes, flush: true);
        v = VideoPlayerController.file(_tmp!);
      }
      await v.initialize();
      if (!mounted) {
        v.dispose();
        return;
      }
      v.addListener(() {
        final val = v.value;
        final total = val.duration.inMilliseconds;
        if (total > 0) widget.onProgress?.call((val.position.inMilliseconds / total).clamp(0, 1).toDouble());
        if (!_ended && total > 0 && val.position >= val.duration && !val.isPlaying) {
          _ended = true;
          widget.onEnded?.call();
        }
      });
      setState(() => _v = v);
      await v.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      widget.onEnded?.call();
    }
  }

  @override
  void dispose() {
    _v?.dispose();
    final t = _tmp;
    if (t != null) t.delete().catchError((_) => t);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const Text('Cette vidéo ne peut pas être lue ici.', style: TextStyle(color: Colors.white70));
    final v = _v;
    if (v == null) return const CircularProgressIndicator();
    return AspectRatio(aspectRatio: v.value.aspectRatio == 0 ? 9 / 16 : v.value.aspectRatio, child: VideoPlayer(v));
  }
}
