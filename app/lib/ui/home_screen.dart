import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../state/app_state.dart';
import 'calls_tab.dart';
import 'chat_screen.dart';
import 'new_chat_screen.dart';
import 'tools_tab.dart';
import 'share_gate.dart';
import 'update_ui.dart';
import 'scope.dart';
import 'storage_screen.dart' show StorageBanner;

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  Future<void> _open(BuildContext context, Conversation c) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(convId: c.id)));

  Future<void> _newDirect(BuildContext context) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => NewChatScreen(onOpen: (c) => _open(context, c))));

  Future<void> _newGroup(BuildContext context) async {
    final name = await askText(context, title: 'Nouveau groupe', label: 'Nom du groupe', action: 'Suivant');
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    final members = await askText(context, title: 'Membres', label: 'Noms d’utilisateur', hint: 'alice, bob (facultatif)', action: 'Créer');
    if (members == null || !context.mounted) return;
    try {
      final list = members.split(RegExp(r'[,\s]+')).where((s) => s.isNotEmpty).toList();
      final c = await AppScope.read(context).createGroup(name, list);
      if (context.mounted) await _open(context, c);
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _join(BuildContext context) async {
    final code = await askText(context, title: 'Rejoindre un groupe', label: 'Code d’invitation du groupe', action: 'Rejoindre');
    if (code == null || code.trim().isEmpty || !context.mounted) return;
    try {
      final c = await AppScope.read(context).joinGroup(code);
      if (context.mounted) await _open(context, c);
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _logout(BuildContext context) async {
    final state = AppScope.read(context);
    final hasBackup = state.hasBackup;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Se déconnecter ?'),
        content: Text(hasBackup
            ? 'Tes discussions restent sur cet appareil. Reconnecte-toi avec ton nom et ton mot de passe pour les retrouver.'
            : 'Attention : tu n’as pas défini de mot de passe. Sans lui, tu ne pourras plus te reconnecter à ce compte. '
                'Annule et définis d’abord un mot de passe dans Outils.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'erase'), child: const Text('Tout effacer')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'keep'), child: const Text('Se déconnecter')),
        ],
      ),
    );
    if (choice == null) return;
    state.tab.value = 0;
    await state.logoutAndWipe(eraseHistory: choice == 'erase');
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final totalUnread = state.unread.values.fold(0, (a, b) => a + b);
    return UpdateGate(
        child: ShareGate(
            child: ValueListenableBuilder<int>(
      valueListenable: state.tab,
      builder: (context, tab, _) => Scaffold(
        appBar: AppBar(
          title: Row(children: [
            Image.asset('assets/icon-rounded.png', height: 32),
            const SizedBox(width: 8),
            Text(const [appName, 'Appels', 'Outils'][tab], style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
          actions: [
            _StatusDot(state.status),
            if (tab == 0)
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'direct') _newDirect(context);
                  if (v == 'group') _newGroup(context);
                  if (v == 'join') _join(context);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'direct', child: Text('Nouvelle discussion')),
                  PopupMenuItem(value: 'group', child: Text('Nouveau groupe')),
                  PopupMenuItem(value: 'join', child: Text('Rejoindre un groupe')),
                ],
              ),
            if (tab == 1 && state.callLog.isNotEmpty)
              IconButton(tooltip: 'Effacer le journal', icon: const Icon(Icons.delete_sweep_outlined), onPressed: state.clearCallLog),
          ],
        ),
        body: IndexedStack(index: tab, children: [
          Column(children: [
            const StorageBanner(),
            Expanded(child: _ChatsTab(onOpen: (c) => _open(context, c))),
          ]),
          CallsTab(onOpen: (c) => _open(context, c)),
          ToolsTab(onLogout: () => _logout(context)),
        ]),
        floatingActionButton: tab != 0
            ? null
            : FloatingActionButton(
                onPressed: () => showModalBottomSheet(
                  context: context,
                  builder: (ctx) => SafeArea(
                    child: Wrap(children: [
                      ListTile(
                          leading: const Icon(Icons.person_add_alt_1),
                          title: const Text('Nouvelle discussion'),
                          onTap: () {
                            Navigator.pop(ctx);
                            _newDirect(context);
                          }),
                      ListTile(
                          leading: const Icon(Icons.group_add),
                          title: const Text('Nouveau groupe'),
                          onTap: () {
                            Navigator.pop(ctx);
                            _newGroup(context);
                          }),
                      ListTile(
                          leading: const Icon(Icons.login),
                          title: const Text('Rejoindre un groupe'),
                          onTap: () {
                            Navigator.pop(ctx);
                            _join(context);
                          }),
                    ]),
                  ),
                ),
                child: const Icon(Icons.add_comment_rounded),
              ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) => state.tab.value = i,
          destinations: [
            NavigationDestination(
              icon:
                  Badge(isLabelVisible: totalUnread > 0, label: Text('$totalUnread'), child: const Icon(Icons.chat_bubble_outline_rounded)),
              selectedIcon:
                  Badge(isLabelVisible: totalUnread > 0, label: Text('$totalUnread'), child: const Icon(Icons.chat_bubble_rounded)),
              label: 'Discussions',
            ),
            const NavigationDestination(icon: Icon(Icons.call_outlined), selectedIcon: Icon(Icons.call), label: 'Appels'),
            const NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune), label: 'Outils'),
          ],
        ),
      ),
    )));
  }
}

class _ChatsTab extends StatelessWidget {
  final void Function(Conversation c) onOpen;
  const _ChatsTab({required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    if (state.conversations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text('Aucune discussion pour l’instant.\nAppuie sur + pour écrire à quelqu’un ou créer un groupe.',
              textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: state.refreshConversations,
      child: ListView.separated(
        itemCount: state.conversations.length,
        separatorBuilder: (_, __) => const Divider(height: 1, indent: 76),
        itemBuilder: (context, i) {
          final c = state.conversations[i];
          final msgs = state.messages[c.id] ?? const [];
          final last = msgs.isEmpty ? null : msgs.last;
          final unread = state.unread[c.id] ?? 0;
          return ListTile(
            leading: Avatar(c.title(state.myId!), userId: c.other(state.myId!)?.id, group: c.isGroup, radius: 26),
            title: NameWithBadge(c.title(state.myId!),
                verified: c.other(state.myId!)?.verified == true, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              last == null
                  ? (c.isGroup ? '${c.members.length} membres' : 'Discussion chiffrée')
                  : '${c.isGroup && last.senderId != state.myId ? '${c.members.where((m) => m.id == last.senderId).firstOrNull?.name ?? last.senderName} : ' : ''}${last.preview}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (last != null)
                  Text(formatTime(last.ts), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: unread > 0 ? brandAccent : null)),
                if (unread > 0)
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: brandAccent, borderRadius: BorderRadius.circular(10)),
                    child: Text('$unread', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
            onTap: () => onOpen(c),
          );
        },
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  final ConnectionStatus status;
  const _StatusDot(this.status);
  @override
  Widget build(BuildContext context) {
    final (color, label) = switch (status) {
      ConnectionStatus.online => (Colors.green, 'Connecté'),
      ConnectionStatus.connecting => (Colors.orange, 'Connexion…'),
      ConnectionStatus.offline => (Colors.red, 'Hors ligne, nouvelle tentative…'),
    };
    return Tooltip(message: label, child: Padding(padding: const EdgeInsets.all(8), child: Icon(Icons.circle, size: 12, color: color)));
  }
}

String formatTime(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  if (d.year == now.year && d.month == now.month && d.day == now.day) return '${two(d.hour)}:${two(d.minute)}';
  return '${two(d.day)}/${two(d.month)}';
}
