import 'package:material_ui/material_ui.dart';

import '../services/api.dart';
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

String _gb(num gb) => gb >= 1024 ? '${gb % 1024 == 0 ? gb ~/ 1024 : (gb / 1024).toStringAsFixed(1)} To' : '${gb == gb.roundToDouble() ? gb.toInt() : gb} Go';

/// Vrai si l'erreur vient d'un espace de stockage plein.
bool isStorageFull(Object e) => e is ApiException && e.status == 402;

/// Espace plein : explication et accès aux offres.
Future<void> showStorageFullDialog(BuildContext context, Object error) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.cloud_off_outlined),
        title: const Text('Espace de stockage plein'),
        content: Text('$error\n\nTes messages continuent d’arriver et de partir normalement : seules la sauvegarde '
            'et l’importation depuis WhatsApp sont en pause.'),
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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Offre ${_gb(plan['gb'] as num)}'),
        content: Text('Prix : ${plan['price']}\n\n'
            '${payment == null || payment.isEmpty ? 'Le propriétaire du serveur t’indiquera comment payer (Orange Money, Moov, Wave…).' : 'Comment payer :\n$payment'}\n\n'
            'Dès que le paiement est reçu, ton espace est agrandi : tu n’as rien d’autre à faire.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Envoyer ma demande')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final s = await state.requestStoragePlan(plan['id'] as String);
      if (!mounted) return;
      setState(() => _s = s);
      showError(context, 'Demande envoyée au propriétaire. Pense à faire le paiement.');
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
                Text('La sauvegarde chiffrée de tes discussions et les photos, vidéos et vocaux importés depuis WhatsApp ou une autre messagerie. '
                    'Les messages, photos et vocaux que tu envoies normalement ne comptent pas et ne sont jamais bloqués.',
                    style: text.bodySmall),
                const SizedBox(height: 24),
                Text('Besoin de plus de place ?', style: text.titleMedium),
                const SizedBox(height: 8),
                for (final p in (s['plans'] as List).cast<Map>().map(Map<String, dynamic>.from)) _plan(context, s, p),
                const SizedBox(height: 12),
                if ((s['payment'] as String?)?.isNotEmpty == true)
                  Card(
                    color: cs.surfaceContainerHighest,
                    child: ListTile(
                      leading: const Icon(Icons.payments_outlined),
                      title: const Text('Comment payer'),
                      subtitle: Text(s['payment'] as String),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Le paiement Mobile Money directement dans l’appli arrive bientôt. '
                      'En attendant, le propriétaire active ton offre dès qu’il reçoit ton paiement.',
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
              child: Text('Espace plein : la sauvegarde et l’import WhatsApp sont en pause.', style: TextStyle(color: cs.error)),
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
      shape: pending ? RoundedRectangleBorder(side: BorderSide(color: cs.primary, width: 2), borderRadius: BorderRadius.circular(12)) : null,
      child: ListTile(
        leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(Icons.cloud_rounded, color: cs.onPrimaryContainer)),
        title: Text(_gb(p['gb'] as num), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(pending ? '${p['price']}\n⏳ Demande envoyée, en attente du paiement' : p['price'] as String),
        isThreeLine: pending,
        trailing: pending
            ? TextButton(onPressed: _cancel, child: const Text('Annuler'))
            : FilledButton(onPressed: () => _choose(p), child: const Text('Choisir')),
      ),
    );
  }
}
