import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../state/call_controller.dart';
import '../state/group_call.dart';
import 'call_screen.dart' show AudioNoteBox;
import 'scope.dart';

/// Écran d'appel de groupe, affiché par-dessus l'application tant que l'appel est actif.
class GroupCallOverlay extends StatefulWidget {
  final GroupCallController calls;
  const GroupCallOverlay({super.key, required this.calls});
  @override
  State<GroupCallOverlay> createState() => _GroupCallOverlayState();
}

class _GroupCallOverlayState extends State<GroupCallOverlay> {
  bool _wasActive = false;
  String? _shownNote;

  @override
  void initState() {
    super.initState();
    widget.calls.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.calls.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final c = widget.calls;
    final note = c.endReason;
    // Fin de l'appel, ou un membre déjà en appel pendant que ça sonne.
    if (note != null && note != _shownNote && (_wasActive || c.active)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(note)));
    }
    _shownNote = note;
    _wasActive = c.active;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => widget.calls.active ? _GroupCallScreen(calls: widget.calls) : const SizedBox.shrink();
}

class _GroupCallScreen extends StatefulWidget {
  final GroupCallController calls;
  const _GroupCallScreen({required this.calls});
  @override
  State<_GroupCallScreen> createState() => _GroupCallScreenState();
}

class _GroupCallScreenState extends State<_GroupCallScreen> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.calls.phase == CallPhase.connected) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String get _status {
    final c = widget.calls;
    final kind = c.video ? 'Appel vidéo de groupe' : 'Appel de groupe';
    switch (c.phase) {
      case CallPhase.outgoing:
        return '$kind · Ça sonne chez les membres…';
      case CallPhase.incoming:
        return '$kind · ${c.initiatorName} t’appelle';
      case CallPhase.connecting:
        return 'Connexion chiffrée…';
      case CallPhase.connected:
        final d = DateTime.now().difference(c.connectedAt ?? DateTime.now());
        final n = c.connectedPeers.length + 1;
        return '$n participants · ${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
      case CallPhase.idle:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.calls;
    final inCall = c.phase == CallPhase.connected || c.phase == CallPhase.connecting || c.phase == CallPhase.outgoing;
    return Material(
      color: const Color(0xFF0B1C26),
      child: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Row(children: [
              Avatar(c.groupName, group: true, radius: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.groupName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w600)),
                  Row(children: [
                    const Icon(Icons.lock, size: 13, color: Colors.white70),
                    const SizedBox(width: 4),
                    Flexible(child: Text(_status, style: const TextStyle(color: Colors.white70, fontSize: 13), overflow: TextOverflow.ellipsis)),
                  ]),
                ]),
              ),
            ]),
          ),
          Expanded(
            child: c.phase == CallPhase.incoming
                ? Center(child: Avatar(c.initiatorName, userId: c.initiatorId, radius: 60))
                : inCall
                    ? _grid(c)
                    : const SizedBox.shrink(),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (c.audioNote != null && c.phase != CallPhase.incoming) ...[
                AudioNoteBox(c.audioNote!),
                const SizedBox(height: 12),
              ],
              c.phase == CallPhase.incoming ? _incomingButtons(c) : _activeButtons(c),
            ]),
          ),
        ]),
      ),
    );
  }

  /// Mosaïque : moi + chaque participant (vidéo si elle arrive, sinon sa photo).
  Widget _grid(GroupCallController c) {
    final tiles = <Widget>[
      _Tile(
        name: 'Moi',
        renderer: c.sendingVideo && c.cameraOn ? c.localRenderer : null,
        mirror: true,
        muted: !c.micOn,
      ),
      for (final p in c.peers.values)
        _Tile(
          name: p.name,
          userId: p.id,
          renderer: p.connected && p.hasVideo ? p.renderer : null,
          connecting: !p.connected,
        ),
    ];
    return LayoutBuilder(builder: (context, box) {
      final n = tiles.length;
      final cols = n <= 1 ? 1 : (n <= 4 ? 2 : 3);
      final rows = (n / cols).ceil();
      const gap = 6.0;
      final w = (box.maxWidth - gap * (cols + 1)) / cols;
      final h = (box.maxHeight - gap * (rows + 1)) / rows;
      return Padding(
        padding: const EdgeInsets.all(gap),
        child: Wrap(
          spacing: gap,
          runSpacing: gap,
          alignment: WrapAlignment.center,
          children: [for (final t in tiles) SizedBox(width: w, height: h, child: t)],
        ),
      );
    });
  }

  Widget _incomingButtons(GroupCallController c) => Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        _RoundButton(icon: Icons.call_end, color: Colors.red, label: 'Refuser', onTap: c.decline),
        _RoundButton(icon: c.video ? Icons.videocam : Icons.call, color: Colors.green, label: 'Rejoindre', onTap: c.accept),
      ]);

  Widget _activeButtons(GroupCallController c) => Wrap(alignment: WrapAlignment.center, spacing: 16, runSpacing: 12, children: [
        _RoundButton(icon: c.micOn ? Icons.mic : Icons.mic_off, label: c.micOn ? 'Micro' : 'Muet', onTap: c.toggleMic, active: !c.micOn),
        if (c.canToggleSpeaker)
          _RoundButton(icon: c.speakerOn ? Icons.volume_up : Icons.volume_down, label: 'Haut-parleur', onTap: c.toggleSpeaker, active: c.speakerOn),
        if (c.sendingVideo) _RoundButton(icon: c.cameraOn ? Icons.videocam : Icons.videocam_off, label: 'Caméra', onTap: c.toggleCamera, active: !c.cameraOn),
        if (c.sendingVideo) _RoundButton(icon: Icons.cameraswitch, label: 'Retourner', onTap: c.switchCamera),
        _RoundButton(icon: Icons.call_end, color: Colors.red, label: 'Quitter', onTap: () => c.hangup()),
      ]);
}

class _Tile extends StatelessWidget {
  final String name;
  final String? userId;
  final RTCVideoRenderer? renderer;
  final bool mirror;
  final bool muted;
  final bool connecting;
  const _Tile({required this.name, this.userId, this.renderer, this.mirror = false, this.muted = false, this.connecting = false});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: ColoredBox(
          color: const Color(0xFF16303F),
          child: Stack(fit: StackFit.expand, children: [
            if (renderer != null)
              RTCVideoView(renderer!, mirror: mirror, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)
            else
              Center(child: Avatar(name, userId: userId, radius: 34)),
            if (connecting) const Center(child: SizedBox(width: 84, height: 84, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54))),
            Positioned(
              left: 8,
              bottom: 8,
              right: 8,
              child: Row(children: [
                if (muted) const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.mic_off, size: 16, color: Colors.white)),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(8)),
                    child: Text(connecting ? '$name · connexion…' : name,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12)),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      );
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final bool active;
  const _RoundButton({required this.icon, required this.label, required this.onTap, this.color, this.active = false});

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        Material(
          color: color ?? (active ? Colors.white : Colors.white24),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Icon(icon, size: 28, color: color != null ? Colors.white : (active ? Colors.black : Colors.white)),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
      ]);
}
