import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/share_inbox.dart';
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
      final state = AppScope.read(context);
      if (state.conversations.isEmpty) {
        try {
          await state.refreshConversations();
        } catch (_) {}
      }
      if (!mounted) return;
      if (state.conversations.isEmpty) {
        showError(context, 'Crée d’abord une discussion avec cette personne dans Axis Free, puis partage à nouveau l’export.');
        return;
      }
      final convId = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text('Import WhatsApp (${ex.messages.length} messages)\nDans quelle discussion l’ajouter ?'),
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
      if (convId == null || !mounted) return;
      await runWhatsAppImport(context, convId, ex);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
