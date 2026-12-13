import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../services/appearance.dart';
import '../state/app_state.dart';
import 'calls_tab.dart';
import 'chat_screen.dart';
import 'new_chat_screen.dart';
import 'tools_tab.dart';
import 'share_gate.dart';
import 'status_tab.dart';
import 'update_ui.dart';
import 'scope.dart';
import 'storage_screen.dart' show StorageBanner;
import 'store_screens.dart' show AxisStoreScreen;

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
    final gradient = Appearance.instance.headerGradient(Theme.of(context).brightness);
    return UpdateGate(
        child: ShareGate(
            child: ValueListenableBuilder<int>(
      valueListenable: state.tab,
      builder: (context, tab, _) => Scaffold(
        appBar: AppBar(
          // Style Gradient : barre du haut aux couleurs de la marque.
          flexibleSpace: gradient == null ? null : DecoratedBox(decoration: BoxDecoration(gradient: gradient)),
          foregroundColor: gradient == null ? null : Colors.white,
          title: Row(children: [
            Image.asset('assets/icon-rounded.png', height: 32),
            const SizedBox(width: 8),
            Text(const [appName, 'Story', 'Appels', 'Outils'][tab], style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
          actions: [
            _StatusDot(state.status),
            IconButton(
              tooltip: 'Axis Store',
              icon: const Icon(Icons.storefront_rounded),
              onPressed: () => Navigator.push(
                  context, MaterialPageRoute(settings: const RouteSettings(name: 'axis-store'), builder: (_) => const AxisStoreScreen())),
            ),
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
            if (tab == 2 && state.callLog.isNotEmpty)
              IconButton(tooltip: 'Effacer le journal', icon: const Icon(Icons.delete_sweep_outlined), onPressed: state.clearCallLog),
          ],
        ),
        body: IndexedStack(index: tab, children: [
          Column(children: [
            const StorageBanner(),
            Expanded(child: _ChatsTab(onOpen: (c) => _open(context, c))),
          ]),
          const StatusTab(),
          CallsTab(onOpen: (c) => _open(context, c)),
          ToolsTab(onLogout: () => _logout(context)),
        ]),
        floatingActionButton: tab == 1
            ? const StatusFab()
            : tab != 0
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
            NavigationDestination(
              icon: Badge(
                  isLabelVisible: state.contactStatuses.any((g) => g.$2.any((x) => !x.seen)),
                  smallSize: 8,
                  child: const Icon(Icons.donut_large_outlined)),
              selectedIcon: const Icon(Icons.donut_large_rounded),
              label: 'Story',
            ),
            const NavigationDestination(icon: Icon(Icons.call_outlined), selectedIcon: Icon(Icons.call), label: 'Appels'),
            const NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune), label: 'Outils'),
          ],
        ),
      ),
    )));
  }
}

/// Filtre de la liste des discussions : tout, non lues, favoris, groupes ou une liste personnalisée.
sealed class _Filter {
  const _Filter();
}

class _All extends _Filter {
  const _All();
}

class _Unread extends _Filter {
  const _Unread();
}

class _Favorites extends _Filter {
  const _Favorites();
}

class _Groups extends _Filter {
  const _Groups();
}

class _List extends _Filter {
  final String name;
  const _List(this.name);
}

