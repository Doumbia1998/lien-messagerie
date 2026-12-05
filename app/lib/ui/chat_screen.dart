import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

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

  @override
  void initState() {
    super.initState();
    _state = AppScope.read(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _state.markRead(widget.convId));
  }

  @override
  void dispose() {
    if (_state.openConversation == widget.convId) _state.openConversation = null;
    _input.dispose();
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
            child: Row(children: [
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
              IconButton.filled(onPressed: _sending ? null : _sendText, icon: const Icon(Icons.send_rounded)),
            ]),
          ),
        ),
      ]),
    );
  }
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
