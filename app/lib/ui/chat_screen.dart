import 'dart:async';
import 'dart:convert' show base64;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
// Le sélecteur d'emojis est construit avec les widgets Material du SDK : on lui fournit leur contexte.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as sdk;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../config.dart' show brandAccent;
import '../services/appearance.dart';
import '../services/chat_wallpaper.dart';
import '../services/search_text.dart';
import '../services/translator.dart';
import '../services/voice.dart';
import '../services/whatsapp_import.dart' show audioDurationMs, isWhatsAppSystemText;
import '../state/app_state.dart';
import 'business_screens.dart';
import 'conversation_info_screen.dart';
import 'cotisation_screens.dart';
import 'media_viewer.dart';
import 'scheduled_screens.dart';
import 'scope.dart';
import 'swipe_to_reply.dart';
import 'storage_screen.dart' show StorageBanner, isStorageFull, showStorageFullDialog;
import 'translate_ui.dart';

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
  final _selected = <String>{};
  ChatMessage? _replyTo;
  ChatMessage? _editing;
  final _focus = FocusNode();
  bool _emojiOpen = false;
  // Recherche dans la discussion : texte cherché, message trouvé affiché, et
  // une clé par message pour pouvoir faire défiler la liste jusqu'à lui.
  bool _searching = false;
  final _search = TextEditingController();
  String? _hitId;
  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _state = AppScope.read(context);
    _input.addListener(() {
      final has = _input.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
      // « écrit… » chez les autres tant qu'il y a du texte (pas pendant une modification de message).
      if (!_recording) _state.setMyActivity(widget.convId, has && _editing == null ? PeerActivity.typing : null);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _state.markRead(widget.convId));
  }

  @override
  void dispose() {
    if (_state.openConversation == widget.convId) _state.openConversation = null;
    _state.setMyActivity(widget.convId, null);
    _input.dispose();
    _focus.dispose();
    _search.dispose();
    _scroll.dispose();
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
      if (!mounted) return;
      // Espace plein : on explique et on propose directement l'achat de stockage.
      if (isStorageFull(e)) {
        await showStorageFullDialog(context, e);
      } else {
        showError(context, e);
      }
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

  Future<void> _groupCall(Conversation conv, {required bool video}) async {
    try {
      await _state.startGroupCall(conv, video: video);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _sendText() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    final editing = _editing, reply = _replyTo;
    setState(() {
      _editing = null;
      _replyTo = null;
    });
    if (editing != null) {
      if (text != editing.content['text']) _run(() => _state.editMessage(editing, text));
    } else {
      _run(() => _state.sendText(widget.convId, text, replyTo: reply));
    }
  }

  /// Programmer le message écrit : il partira tout seul à l'heure choisie.
  Future<void> _scheduleText() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    if (await scheduleMessageFlow(context, widget.convId, text) && mounted) {
      _input.clear();
      setState(() => _replyTo = null);
    }
  }

  // ---------- sélection et actions sur les messages ----------
  List<ChatMessage> _selectedMessages() =>
      (_state.messages[widget.convId] ?? const <ChatMessage>[]).where((m) => _selected.contains(m.id)).toList();

  void _toggleSelect(ChatMessage m) {
    if (m.type == 'system') return;
    setState(() => _selected.contains(m.id) ? _selected.remove(m.id) : _selected.add(m.id));
  }

  void _clearSelection() => setState(_selected.clear);

  /// Bascule entre le clavier et le panneau d'emojis.
  void _toggleEmoji() {
    if (_emojiOpen) {
      setState(() => _emojiOpen = false);
      _focus.requestFocus();
    } else {
      _focus.unfocus();
      setState(() => _emojiOpen = true);
    }
  }

  Widget _emojiPanel(ColorScheme cs) {
    final bg = cs.surfaceContainerLow;
    return Localizations.override(
      context: context,
      delegates: const [sdk.DefaultMaterialLocalizations.delegate],
      child: sdk.Theme(
        data: sdk.ThemeData(colorScheme: sdk.ColorScheme.fromSeed(seedColor: cs.primary, brightness: cs.brightness)),
        child: sdk.Material(color: bg, child: _emojiPicker(cs, bg)),
      ),
    );
  }

  Widget _emojiPicker(ColorScheme cs, Color bg) {
    return EmojiPicker(
      textEditingController: _input,
      config: Config(
        height: 290,
        locale: const Locale('fr'),
        checkPlatformCompatibility: true,
        emojiViewConfig: EmojiViewConfig(
          backgroundColor: bg,
          columns: 8,
          emojiSizeMax: 28 * (defaultTargetPlatform == TargetPlatform.iOS ? 1.2 : 1.0),
          noRecents: Text('Aucun emoji récent', style: TextStyle(fontSize: 18, color: cs.onSurfaceVariant)),
        ),
        categoryViewConfig: CategoryViewConfig(
          backgroundColor: bg,
          indicatorColor: cs.primary,
          iconColor: cs.onSurfaceVariant,
          iconColorSelected: cs.primary,
          backspaceColor: cs.primary,
          dividerColor: cs.outlineVariant,
        ),
        bottomActionBarConfig: BottomActionBarConfig(
          backgroundColor: bg,
          buttonColor: bg,
          buttonIconColor: cs.onSurfaceVariant,
        ),
        searchViewConfig: SearchViewConfig(
          backgroundColor: bg,
          buttonIconColor: cs.onSurfaceVariant,
          hintText: 'Rechercher un emoji',
        ),
        skinToneConfig: SkinToneConfig(dialogBackgroundColor: cs.surfaceContainerHigh, indicatorColor: cs.onSurfaceVariant),
      ),
    );
  }

  void _reply() {
    final m = _selectedMessages().firstOrNull;
    if (m == null) return;
    _replyWith(m);
  }

  /// Répondre à ce message : il s'affiche au-dessus de la zone de saisie.
  void _replyWith(ChatMessage m) {
    setState(() {
      _replyTo = m;
      _editing = null;
      _selected.clear();
    });
    _focus.requestFocus();
  }

  void _edit() {
    final m = _selectedMessages().firstOrNull;
    if (m == null) return;
    setState(() {
      _editing = m;
      _replyTo = null;
      _selected.clear();
    });
    _input.text = m.content['text'] ?? '';
    _input.selection = TextSelection.collapsed(offset: _input.text.length);
    _focus.requestFocus();
  }

  Future<void> _delete() async {
    final list = _selectedMessages();
    if (list.isEmpty) return;
    final allMine = list.every((m) => m.senderId == _state.myId && !m.isDeleted);
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(list.length > 1 ? 'Supprimer ${list.length} messages ?' : 'Supprimer le message ?'),
        actionsOverflowDirection: VerticalDirection.down,
        actionsOverflowAlignment: OverflowBarAlignment.end,
        actions: [
          if (allMine) TextButton(onPressed: () => Navigator.pop(ctx, 'all'), child: const Text('Supprimer pour tout le monde')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'me'), child: const Text('Supprimer pour moi')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    _clearSelection();
    if (choice == 'all') {
      await _run(() => _state.deleteForEveryone(list));
    } else {
      await _state.deleteForMe(widget.convId, list.map((m) => m.id).toSet());
    }
  }

  /// Texte d'un message qu'on peut copier (texte ou légende d'une photo, vidéo, fichier).
  String? _copyableText(ChatMessage m) => m.isDeleted ? null : translatableText(m.content);

  /// Copier : un message → son texte ; plusieurs → « [date heure] Nom : texte », comme WhatsApp.
  Future<void> _copy() async {
    final list = _selectedMessages().where((m) => _copyableText(m) != null).toList()..sort((a, b) => a.ts.compareTo(b.ts));
    if (list.isEmpty) return;
    String two(int n) => n.toString().padLeft(2, '0');
    String line(ChatMessage m) {
      final d = DateTime.fromMillisecondsSinceEpoch(m.ts);
      final who = m.senderId == _state.myId ? 'Moi' : m.senderName;
      return '[${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}] $who : ${_copyableText(m)}';
    }

    final text = list.length == 1 ? _copyableText(list.first)! : list.map(line).join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _clearSelection();
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(list.length == 1 ? 'Message copié' : '${list.length} messages copiés')));
  }

  /// Sélectionner une partie du texte d'un message, pour n'en copier qu'un morceau.
  Future<void> _selectText() async {
    final m = _selectedMessages().firstOrNull;
    final text = m == null ? null : _copyableText(m);
    if (text == null) return;
    _clearSelection();
    final messenger = ScaffoldMessenger.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sélectionner le texte', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('Appuie longuement sur un mot puis déplace les poignées.', style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.55),
              child: SingleChildScrollView(child: SelectableText(text, style: const TextStyle(fontSize: 17))),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Tout copier'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: text));
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  messenger.showSnackBar(const SnackBar(content: Text('Message copié')));
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _forward() async {
    final list = _selectedMessages().where((m) => !m.isDeleted).toList();
    if (list.isEmpty) return;
    final targets = await Navigator.push<List<String>>(context, MaterialPageRoute(builder: (_) => const _ForwardScreen()));
    if (targets == null || targets.isEmpty || !mounted) return;
    _clearSelection();
    await _run(() => _state.forward(list, targets));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(targets.length == 1 ? 'Message transféré' : 'Message transféré à ${targets.length} discussions')));
    }
  }

  Future<void> _info() async {
    final m = _selectedMessages().firstOrNull;
    if (m == null) return;
    _clearSelection();
    String full(int ts) {
      final d = DateTime.fromMillisecondsSinceEpoch(ts);
      String two(int n) => n.toString().padLeft(2, '0');
      return '${two(d.day)}/${two(d.month)}/${d.year} à ${two(d.hour)}:${two(d.minute)}';
    }

    final c = m.content;
    final size = c['size'] as int?;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Infos du message'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          _InfoRow(Icons.person_outline, m.senderId == _state.myId ? 'Envoyé par vous' : 'Envoyé par ${m.senderName}'),
          _InfoRow(Icons.schedule, full(m.ts)),
          if (c['edited'] is int) _InfoRow(Icons.edit_outlined, 'Modifié le ${full(c['edited'])}'),
          if (c['forwarded'] == true) const _InfoRow(Icons.shortcut, 'Message transféré'),
          if (size != null)
            _InfoRow(Icons.attach_file,
                '${c['name'] ?? 'Fichier'} · ${size > 1024 * 1024 ? '${(size / 1024 / 1024).toStringAsFixed(1)} Mo' : '${(size / 1024).ceil()} Ko'}'),
          const _InfoRow(Icons.lock_outline, 'Chiffré de bout en bout'),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
  }

  // ---------- traduction ----------
  Future<void> _translate({bool chooseLanguage = false}) async {
    final m = _selectedMessages().firstOrNull;
    final text = m == null ? null : translatableText(m.content);
    if (m == null || text == null) return;
    final tr = _state.translations;
    if (chooseLanguage) {
      final lang = await pickTranslationLanguage(context, tr.target);
      if (lang == null || !mounted) return;
      await tr.setTarget(lang);
    } else if (tr.entry(m.id) != null) {
      _clearSelection();
      tr.hide(m.id); // deuxième appui : revenir à l'original
      return;
    }
    if (!mounted) return;
    _clearSelection();
    await tr.translate(m.id, text);
  }

  /// Traduction automatique des messages reçus (si activée pour cette discussion).
  void _autoTranslate(ChatMessage m) {
    final tr = _state.translations;
    if (m.senderId == _state.myId || tr.entry(m.id) != null) return;
    final text = translatableText(m.content);
    if (text == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && tr.entry(m.id) == null) tr.translate(m.id, text, auto: true);
    });
  }

  /// Texte d'un message parcouru par la recherche (texte, légende, nom de fichier).
  static String searchableText(ChatMessage m) {
    if (m.isDeleted || m.type == 'system') return '';
    final c = m.content;
    return [c['text'], c['caption'], if (m.type != 'text' && m.type != 'voice') c['name']].whereType<String>().join(' ');
  }

  /// Messages trouvés, du plus récent au plus ancien.
  List<String> _hits(List<ChatMessage> msgs) {
    final q = _search.text.trim();
    if (!_searching || q.isEmpty) return const [];
    return [
      for (final m in msgs.reversed)
        if (textMatches(searchableText(m), q)) m.id
    ];
  }

  void _openSearch() {
    setState(() {
      _searching = true;
      _emojiOpen = false;
    });
  }

  void _closeSearch() {
    _search.clear();
    setState(() {
      _searching = false;
      _hitId = null;
    });
  }

  void _onSearchChanged(String _) {
    final hits = _hits(_state.messages[widget.convId] ?? const []);
    setState(() => _hitId = hits.firstOrNull);
    if (_hitId != null) _goTo(_hitId!);
  }

  /// Résultat suivant : [older] vers les messages plus anciens (vers le haut).
  void _step(bool older) {
    final hits = _hits(_state.messages[widget.convId] ?? const []);
    if (hits.isEmpty) return;
    final i = hits.indexOf(_hitId ?? '');
    final next = i < 0 ? 0 : (older ? i + 1 : i - 1);
    if (next < 0 || next >= hits.length) {
      showError(context, older ? 'Pas d’autre résultat plus ancien' : 'C’est le résultat le plus récent');
      return;
    }
    setState(() => _hitId = hits[next]);
    _goTo(hits[next]);
  }

  /// Fait défiler la liste jusqu'au message [id], même s'il n'est pas encore affiché.
  Future<void> _goTo(String id) async {
    final msgs = _state.messages[widget.convId] ?? const <ChatMessage>[];
    // Position dans la liste affichée (inversée : 0 = message le plus récent).
    final pos = {for (var k = 0; k < msgs.length; k++) msgs[k].id: msgs.length - 1 - k};
    final target = pos[id];
    if (target == null) return;
    for (var n = 0; n < 400 && mounted && _hitId == id; n++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scroll.hasClients) return;
      final ctx = _keys[id]?.currentContext;
      if (ctx != null) {
        if (ctx.mounted) {
          await Scrollable.ensureVisible(ctx, alignment: 0.5, duration: const Duration(milliseconds: 250));
        }
        return;
      }
      // Messages actuellement construits : on avance dans la bonne direction.
      int? lo, hi;
      for (final e in _keys.entries) {
        final p = pos[e.key];
        if (p == null || e.value.currentContext == null) continue;
        if (lo == null || p < lo) lo = p;
        if (hi == null || p > hi) hi = p;
      }
      final sp = _scroll.position;
      final stepPx = sp.viewportDimension * 0.9;
      if (lo == null || target > hi!) {
        if (sp.pixels >= sp.maxScrollExtent) return;
        _scroll.jumpTo((sp.pixels + stepPx).clamp(0.0, sp.maxScrollExtent));
      } else {
        if (sp.pixels <= 0) return;
        _scroll.jumpTo((sp.pixels - stepPx).clamp(0.0, sp.maxScrollExtent));
      }
    }
  }

  AppBar _searchBar(List<String> hits) {
    final i = hits.indexOf(_hitId ?? '');
    final hasQuery = _search.text.trim().isNotEmpty;
    return AppBar(
      leading: IconButton(tooltip: 'Fermer la recherche', icon: const Icon(Icons.arrow_back), onPressed: _closeSearch),
      titleSpacing: 0,
      title: TextField(
        controller: _search,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onChanged: _onSearchChanged,
        onSubmitted: (_) => _step(true),
        decoration: const InputDecoration(hintText: 'Rechercher dans la discussion', border: InputBorder.none),
      ),
      actions: [
        if (hasQuery)
          Center(
            child: Text(hits.isEmpty ? '0' : '${i < 0 ? '–' : i + 1}/${hits.length}',
                style: Theme.of(context).textTheme.bodyMedium),
          ),
        IconButton(
            tooltip: 'Plus ancien', icon: const Icon(Icons.keyboard_arrow_up), onPressed: hits.isEmpty ? null : () => _step(true)),
        IconButton(
            tooltip: 'Plus récent', icon: const Icon(Icons.keyboard_arrow_down), onPressed: hits.isEmpty ? null : () => _step(false)),
      ],
    );
  }

  AppBar _selectionBar() {
    final list = _selectedMessages();
    final one = list.length == 1 ? list.first : null;
    final canEdit = one != null && one.senderId == _state.myId && one.type == 'text' && !one.isDeleted;
    final canSave = one != null && one.isAttachment && !one.isDeleted;
    final canTranslate = Translations.available && one != null && translatableText(one.content) != null;
    final canCopy = list.any((m) => _copyableText(m) != null);
    final canSelectText = one != null && _copyableText(one) != null;
    return AppBar(
      leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: _clearSelection),
      title: Text('${list.length}'),
      actions: [
        if (one != null && !one.isDeleted) IconButton(tooltip: 'Répondre', icon: const Icon(Icons.reply), onPressed: _reply),
        if (canCopy) IconButton(tooltip: 'Copier', icon: const Icon(Icons.copy_rounded), onPressed: _copy),
        if (one != null) IconButton(tooltip: 'Infos', icon: const Icon(Icons.info_outline), onPressed: _info),
        IconButton(tooltip: 'Supprimer', icon: const Icon(Icons.delete_outline), onPressed: _delete),
        if (list.any((m) => !m.isDeleted)) IconButton(tooltip: 'Transférer', icon: const Icon(Icons.shortcut), onPressed: _forward),
        if (canTranslate)
          IconButton(
            tooltip: _state.translations.entry(one.id) != null ? 'Voir l’original' : 'Traduire',
            icon: const Icon(Icons.translate),
            onPressed: _translate,
          ),
        if (canEdit || canSave || canTranslate || canSelectText)
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'select') _selectText();
              if (v == 'edit') _edit();
              if (v == 'translate') _translate(chooseLanguage: true);
              if (v == 'save') {
                _clearSelection();
                await saveAttachment(context, one);
              }
            },
            itemBuilder: (_) => [
              if (canSelectText) const PopupMenuItem(value: 'select', child: Text('Sélectionner le texte')),
              if (canEdit) const PopupMenuItem(value: 'edit', child: Text('Modifier')),
              if (canSave) const PopupMenuItem(value: 'save', child: Text('Enregistrer le fichier')),
              if (canTranslate) const PopupMenuItem(value: 'translate', child: Text('Traduire en…')),
            ],
          ),
      ],
    );
  }

  Widget _item(ChatMessage m, Conversation conv, AppState state, bool selecting) {
    if (m.type == 'system' ||
        (m.content['imported'] == 'whatsapp' && m.type == 'text' && isWhatsAppSystemText(m.content['text'] ?? ''))) {
      return _SystemLine(m);
    }
    final tr = state.translations;
    if (tr.isAuto(conv.id)) _autoTranslate(m);
    final bubble = _Bubble(
      translation: tr.entry(m.id),
      targetLang: tr.target,
      message: m,
      mine: m.senderId == state.myId,
      showSender: conv.isGroup,
      senderLabel: conv.members.where((x) => x.id == m.senderId).firstOrNull?.name,
      selected: _selected.contains(m.id),
      onLongPress: () => _toggleSelect(m),
      onTap: selecting ? () => _toggleSelect(m) : null,
      // Annonce d'un commerçant reçue : on peut couper ses annonces.
      onAnnounceMute: m.content['announceEnd'] == true && m.senderId != state.myId ? () => _toggleAnnounces(m) : null,
      announcesMuted: state.announceMutes.contains(m.senderId),
      highlight: _searching ? _search.text.trim() : null,
      current: _searching && m.id == _hitId,
    );
    // Glisser le message vers la droite : y répondre (pas pendant une sélection).
    if (selecting || m.isDeleted || _recording) return bubble;
    return SwipeToReply(key: ValueKey('swipe-${m.id}'), onReply: () => _replyWith(m), child: bubble);
  }

  Future<void> _toggleAnnounces(ChatMessage m) async {
    final muted = _state.announceMutes.contains(m.senderId);
    if (!muted) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ne plus recevoir ses annonces ?'),
          content: Text('Tu ne recevras plus les annonces programmées de ${m.senderName} en message privé. '
              'Vos discussions normales ne changent pas, et tu peux les réactiver quand tu veux.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Couper les annonces')),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      await _state.setAnnounceMute(m.senderId, !muted);
      if (mounted) showError(context, muted ? 'Annonces réactivées.' : 'Annonces coupées.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Widget _composerBanner(ColorScheme cs) {
    final editing = _editing;
    final m = editing ?? _replyTo!;
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 0),
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border(left: BorderSide(color: cs.primary, width: 3)),
      ),
      child: Row(children: [
        Icon(editing != null ? Icons.edit : Icons.reply, size: 18, color: cs.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(editing != null ? 'Modifier le message' : (m.senderId == _state.myId ? 'Vous' : m.senderName),
                style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700, fontSize: 13)),
            Text(m.preview, maxLines: editing != null ? 1 : 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
          ]),
        ),
        IconButton(
          tooltip: 'Annuler',
          icon: const Icon(Icons.close, size: 20),
          onPressed: () {
            if (_editing != null) _input.clear();
            setState(() {
              _editing = null;
              _replyTo = null;
            });
          },
        ),
      ]),
    );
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
    _state.setMyActivity(widget.convId, PeerActivity.recording);
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      _state.setMyActivity(widget.convId, PeerActivity.recording); // renvoyé toutes les 3 s au plus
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
    _state.setMyActivity(widget.convId, _hasText && _editing == null ? PeerActivity.typing : null);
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
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Message trop court. Maintiens le micro ou touche-le pour enregistrer.')));
      }
      return;
    }
    final c = clip, reply = _replyTo;
    setState(() => _replyTo = null);
    await _run(() => _state.sendVoice(widget.convId, c, replyTo: reply));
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
      if (showSend)
        IconButton.filled(tooltip: 'Envoyer le vocal', onPressed: () => _stopRecording(send: true), icon: const Icon(Icons.send_rounded)),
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
    final reply = _replyTo;
    setState(() => _replyTo = null);
    await _run(() async => _state.sendFile(widget.convId, f.name, await f.readAsBytes(), replyTo: reply));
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
    _selected.removeWhere((id) => !msgs.any((m) => m.id == id));
    final selecting = _selected.isNotEmpty;
    return PopScope(
        canPop: !selecting && !_emojiOpen && !_searching,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_emojiOpen) {
            setState(() => _emojiOpen = false);
          } else if (_searching && !selecting) {
            _closeSearch();
          } else {
            _clearSelection();
          }
        },
        child: Scaffold(
          appBar: selecting
              ? _selectionBar()
              : _searching
                  ? _searchBar(_hits(msgs))
                  : AppBar(
                  titleSpacing: 0,
                  title: InkWell(
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ConversationInfoScreen(convId: conv.id))),
                    child: Row(children: [
                      Avatar(conv.title(state.myId!), userId: conv.other(state.myId!)?.id, group: conv.isGroup, radius: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          NameWithBadge(conv.title(state.myId!), verified: conv.other(state.myId!)?.verified == true),
                          Builder(builder: (context) {
                            final activity = state.activityLabel(conv);
                            return Text(
                                activity ??
                                    (conv.isGroup
                                        ? '${conv.members.length} membres'
                                        : (conv.other(state.myId!)?.verified == true ? 'Compte Business · chiffré' : 'Chiffré de bout en bout')),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: activity == null
                                    ? Theme.of(context).textTheme.bodySmall
                                    : Theme.of(context).textTheme.bodySmall?.copyWith(color: brandAccent, fontWeight: FontWeight.w600));
                          }),
                        ]),
                      ),
                    ]),
                  ),
                  actions: [
                    if (conv.other(state.myId!)?.verified == true)
                      IconButton(
                        tooltip: 'Catalogue et profil',
                        icon: const Icon(Icons.storefront_outlined),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => BusinessProfileScreen(
                              userId: conv.other(state.myId!)!.id,
                              username: conv.other(state.myId!)!.username,
                              fromChatId: conv.id,
                            ),
                          ),
                        ),
                      ),
                    if (!conv.isGroup) ...[
                      IconButton(
                          tooltip: 'Appel vidéo', icon: const Icon(Icons.videocam_outlined), onPressed: () => _call(conv, video: true)),
                      IconButton(tooltip: 'Appel audio', icon: const Icon(Icons.call_outlined), onPressed: () => _call(conv, video: false)),
                    ] else ...[
                      IconButton(
                          tooltip: 'Appel vidéo de groupe',
                          icon: const Icon(Icons.videocam_outlined),
                          onPressed: () => _groupCall(conv, video: true)),
                      IconButton(
                          tooltip: 'Appel audio de groupe', icon: const Icon(Icons.call_outlined), onPressed: () => _groupCall(conv, video: false)),
                    ],
                    PopupMenuButton<String>(
                      onSelected: (v) {
                        if (v == 'search') _openSearch();
                        if (v == 'info') {
                          Navigator.push(context, MaterialPageRoute(builder: (_) => ConversationInfoScreen(convId: conv.id)));
                        }
                        if (v == 'cotisations') {
                          Navigator.push(context, MaterialPageRoute(builder: (_) => CotisationsScreen(convId: conv.id)));
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'search', child: Text('Rechercher')),
                        if (conv.isGroup) const PopupMenuItem(value: 'cotisations', child: Text('Cotisations (baptême, mariage…)')),
                        const PopupMenuItem(value: 'info', child: Text('Infos de la discussion')),
                      ],
                    ),
                  ],
                ),
          body: ChatWallpaperView(
            child: Column(children: [
            Expanded(
              child: ListenableBuilder(
                listenable: state.translations,
                builder: (context, _) => ListView.builder(
                controller: _scroll,
                reverse: true,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: msgs.length + 1,
                itemBuilder: (context, i) {
                  if (i == msgs.length) return const _E2eeBanner();
                  final idx = msgs.length - 1 - i;
                  final m = msgs[idx];
                  // Clé stable par message : permet à la recherche d'aller jusqu'à lui.
                  final item = KeyedSubtree(key: _keys.putIfAbsent(m.id, GlobalKey.new), child: _item(m, conv, state, selecting));
                  // Séparateur de jour au-dessus du premier message de chaque journée.
                  if (idx == 0 || !_sameDay(msgs[idx - 1].ts, m.ts)) {
                    return Column(children: [_DayChip(m.ts), item]);
                  }
                  return item;
                },
              ),
              ),
            ),
            if (_sending) const LinearProgressIndicator(minHeight: 2),
            const StorageBanner(),
            if ((_replyTo != null || _editing != null) && !_recording) _composerBanner(cs),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
                child: _recording && !_holding
                    ? _recordingBar(cs)
                    : Row(children: [
                        if (_recording)
                          Expanded(child: _recordingBar(cs, showSend: false))
                        else ...[
                          IconButton(
                              onPressed: _sending ? null : _attach,
                              icon: const Icon(Icons.attach_file),
                              tooltip: 'Photo, vidéo, document, audio'),
                          Expanded(
                            child: TextField(
                              controller: _input,
                              focusNode: _focus,
                              onTap: () {
                                if (_emojiOpen) setState(() => _emojiOpen = false);
                              },
                              minLines: 1,
                              maxLines: 5,
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _sendText(),
                              decoration: InputDecoration(
                                hintText: 'Message',
                                prefixIcon: IconButton(
                                  tooltip: _emojiOpen ? 'Clavier' : 'Emojis',
                                  icon: Icon(_emojiOpen ? Icons.keyboard_outlined : Icons.emoji_emotions_outlined),
                                  onPressed: _toggleEmoji,
                                ),
                                filled: true,
                                fillColor: cs.surfaceContainerHighest,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (_hasText)
                            // Appui long : programmer l'envoi à une date et une heure.
                            GestureDetector(
                              onLongPress: _sending || _editing != null ? null : _scheduleText,
                              child: IconButton.filled(
                                  tooltip: _editing != null ? null : 'Envoyer (appui long : programmer)',
                                  onPressed: _sending ? null : _sendText,
                                  icon: Icon(_editing != null ? Icons.check_rounded : Icons.send_rounded)),
                            ),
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
            if (_emojiOpen && !_recording && !selecting) _emojiPanel(cs),
          ]),
          ),
        ));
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
  final bool selected;
  final VoidCallback onLongPress;
  final VoidCallback? onTap;
  final String? senderLabel; // nom affiché actuel de l'expéditeur (groupes)
  final TranslationEntry? translation;
  final String targetLang;
  final VoidCallback? onAnnounceMute;
  final bool announcesMuted;
  final String? highlight; // texte cherché, surligné dans le message
  final bool current; // résultat de recherche affiché en ce moment
  const _Bubble({
    this.highlight,
    this.current = false,
    this.onAnnounceMute,
    this.announcesMuted = false,
    this.senderLabel,
    this.translation,
    this.targetLang = 'fr',
    required this.message,
    required this.mine,
    required this.showSender,
    required this.selected,
    required this.onLongPress,
    this.onTap,
  });

  /// Texte avec le mot cherché surligné en jaune.
  Widget _marked(String text, TextStyle style) {
    final ranges = highlight == null ? const <(int, int)>[] : matchRanges(text, highlight!);
    if (ranges.isEmpty) return Text(text, style: style);
    final mark = style.copyWith(backgroundColor: const Color(0xFFFFE066), color: Colors.black);
    var at = 0;
    return Text.rich(TextSpan(style: style, children: [
      for (final (a, b) in ranges) ...[
        if (a > at) TextSpan(text: text.substring(at, a)),
        TextSpan(text: text.substring(a, at = b), style: mark),
      ],
      if (at < text.length) TextSpan(text: text.substring(at)),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = mine ? cs.primary : cs.surfaceContainerHigh;
    final fg = mine ? cs.onPrimary : cs.onSurface;
    final c = message.content;
    final reply = c['reply'] is Map ? Map<String, dynamic>.from(c['reply']) : null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: onLongPress,
      onTap: onTap,
      child: Container(
        color: selected
            ? cs.primary.withValues(alpha: 0.18)
            : current
                ? cs.tertiary.withValues(alpha: 0.22)
                : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Align(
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
              child: IgnorePointer(
                ignoring: onTap != null, // en mode sélection, un toucher sélectionne au lieu d'ouvrir
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  if (showSender && !mine)
                    Text(senderLabel ?? message.senderName, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: cs.tertiary)),
                  if (c['forwarded'] == true && !message.isDeleted)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.shortcut, size: 14, color: fg.withValues(alpha: 0.7)),
                        const SizedBox(width: 3),
                        Text('Transféré', style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: fg.withValues(alpha: 0.7))),
                      ]),
                    ),
                  if (c['imported'] == 'whatsapp')
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text('Importé de WhatsApp', style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: fg.withValues(alpha: 0.65))),
                  ),
                if (reply != null && !message.isDeleted) _Quote(reply: reply, fg: fg, accent: mine ? cs.onPrimary : cs.primary),
                  if (message.isDeleted)
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.block, size: 16, color: fg.withValues(alpha: 0.7)),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(mine ? 'Vous avez supprimé ce message' : 'Ce message a été supprimé',
                            style: TextStyle(color: fg.withValues(alpha: 0.75), fontStyle: FontStyle.italic, fontSize: 14)),
                      ),
                    ])
                  else if (message.type == 'text')
                    _marked(c['text'] ?? '', TextStyle(color: fg, fontSize: Appearance.instance.chatFontSize))
                  else ...[
                    _Attachment(message: message, fg: fg),
                    if ((c['caption'] as String?)?.isNotEmpty == true)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: _marked((c['caption'] as String).trim(), TextStyle(color: fg, fontSize: Appearance.instance.chatFontSize)),
                      ),
                  ],
                  if (translation != null && !message.isDeleted) _TranslationView(translation!, targetLang, fg),
                  if (onAnnounceMute != null && !message.isDeleted)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: InkWell(
                        onTap: onAnnounceMute,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(announcesMuted ? Icons.campaign_outlined : Icons.notifications_off_outlined,
                              size: 15, color: fg.withValues(alpha: 0.75)),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(announcesMuted ? 'Annonce · réactiver ses annonces' : 'Annonce · ne plus recevoir ses annonces',
                                style: TextStyle(fontSize: 12, decoration: TextDecoration.underline, color: fg.withValues(alpha: 0.75))),
                          ),
                        ]),
                      ),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    '${c['edited'] != null && !message.isDeleted ? 'Modifié · ' : ''}${_hour(message.ts)}',
                    style: TextStyle(fontSize: 10.5, color: fg.withValues(alpha: 0.7)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Traduction affichée sous le message d'origine.
class _TranslationView extends StatelessWidget {
  final TranslationEntry tr;
  final String target;
  final Color fg;
  const _TranslationView(this.tr, this.target, this.fg);

  @override
  Widget build(BuildContext context) {
    final same = tr.text != null && tr.source?.split('-').first == target;
    // En mode automatique, on n'affiche rien si le message est déjà dans la bonne langue ou en cas d'échec.
    if (tr.auto && (same || tr.error != null)) return const SizedBox.shrink();
    final label = tr.loading
        ? 'Traduction…'
        : tr.error != null
            ? tr.error!
            : same
                ? 'Ce message est déjà en ${languageName(target).toLowerCase()}'
                : 'Traduit ${fromLanguage(tr.source)}';
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.only(left: 8),
      decoration: BoxDecoration(border: Border(left: BorderSide(color: fg.withValues(alpha: 0.5), width: 2))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.translate, size: 13, color: fg.withValues(alpha: 0.7)),
          const SizedBox(width: 4),
          Flexible(child: Text(label, style: TextStyle(fontSize: 11.5, fontStyle: FontStyle.italic, color: fg.withValues(alpha: 0.75)))),
        ]),
        if (tr.text != null && !same) Text(tr.text!, style: TextStyle(color: fg, fontSize: Appearance.instance.chatFontSize)),
      ]),
    );
  }
}

