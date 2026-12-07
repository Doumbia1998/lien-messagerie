// Espace propriétaire › Ressources du serveur : processeur, mémoire, disque, trafic du mois et utilisateurs
// actifs du VPS, avec un repère simple pour savoir quand passer à l'offre Hostinger suivante.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'scope.dart';
import 'storage_screen.dart' show storageSize;

/// Couleur d'un niveau renvoyé par le serveur : ok, bientot (à prévoir) ou changer.
Color resourceLevelColor(BuildContext context, String? level) => switch (level) {
      'changer' => Theme.of(context).colorScheme.error,
      'bientot' => Colors.orange.shade700,
      _ => Colors.green.shade600,
    };

IconData resourceLevelIcon(String? level) => switch (level) {
      'changer' => Icons.error_outline,
      'bientot' => Icons.warning_amber_rounded,
      _ => Icons.check_circle,
    };

String _pct(num? v) => v == null ? '…' : '${v.round()} %';
String _num(num n) {
  final s = n.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return b.toString();
}

class ServerResourcesScreen extends StatefulWidget {
  final Map<String, dynamic>? initial;
  const ServerResourcesScreen({super.key, this.initial});
  @override
  State<ServerResourcesScreen> createState() => _ServerResourcesScreenState();
}

class _ServerResourcesScreenState extends State<ServerResourcesScreen> {
  Map<String, dynamic>? _r;
  Timer? _timer;
  String? _error;