class _ChatsTab extends StatefulWidget {
  final void Function(Conversation c) onOpen;
  const _ChatsTab({required this.onOpen});
  @override
  State<_ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<_ChatsTab> {
  final _search = TextEditingController();
  _Filter _filter = const _All();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(AppState state, Conversation c) {
    final f = _filter;
    final ok = switch (f) {
      _All() => true,
      _Unread() => (state.unread[c.id] ?? 0) > 0,
      _Favorites() => state.favorites.contains(c.id),
      _Groups() => c.isGroup,
      _List(:final name) => state.chatLists[name]?.contains(c.id) ?? false,
    };
    if (!ok) return false;
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    return c.title(state.myId!).toLowerCase().contains(q) || c.members.any((m) => m.username.toLowerCase().contains(q));
  }

  Future<void> _startFromSearch() async {
    final input = _search.text.trim();
    if (input.isEmpty) return;
    try {
      final c = await AppScope.read(context).startDirectByNameOrPhone(input);
      _search.clear();
      if (mounted) {
        setState(() {});
        widget.onOpen(c);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Créer ou modifier une liste personnalisée (nom + discussions).
  Future<void> _editList([String? existing]) async {
    final state = AppScope.read(context);
    final nameCtrl = TextEditingController(text: existing ?? '');
    final chosen = {...?state.chatLists[existing]};
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(existing == null ? 'Nouvelle liste' : 'Modifier la liste'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: nameCtrl,
                autofocus: existing == null,
                maxLength: 24,
                decoration: const InputDecoration(labelText: 'Nom de la liste', hintText: 'Famille, Travail…'),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final c in state.conversations)
                    CheckboxListTile(
                      dense: true,
                      value: chosen.contains(c.id),
                      title: Text(c.title(state.myId!), overflow: TextOverflow.ellipsis),
                      secondary: Avatar(c.title(state.myId!), userId: c.other(state.myId!)?.id, group: c.isGroup, radius: 16),
                      onChanged: (v) => setD(() => v == true ? chosen.add(c.id) : chosen.remove(c.id)),
                    ),
                ]),
              ),
            ]),
          ),
          actions: [
            if (existing != null) TextButton(onPressed: () => Navigator.pop(ctx, '\u0000delete'), child: const Text('Supprimer la liste')),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()), child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    if (result == null || !mounted) return;
    if (result == '\u0000delete') {
      await state.deleteChatList(existing!);
      if (mounted) setState(() => _filter = const _All());
      return;
    }
    if (result.isEmpty) return showError(context, 'Donne un nom à la liste');
    const reserved = {'tout', 'non lues', 'favoris', 'groupes'};
    if (reserved.contains(result.toLowerCase()) || (result != existing && state.chatLists.containsKey(result))) {
      return showError(context, 'Ce nom est déjà utilisé');
    }
    await state.saveChatList(result, chosen.toList(), previousName: existing);
    if (mounted) setState(() => _filter = _List(result));
  }

  /// Appui long sur une discussion : favoris et listes.
  Future<void> _convMenu(Conversation c) async {
    final state = AppScope.read(context);
    final fav = state.favorites.contains(c.id);
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: Icon(fav ? Icons.favorite : Icons.favorite_border),
            title: Text(fav ? 'Retirer des favoris' : 'Ajouter aux favoris'),
            onTap: () {
              Navigator.pop(ctx);
              state.toggleFavorite(c.id);
            },
          ),
          for (final e in state.chatLists.entries)
            ListTile(
              leading: Icon(e.value.contains(c.id) ? Icons.check_box : Icons.check_box_outline_blank),
              title: Text(e.value.contains(c.id) ? 'Retirer de « ${e.key} »' : 'Ajouter à « ${e.key} »'),
              onTap: () {
                Navigator.pop(ctx);
                final ids = [...e.value];
                ids.contains(c.id) ? ids.remove(c.id) : ids.add(c.id);
                state.saveChatList(e.key, ids);
              },
            ),
          ListTile(
            leading: const Icon(Icons.playlist_add),
            title: const Text('Nouvelle liste…'),
            onTap: () {
              Navigator.pop(ctx);
              _editList();
            },
          ),
        ]),
      ),
    );
  }

  Widget _chips(AppState state) {
    final unreadConvs = state.conversations.where((c) => (state.unread[c.id] ?? 0) > 0).length;
    final groups = state.conversations.where((c) => c.isGroup).length;
    Widget chip(String label, _Filter f, {int count = 0, VoidCallback? onLongPress}) {
      final selected = _filter.runtimeType == f.runtimeType && (f is! _List || (_filter as _List).name == f.name);
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: GestureDetector(
          onLongPress: onLongPress,
          child: FilterChip(
            showCheckmark: false,
            selected: selected,
            label: Text(count > 0 ? '$label  $count' : label),
            shape: const StadiumBorder(),
            onSelected: (_) => setState(() => _filter = selected ? const _All() : f),
          ),
        ),
      );
    }

    return SizedBox(
      height: 48,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(12, 4, 12, 4), children: [
        chip('Tout', const _All()),
        chip('Non lues', const _Unread(), count: unreadConvs),
        chip('Favoris', const _Favorites()),
        chip('Groupes', const _Groups(), count: groups),
        for (final name in state.chatLists.keys) chip(name, _List(name), onLongPress: () => _editList(name)),
        ActionChip(
          tooltip: 'Nouvelle liste',
          shape: const CircleBorder(),
          label: const Icon(Icons.add, size: 18),
          labelPadding: EdgeInsets.zero,
          padding: const EdgeInsets.all(6),
          onPressed: () => _editList(),
        ),
      ]),
    );
  }

  String _emptyText() => switch (_filter) {
        _All() => _search.text.trim().isEmpty ? 'Aucune discussion pour l’instant.' : 'Aucune discussion trouvée.',
        _Unread() => 'Aucune discussion non lue.',
        _Favorites() => 'Aucun favori.\nAppuie longuement sur une discussion pour l’ajouter aux favoris.',
        _Groups() => 'Aucun groupe.',
        _List() => 'Cette liste est vide.\nAppuie longuement sur son nom pour choisir ses discussions.',
      };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    if (_filter case _List(:final name) when !state.chatLists.containsKey(name)) _filter = const _All();
    if (state.conversations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text('Aucune discussion pour l’instant.\nAppuie sur + pour écrire à quelqu’un ou créer un groupe.',
              textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
        ),
      );
    }
    final list = state.conversations.where((c) => _matches(state, c)).toList();
    final query = _search.text.trim();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => list.isEmpty ? _startFromSearch() : null,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Rechercher ou démarrer une discussion',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_search.clear),
                  ),
            filled: true,
            fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.6),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
            contentPadding: const EdgeInsets.symmetric(vertical: 10),
          ),
        ),
      ),
      _chips(state),
      Expanded(
        child: RefreshIndicator(
          onRefresh: state.refreshConversations,
          child: list.isEmpty
              ? ListView(children: [
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(_emptyText(), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                  ),
                  if (query.isNotEmpty)
                    ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.person_add_alt_1)),
                      title: Text('Démarrer une discussion avec « $query »'),
                      subtitle: const Text('Nom d’utilisateur ou numéro de téléphone'),
                      onTap: _startFromSearch,
                    ),
                ])
              : ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, indent: 76),
                  itemBuilder: (context, i) {
                    final c = list[i];
                    final msgs = state.messages[c.id] ?? const [];
                    final last = msgs.isEmpty ? null : msgs.last;
                    final unread = state.unread[c.id] ?? 0;
                    final activity = state.activityLabel(c);
                    return ListTile(
                      leading: Avatar(c.title(state.myId!), userId: c.other(state.myId!)?.id, group: c.isGroup, radius: 26),
                      title: Row(children: [
                        Flexible(
                          child: NameWithBadge(c.title(state.myId!),
                              verified: c.other(state.myId!)?.verified == true, style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        if (state.favorites.contains(c.id))
                          Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.favorite, size: 14, color: brandAccent)),
                      ]),
                      subtitle: activity != null
                          ? Text(activity,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: brandAccent, fontWeight: FontWeight.w600))
                          : Text(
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
                            Text(formatTime(last.ts),
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: unread > 0 ? brandAccent : null)),
                          if (unread > 0)
                            Container(
                              margin: const EdgeInsets.only(top: 4),
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(color: brandAccent, borderRadius: BorderRadius.circular(10)),
                              child:
                                  Text('$unread', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                        ],
                      ),
                      onTap: () => widget.onOpen(c),
                      onLongPress: () => _convMenu(c),
                    );
                  },
                ),
        ),
      ),
    ]);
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