/// Message cité dans une réponse.
class _Quote extends StatelessWidget {
  final Map<String, dynamic> reply;
  final Color fg;
  final Color accent;
  const _Quote({required this.reply, required this.fg, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: accent, width: 3)),
      ),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(reply['name'] ?? '', style: TextStyle(color: accent, fontWeight: FontWeight.w700, fontSize: 12)),
        Text(reply['preview'] ?? '',
            maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg.withValues(alpha: 0.85), fontSize: 13)),
      ]),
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
  Uint8List? _thumb;

  @override
  void initState() {
    super.initState();
    if (widget.message.type == 'image') {
      _data = AppScope.read(context).fetchAttachment(widget.message.content);
      final t = widget.message.content['thumb'];
      if (t is String) {
        try {
          _thumb = base64.decode(t);
        } catch (_) {}
      }
    }
  }

  /// Bulle photo : taille fixée dès le départ (pas de saut à l'arrivée de la photo),
  /// aperçu flou immédiat, roue de chargement visible, puis la photo apparaît en fondu.
  Widget _image(BuildContext context) {
    const width = 240.0;
    final c = widget.message.content;
    final w = c['w'], h = c['h'];
    // Anciennes photos (sans dimensions) : carré en attendant, puis leur format réel.
    final known = w is num && h is num && w > 0 && h > 0;
    final height = width / (known ? (w / h).clamp(0.5, 2.0).toDouble() : 1.0);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final placeholder = Stack(fit: StackFit.expand, children: [
      if (_thumb != null)
        ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8, tileMode: TileMode.decal),
          child: Image.memory(_thumb!, fit: BoxFit.cover, gaplessPlayback: true),
        )
      else
        ColoredBox(color: widget.fg.withValues(alpha: 0.12)),
    ]);
    return GestureDetector(
      onTap: _view,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: FutureBuilder<Uint8List>(
          future: _data,
          builder: (context, snap) {
            if (snap.hasData && !known) {
              return Image.memory(snap.data!,
                  width: width,
                  fit: BoxFit.cover,
                  cacheWidth: (width * dpr).round(),
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => SizedBox(height: height, child: Center(child: Icon(Icons.broken_image, color: widget.fg))));
            }
            if (snap.hasData) {
              return SizedBox(
                  width: width,
                  height: height,
                  child: Stack(fit: StackFit.expand, children: [
                    placeholder,
                    Image.memory(
                      snap.data!,
                      fit: BoxFit.cover,
                      // Décodée à la taille de la bulle, pas en 12 mégapixels : bien plus rapide et léger.
                      cacheWidth: (width * dpr).round(),
                      gaplessPlayback: true,
                      frameBuilder: (context, child, frame, sync) => sync
                          ? child
                          : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 200), child: child),
                      errorBuilder: (_, __, ___) => Center(child: Icon(Icons.broken_image, color: widget.fg)),
                    ),
                  ]));
            }
            return SizedBox(
                width: width,
                height: height,
                child: Stack(fit: StackFit.expand, children: [
                  placeholder,
                  Center(
                    child: snap.hasError
                        ? Icon(Icons.broken_image, color: widget.fg)
                        : Container(
                            padding: const EdgeInsets.all(10),
                            decoration: const BoxDecoration(color: Colors.black38, shape: BoxShape.circle),
                            child: const SizedBox(
                                width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white)),
                          ),
                  ),
                ]));
          },
        ),
      ),
    );
  }

  Future<void> _save() => saveAttachment(context, widget.message);

  void _view() => Navigator.push(
      context, MaterialPageRoute(builder: (_) => MediaViewerScreen(message: widget.message, onSave: _save)));

  @override
  Widget build(BuildContext context) {
    final c = widget.message.content;
    if (widget.message.type == 'video') {
      final size = (c['size'] as int? ?? 0);
      return GestureDetector(
        onTap: _view,
        child: Container(
          width: 240,
          height: 150,
          decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(12)),
          child: Stack(children: [
            const Center(child: Icon(Icons.play_circle_fill, color: Colors.white, size: 56)),
            Positioned(
              left: 10,
              bottom: 8,
              child: Row(children: [
                const Icon(Icons.videocam, color: Colors.white70, size: 16),
                const SizedBox(width: 4),
                Text(size > 1024 * 1024 ? '${(size / 1024 / 1024).toStringAsFixed(1)} Mo' : '${(size / 1024).ceil()} Ko',
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ]),
            ),
          ]),
        ),
      );
    }
    if (widget.message.type == 'image') return _image(context);
    if (widget.message.type == 'audio') {
      return _VoiceBubble(message: widget.message, fg: widget.fg);
    }
    final icon =
        switch (widget.message.type) { 'video' => Icons.movie_outlined, 'audio' => Icons.mic_none, _ => Icons.description_outlined };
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
    if (ms is int) {
      _total = Duration(milliseconds: ms);
    } else if (widget.message.content['imported'] != null) {
      // Vocal importé sans durée connue : on la lit dans le fichier.
      AppScope.read(context).fetchAttachment(widget.message.content).then((b) {
        final d = audioDurationMs(b);
        if (d != null && mounted && _total == null) setState(() => _total = Duration(milliseconds: d));
      }).catchError((_) {});
    }
    _vp.current.addListener(_changed);
    _vp.rate.addListener(_changed);
    _posSub = _vp.onPositionChanged.listen((p) {
      if (_playing && mounted) setState(() => _pos = p);
    });
    _durSub = _vp.onDurationChanged.listen((d) {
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
    _vp.rate.removeListener(_changed);
    _posSub?.cancel();
    _durSub?.cancel();
    super.dispose();
  }

  Future<void> _toggle() async {
    _vp.prepare(); // pendant le toucher, avant toute attente : sinon le navigateur bloque le son amplifié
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

  String _rateLabel(double r) => r == 1.0 ? '1×' : (r == 1.5 ? '1,5×' : '2×');

  @override
  Widget build(BuildContext context) {
    final fg = widget.fg;
    final total = _total;
    final active = _playing || _vp.pausedId == _id;
    final max = (total?.inMilliseconds ?? 0).toDouble();
    final value = active ? _pos.inMilliseconds.clamp(0, max.toInt()).toDouble() : 0.0;
    final shown = active ? _pos : (total ?? Duration.zero);
    final voice = widget.message.content['voice'] == true;
    return SizedBox(
      width: 250,
      child: Row(children: [
        SizedBox(
          width: 40,
          height: 44,
          child: _loading
              ? Padding(padding: const EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2.5, color: fg))
              : IconButton(
                  padding: EdgeInsets.zero,
                  onPressed: _toggle,
                  icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: fg, size: 34),
                ),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (!voice)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(widget.message.content['name'] ?? 'Audio',
                    style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
              ),
            SizedBox(
              height: 28,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                  activeTrackColor: fg,
                  inactiveTrackColor: fg.withValues(alpha: 0.3),
                  thumbColor: fg,
                ),
                child: Slider(
                  value: max > 0 ? value : 0,
                  max: max > 0 ? max : 1,
                  // Déplacer le curseur pour avancer ou reculer dans le vocal.
                  onChanged: max > 0 && active
                      ? (v) {
                          setState(() => _pos = Duration(milliseconds: v.round()));
                          _vp.seek(Duration(milliseconds: v.round()));
                        }
                      : null,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Row(children: [
                if (voice) Icon(Icons.mic, size: 14, color: fg.withValues(alpha: 0.8)),
                if (voice) const SizedBox(width: 2),
                Text(formatDuration(shown), style: TextStyle(color: fg.withValues(alpha: 0.8), fontSize: 12)),
              ]),
            ),
          ]),
        ),
        // Vitesse de lecture (commune à tous les vocaux), comme 1× → 1,5× → 2×.
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _vp.cycleRate(),
          child: Container(
            margin: const EdgeInsets.only(left: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: fg.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(12)),
            child: Text(_rateLabel(_vp.rate.value), style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12)),
          ),
        ),
      ]),
    );
  }
}

