import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../services/count_format.dart';
import 'chat_screen.dart';
import 'scope.dart';

/// Profil d'une personne : photo, nom, compteurs Suivis / Abonnés / J'aime, bouton S'abonner et Message.
class ProfileScreen extends StatefulWidget {
  final String userId;
  const ProfileScreen({super.key, required this.userId});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Map<String, dynamic>? _p;
  Object? _error;
  bool _busy = false;
  int _version = -1;

  Future<void> _load() async {
    try {
      final p = await AppScope.read(context).profile(widget.userId);
      if (mounted) setState(() => (_p = p, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Recharge quand quelqu'un s'abonne ou se désabonne (événement du serveur).
    final v = AppScope.of(context).followVersion;
    if (v != _version) {
      _version = v;
      _load();
    }
  }

  Future<void> _toggleFollow() async {
    final p = _p;
    if (p == null || _busy) return;
    setState(() => _busy = true);
    try {
      final r = await AppScope.read(context).setFollowing(widget.userId, p['isFollowing'] != true);
      if (mounted) setState(() => _p = r);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _message() async {
    final p = _p;
    if (p == null) return;
    try {
      final c = await AppScope.read(context).directWith(widget.userId, p['username'] as String);
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(convId: c.id)));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _openList(bool followers) {
    final p = _p;
    if (p == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FollowListScreen(userId: widget.userId, name: _nameOf(p), followersFirst: followers),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final p = _p;
    final me = widget.userId == state.myId;
    return Scaffold(
      appBar: AppBar(title: Text(me ? 'Mon profil' : 'Profil')),
      body: p == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('Profil indisponible : $_error'),
                      TextButton(onPressed: _load, child: const Text('Réessayer')),
                    ]),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(20, 24, 20, 32), children: [
                Center(child: _RingAvatar(name: _nameOf(p), userId: widget.userId)),
                const SizedBox(height: 14),
                Center(
                  child: NameWithBadge(_nameOf(p),
                      verified: p['business'] != null,
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 2),
                Center(
                  child: Text('@${p['username']}',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.outline)),
                ),
                if (p['followsMe'] == true) ...[
                  const SizedBox(height: 8),
                  const Center(child: _Chip('Te suit')),
                ],
                const SizedBox(height: 20),
                _StatsCard(children: [
                  _Stat(label: 'Suivis', value: p['following'] as int? ?? 0, onTap: () => _openList(false)),
                  _Stat(label: 'Abonnés', value: p['followers'] as int? ?? 0, onTap: () => _openList(true)),
                  _Stat(
                    label: 'J’aime',
                    value: p['likes'] as int? ?? 0,
                    onTap: () => showError(context, me ? 'Total des J’aime reçus sur tes stories' : 'Total des J’aime reçus sur les stories de ${_nameOf(p)}'),
                  ),
                ]),
                const SizedBox(height: 20),
                if (me)
                  Text('Tes contacts voient ces compteurs sur ton profil. Les « J’aime » sont ceux reçus sur tes stories.',
                      textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall)
                else
                  Row(children: [
                    Expanded(
                      child: p['isFollowing'] == true
                          ? FilledButton.tonalIcon(
                              onPressed: _busy ? null : _toggleFollow,
                              icon: const Icon(Icons.check_rounded),
                              label: const Text('Abonné'),
                            )
                          : FilledButton.icon(
                              onPressed: _busy ? null : _toggleFollow,
                              icon: const Icon(Icons.person_add_alt_1_rounded),
                              label: const Text('S’abonner'),
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _message,
                        icon: const Icon(Icons.chat_bubble_outline_rounded),
                        label: const Text('Message'),
                      ),
                    ),
                  ]),
              ]),
            ),
    );
  }
}

String _nameOf(Map<String, dynamic> p) => (p['displayName'] as String?) ?? (p['username'] as String? ?? '');

/// Photo de profil entourée d'un anneau aux couleurs d'Axis Free.
class _RingAvatar extends StatelessWidget {
  final String name;
  final String userId;
  const _RingAvatar({required this.name, required this.userId});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(colors: [brandSeed, brandAccent], begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(shape: BoxShape.circle, color: Theme.of(context).colorScheme.surface),
          child: Avatar(name, userId: userId, radius: 48),
        ),
      );
}

class _Chip extends StatelessWidget {
  final String text;
  const _Chip(this.text);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(20)),
      child: Text(text, style: TextStyle(fontSize: 12, color: cs.onSecondaryContainer, fontWeight: FontWeight.w600)),
    );
  }
}

