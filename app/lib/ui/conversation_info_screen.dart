import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'business_screens.dart';
import 'scope.dart';

class ConversationInfoScreen extends StatelessWidget {
  final String convId;
  const ConversationInfoScreen({super.key, required this.convId});

  Future<void> _guard(BuildContext context, Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  void _showSafety(BuildContext context, String userId, String username) async {
    final number = await AppScope.read(context).safetyNumberWith(userId);
    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Vérifier $username'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Comparez ce numéro de sécurité de vive voix ou en personne. S’il est identique sur vos deux appareils, '
              'personne (pas même le serveur) ne s’est glissé entre vous.'),
          const SizedBox(height: 16),
          SelectableText(number, style: const TextStyle(fontFamily: 'monospace', fontSize: 18, letterSpacing: 1.2)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = state.conv(convId);
    if (c == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('Conversation introuvable')));
    final admin = c.isAdmin(state.myId!);
    return Scaffold(
      appBar: AppBar(title: Text(c.isGroup ? 'Infos du groupe' : 'Infos du contact')),
      body: ListView(children: [
        const SizedBox(height: 16),
        Center(child: Avatar(c.title(state.myId!), userId: c.other(state.myId!)?.id, group: c.isGroup, radius: 40)),
        const SizedBox(height: 8),
        Center(
            child: NameWithBadge(c.title(state.myId!),
                verified: c.other(state.myId!)?.verified == true, style: Theme.of(context).textTheme.titleLarge)),
        const SizedBox(height: 16),
        if (c.other(state.myId!)?.verified == true)
          ListTile(
            leading: const Icon(Icons.storefront_outlined),
            title: const Text('Profil Business et catalogue'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => BusinessProfileScreen(userId: c.other(state.myId!)!.id, username: c.other(state.myId!)!.username),
              ),
            ),
          ),
        if (c.isGroup && admin && c.inviteCode != null)
          ListTile(
            leading: const Icon(Icons.link),
            title: const Text('Code d’invitation du groupe'),
            subtitle: SelectableText(c.inviteCode!),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: 'Copier',
                icon: const Icon(Icons.copy),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: c.inviteCode!));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copié')));
                },
              ),
              IconButton(
                  tooltip: 'Générer un nouveau code',
                  icon: const Icon(Icons.refresh),
                  onPressed: () => _guard(context, () => state.resetInvite(c.id))),
            ]),
          ),
        if (c.isGroup && admin)
          ListTile(
            leading: const Icon(Icons.person_add),
            title: const Text('Ajouter un membre'),
            onTap: () async {
              final name = await askText(context, title: 'Ajouter un membre', label: 'Nom d’utilisateur', action: 'Ajouter');
              if (name != null && name.trim().isNotEmpty && context.mounted) await _guard(context, () => state.addMember(c.id, name));
            },
          ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text('${c.members.length} membres', style: Theme.of(context).textTheme.titleSmall),
        ),
        for (final m in c.members)
          ListTile(
            leading: Avatar(m.username, userId: m.id),
            title: Text(m.id == state.myId ? '${m.username} (moi)' : m.username),
            subtitle: m.role == 'admin' ? const Text('Administrateur') : null,
            trailing: m.id == state.myId
                ? null
                : PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'verify') _showSafety(context, m.id, m.username);
                      if (v == 'remove') _guard(context, () => state.removeMember(c.id, m.id));
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'verify', child: Text('Vérifier le numéro de sécurité')),
                      if (c.isGroup && admin) const PopupMenuItem(value: 'remove', child: Text('Retirer du groupe')),
                    ],
                  ),
          ),
        if (c.isGroup) ...[
          const Divider(),
          ListTile(
            leading: Icon(Icons.exit_to_app, color: Theme.of(context).colorScheme.error),
            title: Text('Quitter le groupe', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () => _guard(context, () async {
              await state.leaveGroup(c.id);
              if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
            }),
          ),
        ],
      ]),
    );
  }
}
