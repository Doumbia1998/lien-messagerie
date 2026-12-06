import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../config.dart' show androidApkUrl;

import 'home_screen.dart' show formatTime;
import 'scope.dart';
import 'storage_screen.dart' show storageSize;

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
  Map<String, dynamic>? _storage; // espace gratuit, offres, texte de paiement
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
      Map<String, dynamic>? storage;
      try {
        storage = Map<String, dynamic>.from(await state.ownerCall('GET', '/api/admin/storage'));
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _invites = inv.cast<Map<String, dynamic>>();
        _users = users.cast<Map<String, dynamic>>();
        _status = status;
        _businesses = biz.cast<Map<String, dynamic>>();
        _payment = payment;
        _openRegistration = open;
        _storage = storage;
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

  // ---------- espace de stockage ----------
  List<Map<String, dynamic>> get _plans => [for (final p in (_storage?['plans'] as List? ?? const [])) Map<String, dynamic>.from(p)];

  String _planLabel(String? id) {
    final p = _plans.where((p) => p['id'] == id).firstOrNull;
    return p == null ? 'une offre' : '${_gbText(p['gb'] as num)} (${p['price']})';
  }

  static String _plainNumber(num v) => v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(2);

  static String _gbText(num gb) =>
      gb >= 1024 ? '${gb % 1024 == 0 ? gb ~/ 1024 : (gb / 1024).toStringAsFixed(1)} To' : '${gb == gb.roundToDouble() ? gb.toInt() : gb} Go';

  Future<void> _saveStorage(Map<String, dynamic> body) async {
    try {
      await AppScope.read(context).ownerCall('PUT', '/api/admin/storage', body);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _editFreeSpace() async {
    final c = TextEditingController(text: '${_storage?['freeGb'] ?? 1}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Espace gratuit par personne'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Taille en Go', suffixText: 'Go'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    final gb = double.tryParse(c.text.replaceAll(',', '.').trim());
    if (ok != true || !mounted) return;
    if (gb == null || gb <= 0) return showError(context, 'Taille invalide');
    await _saveStorage({'freeGb': gb});
  }

  Future<void> _editPlans() async {
    final rows = [
      for (final p in _plans) (TextEditingController(text: '${p['gb']}'), TextEditingController(text: '${p['price']}')),
    ];
    while (rows.length < 6) {
      rows.add((TextEditingController(), TextEditingController()));
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Offres de stockage'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Taille en Go (1 To = 1024 Go) et prix de chaque offre. Laisse une ligne vide pour la retirer.'),
            for (final (gb, price) in rows)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(children: [
                  SizedBox(
                    width: 72,
                    child: TextField(
                      controller: gb,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Go'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(controller: price, decoration: const InputDecoration(labelText: 'Prix', hintText: '500 FCFA / mois')),
                  ),
                ]),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final plans = <Map<String, dynamic>>[];
    for (final (gb, price) in rows) {
      final g = double.tryParse(gb.text.replaceAll(',', '.').trim());
      if (g == null || g <= 0 || price.text.trim().isEmpty) continue;
      plans.add({'id': 'p${g.toString().replaceAll('.', '')}', 'gb': g, 'price': price.text.trim()});
    }
    if (plans.isEmpty) return showError(context, 'Garde au moins une offre');
    await _saveStorage({'plans': plans});
  }

  Future<void> _editStoragePayment() async {
    final c = TextEditingController(text: _storage?['payment'] as String? ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paiement du stockage'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Ce texte est montré à ceux qui choisissent une offre de stockage.'),
          const SizedBox(height: 12),
          TextField(
            controller: c,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'Ex. : Orange Money, Moov ou Wave au 70 00 00 00 (nom : …). Envoie-moi la capture du paiement dans Axis Free.',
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
    await _saveStorage({'payment': c.text.trim()});
  }

  Future<void> _setUserStorage(Map<String, dynamic> u, num? gb, int? days) async {
    try {
      await AppScope.read(context).ownerCall('PUT', '/api/admin/users/${u['id']}/storage', {'gb': gb, 'days': days});
      await _load();
      if (mounted) {
        final who = (u['displayName'] ?? u['username']) as String;
        showError(context, gb == null ? '$who revient à l’offre gratuite.' : '$who a maintenant ${_gbText(gb)}${days != null ? ' pour $days jours' : ''}.');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _activateRequest(Map<String, dynamic> u) async {
    final plan = _plans.where((p) => p['id'] == (u['storage']['request'] as Map)['plan']).firstOrNull;
    if (plan == null) return _editUserStorage(u);
    await _setUserStorage(u, plan['gb'] as num, 30);
  }

  Future<void> _editUserStorage(Map<String, dynamic> u) async {
    final st = Map<String, dynamic>.from(u['storage'] as Map);
    final extra = st['extra'] as Map?;
    const gbUnit = 1024 * 1024 * 1024;
    final c = TextEditingController(text: extra == null ? '' : _plainNumber((extra['bytes'] as num) / gbUnit));
    var days = 30;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Espace de ${(u['displayName'] ?? u['username'])}'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Utilisé : ${storageSize(st['used'] as num)} sur ${storageSize(st['quota'] as num)}'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              for (final p in _plans)
                ActionChip(label: Text(_gbText(p['gb'] as num)), onPressed: () => setD(() => c.text = '${p['gb']}')),
            ]),
            TextField(
              controller: c,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Nouvel espace', suffixText: 'Go'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: days,
              decoration: const InputDecoration(labelText: 'Durée'),
              items: const [
                DropdownMenuItem(value: 30, child: Text('1 mois (30 jours)')),
                DropdownMenuItem(value: 90, child: Text('3 mois')),
                DropdownMenuItem(value: 365, child: Text('1 an')),
                DropdownMenuItem(value: 0, child: Text('Sans limite')),
              ],
              onChanged: (v) => days = v ?? 30,
            ),
          ]),
          actions: [
            if (extra != null)
              TextButton(
                onPressed: () {
                  c.text = '';
                  Navigator.pop(ctx, true);
                },
                child: const Text('Retour au gratuit'),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final text = c.text.replaceAll(',', '.').trim();
    if (text.isEmpty) return _setUserStorage(u, null, null);
    final gb = double.tryParse(text);
    if (gb == null || gb <= 0) return showError(context, 'Taille invalide');
    await _setUserStorage(u, gb, days == 0 ? null : days);
  }

  String _storageLine(Map<String, dynamic> u) {
    final st = u['storage'] as Map?;
    if (st == null) return '';
    final extra = st['extra'] as Map?;
    final until = extra?['until'] as int?;
    return '💾 ${storageSize(st['used'] as num)} / ${storageSize(st['quota'] as num)}'
        '${extra != null ? ' (offre${until != null ? ' jusqu’au ${formatTime(until)}' : ''})' : ''}';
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
                  if (_storage != null) ...[
                    _Header('Espace de stockage'),
                    ListTile(
                      leading: const Icon(Icons.card_giftcard_outlined),
                      title: const Text('Espace gratuit par personne'),
                      subtitle: Text('${_gbText(_storage!['freeGb'] as num)} : sauvegarde des discussions et médias importés de WhatsApp'),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: _editFreeSpace,
                    ),
                    ListTile(
                      leading: const Icon(Icons.sell_outlined),
                      title: const Text('Offres et prix'),
                      subtitle: Text(_plans.map((p) => '${_gbText(p['gb'] as num)} : ${p['price']}').join('\n')),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: _editPlans,
                    ),
                    ListTile(
                      leading: const Icon(Icons.payments_outlined),
                      title: const Text('Comment te payer (stockage)'),
                      subtitle: Text(
                          (_storage!['payment'] as String?)?.isNotEmpty == true
                              ? _storage!['payment'] as String
                              : 'Non renseigné : touche pour écrire ton numéro Mobile Money',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: _editStoragePayment,
                    ),
                    for (final u in _users.where((u) => (u['storage'] as Map?)?['request'] != null))
                      ListTile(
                        leading: const Icon(Icons.hourglass_top_rounded),
                        title: Text('${u['displayName'] ?? u['username']} demande ${_planLabel((u['storage']['request'] as Map)['plan'] as String?)}'),
                        subtitle: Text('Demande ${formatTime((u['storage']['request'] as Map)['at'] as int)} · '
                            'active après avoir reçu le paiement'),
                        trailing: FilledButton(onPressed: () => _activateRequest(u), child: const Text('Activer')),
                        onLongPress: () => _editUserStorage(u),
                      ),
                    const Divider(),
                  ],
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
                        if (u['storage'] != null) _storageLine(u),
                      ].join(' · ')),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) {
                          if (v == 'rename') _renameUser(u);
                          if (v == 'storage') _editUserStorage(u);
                          if (v == 'delete') _deleteUser(u);
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'rename', child: Text('Renommer')),
                          if (u['storage'] != null) const PopupMenuItem(value: 'storage', child: Text('Espace de stockage…')),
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
