import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../config.dart' show androidApkUrl;

import 'home_screen.dart' show formatTime;
import 'scope.dart';

/// Espace propriétaire : invitations et comptes du serveur, sans passer par le terminal.
class OwnerScreen extends StatefulWidget {
  const OwnerScreen({super.key});
  @override
  State<OwnerScreen> createState() => _OwnerScreenState();
}

class _OwnerScreenState extends State<OwnerScreen> {
  List<Map<String, dynamic>> _invites = [];
  List<Map<String, dynamic>> _users = [];
  Map<String, dynamic>? _status;
  List<Map<String, dynamic>> _businesses = [];
  String? _payment;
  bool _openRegistration = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    try {
      final inv = await state.ownerCall('GET', '/api/admin/invites') as List;
      final users = await state.ownerCall('GET', '/api/admin/users') as List;
      Map<String, dynamic>? status;
      try {
        status = Map<String, dynamic>.from(await state.ownerCall('GET', '/api/admin/status'));
      } catch (_) {}
      List biz = const [];
      String? payment;
      var open = false;
      try {
        biz = await state.ownerCall('GET', '/api/admin/businesses') as List;
        final st = await state.ownerCall('GET', '/api/admin/settings');
        payment = st['businessPayment'] as String?;
        open = st['openRegistration'] == true;
      } catch (_) {} // serveur pas encore à jour
      if (!mounted) return;
      setState(() {
        _invites = inv.cast<Map<String, dynamic>>();
        _users = users.cast<Map<String, dynamic>>();
        _status = status;
        _businesses = biz.cast<Map<String, dynamic>>();
        _payment = payment;
        _openRegistration = open;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showError(context, e);
      }
    }
  }

