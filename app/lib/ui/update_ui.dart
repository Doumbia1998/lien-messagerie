import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException, PlatformException;
import 'package:material_ui/material_ui.dart';
import 'package:ota_update/ota_update.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart' show appVersion, playStoreBuild, playStoreUrl;
import '../services/updater.dart';
import 'scope.dart';
import 'wake_guide.dart';
import 'whats_new.dart';

/// Vérifie les mises à jour au démarrage (applis installées, pas la version web).
class UpdateGate extends StatefulWidget {
  final Widget child;
  const UpdateGate({super.key, required this.child});
  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> {
  static bool _checkedThisRun = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      // iPhone / navigateur : on vérifie au démarrage, au retour dans l'appli et toutes les 30 minutes.
      Timer(const Duration(seconds: 4), _web);
      _webTimer = Timer.periodic(const Duration(minutes: 30), (_) => _web());
      _life = AppLifecycleListener(onResume: _web);
    } else if (!_checkedThisRun) {
      _checkedThisRun = true;
      Timer(const Duration(seconds: 4), _auto);
    }
    // Première ouverture après une mise à jour : écran « Nouveautés ».
    if (!_newsShownThisRun) {
      _newsShownThisRun = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(showWhatsNewIfUpdated(context).then((_) async {
          // Puis, si le téléphone risque de ne pas sonner appli fermée : guide batterie.
          await Future.delayed(const Duration(seconds: 2));
          if (mounted) await showWakeGuideIfNeeded(context);
        }));
      });
    }
  }

  static bool _newsShownThisRun = false;

  Timer? _webTimer;
  AppLifecycleListener? _life;
  bool _webShown = false;

  @override
  void dispose() {
    _webTimer?.cancel();
    _life?.dispose();
    super.dispose();
  }

  Future<void> _web() async {
    if (_webShown || !mounted) return;
    try {
      final v = await Updater.checkWeb();
      if (v == null || !mounted) return;
      // Version qui ne change que l'Espace propriétaire : rien à proposer aux utilisateurs
      // (l'iPhone la chargera tout seul à la prochaine ouverture de l'appli).
      if (AppScope.read(context).ownerSecret == null && await Updater.webOwnerOnly(v)) return;
      if (!mounted) return;
      _webShown = true;
      final go = await showWebReloadDialog(context, v);
      if (!go) {
        _webShown = false; // reproposé plus tard
        _webTimer?.cancel();
        _webTimer = Timer.periodic(const Duration(hours: 3), (_) => _web());
      }
    } catch (e) {
      debugPrint('Vérification de la version web : $e');
    }
  }

  Future<void> _auto() async {
    try {
      final rel = await Updater.check();
      if (rel == null || !mounted) return;
      // Version qui ne change que l'Espace propriétaire : proposée seulement au propriétaire.
      if (rel.ownerOnly && AppScope.read(context).ownerSecret == null) return;
      // On ne repropose pas une version refusée avant 24 h.
      final prefs = await SharedPreferences.getInstance();
      final skipped = prefs.getString('update.skipped');
      final at = prefs.getInt('update.skippedAt') ?? 0;
      if (skipped == rel.version && DateTime.now().millisecondsSinceEpoch - at < 24 * 3600 * 1000) return;
      if (mounted) await showUpdateDialog(context, rel);
    } catch (e) {
      debugPrint('Vérification des mises à jour : $e');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Version web : propose de recharger la page sur la nouvelle version. Renvoie true si l'utilisateur recharge.
Future<bool> showWebReloadDialog(BuildContext context, String v) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.system_update),
      title: Text('Nouvelle version $v'),
      content: const Text('Une mise à jour d’Axis Free est disponible. Recharge pour l’utiliser : tes discussions sont conservées.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Plus tard')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Recharger')),
      ],
    ),
  );
  if (go == true) {
    await launchUrl(Uri.base.replace(queryParameters: {...Uri.base.queryParameters, 'v': v}), webOnlyWindowName: '_self');
    return true;
  }
  return false;
}