class _StatsCard extends StatelessWidget {
  final List<Widget> children;
  const _StatsCard({required this.children});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(18)),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: IntrinsicHeight(
        child: Row(children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) VerticalDivider(width: 1, indent: 12, endIndent: 12, color: cs.outlineVariant),
            Expanded(child: children[i]),
          ],
        ]),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final int value;
  final VoidCallback onTap;
  const _Stat({required this.label, required this.value, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(children: [
          Text(compactCount(value), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(label, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.outline)),
        ]),
      ),
    );
  }
}

/// Abonnés et Suivis d'une personne, en deux onglets.
class FollowListScreen extends StatelessWidget {
  final String userId;
  final String name;
  final bool followersFirst;
  const FollowListScreen({super.key, required this.userId, required this.name, this.followersFirst = true});

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        initialIndex: followersFirst ? 0 : 1,
        child: Scaffold(
          appBar: AppBar(
            title: Text(name),
            bottom: const TabBar(tabs: [Tab(text: 'Abonnés'), Tab(text: 'Suivis')]),
          ),
          body: TabBarView(children: [
            _FollowList(userId: userId, followers: true),
            _FollowList(userId: userId, followers: false),
          ]),
        ),
      );
}

class _FollowList extends StatefulWidget {
  final String userId;
  final bool followers;
  const _FollowList({required this.userId, required this.followers});
  @override
  State<_FollowList> createState() => _FollowListState();
}

class _FollowListState extends State<_FollowList> {
  List<Map<String, dynamic>>? _rows;
  Object? _error;
  int _version = -1;
  final _busy = <String>{};

  Future<void> _load() async {
    try {
      final r = await AppScope.read(context).followList(widget.userId, followers: widget.followers);
      if (mounted) setState(() => (_rows = r, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = AppScope.of(context).followVersion;
    if (v != _version) {
      _version = v;
      _load();
    }
  }

  Future<void> _run(String id, Future<void> Function() f) async {
    setState(() => _busy.add(id));
    try {
      await f();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final rows = _rows;
    if (rows == null) {
      return Center(
        child: _error == null
            ? const CircularProgressIndicator()
            : TextButton(onPressed: _load, child: Text('Liste indisponible : $_error. Réessayer')),
      );
    }
    final mine = widget.userId == state.myId;
    if (rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            widget.followers
                ? (mine ? 'Personne ne te suit encore.' : 'Pas encore d’abonnés.')
                : (mine ? 'Tu ne suis personne pour l’instant.' : 'Ne suit personne pour l’instant.'),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        itemCount: rows.length,
        itemBuilder: (context, i) {
          final u = rows[i];
          final id = u['id'] as String;
          final name = _nameOf(u);
          final busy = _busy.contains(id);
          Widget? trailing;
          if (u['isMe'] != true) {
            final following = u['isFollowing'] == true;
            trailing = Row(mainAxisSize: MainAxisSize.min, children: [
              following
                  ? OutlinedButton(
                      onPressed: busy ? null : () => _run(id, () => state.setFollowing(id, false)),
                      child: const Text('Abonné'),
                    )
                  : FilledButton(
                      onPressed: busy ? null : () => _run(id, () => state.setFollowing(id, true)),
                      child: const Text('S’abonner'),
                    ),
              if (mine && widget.followers)
                PopupMenuButton<String>(
                  onSelected: (_) => _run(id, () => state.removeFollower(id)),
                  itemBuilder: (_) => [const PopupMenuItem(value: 'remove', child: Text('Retirer cet abonné'))],
                ),
            ]);
          }
          return ListTile(
            leading: Avatar(name, userId: id),
            title: NameWithBadge(u['isMe'] == true ? '$name (moi)' : name, verified: u['business'] != null),
            subtitle: Text('@${u['username']}'),
            trailing: trailing,
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(userId: id))),
          );
        },
      ),
    );
  }
}
