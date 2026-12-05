import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../services/voice.dart';
import '../state/app_state.dart';
import 'conversation_info_screen.dart';
import 'home_screen.dart' show formatTime;
import 'scope.dart';

class ChatScreen extends StatefulWidget {
  final String convId;
  const ChatScreen({super.key, required this.convId});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  bool _sending = false;
  late final AppState _state;
  final _recorder = VoiceRecorder();
  bool _recording = false;
  bool _holding = false; // appui maintenu (relâcher = envoyer)
  Timer? _tick;
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _state = AppScope.read(context);
    _input.addListener(() {
      final has = _input.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _state.markRead(widget.convId));
  }

  @override
  void dispose() {
    if (_state.openConversation == widget.convId) _state.openConversation = null;
    _input.dispose();
    _tick?.cancel();
    if (_recording) _recorder.cancel();
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _sending = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _call(Conversation conv, {required bool video}) async {
    try {
      await _state.startCall(conv, video: video);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _sendText() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    _run(() => _state.sendText(widget.convId, text));
  }

  Future<void> _startRecording({bool hold = false}) async {
    if (_recording || _sending) return;
    try {
      final ok = await _recorder.start();
      if (!ok) {
        if (mounted) showError(context, "Autorise l'accès au micro pour envoyer des messages vocaux.");
        return;
      }
    } catch (e) {
      if (mounted) showError(context, 'Micro indisponible : $e');
      return;
    }
    if (!mounted) {
      await _recorder.cancel();
      return;
    }
    setState(() {
      _recording = true;
      _holding = hold;
    });
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      if (_recorder.elapsed > const Duration(minutes: 15)) {
        _stopRecording(send: true); // limite de sécurité
      } else {
        setState(() {});
      }
    });
  }

  Future<void> _stopRecording({required bool send}) async {
    if (!_recording) return;
    _tick?.cancel();
    setState(() {
      _recording = false;
      _holding = false;
    });
    if (!send) {
      await _recorder.cancel();
      return;
    }
    VoiceClip? clip;
    try {
      clip = await _recorder.stop();
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (clip == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Message trop court. Maintiens le micro ou touche-le pour enregistrer.')));
      }
      return;
    }
    final c = clip;
    await _run(() => _state.sendVoice(widget.convId, c));
  }

