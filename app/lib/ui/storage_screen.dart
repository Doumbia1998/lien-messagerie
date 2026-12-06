import 'package:material_ui/material_ui.dart';

import '../services/api.dart';
import 'beta_notice.dart';
import 'scope.dart';

/// Taille lisible : « 230 Mo », « 1,5 Go ».
String storageSize(num bytes) {
  const gb = 1024 * 1024 * 1024;
  if (bytes >= 1024 * gb) {
    final v = bytes / gb / 1024;
    return '${(v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1)).replaceAll('.', ',')} To';
  }
  if (bytes >= gb) {
    final v = bytes / gb;
    return '${(v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1)).replaceAll('.', ',')} Go';
  }
  if (bytes >= 1024 * 1024) return '${(bytes / 1024 / 1024).ceil()} Mo';
  return '${(bytes / 1024).ceil()} Ko';
}

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year}';
}

String _gb(num gb) =>
    gb >= 1024 ? '${gb % 1024 == 0 ? gb ~/ 1024 : (gb / 1024).toStringAsFixed(1)} To' : '${gb == gb.roundToDouble() ? gb.toInt() : gb} Go';

String _pct(num v) => v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1).replaceAll('.', ',');

String _money(num n) {
  final s = n.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b FCFA';
}

/// Vrai si l'erreur vient d'un espace de stockage plein.
bool isStorageFull(Object e) => e is ApiException && e.status == 402;

/// Espace plein : explication et accès aux offres.
Future<void> showStorageFullDialog(BuildContext context, Object error) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.cloud_off_outlined),
        title: const Text('Espace de stockage plein'),
        content: Text('$error\n\nTu reçois toujours les messages et tes anciennes discussions restent lisibles. '
            'Pour envoyer de nouveau, choisis une offre : elle est activée dès que le propriétaire reçoit ton paiement.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Plus tard')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const StorageScreen()));
            },
            child: const Text('Voir les offres'),
          ),
        ],
      ),
    );

/// Bandeau d'alerte (discussions, conversation) : espace presque plein ou plein, avec accès aux offres.
class StorageBanner extends StatelessWidget {
  const StorageBanner({super.key});
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final level = state.storageLevel;
    if (level == 'ok') return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final full = level == 'full';
    final pct = (state.storageRatio * 100).clamp(0, 100).round();
    final bg = full || level == 'critical' ? cs.errorContainer : Colors.orange.withValues(alpha: 0.18);
    final fg = full || level == 'critical' ? cs.onErrorContainer : cs.onSurface;
    return Material(
      color: bg,
      child: InkWell(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StorageScreen())),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          child: Row(children: [
            Icon(full ? Icons.block_rounded : Icons.warning_amber_rounded, color: fg),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                full
                    ? 'Espace plein : tu ne peux plus envoyer de messages, photos, vidéos ni vocaux. Tes discussions restent lisibles.'
                    : 'Ton espace de stockage est rempli à $pct %. Choisis une offre avant d’être bloqué.',
                style: TextStyle(color: fg),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StorageScreen())),
              child: Text(full ? 'Acheter' : 'Offres'),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Ligne « Espace de stockage » de l'onglet Outils : compteur et barre.
class StorageTile extends StatefulWidget {
  /// Change pour forcer le rechargement (ouverture de l'onglet, sauvegarde terminée…).
  final int refresh;
  const StorageTile({super.key, required this.refresh});
  @override
  State<StorageTile> createState() => _StorageTileState();
}

class _StorageTileState extends State<StorageTile> {
  Future<Map<String, dynamic>>? _info;

  @override
  void didUpdateWidget(StorageTile old) {
    super.didUpdateWidget(old);
    if (old.refresh != widget.refresh) _info = null;
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    return FutureBuilder<Map<String, dynamic>>(
      future: _info ??= state.storageInfo(),
      builder: (_, snap) {
        final s = snap.data;
        final used = (s?['used'] as num?) ?? 0;
        final quota = (s?['quota'] as num?) ?? 1;
        final ratio = (used / quota).clamp(0.0, 1.0).toDouble();
        final full = state.storageFull || ratio >= 0.999;
        final color = full || ratio > 0.9 ? cs.error : (ratio > 0.75 ? Colors.orange : cs.primary);
        return ListTile(
          leading: Icon(Icons.storage_rounded, color: full ? cs.error : null),
          title: Text(full ? 'Espace de stockage plein' : 'Espace de stockage'),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s == null
                ? (snap.hasError ? 'Indisponible (serveur pas encore à jour ?)' : 'Calcul…')
                : '${storageSize(used)} utilisés sur ${storageSize(quota)}${s['extra'] != null ? ' · offre active' : ' · gratuit'}'),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: s == null ? null : ratio, minHeight: 6, color: color),
            ),
          ]),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const StorageScreen()));
            if (mounted) setState(() => _info = null);
          },
        );
      },
    );
  }
}