Future<void> saveAttachment(BuildContext context, ChatMessage m) async {
  try {
    final bytes = await AppScope.read(context).fetchAttachment(m.content);
    await FilePicker.saveFile(fileName: m.content['name'] ?? 'fichier', bytes: bytes);
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

String _hour(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

bool _sameDay(int a, int b) {
  final x = DateTime.fromMillisecondsSinceEpoch(a), y = DateTime.fromMillisecondsSinceEpoch(b);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

const _months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

/// « Aujourd'hui », « Hier » ou « 21 juillet 2026 », au-dessus des messages de ce jour.
class _DayChip extends StatelessWidget {
  final int ts;
  const _DayChip(this.ts);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    final label = diff == 0
        ? 'Aujourd’hui'
        : diff == 1
            ? 'Hier'
            : '${d.day} ${_months[d.month - 1]}${d.year == now.year ? '' : ' ${d.year}'}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(10)),
        child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cs.onSecondaryContainer)),
      ),
    );
  }
}

/// Événement (ex. importé de WhatsApp) : ligne grise centrée, sans bulle.
class _SystemLine extends StatelessWidget {
  final ChatMessage message;
  const _SystemLine(this.message);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.85),
        margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
        child: Text(
          '${message.content['text'] ?? ''} · ${_hour(message.ts)}',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoRow(this.icon, this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ]),
      );
}