  Widget _recordingBar(ColorScheme cs, {bool showSend = true}) {
    final d = _recorder.elapsed;
    final blink = d.inMilliseconds ~/ 500 % 2 == 0;
    return Row(children: [
      IconButton(
        tooltip: 'Annuler',
        onPressed: () => _stopRecording(send: false),
        icon: Icon(Icons.delete_outline, color: cs.error),
      ),
      Expanded(
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(24)),
          child: Row(children: [
            Icon(Icons.fiber_manual_record, size: 14, color: blink ? Colors.red : Colors.red.withValues(alpha: 0.25)),
            const SizedBox(width: 8),
            Text(formatDuration(d), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()], fontSize: 16)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(_holding ? 'Relâche pour envoyer' : 'Enregistrement…',
                  style: TextStyle(color: cs.onSurfaceVariant), overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
      ),
      if (showSend) const SizedBox(width: 6),
      if (showSend) IconButton.filled(tooltip: 'Envoyer le vocal', onPressed: () => _stopRecording(send: true), icon: const Icon(Icons.send_rounded)),
    ]);
  }

  Future<void> _attach() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty) return;
    final f = picked.first;
    final size = await f.length();
    if (size != null && size > 50 * 1024 * 1024) {
      if (mounted) showError(context, 'Fichier trop volumineux (50 Mo maximum)');
      return;
    }
    await _run(() async => _state.sendFile(widget.convId, f.name, await f.readAsBytes()));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final conv = state.conv(widget.convId);
    if (conv == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('Tu ne fais plus partie de cette conversation.')));
    }
    final msgs = state.messages[conv.id] ?? const <ChatMessage>[];
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ConversationInfoScreen(convId: conv.id))),
          child: Row(children: [
            Avatar(conv.title(state.myId!), userId: conv.other(state.myId!)?.id, group: conv.isGroup, radius: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(conv.title(state.myId!), overflow: TextOverflow.ellipsis),
                Text(conv.isGroup ? '${conv.members.length} membres' : 'Chiffré de bout en bout',
                    style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
          ]),
        ),
        actions: [
          if (!conv.isGroup) ...[
            IconButton(tooltip: 'Appel vidéo', icon: const Icon(Icons.videocam_outlined), onPressed: () => _call(conv, video: true)),
            IconButton(tooltip: 'Appel audio', icon: const Icon(Icons.call_outlined), onPressed: () => _call(conv, video: false)),
          ] else
            IconButton(
              tooltip: 'Appels de groupe : bientôt',
              icon: const Icon(Icons.call_outlined),
              onPressed: () => showError(context, 'Les appels de groupe arrivent bientôt. Les appels à deux fonctionnent déjà.'),
            ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: ListView.builder(
            reverse: true,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            itemCount: msgs.length + 1,
            itemBuilder: (context, i) {
              if (i == msgs.length) return const _E2eeBanner();
              final m = msgs[msgs.length - 1 - i];
              return _Bubble(message: m, mine: m.senderId == state.myId, showSender: conv.isGroup);
            },
          ),
        ),
        if (_sending) const LinearProgressIndicator(minHeight: 2),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
            child: _recording && !_holding ? _recordingBar(cs) : Row(children: [
              if (_recording)
                Expanded(child: _recordingBar(cs, showSend: false))
              else ...[
              IconButton(onPressed: _sending ? null : _attach, icon: const Icon(Icons.attach_file), tooltip: 'Photo, vidéo, document, audio'),
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 5,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendText(),
                  decoration: InputDecoration(
                    hintText: 'Message',
                    filled: true,
                    fillColor: cs.surfaceContainerHighest,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (_hasText)
                IconButton.filled(onPressed: _sending ? null : _sendText, icon: const Icon(Icons.send_rounded)),
              ],
              if (!_hasText && (!_recording || _holding))
                GestureDetector(
                  key: const ValueKey('mic'),
                  // Appui maintenu : enregistre tant qu'on garde le doigt, relâcher envoie.
                  onLongPressStart: (_) => _startRecording(hold: true),
                  onLongPressEnd: (_) {
                    if (_holding) _stopRecording(send: true);
                  },
                  child: _recording
                      ? Container(
                          width: 48,
                          height: 48,
                          decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                          child: const Icon(Icons.mic, color: Colors.white),
                        )
                      : IconButton.filled(
                          tooltip: 'Message vocal (toucher ou maintenir)',
                          onPressed: _sending ? null : () => _startRecording(),
                          icon: const Icon(Icons.mic),
                        ),
                ),
            ]),
          ),
        ),
      ]),
    );
  }
}

String formatDuration(Duration d) {
  final s = d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

class _E2eeBanner extends StatelessWidget {
  const _E2eeBanner();
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(12)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.lock, size: 14, color: cs.onSecondaryContainer),
          const SizedBox(width: 6),
          Flexible(
            child: Text('Messages et fichiers chiffrés de bout en bout. Même le serveur ne peut pas les lire.',
                style: TextStyle(fontSize: 12, color: cs.onSecondaryContainer)),
          ),
        ]),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final ChatMessage message;
  final bool mine;
  final bool showSender;
  const _Bubble({required this.message, required this.mine, required this.showSender});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = mine ? cs.primary : cs.surfaceContainerHigh;
    final fg = mine ? cs.onPrimary : cs.onSurface;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(mine ? 18 : 4),
              bottomRight: Radius.circular(mine ? 4 : 18),
            ),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (showSender && !mine)
              Text(message.senderName, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: cs.tertiary)),
            if (message.type == 'text')
              Text(message.content['text'] ?? '', style: TextStyle(color: fg, fontSize: 15))
            else
              _Attachment(message: message, fg: fg),
            const SizedBox(height: 2),
            Text(formatTime(message.ts), style: TextStyle(fontSize: 10.5, color: fg.withValues(alpha: 0.7))),
          ]),
        ),
      ),
    );
  }
}

class _Attachment extends StatefulWidget {
  final ChatMessage message;
  final Color fg;
  const _Attachment({required this.message, required this.fg});
  @override
  State<_Attachment> createState() => _AttachmentState();
}

class _AttachmentState extends State<_Attachment> {
  Future<Uint8List>? _data;

  @override
  void initState() {
    super.initState();
    if (widget.message.type == 'image') _data = AppScope.read(context).fetchAttachment(widget.message.content);
  }

