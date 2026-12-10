import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../config.dart' show androidApkUrl;

import '../state/app_state.dart';
import 'classroom_screens.dart' show OwnerClassroomsScreen;
import 'home_screen.dart' show formatTime;
import 'scope.dart';
import 'server_resources_screen.dart';
import 'storage_screen.dart' show storageSize;
import 'store_screens.dart' show OwnerStoreScreen, storeName;
import 'whats_new.dart' show WhatsNewScreen, ownerNewsReleases;

/// Espace propriétaire : invitations et comptes du serveur, sans passer par le terminal.
class OwnerScreen extends StatefulWidget {
  /// 0 : réglages, invitations et comptes ; 1 : paiements de stockage.
  final int initialTab;
  const OwnerScreen({super.key, this.initialTab = 0});
  @override
  State<OwnerScreen> createState() => _OwnerScreenState();
}

class _OwnerScreenState extends State<OwnerScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this, initialIndex: widget.initialTab)
    ..addListener(() => setState(() {}));
  int _seenOwnerVersion = -1;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _invites = [];
  List<Map<String, dynamic>> _users = [];
  Map<String, dynamic>? _status;
  Map<String, dynamic>? _resources; // ressources du VPS (disque, mémoire, processeur, trafic)
  List<Map<String, dynamic>> _businesses = [];
  String? _payment;
  bool _openRegistration = false;
  bool _paymentsOpen = false; // activation Business
  bool _storagePaymentsOpen = false;
  bool _livePaymentsOpen = false;
  bool _storePaymentsOpen = false; // achats d'Axis Store
  Map<String, dynamic>? _store; // Axis Store : demandes en attente
  Map<String, dynamic>? _storage; // espace gratuit, offres, texte de paiement
  Map<String, dynamic>? _lives; // Lives : LiveKit, prix et remise de l'offre Live, spectateurs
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
      Map<String, dynamic>? resources;
      try {
        resources = Map<String, dynamic>.from(await state.ownerCall('GET', '/api/admin/resources'));
      } catch (_) {} // serveur pas encore à jour
      List biz = const [];
      String? payment;
      var open = false;
      var paymentsOpen = false, storagePaymentsOpen = false, livePaymentsOpen = false, storePaymentsOpen = false;
      try {
        biz = await state.ownerCall('GET', '/api/admin/businesses') as List;
        final st = await state.ownerCall('GET', '/api/admin/settings');
        payment = st['businessPayment'] as String?;
        open = st['openRegistration'] == true;
        paymentsOpen = st['paymentsOpen'] == true;
        storagePaymentsOpen = st['storagePaymentsOpen'] == true;
        livePaymentsOpen = st['livePaymentsOpen'] == true;
        storePaymentsOpen = st['storePaymentsOpen'] == true;
      } catch (_) {} // serveur pas encore à jour
      Map<String, dynamic>? storage;
      try {
        storage = Map<String, dynamic>.from(await state.ownerCall('GET', '/api/admin/storage'));
      } catch (_) {}
      Map<String, dynamic>? store;
      try {
        store = Map<String, dynamic>.from(await state.ownerCall('GET', '/api/admin/store'));
      } catch (_) {} // serveur pas encore à jour
      Map<String, dynamic>? lives;
      try {
        lives = Map<String, dynamic>.from(await state.ownerCall('GET', '/api/admin/lives'));
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _lives = lives;
        _invites = inv.cast<Map<String, dynamic>>();
        _users = users.cast<Map<String, dynamic>>();
        _status = status;
        _resources = resources;
        _businesses = biz.cast<Map<String, dynamic>>();
        _payment = payment;
        _openRegistration = open;
        _paymentsOpen = paymentsOpen;
        _storagePaymentsOpen = storagePaymentsOpen;
        _livePaymentsOpen = livePaymentsOpen;
        _storePaymentsOpen = storePaymentsOpen;
        _store = store;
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

  static String _plainNumber(num v) => v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(2);

  static String _gbText(num gb) => gb >= 1024
      ? '${gb % 1024 == 0 ? gb ~/ 1024 : (gb / 1024).toStringAsFixed(1)} To'
      : '${gb == gb.roundToDouble() ? gb.toInt() : gb} Go';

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
      for (final p in _plans)
        (
          TextEditingController(text: _plainNumber(p['gb'] as num)),
          TextEditingController(text: '${p['price']}'),
          TextEditingController(text: p['yearDiscount'] == null ? '' : _plainNumber(p['yearDiscount'] as num)),
        ),
    ];
    while (rows.length < 6) {
      rows.add((TextEditingController(), TextEditingController(), TextEditingController()));
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Offres de stockage'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Taille en Go (1 To = 1024 Go), prix par mois et remise si la personne paie un an d’un coup '
                '(le prix par an est calculé tout seul). Laisse une ligne vide pour la retirer.'),
            for (final (gb, price, discount) in rows)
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
                    child: TextField(
                        controller: price, decoration: const InputDecoration(labelText: 'Prix / mois', hintText: '500 FCFA / mois')),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 84,
                    child: TextField(
                      controller: discount,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Remise/an', suffixText: '%'),
                    ),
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
    for (final (gb, price, discount) in rows) {
      final g = double.tryParse(gb.text.replaceAll(',', '.').trim());
      if (g == null || g <= 0 || price.text.trim().isEmpty) continue;
      final d = double.tryParse(discount.text.replaceAll(',', '.').replaceAll('%', '').trim());
      plans.add({
        'id': 'p${_plainNumber(g).replaceAll('.', '')}',
        'gb': g,
        'price': price.text.trim(),
        if (d != null) 'yearDiscount': d, // vide : remise par défaut selon la taille
      });
    }
    if (plans.isEmpty) return showError(context, 'Garde au moins une offre');
    await _saveStorage({'plans': plans});
  }

  /// Axis Store : ce qui attend le propriétaire (boutiques, produits, signalements, commandes).
  String _storePending(Map<String, dynamic> s) {
    final shops = (s['shops'] as List).where((x) => x['status'] == 'pending').length;
    final products = (s['pendingProducts'] as List).length;
    final reports = (s['reports'] as List).length;
    final orders = (s['orders'] as List).where((o) => o['status'] == 'awaiting_payment' || o['status'] == 'received').length;
    final parts = [
      if (shops > 0) '$shops boutique(s) à valider',
      if (products > 0) '$products produit(s) à vérifier',
      if (reports > 0) '$reports signalement(s)',
      if (orders > 0) '$orders commande(s) à traiter',
    ];
    return parts.isEmpty ? 'Rien en attente' : parts.join(' · ');
  }

  /// Case à cocher d'un paiement (stockage, Live, Business), enregistrée aussitôt sur le serveur.
  Widget _paymentSwitch({
    required IconData icon,
    required String title,
    required String on,
    required String off,
    required String key,
    required bool value,
    required void Function(bool) set,
  }) =>
      CheckboxListTile(
        secondary: Icon(icon),
        title: Text(title),
        subtitle: Text(value ? on : off),
        value: value,
        onChanged: (v) async {
          try {
            final r = await AppScope.read(context).ownerCall('PUT', '/api/admin/settings', {key: v == true});
            // Un serveur pas encore mis à jour ignore ce réglage : on le dit au lieu de faire semblant.
            if (r is! Map || r[key] == null) {
              if (mounted) {
                showError(context, 'Le serveur n’est pas encore à jour. '
                    'Fais « Redeploy » dans Coolify, puis réessaie.');
              }
              return;
            }
            setState(() => set(r[key] == true));
          } catch (e) {
            if (mounted) showError(context, e);
          }
        },
      );

  // ---------- Lives ----------
  Future<void> _editLiveOffer() async {
    final l = _lives!;
    final price = TextEditingController(text: '${l['monthAmount']}');
    final discount = TextEditingController(text: '${l['yearDiscount']}');
    final free = TextEditingController(text: '${l['freeViewers']}');
    final paid = TextEditingController(text: '${l['paidViewers']}');
    int? n(TextEditingController c) => int.tryParse(c.text.replaceAll(RegExp(r'[\s%]'), ''));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        final m = n(price), d = n(discount);
        final year = m == null || d == null ? null : (m * 12 * (1 - d / 100)).round();
        return AlertDialog(
          title: const Text('Offre Live'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: price,
                keyboardType: TextInputType.number,
                onChanged: (_) => setD(() {}),
                decoration: const InputDecoration(labelText: 'Prix par mois', suffixText: 'FCFA'),
              ),
              TextField(
                controller: discount,
                keyboardType: TextInputType.number,
                onChanged: (_) => setD(() {}),
                decoration: const InputDecoration(labelText: 'Remise pour un an payé d’un coup', suffixText: '%'),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(year == null ? 'Prix par an : —' : 'Prix par an (calculé) : ${PaymentsReportMoney.money(year)}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              TextField(
                controller: free,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Spectateurs d’un Live gratuit'),
              ),
              TextField(
                controller: paid,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: 'Spectateurs avec l’offre Live', helperText: 'Selon la puissance de ton VPS (300 par défaut)'),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
          ],
        );
      }),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).ownerCall('PUT', '/api/admin/lives', {
        if (n(price) != null) 'monthAmount': n(price),
        if (n(discount) != null) 'yearDiscount': n(discount),
        if (n(free) != null) 'freeViewers': n(free),
        if (n(paid) != null) 'paidViewers': n(paid),
      });
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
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
        showError(
            context,
            gb == null
                ? '$who revient à l’offre gratuite.'
                : '$who a maintenant ${_gbText(gb)}${days != null ? ' pour $days jours' : ''}.');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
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
              for (final p in _plans) ActionChip(label: Text(_gbText(p['gb'] as num)), onPressed: () => setD(() => c.text = '${p['gb']}')),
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
    if (_seenOwnerVersion != state.ownerVersion) {
      // Nouvelle demande d'achat reçue : comptes et demandes rechargés.
      if (_seenOwnerVersion != -1) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
      _seenOwnerVersion = state.ownerVersion;
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Espace propriétaire'),
        bottom: TabBar(controller: _tabs, tabs: const [
          Tab(icon: Icon(Icons.tune), text: 'Réglages'),
          Tab(icon: Icon(Icons.receipt_long_outlined), text: 'Paiements'),
        ]),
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
      floatingActionButton: _tabs.index != 0
          ? null
          : FloatingActionButton.extended(
              onPressed: _create,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Créer une invitation'),
            ),
      body: TabBarView(controller: _tabs, children: [
        _settingsTab(context, state, cs),
        PaymentsReport(version: state.ownerVersion, onChanged: _load),
      ]),
    );
  }

  Widget _settingsTab(BuildContext context, AppState state, ColorScheme cs) {
    return _loading
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                ListTile(
                  leading: const Icon(Icons.article_outlined),
                  title: const Text('Journal technique'),
                  subtitle: const Text('Détail des versions réservé au propriétaire (serveur, Firebase, paiements…)'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(
                      builder: (_) => const WhatsNewScreen(releases: ownerNewsReleases, title: 'Journal technique'))),
                ),
                const Divider(),
                _Header('État du serveur'),
                ListTile(leading: const Icon(Icons.dns_outlined), title: const Text('Serveur'), subtitle: Text(state.api?.baseUrl ?? '')),
                ListTile(
                  leading: Icon(
                    _resources == null ? Icons.speed_outlined : resourceLevelIcon(_resources!['status'] as String?),
                    color: _resources == null ? null : resourceLevelColor(context, _resources!['status'] as String?),
                  ),
                  title: const Text('Ressources du serveur'),
                  subtitle: Text(_resources == null
                      ? 'Disque, mémoire, processeur, trafic et utilisateurs actifs (fais Redeploy dans Coolify si rien ne s’affiche)'
                      : '${_resources!['advice']}\n${(_resources!['users'] as Map)['active30d']} utilisateurs actifs sur 30 jours'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ServerResourcesScreen(initial: _resources))),
                ),
                if (_status != null) ...[
                  _StatusTile(
                    ok: _status!['push'] == true,
                    title: 'Réveil des téléphones (Firebase)',
                    okText: 'Activé : les appels et messages arrivent même appli fermée',
                    koText: 'Désactivé${_status!['pushConfigError'] != null ? ' (${_status!['pushConfigError']})' : ''}. '
                        'Coolify > Axis Free > Environment Variables : AXIS_FCM_SERVICE_ACCOUNT = contenu du fichier JSON du compte de service '
                        '(en base64, c’est le plus sûr), puis Redeploy',
                  ),
                  // Dernière erreur de Google : explique pourquoi un téléphone n'a pas pu être réveillé.
                  if (_status!['push'] == true && _status!['pushHealth'] is Map && (_status!['pushHealth'] as Map)['lastError'] != null)
                    _StatusTile(
                      ok: ((_status!['pushHealth'] as Map)['lastOkAt'] as num? ?? 0) >
                          ((_status!['pushHealth'] as Map)['lastErrorAt'] as num? ?? 0),
                      title: 'Dernier réveil Firebase',
                      okText: 'Réussi (une erreur passée : ${(_status!['pushHealth'] as Map)['lastError']})',
                      koText: 'En échec : ${(_status!['pushHealth'] as Map)['lastError']}',
                    ),
                  _StatusTile(
                    ok: _status!['turn'] == true,
                    title: 'Relais d’appel (TURN)',
                    okText: 'Configuré',
                    koText: 'Absent : les appels peuvent échouer sur les réseaux mobiles',
                  ),
                  if (_status!['live'] != null)
                    _StatusTile(
                      ok: _status!['live'] == true,
                      title: 'Lives (LiveKit)',
                      okText: 'Activé : tes utilisateurs peuvent diffuser en direct',
                      koText: 'Désactivé : installe LiveKit dans Coolify et ajoute AXIS_LIVEKIT_URL, AXIS_LIVEKIT_KEY, AXIS_LIVEKIT_SECRET (voir docs/LIVES.md)',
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
                    subtitle: Text(_plans
                        .map((p) => '${_gbText(p['gb'] as num)} : ${p['price']}'
                            '${p['yearPrice'] != null ? ' · ${p['yearPrice']} (−${_plainNumber(p['yearDiscount'] as num)} %)' : ''}')
                        .join('\n')),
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
                  ListTile(
                    leading: const Icon(Icons.receipt_long_outlined),
                    title: const Text('Demandes d’achat et rapport des paiements'),
                    subtitle: Text(() {
                      final n = _users.where((u) => (u['storage'] as Map?)?['request'] != null).length;
                      return n == 0 ? 'Aucune demande en attente' : '$n demande(s) en attente de validation';
                    }()),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _tabs.animateTo(1),
                  ),
                  const Divider(),
                ],
                if (_lives != null) ...[
                  _Header('Lives'),
                  ListTile(
                    leading: const Icon(Icons.videocam_outlined),
                    title: const Text('Offre Live (au-delà du Live gratuit)'),
                    subtitle: Text('Live gratuit : ${_lives!['freeViewers']} spectateurs · avec l’offre : ${_lives!['paidViewers']}\n'
                        '${_lives!['price']} · ou ${_lives!['yearPrice']} (−${_lives!['yearDiscount']} %)'
                        '${(_lives!['active'] as List?)?.isNotEmpty == true ? '\n🔴 ${(_lives!['active'] as List).length} Live(s) en cours' : ''}'),
                    isThreeLine: true,
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: _editLiveOffer,
                  ),
                  ListTile(
                    leading: const Icon(Icons.school_outlined),
                    title: const Text('Salles de classe et conférences'),
                    subtitle: const Text('Demandes des formateurs à valider, prix par place, codes d’accès'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => const OwnerClassroomsScreen()));
                      _load();
                    },
                  ),
                  const Divider(),
                ],
                _Header(storeName),
                ListTile(
                  leading: const Icon(Icons.storefront_outlined),
                  title: const Text('Boutiques, produits et commandes'),
                  subtitle: Text(_store == null ? 'Serveur pas encore à jour : fais « Redeploy » dans Coolify' : _storePending(_store!)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => const OwnerStoreScreen()));
                    _load();
                  },
                ),
                const Divider(),
                _Header('Paiements'),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text('Bêta : laisse ces cases décochées tant que les démarches officielles ne sont pas terminées. '
                      'Décoché, l’offre reste visible avec « Pas disponible pour le moment » et aucune demande de paiement n’est possible.',
                      style: Theme.of(context).textTheme.bodySmall),
                ),
                _paymentSwitch(
                  icon: Icons.cloud_outlined,
                  title: 'Paiement du stockage',
                  on: 'Activé : les utilisateurs peuvent acheter plus d’espace',
                  off: 'Pas disponible pour le moment : ${_plainNumber((_storage?['freeGb'] as num?) ?? 1)} Go gratuits pour tous',
                  key: 'storagePaymentsOpen',
                  value: _storagePaymentsOpen,
                  set: (v) => _storagePaymentsOpen = v,
                ),
                _paymentSwitch(
                  icon: Icons.videocam_outlined,
                  title: 'Paiement de l’offre Live',
                  on: 'Activé : les utilisateurs peuvent payer pour dépasser ${_lives?['freeViewers'] ?? 50} spectateurs',
                  off: 'Pas disponible pour le moment : Live gratuit jusqu’à ${_lives?['freeViewers'] ?? 50} spectateurs',
                  key: 'livePaymentsOpen',
                  value: _livePaymentsOpen,
                  set: (v) => _livePaymentsOpen = v,
                ),
                _paymentSwitch(
                  icon: Icons.storefront_outlined,
                  title: 'Paiement de l’activation Business',
                  on: 'Activé : les commerces peuvent demander l’activation de leur compte Business',
                  off: 'Pas disponible pour le moment : message « Version bêta » affiché',
                  key: 'paymentsOpen',
                  value: _paymentsOpen,
                  set: (v) => _paymentsOpen = v,
                ),
                _paymentSwitch(
                  icon: Icons.shopping_basket_outlined,
                  title: 'Paiement d’$storeName',
                  on: 'Activé : les clients paient par Orange Money, Moov Money ou Wave ; l’argent est reversé au vendeur après réception',
                  off: 'Pas disponible pour le moment : les clients écrivent au vendeur par message',
                  key: 'storePaymentsOpen',
                  value: _storePaymentsOpen,
                  set: (v) => _storePaymentsOpen = v,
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

/// Montant lisible (« 21 600 FCFA »).
class PaymentsReportMoney {
  static String money(num n) => _PaymentsReportState._money(n);
}

/// Rapport des paiements de stockage et de l'offre Live : qui a payé, quel numéro, quelle offre, combien, quand, et le statut.
class PaymentsReport extends StatefulWidget {
  final int version; // change à chaque nouvelle demande : la liste se recharge
  final VoidCallback onChanged;
  const PaymentsReport({super.key, required this.version, required this.onChanged});
  @override
  State<PaymentsReport> createState() => _PaymentsReportState();
}

class _PaymentsReportState extends State<PaymentsReport> {
  List<Map<String, dynamic>> _list = [];
  Map<String, dynamic> _sum = {};
  String _filter = '';
  bool _loading = true;
  Object? _error;

  static const _statusText = {'pending': 'En attente', 'validated': 'Validé', 'rejected': 'Refusé', 'cancelled': 'Annulé'};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PaymentsReport old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version) _load();
  }

  Future<void> _load() async {
    try {
      final r = await AppScope.read(context).ownerCall('GET', '/api/admin/payments${_filter.isEmpty ? '' : '?status=$_filter'}');
      if (!mounted) return;
      setState(() {
        _list = [for (final p in r['payments'] as List) Map<String, dynamic>.from(p)];
        _sum = Map<String, dynamic>.from(r['summary'] as Map);
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e;
        });
      }
    }
  }

  static String _date(int? ms, {bool time = true}) {
    if (ms == null) return '—';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year}${time ? ' ${two(d.hour)}:${two(d.minute)}' : ''}';
  }

  static String _money(num? n) {
    if (n == null) return '—';
    final s = n.round().toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
      b.write(s[i]);
    }
    return '$b FCFA';
  }

  static String _period(Map<String, dynamic> p) =>
      p['product'] == 'classroom' ? 'la séance' : p['period'] == 'year' ? '1 an' : '${p['days'] ?? 30} jours';

  static String _gb(num gb) => gb >= 1024
      ? '${gb % 1024 == 0 ? gb ~/ 1024 : (gb / 1024).toStringAsFixed(1)} To'
      : '${gb == gb.roundToDouble() ? gb.toInt() : gb} Go';

  /// Ce qui est acheté : « 5 Go » (stockage) ou « Offre Live ».
  static String _what(Map<String, dynamic> p) =>
      p['product'] == 'live' ? 'Offre Live' : p['product'] == 'classroom' ? 'Salle de classe' : _gb(p['gb'] as num);

  Future<void> _decide(Map<String, dynamic> p, bool validate) async {
    final who = p['payerName'] ?? p['username'];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(validate ? 'Valider le paiement ?' : 'Refuser la demande ?'),
        content: Text(validate
            ? 'As-tu bien reçu ${_money(p['amount'] as num?)} de $who (${p['payerPhone'] ?? 'numéro non indiqué'}) ?\n\n'
                '${p['product'] == 'live' ? 'L’offre Live sera activée' : p['product'] == 'classroom' ? 'La salle de classe recevra son code d’accès' : '${_gb(p['gb'] as num)} seront activés'} aussitôt pour ${_period(p)}.'
            : 'La demande de $who sera retirée. La personne pourra en refaire une.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(validate ? 'Oui, valider' : 'Refuser')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).ownerCall('POST', '/api/admin/payments/${p['id']}/${validate ? 'validate' : 'reject'}', {});
      await _load();
      widget.onChanged();
      if (mounted) {
        showError(
            context,
            validate
                ? 'Validé : $who a maintenant ${p['product'] == 'live' ? 'l’offre Live' : p['product'] == 'classroom' ? 'sa salle de classe' : _gb(p['gb'] as num)}.'
                : 'Demande refusée.');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Export du rapport (CSV, s'ouvre dans Excel ou Google Sheets).
  Future<void> _export() async {
    String cell(Object? v) => '"${(v ?? '').toString().replaceAll('"', '""')}"';
    final rows = [
      [
        'Date de la demande',
        'Nom',
        'Numéro',
        'Compte',
        'Offre',
        'Durée',
        'Prix',
        'Montant (FCFA)',
        'Référence',
        'Statut',
        'Validé le',
        'Expire le'
      ],
      for (final p in _list)
        [
          _date(p['requestedAt'] as int?),
          p['payerName'],
          p['payerPhone'],
          p['username'],
          _what(p),
          _period(p),
          p['price'],
          p['amount'],
          p['reference'],
          _statusText[p['status']] ?? p['status'],
          p['status'] == 'validated' ? _date(p['decidedAt'] as int?) : '',
          _date(p['expiresAt'] as int?, time: false),
        ],
    ];
    final csv = rows.map((r) => r.map(cell).join(';')).join('\r\n');
    final bytes = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(csv)]); // BOM : accents corrects dans Excel
    final d = DateTime.now();
    final name = 'paiements-axis-free-${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}.csv';
    try {
      await SharePlus.instance.share(ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'text/csv', name: name)], fileNameOverrides: [name], subject: 'Rapport des paiements'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
          child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Rapport indisponible (serveur pas encore à jour ? Fais Redeploy dans Coolify).\n\n$_error',
                  textAlign: TextAlign.center)));
    }
    Widget stat(String label, String value, String sub, Color color) => Expanded(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: text.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 4),
                Text(value, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: color)),
                Text(sub, style: text.bodySmall),
              ]),
            ),
          ),
        );
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
        Row(children: [
          stat('En attente', '${_sum['pending'] ?? 0}', _money(_sum['pendingAmount'] as num?), Colors.orange),
          stat('Ce mois-ci', _money(_sum['monthAmount'] as num?), '${_sum['monthValidated'] ?? 0} paiement(s)', Colors.green),
        ]),
        Row(children: [
          stat('Total encaissé', _money(_sum['validatedAmount'] as num?), '${_sum['validated'] ?? 0} paiement(s) validé(s)', cs.primary),
          stat('Refusées', '${_sum['rejected'] ?? 0}', 'paiement non reçu', cs.error),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final f in const [
                  ('', 'Tous'),
                  ('pending', 'En attente'),
                  ('validated', 'Validés'),
                  ('rejected', 'Refusés'),
                  ('cancelled', 'Annulés')
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(f.$2),
                      selected: _filter == f.$1,
                      onSelected: (_) {
                        setState(() => _filter = f.$1);
                        _load();
                      },
                    ),
                  ),
              ]),
            ),
          ),
          IconButton(tooltip: 'Exporter (Excel)', icon: const Icon(Icons.ios_share), onPressed: _list.isEmpty ? null : _export),
        ]),
        const SizedBox(height: 8),
        if (_list.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
                'Aucun paiement pour l’instant. Quand quelqu’un choisit une offre de stockage ou l’offre Live, '
                'tu reçois une notification avec sonnerie et la demande apparaît ici.',
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant)),
          ),
        for (final p in _list) _card(context, p),
      ]),
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> p) {
    final cs = Theme.of(context).colorScheme;
    final status = p['status'] as String;
    final color = switch (status) { 'validated' => Colors.green, 'pending' => Colors.orange, 'rejected' => cs.error, _ => cs.outline };
    Widget line(IconData icon, String label, String value, {VoidCallback? onTap}) => InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              Icon(icon, size: 16, color: cs.onSurfaceVariant),
              const SizedBox(width: 8),
              SizedBox(width: 92, child: Text(label, style: TextStyle(color: cs.onSurfaceVariant))),
              Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w500))),
            ]),
          ),
        );
    final phone = p['payerPhone'] as String?;
    return Card(
      shape: status == 'pending'
          ? RoundedRectangleBorder(side: BorderSide(color: color, width: 1.5), borderRadius: BorderRadius.circular(12))
          : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('${p['payerName'] ?? p['displayName'] ?? p['username']}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ),
            Chip(
              label: Text(_statusText[status] ?? status, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
              side: BorderSide(color: color),
              visualDensity: VisualDensity.compact,
            ),
          ]),
          line(Icons.phone_outlined, 'Numéro', phone ?? '—',
              onTap: phone == null
                  ? null
                  : () {
                      Clipboard.setData(ClipboardData(text: phone));
                      showError(context, 'Numéro copié');
                    }),
          line(
              p['product'] == 'live'
                  ? Icons.videocam_outlined
                  : p['product'] == 'classroom'
                      ? Icons.school_outlined
                      : Icons.cloud_outlined,
              'Offre',
              p['product'] == 'classroom' ? '${p['price']}' : '${_what(p)} · ${_period(p)}'),
          line(Icons.sell_outlined, 'Prix', '${p['price']}'),
          line(Icons.payments_outlined, 'Montant', _money(p['amount'] as num?)),
          line(Icons.schedule, 'Demandé le', _date(p['requestedAt'] as int?)),
          if (p['reference'] != null) line(Icons.receipt_long_outlined, 'Référence', p['reference'] as String),
          line(Icons.alternate_email, 'Compte', '${p['username'] ?? '—'}${p['accountDeleted'] == true ? ' (supprimé)' : ''}'),
          if (status == 'validated') ...[
            line(Icons.check_circle_outline, 'Validé le', _date(p['decidedAt'] as int?)),
            if (p['expiresAt'] != null) line(Icons.event_outlined, 'Expire le', _date(p['expiresAt'] as int?, time: false)),
          ],
          if (status == 'rejected' || status == 'cancelled')
            line(Icons.event_busy_outlined, status == 'rejected' ? 'Refusé le' : 'Annulé le', _date(p['decidedAt'] as int?)),
          if (status == 'pending')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: () => _decide(p, false), child: const Text('Refuser')),
                const SizedBox(width: 8),
                FilledButton.icon(
                    onPressed: () => _decide(p, true), icon: const Icon(Icons.check), label: const Text('Valider et activer')),
              ]),
            ),
        ]),
      ),
    );
  }
}
