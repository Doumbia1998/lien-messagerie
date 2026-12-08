import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/phone.dart';
import '../services/share_inbox.dart';
import '../state/app_state.dart';
import 'chat_screen.dart';
import '../services/whatsapp_import.dart';
import 'conversation_info_screen.dart';
import 'scope.dart';

/// Quand un export WhatsApp est partagé vers Axis Free : choix de la discussion, puis import.
class ShareGate extends StatefulWidget {
  final Widget child;
  const ShareGate({super.key, required this.child});
  @override
  State<ShareGate> createState() => _ShareGateState();
}

class _ShareGateState extends State<ShareGate> {
  StreamSubscription<void>? _sub;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _sub = ShareInbox.onShared.listen((_) => _check());
    Timer(const Duration(milliseconds: 800), _check);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_busy || !mounted) return;
    _busy = true;
    try {
      final files = await ShareInbox.take();
      if (files.isEmpty || !mounted) return;
      final WaExport ex;
      try {
        ex = parseWhatsAppFiles(files);
      } catch (e) {
        if (mounted) showError(context, 'Fichier partagé non reconnu : ${e is FormatException ? e.message : e}');
        return;
      }
      await importWhatsAppExport(context, ex, fileNames: files.map((f) => f.$1));
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Ajoute un export WhatsApp déjà lu dans la bonne discussion : reconnue d'après le nom du fichier,
/// sinon choisie dans la liste. Puis import et ouverture de la discussion. Renvoie true si c'est importé.
Future<bool> importWhatsAppExport(BuildContext context, WaExport ex, {Iterable<String> fileNames = const []}) async {
  final state = AppScope.read(context);
  if (state.conversations.isEmpty) {
    try {
      await state.refreshConversations();
    } catch (_) {}
  }
  if (!context.mounted) return false;
  if (state.conversations.isEmpty) {
    showError(context, 'Crée d’abord une discussion avec cette personne dans Axis Free, puis recommence.');
    return false;
  }
  // Le contact est reconnu d'après le nom du fichier (ou, à défaut, l'autre participant).
  final contact = [...fileNames, ex.chatFileName ?? ''].map(whatsAppContactFromFileName).nonNulls.firstOrNull;
  Conversation? match;
  String? me;
  if (contact != null) {
    match = await _findConversation(state, contact);
    me = guessMe(ex, contact);
  }
  if (!context.mounted) return false;
  String? convId = match?.id;
  convId ??= await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text('Import WhatsApp${contact != null ? ' avec $contact' : ''} (${ex.messages.length} messages)\n'
          'Dans quelle discussion l’ajouter ?'),
      children: [
        for (final c in state.conversations)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, c.id),
            child: Row(children: [
              Icon(c.isGroup ? Icons.group_outlined : Icons.person_outline, size: 20),
              const SizedBox(width: 12),
              Expanded(child: Text(c.title(state.myId ?? ''), overflow: TextOverflow.ellipsis)),
            ]),
          ),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
      ],
    ),
  );
  if (convId == null || !context.mounted) return false;
  final ok = await runWhatsAppImport(context, convId, ex, me: me);
  if (ok && context.mounted) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(convId: convId!)));
  }
  return ok;
}

/// Discussion à deux avec ce contact : nom affiché, nom d'utilisateur, ou numéro de téléphone.
/// Renvoie null s'il n'y a pas exactement une correspondance.
Future<Conversation?> _findConversation(AppState state, String contact) async {
  final myId = state.myId ?? '';
  final direct = state.conversations.where((c) => !c.isGroup && c.other(myId) != null).toList();
  if (looksLikePhone(contact)) {
    try {
      final e164 = normalizePhone(contact);
      if (e164 == null) return null;
      final found = await state.lookupPhones([e164]);
      if (found.isEmpty) return null;
      final uid = found.values.first['id'] as String;
      final c = direct.where((c) => c.other(myId)!.id == uid).firstOrNull;
      return c ?? await state.startDirect(found.values.first['username'] as String);
    } catch (_) {
      return null;
    }
  }
  final n = normalizeName(contact);
  bool same(Member m) => normalizeName(m.name) == n || normalizeName(m.username) == n || (m.business != null && normalizeName(m.business!) == n);
  var hits = direct.where((c) => same(c.other(myId)!)).toList();
  if (hits.length == 1) return hits.first;
  if (hits.isNotEmpty) return null;
  // Sinon : un nom qui contient l'autre (« Tiguida » / « Tiguida Cousine Sira »), s'il n'y en a qu'un.
  bool close(Member m) {
    for (final x in [m.name, m.username]) {
      final y = normalizeName(x);
      if (y.length >= 3 && (n.contains(y) || y.contains(n))) return true;
    }
    return false;
  }

  hits = direct.where((c) => close(c.other(myId)!)).toList();
  return hits.length == 1 ? hits.first : null;
}

