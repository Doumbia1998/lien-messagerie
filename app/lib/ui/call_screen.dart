import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../state/call_controller.dart';
import 'scope.dart';

/// Écran d'appel affiché par-dessus l'application tant qu'un appel est actif.
class CallOverlay extends StatefulWidget {
  final CallController calls;
  const CallOverlay({super.key, required this.calls});
  @override
  State<CallOverlay> createState() => _CallOverlayState();
}

class _CallOverlayState extends State<CallOverlay> {
  bool _wasActive = false;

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
    if (_wasActive && !c.active && c.endReason != null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(c.endReason!)));
    }
    _wasActive = c.active;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => widget.calls.active ? _CallScreen(calls: widget.calls) : const SizedBox.shrink();
}

class _CallScreen extends StatefulWidget {
  final CallController calls;
  const _CallScreen({required this.calls});
  @override
  State<_CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<_CallScreen> {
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
    switch (c.phase) {
      case CallPhase.outgoing:
        // « Ça sonne… » seulement quand son téléphone l'a confirmé ; avant, on appelle.
        if (!c.peerRinging) return c.video ? 'Appel vidéo…' : 'Appel…';
        return c.video ? 'Appel vidéo · Ça sonne…' : 'Ça sonne…';
      case CallPhase.incoming:
        return c.video ? 'Appel vidéo entrant' : 'Appel audio entrant';
      case CallPhase.connecting:
        return 'Connexion chiffrée…';
      case CallPhase.connected:
        if (c.reconnecting) return 'Reconnexion…';
        final d = DateTime.now().difference(c.connectedAt ?? DateTime.now());
        return '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
      case CallPhase.idle:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.calls;
    final showRemoteVideo = c.hasRemoteVideo && c.phase == CallPhase.connected;
    return Material(
      color: const Color(0xFF0B1C26),
      child: SafeArea(
        child: Stack(children: [
          if (showRemoteVideo)
            Positioned.fill(child: RTCVideoView(c.remoteRenderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
          if (c.sendingVideo && c.phase != CallPhase.incoming && c.cameraOn)
            Positioned(
              top: 16,
              right: 16,
              width: 120,
              height: 170,
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border.all(color: Colors.white70, width: 2), borderRadius: BorderRadius.circular(16)),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: RTCVideoView(c.localRenderer, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
                ),
              ),
            ),
          Align(
            alignment: showRemoteVideo ? Alignment.topLeft : const Alignment(0, -0.35),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: showRemoteVideo ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                children: [
                  if (!showRemoteVideo) ...[Avatar(c.peerName, userId: c.peerId, radius: 52), const SizedBox(height: 16)],
                  Text(c.peerName, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.lock, size: 14, color: Colors.white70),
                    const SizedBox(width: 4),
                    Text(_status, style: const TextStyle(color: Colors.white70, fontSize: 15)),
                  ]),
                  if (c.phase == CallPhase.outgoing && c.reachNote != null) ...[
                    const SizedBox(height: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: Text(c.reachNote!,
                          textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, fontSize: 13)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 40),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (c.audioNote != null && c.phase != CallPhase.incoming) ...[
                  AudioNoteBox(c.audioNote!),
                  const SizedBox(height: 16),
                ],
                c.phase == CallPhase.incoming ? _incomingButtons(c) : _activeButtons(c),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _incomingButtons(CallController c) => Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        _RoundButton(icon: Icons.call_end, color: Colors.red, label: 'Refuser', onTap: c.decline),
        _RoundButton(icon: c.video ? Icons.videocam : Icons.call, color: Colors.green, label: 'Accepter', onTap: c.accept),
      ]);

  Widget _activeButtons(CallController c) => Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        _RoundButton(icon: c.micOn ? Icons.mic : Icons.mic_off, label: c.micOn ? 'Micro' : 'Muet', onTap: c.toggleMic, active: !c.micOn),
        if (c.canToggleSpeaker)
          _RoundButton(icon: c.speakerOn ? Icons.volume_up : Icons.volume_down, label: 'Haut-parleur', onTap: c.toggleSpeaker, active: c.speakerOn),
        if (c.sendingVideo) _RoundButton(icon: c.cameraOn ? Icons.videocam : Icons.videocam_off, label: 'Caméra', onTap: c.toggleCamera, active: !c.cameraOn),
        if (c.sendingVideo) _RoundButton(icon: Icons.cameraswitch, label: 'Retourner', onTap: c.switchCamera),
        if (!c.sendingVideo && c.phase == CallPhase.connected) _RoundButton(icon: Icons.videocam_outlined, label: 'Vidéo', onTap: c.enableVideo),
        _RoundButton(icon: Icons.call_end, color: Colors.red, label: 'Raccrocher', onTap: () => c.hangup()),
      ]);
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
              padding: const EdgeInsets.all(18),
              child: Icon(icon, size: 30, color: color != null ? Colors.white : (active ? Colors.black : Colors.white)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
      ]);
}

/// Petit message sur fond sombre au-dessus des boutons (ex. sortie du son non modifiable dans le navigateur).
class AudioNoteBox extends StatelessWidget {
  final String text;
  const AudioNoteBox(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(maxWidth: 340),
        margin: const EdgeInsets.symmetric(horizontal: 20),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
        child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 13)),
      );
}