/// Bouton « Rechercher une mise à jour » (onglet Outils).
Future<void> checkForUpdateManually(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(content: Text('Recherche d’une mise à jour…'), duration: Duration(seconds: 2)));
  if (kIsWeb) {
    try {
      final v = await Updater.checkWeb();
      if (!context.mounted) return;
      if (v == null) {
        messenger.showSnackBar(const SnackBar(content: Text('Tu as déjà la dernière version ($appVersion).')));
      } else {
        await showWebReloadDialog(context, v);
      }
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
    return;
  }
  if (playStoreBuild) {
    await launchUrl(Uri.parse(playStoreUrl), mode: LaunchMode.externalApplication);
    return;
  }
  try {
    final rel = await Updater.check();
    if (!context.mounted) return;
    if (rel == null) {
      messenger.showSnackBar(SnackBar(content: Text('Tu as déjà la dernière version (${await Updater.installedVersion()}).')));
    } else {
      await showUpdateDialog(context, rel);
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> showUpdateDialog(BuildContext context, AppRelease rel) async {
  final installed = await Updater.installedVersion();
  if (!context.mounted) return;
  final inApp = Updater.canInstallInApp && rel.apkUrl != null;
  final isOwner = AppScope.read(context).ownerSecret != null;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.system_update),
      title: Text('Nouvelle version ${rel.version}'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Tu as la version $installed.'),
          if (rel.notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Nouveautés', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(shortNotes(rel.notes)),
          ],
          if (rel.ownerOnly && isOwner) ...[
            const SizedBox(height: 12),
            const Text('Cette version ne change que l’Espace propriétaire : les utilisateurs ne voient rien. '
                'Le détail est dans Espace propriétaire › Journal technique.'),
          ],
          const SizedBox(height: 12),
          Text(inApp
              ? 'La mise à jour se télécharge dans l’appli, puis Android te demande de confirmer l’installation. Tes discussions sont conservées.'
              : 'Télécharge la nouvelle version depuis la page des versions.'),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Plus tard')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(inApp ? 'Mettre à jour' : 'Télécharger')),
      ],
    ),
  );
  if (go != true) {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('update.skipped', rel.version);
    await prefs.setInt('update.skippedAt', DateTime.now().millisecondsSinceEpoch);
    return;
  }
  if (!context.mounted) return;
  if (!inApp) {
    await launchUrl(Uri.parse(rel.pageUrl), mode: LaunchMode.externalApplication);
    return;
  }
  await showDialog<void>(context: context, barrierDismissible: false, builder: (_) => _DownloadDialog(rel: rel));
}

class _DownloadDialog extends StatefulWidget {
  final AppRelease rel;
  const _DownloadDialog({required this.rel});
  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  StreamSubscription<UpdateProgress>? _sub;
  StreamSubscription<OtaEvent>? _otaSub;
  UpdateProgress _p = const UpdateProgress('downloading');

  @override
  void initState() {
    super.initState();
    _start();
  }

  /// Téléchargement laissé « en fond » : il continue et ouvre l'installeur tout seul à la fin.
  static StreamSubscription<UpdateProgress>? _background;

  void _start() {
    _background?.cancel();
    _background = null;
    _sub?.cancel();
    setState(() => _p = const UpdateProgress('downloading'));
    _sub = Updater.download(widget.rel).listen((p) {
      if (mounted) setState(() => _p = p);
    }, onError: (Object e) {
      // Gestionnaire de téléchargements d'Android indisponible : ancienne méthode.
      if (e is MissingPluginException || (e is PlatformException && _p.bytes == 0)) {
        _startOta();
      } else if (mounted) {
        setState(() => _p = UpdateProgress('failed', error: '$e'));
      }
    });
  }

