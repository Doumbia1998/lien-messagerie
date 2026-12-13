import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../services/power.dart';

/// Propose le guide une fois tous les 3 jours tant que le téléphone risque de ne pas sonner appli fermée.
Future<void> showWakeGuideIfNeeded(BuildContext context) async {
  if (!Power.supported) return;
  final st = await Power.status();
  if (st == null || st.allGood || !context.mounted) return;
  final prefs = await SharedPreferences.getInstance();
  final last = prefs.getInt('wakeguide.shown') ?? 0;
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  if (nowMs - last < const Duration(days: 3).inMilliseconds) return;
  await prefs.setInt('wakeguide.shown', nowMs);
  if (!context.mounted) return;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.ring_volume_rounded),
      title: const Text('Ne rate plus aucun appel'),
      content: const Text('Ton téléphone peut endormir $appName pour économiser la batterie. '
          'Tes appels et messages risquent alors de ne pas arriver quand l’appli est fermée.\n\n'
          'Deux minutes de réglages suffisent.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Plus tard')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Régler maintenant')),
      ],
    ),
  );
  if (go == true && context.mounted) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const WakeGuideScreen()));
  }
}

/// Guide « Recevoir appels et messages appli fermée » : état du téléphone + réglages à faire, marque par marque.
class WakeGuideScreen extends StatefulWidget {
  const WakeGuideScreen({super.key});
  @override
  State<WakeGuideScreen> createState() => _WakeGuideScreenState();
}

class _WakeGuideScreenState extends State<WakeGuideScreen> {
  PowerStatus? _st;
  AppLifecycleListener? _life;

  @override
  void initState() {
    super.initState();
    _refresh();
    // Au retour des réglages du téléphone, on met l'état à jour.
    _life = AppLifecycleListener(onResume: _refresh);
  }