  @override
  void initState() {
    super.initState();
    _r = widget.initial;
    _load();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = Map<String, dynamic>.from(await AppScope.read(context).ownerCall('GET', '/api/admin/resources'));
      if (mounted) {
        setState(() {
          _r = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ressources du serveur'),
        actions: [IconButton(tooltip: 'Actualiser', icon: const Icon(Icons.refresh), onPressed: _load)],
      ),
      body: r == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Impossible de lire les ressources : $_error\n\nFais Redeploy dans Coolify pour mettre le serveur à jour.',
                          textAlign: TextAlign.center),
                    ),
            )
          : RefreshIndicator(onRefresh: _load, child: _body(context, r)),
    );
  }

  Widget _body(BuildContext context, Map<String, dynamic> r) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final plan = Map<String, dynamic>.from(r['plan'] as Map);
    final checks = {for (final c in (r['checks'] as List)) (c as Map)['key'] as String: c['level'] as String?};
    final cpu = Map<String, dynamic>.from(r['cpu'] as Map);
    final mem = Map<String, dynamic>.from(r['memory'] as Map);
    final disk = r['disk'] == null ? null : Map<String, dynamic>.from(r['disk'] as Map);
    final traffic = Map<String, dynamic>.from(r['traffic'] as Map);
    final users = Map<String, dynamic>.from(r['users'] as Map);
    final status = r['status'] as String?;
    final hours = ((r['at'] as num) - (r['sampledSince'] as num)) / 3600000;
    final window = hours >= 23.5 ? '24 h' : hours >= 1 ? '${hours.floor()} h (depuis le dernier redémarrage)' : 'quelques minutes (depuis le dernier redémarrage)';

    return ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
      Card(
        color: resourceLevelColor(context, status).withValues(alpha: 0.12),
        child: ListTile(
          leading: Icon(resourceLevelIcon(status), color: resourceLevelColor(context, status), size: 32),
          title: Text(r['advice'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Offre actuelle : ${plan['name']} (${plan['cpus']} cœur${(plan['cpus'] as num) > 1 ? 's' : ''}, '
                '${plan['ramGb']} Go de mémoire, ${plan['diskGb']} Go de disque, ${plan['trafficTb']} To de trafic par mois)'
                '${r['planDetected'] == true ? '.\nDevinée d’après la mémoire du VPS ; pour la fixer : variable AXIS_VPS_PLAN dans Coolify.' : '.'}'),
          ),
        ),
      ),
      _Meter(
        icon: Icons.people_alt_outlined,
        title: 'Utilisateurs actifs (30 jours)',
        value: '${_num(users['active30d'] as num)} sur ${_num(users['planLimit'] as num)}',
        percent: (users['active30d'] as num) / (users['planLimit'] as num) * 100,
        level: checks['users'],
        detail: 'Aujourd’hui : ${_num(users['activeToday'] as num)} · en ligne maintenant : ${_num(users['online'] as num)} · '
            'comptes : ${_num(users['total'] as num)}.\n${plan['name']} convient jusqu’à environ ${_num(users['planLimit'] as num)} utilisateurs actifs.',
      ),
      _Meter(
        icon: Icons.memory_outlined,
        title: 'Processeur',
        value: 'Moyenne ${_pct(cpu['avg24h'] as num?)}',
        percent: cpu['avg24h'] as num?,
        level: checks['cpu'],
        detail: 'Maintenant : ${_pct(cpu['now'] as num?)} · pointe : ${_pct(cpu['peak24h'] as num?)} · '
            '${cpu['cores'] ?? '?'} cœur${(cpu['cores'] as num? ?? 1) > 1 ? 's' : ''}. Moyenne sur $window.',
      ),
      _Meter(
        icon: Icons.developer_board_outlined,
        title: 'Mémoire',
        value: '${storageSize(mem['used'] as num)} sur ${storageSize(mem['total'] as num)}',
        percent: mem['avg24h'] as num?,
        level: checks['memory'],
        detail: 'Maintenant : ${_pct(mem['percent'] as num?)} · moyenne sur $window : ${_pct(mem['avg24h'] as num?)}. '
            'Tout le VPS (Coolify et les autres services compris).',
      ),
      if (disk != null)
        _Meter(
          icon: Icons.storage_outlined,
          title: 'Disque',
          value: '${storageSize(disk['used'] as num)} sur ${storageSize(disk['total'] as num)}',
          percent: disk['percent'] as num?,
          level: checks['disk'],
          detail: 'Dont données d’Axis Free (messages, photos, vidéos) : ${storageSize(disk['axisData'] as num)}.',
        ),
      _Meter(
        icon: Icons.swap_vert_rounded,
        title: 'Trafic du mois',
        value: '${storageSize(traffic['total'] as num)} · prévu ${storageSize(traffic['projected'] as num)} sur ${plan['trafficTb']} To',
        percent: traffic['percent'] as num?,
        level: checks['traffic'],
        detail: 'Reçu : ${storageSize(traffic['received'] as num)} · envoyé : ${storageSize(traffic['sent'] as num)}. '
            'Trafic d’Axis Free (sans LiveKit ni relais d’appel), compté depuis le ${_date(traffic['since'] as num)}.',
      ),
      const SizedBox(height: 16),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text('Repères pour changer d’offre', style: text.titleMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
      ),
      Card(
        child: Column(children: [
          for (final p in _plans)
            ListTile(
              dense: true,
              selected: p.$1 == plan['name'],
              leading: Icon(p.$1 == plan['name'] ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text('${p.$1}${p.$1 == plan['name'] ? ' (actuelle)' : ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(p.$2),
            ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: Text(
          'Vert : moins de 70 %. Orange : de 70 à 85 %, prévois le changement. Rouge : plus de 85 %, change d’offre '
          '(utilisateurs : orange à 80 % du repère, rouge au-delà). Le changement se fait dans Hostinger › VPS › Mettre à niveau, '
          'sans perdre les données. Les nombres d’utilisateurs sont des estimations : la mémoire et le processeur restent les vrais signaux.',
          style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ),
    ]);
  }

  static const _plans = [
    ('KVM 1', '1 cœur, 4 Go, 50 Go, 4 To/mois · jusqu’à environ 5 000 utilisateurs actifs'),
    ('KVM 2', '2 cœurs, 8 Go, 100 Go, 8 To/mois · jusqu’à environ 15 000'),
    ('KVM 4', '4 cœurs, 16 Go, 200 Go, 16 To/mois · jusqu’à environ 40 000'),
    ('KVM 8', '8 cœurs, 32 Go, 400 Go, 32 To/mois · jusqu’à environ 100 000'),
  ];

  static String _date(num ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
  }
}

class _Meter extends StatelessWidget {
  final IconData icon;
  final String title, value, detail;
  final num? percent;
  final String? level;
  const _Meter({required this.icon, required this.title, required this.value, required this.detail, this.percent, this.level});

  @override
  Widget build(BuildContext context) {
    final color = resourceLevelColor(context, level);
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: cs.primary),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))),
            Icon(resourceLevelIcon(level), color: color, size: 20),
          ]),
          const SizedBox(height: 6),
          Text(value, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: percent == null ? 0 : (percent! / 100).clamp(0, 1).toDouble(),
              minHeight: 8,
              color: color,
              backgroundColor: cs.surfaceContainerHighest,
            ),
          ),
          const SizedBox(height: 8),
          Text(detail, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}