  Future<void> _setBusinessStatus(Map<String, dynamic> b, String status) async {
    try {
      await AppScope.read(context).ownerCall('POST', '/api/admin/businesses/${b['userId']}/status', {'status': status});
      await _load();
      if (mounted) {
        showError(context, status == 'active' ? '${b['name']} est activé : badge ✓ visible.' : '${b['name']} est suspendu.');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _editPayment() async {
    final c = TextEditingController(text: _payment ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paiement du compte Business'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Ce texte est montré aux commerçants qui demandent un compte Business.'),
          const SizedBox(height: 12),
          TextField(
            controller: c,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'Ex. : 5 000 FCFA par mois. Orange Money, Moov ou Wave au 70 00 00 00 (nom : …). Envoie la capture du paiement.',
            ),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).ownerCall('PUT', '/api/admin/settings', {'businessPayment': c.text.trim()});
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _renameUser(Map<String, dynamic> u) async {
    final c = TextEditingController(text: (u['displayName'] ?? u['username']) as String);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Renommer'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: c,
            autofocus: true,
            maxLength: 40,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Nom affiché'),
          ),
          Text('Ses contacts verront ce nom. Son identifiant de connexion reste « ${u['username']} ».',
              style: Theme.of(ctx).textTheme.bodySmall),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final name = c.text.trim() == u['username'] ? '' : c.text.trim();
      await AppScope.read(context).ownerCall('PUT', '/api/admin/users/${u['id']}/name', {'name': name});
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  String _message(String code, String? username) {
    final server = AppScope.read(context).api!.baseUrl;
    return 'Rejoins-moi sur Axis Free, la messagerie chiffrée.\n'
        '📱 Android : $androidApkUrl\n'
        '🍏 iPhone : ouvre $server/?invite=$code dans Safari, crée ton compte, puis Partager ⬆️ > « Sur l’écran d’accueil »\n'
        '💻 PC : $server/?invite=$code\n'
        '🔑 Code d’invitation : $code${username != null ? '\n👤 Nom d’utilisateur : $username' : ''}\n'
        'Copie ce message avant d’ouvrir l’appli : le code se colle tout seul.';
  }

  Future<void> _create() async {
    final user = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouvelle invitation'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: note,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Pour qui ? (facultatif)', hintText: 'Moussa, mon frère'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: user,
            decoration: const InputDecoration(
                labelText: 'Nom d’utilisateur imposé (facultatif)', hintText: 'moussa', helperText: 'Vide : la personne choisit son nom'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Créer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final r =
          await AppScope.read(context).ownerCall('POST', '/api/admin/invites', {'username': user.text.trim(), 'note': note.text.trim()});
      await _load();
      if (mounted) await _show(r['code'] as String, r['username'] as String?);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _show(String code, String? username) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Invitation prête'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            SelectableText(code, style: Theme.of(ctx).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 1.5)),
            if (username != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Nom d’utilisateur : $username')),
            const SizedBox(height: 12),
            const Text('Valable une seule fois. Envoie le message à la personne (WhatsApp, SMS…).'),
          ]),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copié')));
              },
              child: const Text('Copier le code'),
            ),
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _message(code, username)));
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('Message d’invitation copié : colle-le où tu veux')));
              },
              child: const Text('Copier le message'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.share),
              onPressed: () {
                Navigator.pop(ctx);
                SharePlus.instance.share(ShareParams(text: _message(code, username), subject: 'Invitation Axis Free'));
              },
              label: const Text('Partager'),
            ),
          ],
        ),
      );

  Future<void> _revoke(String code) async {
    try {
      await AppScope.read(context).ownerCall('DELETE', '/api/admin/invites/${Uri.encodeComponent(code)}');
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _deleteUser(Map<String, dynamic> u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Supprimer ${u['username']} ?'),
        content: const Text('Son compte, ses groupes et ses messages en attente sont effacés du serveur. Impossible à annuler.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).ownerCall('DELETE', '/api/admin/users/${u['id']}');
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Espace propriétaire'),
        actions: [
          IconButton(tooltip: 'Actualiser', icon: const Icon(Icons.refresh), onPressed: _load),
          IconButton(
            tooltip: 'Verrouiller sur cet appareil',
            icon: const Icon(Icons.lock_outline),
            onPressed: () async {
              await state.lockOwner();
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Créer une invitation'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  _Header('État du serveur'),
                  ListTile(leading: const Icon(Icons.dns_outlined), title: const Text('Serveur'), subtitle: Text(state.api?.baseUrl ?? '')),
                  if (_status != null) ...[
                    _StatusTile(
                      ok: _status!['push'] == true,
                      title: 'Réveil des téléphones (Firebase)',
                      okText: 'Activé : les appels et messages arrivent même appli fermée',
                      koText: 'Désactivé : ajoute AXIS_FCM_SERVICE_ACCOUNT dans Coolify (clé du compte de service) puis Redeploy',
                    ),
                    _StatusTile(
                      ok: _status!['turn'] == true,
                      title: 'Relais d’appel (TURN)',
                      okText: 'Configuré',
                      koText: 'Absent : les appels peuvent échouer sur les réseaux mobiles',
                    ),
                    const Divider(),
                  ],
                  _Header('Comptes Business (${_businesses.length})'),
                  ListTile(
                    leading: const Icon(Icons.payments_outlined),
                    title: const Text('Comment te payer'),
                    subtitle: Text(
                        _payment == null || _payment!.isEmpty ? 'Non renseigné : touche pour écrire ton numéro et le prix' : _payment!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: _editPayment,
                  ),
                  for (final b in _businesses)
                    ListTile(
                      leading: Avatar(b['name'] as String, userId: b['userId'] as String),
                      title: NameWithBadge(b['name'] as String, verified: b['status'] == 'active'),
                      subtitle: Text([
                        switch (b['status']) { 'active' => '✅ actif', 'suspended' => '⏸ suspendu', _ => '⏳ en attente de paiement' },
                        'compte ${b['username']}',
                        if (b['category'] != null) b['category'],
                        '${b['items']} article(s)',
                      ].join(' · ')),
                      trailing: b['status'] == 'active'
                          ? TextButton(onPressed: () => _setBusinessStatus(b, 'suspended'), child: const Text('Suspendre'))
                          : FilledButton(onPressed: () => _setBusinessStatus(b, 'active'), child: const Text('Activer')),
                    ),
                  const Divider(),
                  _Header('Inscriptions'),
                  SwitchListTile(
                    secondary: const Icon(Icons.how_to_reg_outlined),
                    title: const Text('Inscriptions libres'),
                    subtitle: Text(_openRegistration
                        ? 'Ouvert : n’importe qui avec l’appli peut créer un compte sans code'
                        : 'Fermé : il faut un code d’invitation pour créer un compte'),
                    value: _openRegistration,
                    onChanged: (v) async {
                      try {
                        await AppScope.read(context).ownerCall('PUT', '/api/admin/settings', {'openRegistration': v});
                        setState(() => _openRegistration = v);
                      } catch (e) {
                        if (context.mounted) showError(context, e);
                      }
                    },
                  ),
                  const Divider(),
                  _Header('Invitations en attente (${_invites.length})'),
                  if (_invites.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Text('Aucune. Touche « Créer une invitation » pour ajouter quelqu’un.',
                          style: TextStyle(color: cs.onSurfaceVariant)),
                    ),
                  for (final i in _invites)
                    ListTile(
                      leading: const Icon(Icons.mail_outline),
                      title: Text(i['code'] as String, style: const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 1)),
                      subtitle: Text([
                        if (i['note'] != null) i['note'],
                        if (i['username'] != null) 'nom : ${i['username']}',
                        'créée ${formatTime(i['createdAt'] as int)}',
                      ].join(' · ')),
                      onTap: () => _show(i['code'] as String, i['username'] as String?),
                      trailing: IconButton(
                          tooltip: 'Annuler l’invitation', icon: const Icon(Icons.close), onPressed: () => _revoke(i['code'] as String)),
                    ),
                  const Divider(),
                  _Header('Comptes (${_users.length})'),
                  for (final u in _users)
                    ListTile(
                      leading: Avatar((u['displayName'] ?? u['username']) as String, userId: u['id'] as String),
                      title: Text((u['displayName'] ?? u['username']) as String),
                      subtitle: Text([
                        'identifiant ${u['username']}',
                        u['online'] == true ? '🟢 connecté' : '⚪ hors ligne',
                        if (u['pushDevices'] != null)
                          (u['pushDevices'] as int) > 0 ? '🔔 réveil activé' : '🔕 pas de réveil (appli 1.3+ à ouvrir une fois)',
                        'inscrit ${formatTime(u['createdAt'] as int)}',
                      ].join(' · ')),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) {
                          if (v == 'rename') _renameUser(u);
                          if (v == 'delete') _deleteUser(u);
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'rename', child: Text('Renommer')),
                          if (u['id'] != state.myId)
                            PopupMenuItem(value: 'delete', child: Text('Supprimer le compte', style: TextStyle(color: cs.error))),
                        ],
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

class _Header extends StatelessWidget {
  final String text;
  const _Header(this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600)),
      );
}

class _StatusTile extends StatelessWidget {
  final bool ok;
  final String title, okText, koText;
  const _StatusTile({required this.ok, required this.title, required this.okText, required this.koText});
  @override
  Widget build(BuildContext context) => ListTile(
        leading: Icon(ok ? Icons.check_circle : Icons.error_outline, color: ok ? Colors.green : Theme.of(context).colorScheme.error),
        title: Text(title),
        subtitle: Text(ok ? okText : koText),
      );
}