/// Détail de l'espace utilisé et offres pour en avoir plus.
class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key});
  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  Map<String, dynamic>? _s;
  Object? _error;
  int _seenVersion = -1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await AppScope.read(context).storageInfo();
      if (mounted) {
        setState(() {
          _s = s;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _choose(Map<String, dynamic> plan) async {
    final state = AppScope.read(context);
    final payment = _s?['payment'] as String?;
    final name = TextEditingController(text: state.myName);
    final phone = TextEditingController(text: state.myPhone ?? '');
    final ref = TextEditingController();
    final form = GlobalKey<FormState>();
    final hasYear = plan['yearPrice'] != null;
    var year = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: Text('Offre ${_gb(plan['gb'] as num)}'),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (hasYear) ...[
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(value: false, label: Text('1 mois\n${plan['price']}', textAlign: TextAlign.center)),
                      ButtonSegment(
                          value: true,
                          label: Text('1 an (−${_pct(plan['yearDiscount'] as num)} %)\n${plan['yearPrice']}', textAlign: TextAlign.center)),
                    ],
                    selected: {year},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => setDialog(() => year = v.first),
                  ),
                  if (year && plan['yearFull'] != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('Tu économises ${_money((plan['yearFull'] as num) - (plan['yearAmount'] as num))} sur l’année.',
                          style: const TextStyle(color: Colors.green, fontWeight: FontWeight.w600)),
                    ),
                  const SizedBox(height: 12),
                ] else
                  Text('Prix : ${plan['price']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(payment == null || payment.isEmpty
                    ? '1. Paie par Mobile Money (Orange Money, Moov, Wave…) au numéro du propriétaire.'
                    : '1. Paie par Mobile Money :\n$payment'),
                const SizedBox(height: 8),
                const Text('2. Indique ci-dessous le nom et le numéro qui ont payé, puis envoie ta demande. '
                    'Ton espace est activé dès que le propriétaire valide.'),
                const SizedBox(height: 16),
                TextFormField(
                  controller: name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Nom', prefixIcon: Icon(Icons.person_outline)),
                  validator: (v) => (v ?? '').trim().length >= 2 ? null : 'Écris ton nom',
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                      labelText: 'Numéro qui a payé', hintText: '74 74 57 58', prefixIcon: Icon(Icons.phone_outlined)),
                  validator: (v) => RegExp(r'^\+?[0-9][0-9 ().-]{5,24}$').hasMatch((v ?? '').trim()) ? null : 'Numéro invalide',
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: ref,
                  decoration: const InputDecoration(
                      labelText: 'Référence du paiement (facultatif)',
                      hintText: 'Ex. : ID de transaction du SMS',
                      prefixIcon: Icon(Icons.receipt_long_outlined)),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(
                onPressed: () {
                  if (form.currentState!.validate()) Navigator.pop(ctx, true);
                },
                child: const Text('Envoyer ma demande')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final s = await state.requestStoragePlan(plan['id'] as String,
          payerName: name.text, payerPhone: phone.text, reference: ref.text, year: year);
      if (!mounted) return;
      setState(() => _s = s);
      showError(context, 'Demande envoyée : le propriétaire est prévenu et va valider ton paiement.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _cancel() async {
    try {
      await AppScope.read(context).cancelStorageRequest();
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (_seenVersion != state.storageVersion) {
      // Le propriétaire vient d'activer ou de retirer une offre : on recharge.
      if (_seenVersion != -1) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
      _seenVersion = state.storageVersion;
    }
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: const Text('Espace de stockage')),
      body: s == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(padding: const EdgeInsets.all(24), child: Text('Indisponible : $_error', textAlign: TextAlign.center)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                _usage(context, s),
                const SizedBox(height: 16),
                Text('Ce qui compte dans ton espace', style: text.titleSmall),
                const SizedBox(height: 4),
                Text(
                    'Tout ce que tu envoies (messages, photos, vidéos, vocaux, documents), la sauvegarde chiffrée de tes discussions '
                    'et les médias importés depuis WhatsApp. Quand l’espace est plein, l’envoi est bloqué jusqu’à l’achat d’une offre ; '
                    'tu continues de recevoir les messages et tes anciennes discussions restent lisibles.',
                    style: text.bodySmall),
                const SizedBox(height: 24),
                // Bêta : aucun paiement tant que le propriétaire n'a pas ouvert les offres.
                if (s['paymentsOpen'] != true) ...[
                  BetaNotice(extra: 'Ton espace gratuit de ${storageSize(s['free'] as num)} reste disponible. '
                      'Besoin de plus de place pendant la bêta ? Contacte le propriétaire du serveur.'),
                  const SizedBox(height: 16),
                  Text('Offres prévues après la bêta', style: text.titleMedium),
                ] else
                  Text('Besoin de plus de place ?', style: text.titleMedium),
                const SizedBox(height: 8),
                for (final p in (s['plans'] as List).cast<Map>().map(Map<String, dynamic>.from)) _plan(context, s, p),
                const SizedBox(height: 12),
                if (s['paymentsOpen'] == true && (s['payment'] as String?)?.isNotEmpty == true)
                  Card(
                    color: cs.surfaceContainerHighest,
                    child: ListTile(
                      leading: const Icon(Icons.payments_outlined),
                      title: const Text('Comment payer'),
                      subtitle: Text(s['payment'] as String),
                    ),
                  ),
                if (s['paymentsOpen'] == true)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                        'Comment ça marche : choisis une offre, paie par Mobile Money au numéro indiqué, puis envoie ta demande. '
                        'Le propriétaire est prévenu aussitôt et active ton espace dès qu’il voit ton paiement.',
                        style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ),
              ]),
            ),
    );
  }

  Widget _usage(BuildContext context, Map<String, dynamic> s) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final used = s['used'] as num, quota = s['quota'] as num;
    final ratio = (used / quota).clamp(0.0, 1.0).toDouble();
    final extra = s['extra'] as Map?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${storageSize(used)} sur ${storageSize(quota)}', style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
                value: ratio, minHeight: 10, color: ratio > 0.9 ? cs.error : (ratio > 0.75 ? Colors.orange : cs.primary)),
          ),
          const SizedBox(height: 12),
          if (s['media'] != null) _row(Icons.perm_media_outlined, 'Photos, vidéos, vocaux envoyés', storageSize(s['media'] as num)),
          if (s['messages'] != null) _row(Icons.chat_outlined, 'Messages envoyés', storageSize(s['messages'] as num)),
          _row(Icons.cloud_upload_outlined, 'Sauvegarde des discussions', storageSize(s['backup'] as num)),
          _row(Icons.download_outlined, 'Médias importés (WhatsApp…)', storageSize(s['imports'] as num)),
          const Divider(),
          if (extra != null)
            Text('Offre active : ${storageSize(extra['bytes'] as num)}'
                '${extra['until'] != null ? ' jusqu’au ${_date(extra['until'] as int)}' : ''}')
          else
            Text('Offre gratuite : ${storageSize(s['free'] as num)}'),
          if (s['expired'] == true)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Ton offre précédente a expiré : renouvelle-la pour retrouver ta place.', style: TextStyle(color: cs.error)),
            ),
          if (ratio >= 0.999)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                  'Espace plein : l’envoi de messages, photos, vidéos et vocaux est bloqué. '
                  '${s['paymentsOpen'] == true ? 'Choisis une offre ci-dessous.' : 'Contacte le propriétaire du serveur.'}',
                  style: TextStyle(color: cs.error)),
            ),
        ]),
      ),
    );
  }

  Widget _row(IconData icon, String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(label)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _plan(BuildContext context, Map<String, dynamic> s, Map<String, dynamic> p) {
    final cs = Theme.of(context).colorScheme;
    final req = s['request'] as Map?;
    final pending = req != null && req['plan'] == p['id'];
    return Card(
      shape:
          pending ? RoundedRectangleBorder(side: BorderSide(color: cs.primary, width: 2), borderRadius: BorderRadius.circular(12)) : null,
      child: ListTile(
        leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(Icons.cloud_rounded, color: cs.onPrimaryContainer)),
        title: Text(_gb(p['gb'] as num), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text([
          p['price'] as String,
          if (p['yearPrice'] != null) 'ou ${p['yearPrice']} (−${_pct(p['yearDiscount'] as num)} %)',
          if (pending) '⏳ Demande envoyée${req['period'] == 'year' ? ' (1 an)' : ''}, en attente de validation',
        ].join('\n')),
        isThreeLine: pending || p['yearPrice'] != null,
        trailing: pending
            ? TextButton(onPressed: _cancel, child: const Text('Annuler'))
            : s['paymentsOpen'] == true
                ? FilledButton(onPressed: () => _choose(p), child: const Text('Choisir'))
                : Text('Pas disponible\npour le moment',
                    textAlign: TextAlign.end, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      ),
    );
  }
}