  void _startOta() {
    _otaSub = Updater.downloadWithOta(widget.rel).listen((e) {
      if (!mounted) return;
      setState(() {
        _p = switch (e.status) {
          OtaStatus.DOWNLOADING => UpdateProgress('downloading', bytes: (double.tryParse(e.value ?? '') ?? 0).round(), total: 100),
          OtaStatus.INSTALLING || OtaStatus.INSTALLATION_DONE => const UpdateProgress('installing'),
          OtaStatus.PERMISSION_NOT_GRANTED_ERROR => const UpdateProgress('permission'),
          OtaStatus.ALREADY_RUNNING_ERROR => _p,
          _ => const UpdateProgress('failed', error: 'Le téléchargement n’a pas abouti.'),
        };
      });
    }, onError: (Object e) {
      if (mounted) setState(() => _p = const UpdateProgress('failed', error: 'Le téléchargement n’a pas abouti.'));
    });
  }

  @override
  void dispose() {
    _sub?.cancel(); // le téléchargement continue dans Android : il sera repris à la prochaine recherche
    _otaSub?.cancel();
    super.dispose();
  }

  String _mb(int b) => (b / (1024 * 1024)).toStringAsFixed(b < 10 * 1024 * 1024 ? 1 : 0);

  Future<void> _openInBrowser() async {
    await launchUrl(Uri.parse(widget.rel.apkUrl ?? widget.rel.pageUrl), mode: LaunchMode.externalApplication);
  }

  void _continueInBackground() {
    final sub = _sub;
    if (sub != null) {
      _sub = null;
      _background = sub;
      sub.onData((_) {});
      sub.onDone(() => _background = null);
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final busy = const {'downloading', 'waiting-network', 'retrying', 'verifying'}.contains(p.state);
    final sizes = p.total > 0 && p.total != 100 ? '${_mb(p.bytes)} / ${_mb(p.total)} Mo' : '';
    final pct = p.fraction == null ? '' : '${(p.fraction! * 100).floor()} %';
    final text = switch (p.state) {
      'downloading' => [pct, sizes].where((x) => x.isNotEmpty).join('  ·  '),
      'waiting-network' => 'En attente du réseau… Le téléchargement reprendra tout seul là où il s’est arrêté.',
      'retrying' => 'Connexion instable, nouvel essai… ${pct.isEmpty ? '' : '($pct)'}',
      'verifying' => 'Vérification du fichier…',
      'installing' => 'Téléchargé. Touche « Installer » dans la fenêtre d’Android. Tes discussions sont conservées.',
      'permission' => 'Autorise Axis Free à installer des applis (Android vient d’ouvrir le réglage), '
          'reviens ici puis touche « Installer ».',
      _ => 'La mise à jour n’a pas pu se télécharger (${p.error ?? 'réseau'}). '
          'Réessaie, ou télécharge-la avec ton navigateur.',
    };
    return AlertDialog(
      title: Text('Mise à jour ${widget.rel.version}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (busy) LinearProgressIndicator(value: p.state == 'verifying' ? null : p.fraction),
        if (busy) const SizedBox(height: 8),
        Text(text),
        if (busy && p.state != 'verifying') ...[
          const SizedBox(height: 8),
          Text('Tu peux utiliser l’appli pendant ce temps : le téléchargement continue.',
              style: Theme.of(context).textTheme.bodySmall),
        ],
      ]),
      actions: [
        if (p.state == 'failed')
          TextButton(onPressed: _openInBrowser, child: const Text('Navigateur')),
        if (busy)
          TextButton(
            onPressed: () async {
              _sub?.cancel();
              _otaSub?.cancel();
              await Updater.cancelDownload();
              if (_otaSub != null) await OtaUpdate().cancel().catchError((_) {});
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Annuler'),
          ),
        if (busy && _otaSub == null) FilledButton(onPressed: _continueInBackground, child: const Text('Continuer en fond')),
        if (p.state == 'failed') FilledButton(onPressed: _start, child: const Text('Réessayer')),
        if (p.state == 'permission') FilledButton(onPressed: _start, child: const Text('Installer')),
        if (p.state == 'installing') TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fermer')),
      ],
    );
  }
}