/// Choix des discussions vers lesquelles transférer (une ou plusieurs).
class _ForwardScreen extends StatefulWidget {
  const _ForwardScreen();
  @override
  State<_ForwardScreen> createState() => _ForwardScreenState();
}

class _ForwardScreenState extends State<_ForwardScreen> {
  final _chosen = <String>[];
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final me = state.myId!;
    final convs = state.conversations.where((c) => c.title(me).toLowerCase().contains(_query.toLowerCase())).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Transférer à…')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Rechercher',
              filled: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: convs.length,
            itemBuilder: (_, i) {
              final c = convs[i];
              final on = _chosen.contains(c.id);
              return ListTile(
                leading: Avatar(c.title(me), userId: c.other(me)?.id, group: c.isGroup),
                title: Text(c.title(me)),
                subtitle: c.isGroup ? Text('${c.members.length} membres') : null,
                trailing:
                    Icon(on ? Icons.check_circle : Icons.radio_button_unchecked, color: on ? Theme.of(context).colorScheme.primary : null),
                onTap: () => setState(() => on ? _chosen.remove(c.id) : _chosen.add(c.id)),
              );
            },
          ),
        ),
      ]),
      floatingActionButton: _chosen.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => Navigator.pop(context, _chosen),
              icon: const Icon(Icons.send_rounded),
              label: Text(_chosen.length == 1 ? 'Envoyer' : 'Envoyer (${_chosen.length})'),
            ),
    );
  }
}