  Future<void> _save() async {
    try {
      final bytes = await AppScope.read(context).fetchAttachment(widget.message.content);
      await FilePicker.saveFile(fileName: widget.message.content['name'] ?? 'fichier', bytes: bytes);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.message.content;
    if (widget.message.type == 'image') {
      return GestureDetector(
        onLongPress: _save,
        child: FutureBuilder<Uint8List>(
          future: _data,
          builder: (context, snap) => snap.hasData
              ? ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(snap.data!, width: 240, fit: BoxFit.cover))
              : SizedBox(
                  width: 240,
                  height: 160,
                  child: Center(child: snap.hasError ? Icon(Icons.broken_image, color: widget.fg) : const CircularProgressIndicator()),
                ),
        ),
      );
    }
    if (widget.message.type == 'audio') {
      return GestureDetector(onLongPress: _save, child: _VoiceBubble(message: widget.message, fg: widget.fg));
    }
    final icon = switch (widget.message.type) { 'video' => Icons.movie_outlined, 'audio' => Icons.mic_none, _ => Icons.description_outlined };
    final size = (c['size'] as int? ?? 0);
    final label = size > 1024 * 1024 ? '${(size / 1024 / 1024).toStringAsFixed(1)} Mo' : '${(size / 1024).ceil()} Ko';
    return InkWell(
      onTap: _save,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: widget.fg, size: 32),
        const SizedBox(width: 8),
        Flexible(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c['name'] ?? 'Fichier', style: TextStyle(color: widget.fg, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
            Text('$label · toucher pour enregistrer', style: TextStyle(color: widget.fg.withValues(alpha: 0.8), fontSize: 12)),
          ]),
        ),
      ]),
    );
  }
}

/// Lecteur d'un message vocal dans la bulle : lecture/pause, progression, durée.
class _VoiceBubble extends StatefulWidget {
  final ChatMessage message;
  final Color fg;
  const _VoiceBubble({required this.message, required this.fg});
  @override
  State<_VoiceBubble> createState() => _VoiceBubbleState();
}

class _VoiceBubbleState extends State<_VoiceBubble> {
  final _vp = VoicePlayer.instance;
  bool _loading = false;
  Duration _pos = Duration.zero;
  Duration? _total;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;

  String get _id => widget.message.id;
  bool get _playing => _vp.current.value == _id;

  @override
  void initState() {
    super.initState();
    final ms = widget.message.content['duration'];
    if (ms is int) _total = Duration(milliseconds: ms);
    _vp.current.addListener(_changed);
    _posSub = _vp.player.onPositionChanged.listen((p) {
      if (_playing && mounted) setState(() => _pos = p);
    });
    _durSub = _vp.player.onDurationChanged.listen((d) {
      if (_playing && mounted && d > Duration.zero) setState(() => _total = d);
    });
  }

  void _changed() {
    if (!mounted) return;
    // Fin de lecture ou autre vocal lancé : on revient au début.
    if (!_playing && _vp.pausedId != _id) _pos = Duration.zero;
    setState(() {});
  }

  @override
  void dispose() {
    _vp.current.removeListener(_changed);
    _posSub?.cancel();
    _durSub?.cancel();
    super.dispose();
  }

  Future<void> _toggle() async {
    try {
      if (_playing) {
        await _vp.pause();
      } else if (_vp.pausedId == _id) {
        await _vp.resume(_id);
      } else {
        setState(() => _loading = true);
        final c = widget.message.content;
        final bytes = await AppScope.read(context).fetchAttachment(c);
        await _vp.play(_id, bytes, c['name'] as String? ?? 'vocal.m4a', c['mime'] as String?);
      }
    } catch (e) {
      if (mounted) showError(context, 'Lecture impossible : $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.fg;
    final total = _total;
    final progress = total == null || total.inMilliseconds == 0 ? 0.0 : (_pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    final shown = _playing || _vp.pausedId == _id ? _pos : (total ?? Duration.zero);
    final voice = widget.message.content['voice'] == true;
    return SizedBox(
      width: 230,
      child: Row(children: [
        SizedBox(
          width: 44,
          height: 44,
          child: _loading
              ? Padding(padding: const EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2.5, color: fg))
              : IconButton(
                  padding: EdgeInsets.zero,
                  onPressed: _toggle,
                  icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: fg, size: 34),
                ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (!voice)
              Text(widget.message.content['name'] ?? 'Audio',
                  style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                color: fg,
                backgroundColor: fg.withValues(alpha: 0.25),
              ),
            ),
            const SizedBox(height: 6),
            Row(children: [
              if (voice) Icon(Icons.mic, size: 14, color: fg.withValues(alpha: 0.8)),
              if (voice) const SizedBox(width: 2),
              Text(formatDuration(shown), style: TextStyle(color: fg.withValues(alpha: 0.8), fontSize: 12)),
            ]),
          ]),
        ),
      ]),
    );
  }
}