  @override
  void dispose() {
    _life?.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final st = await Power.status();
    if (mounted) setState(() => _st = st);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final st = _st;
    return Scaffold(
      appBar: AppBar(title: const Text('Appels appli fermée')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        Text(
            'Quand $appName est fermée, c’est Google (Firebase) qui réveille ton téléphone pour faire sonner un appel '
            'ou afficher un message. Certains téléphones bloquent ce réveil pour économiser la batterie. '
            'Fais ces réglages une fois, et les appels sonneront comme un vrai appel.',
            style: text.bodyMedium),
        const SizedBox(height: 16),
        if (!Power.supported) ..._otherPlatforms(text) else if (st == null)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else ...[
          _Step(
            ok: st.ignoringBattery,
            title: 'Batterie : ne pas optimiser $appName',
            okText: 'C’est fait : $appName n’est pas endormie par la batterie.',
            todoText: 'Touche le bouton puis choisis « Autoriser » (ou « Non restreinte »).',
            action: 'Régler la batterie',
            onTap: Power.requestIgnoreBattery,
          ),
          _Step(
            ok: st.notifications,
            title: 'Notifications autorisées',
            okText: 'Les notifications sont autorisées.',
            todoText: 'Active les notifications, et la catégorie « Appels (appli fermée) » avec le son.',
            action: 'Ouvrir les notifications',
            onTap: Power.openNotifications,
          ),
          _Step(
            ok: st.fullScreen,
            title: 'Appel en plein écran',
            okText: 'Un appel peut s’afficher en plein écran, même téléphone verrouillé.',
            todoText: 'Autorise « Notifications plein écran » pour $appName.',
            action: 'Autoriser le plein écran',
            onTap: Power.openFullScreen,
          ),
          const SizedBox(height: 8),
          if (st.samsung) ..._samsung(text) else ..._brand(st, text),
          const SizedBox(height: 16),
          Text('Bon à savoir', style: text.titleMedium),
          const SizedBox(height: 6),
          const _Bullet('N’utilise pas « Forcer l’arrêt » sur $appName : Android bloque alors tout réveil jusqu’à la prochaine ouverture.'),
          const _Bullet('Ouvre $appName au moins une fois après chaque mise à jour : ton téléphone se réinscrit pour être réveillé.'),
          const _Bullet('Option en plus : Outils > « Rester connecté en arrière-plan » garde la connexion ouverte sans passer par Google.'),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: Power.openAppSettings,
            icon: const Icon(Icons.settings_outlined),
            label: Text('Ouvrir les réglages de $appName'),
          ),
        ],
      ]),
    );
  }

  List<Widget> _samsung(TextTheme text) => [
        Text('Samsung (Galaxy, Z Fold, Z Flip)', style: text.titleMedium),
        const SizedBox(height: 6),
        const _Bullet('Paramètres > Applications > $appName > Batterie : choisis « Non restreinte ».'),
        const _Bullet('Paramètres > Batterie > Limites d’utilisation en arrière-plan : retire $appName de « Applis en veille » '
            'et de « Applis en veille prolongée », puis ajoute-la à « Applis jamais en veille ».'),
        const _Bullet('Dans ce même écran, désactive « Mettre en veille les applis inutilisées ».'),
        const _Bullet('Paramètres > Applications > $appName > Notifications : autorise tout, avec le son.'),
      ];

  List<Widget> _brand(PowerStatus st, TextTheme text) {
    final b = st.brand;
    final List<String> steps;
    if (b.contains('xiaomi') || b.contains('redmi') || b.contains('poco')) {
      steps = [
        'Paramètres > Applications > $appName > Démarrage automatique : active.',
        'Paramètres > Applications > $appName > Économiseur de batterie : « Aucune restriction ».',
      ];
    } else if (b.contains('huawei') || b.contains('honor')) {
      steps = ['Paramètres > Batterie > Lancement d’applications > $appName : « Gérer manuellement », et coche les 3 options.'];
    } else if (b.contains('oppo') || b.contains('realme') || b.contains('oneplus') || b.contains('vivo')) {
      steps = [
        'Paramètres > Applications > $appName > Utilisation de la batterie : autorise l’activité en arrière-plan.',
        'Active aussi « Démarrage automatique » pour $appName s’il existe.',
      ];
    } else if (b.contains('tecno') || b.contains('infinix') || b.contains('itel')) {
      steps = [
        'Paramètres > Batterie (ou Phone Master) > Gestion du lancement des applis : laisse $appName se lancer seule.',
        'Retire $appName de toute liste de nettoyage automatique.',
      ];
    } else {
      return [];
    }
    return [
      Text('Sur ton téléphone (${st.manufacturer})', style: text.titleMedium),
      const SizedBox(height: 6),
      for (final s in steps) _Bullet(s),
    ];
  }

  List<Widget> _otherPlatforms(TextTheme text) => [
        Text('iPhone (version web dans Safari)', style: text.titleMedium),
        const SizedBox(height: 6),
        const _Bullet('1. Dans Safari, touche Partager puis « Sur l’écran d’accueil ». Ouvre ensuite $appName depuis cette icône.'),
        const _Bullet('2. Outils > « Activer les notifications » puis « Autoriser » (iOS 16.4 ou plus).'),
        const _Bullet('Ensuite, appli fermée, tu reçois une notification « Appel entrant » ou « Nouveau message ». '
            'Touche-la : $appName s’ouvre et l’appel sonne.'),
        const _Bullet('Apple ne laisse pas une page web sonner en plein écran comme un vrai appel téléphonique : '
            'sur iPhone, c’est une notification. C’est une limite d’Apple, pas un réglage.'),
        const _Bullet('Sur Android, avec l’appli $appName, les appels sonnent même appli fermée.'),
        const SizedBox(height: 12),
        Text('Ordinateur', style: text.titleMedium),
        const SizedBox(height: 6),
        const _Bullet('Sur ordinateur, les appels arrivent tant que $appName (ou l’onglet) est ouverte.'),
      ];
}

class _Step extends StatelessWidget {
  final bool ok;
  final String title, okText, todoText, action;
  final Future<void> Function() onTap;
  const _Step({required this.ok, required this.title, required this.okText, required this.todoText, required this.action, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded, color: ok ? Colors.green : cs.error),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
          ]),
          const SizedBox(height: 6),
          Text(ok ? okText : todoText),
          if (!ok) ...[
            const SizedBox(height: 8),
            FilledButton(onPressed: () => unawaited(onTap()), child: Text(action)),
          ],
        ]),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  final String text;
  const _Bullet(this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('•  '),
          Expanded(child: Text(text)),
        ]),
      );
}
