import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ota_update/ota_update.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart' show appVersion;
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
  StreamSubscription<OtaEvent>? _sub;
  double? _progress;
  String _status = 'Téléchargement…';
  bool _done = false;
  late AppRelease _rel = widget.rel;
  bool _retried = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    try {
      _sub = Updater.downloadAndInstall(_rel).listen(_onEvent, onError: (Object e) => _fail('$e'));
    } catch (e) {
      _fail('$e');
    }
  }

  /// Empreinte différente : la version a sans doute été republiée (ou une plus récente est sortie)
  /// entre la vérification et le téléchargement. On relit la dernière version et on réessaie une fois.
  Future<void> _retryAfterChecksum() async {
    if (_retried) return _fail('Le fichier téléchargé est corrompu. Vérifie ta connexion et réessaie.');
    _retried = true;
    await _sub?.cancel();
    setState(() {
      _progress = null;
      _status = 'Nouvelle version détectée, nouvel essai…';
    });
    try {
      final fresh = await Updater.check();
      if (!mounted) return;
      if (fresh == null || fresh.apkUrl == null) return _fail('Le fichier téléchargé est corrompu. Réessaie plus tard.');
      setState(() => _rel = fresh);
      _start();
    } catch (e) {
      _fail('$e');
    }
  }

  void _onEvent(OtaEvent e) {
    if (!mounted) return;
    switch (e.status) {
      case OtaStatus.DOWNLOADING:
        setState(() => _progress = (double.tryParse(e.value ?? '') ?? 0) / 100);
      case OtaStatus.INSTALLING:
      case OtaStatus.INSTALLATION_DONE:
        setState(() {
          _progress = 1;
          _done = true;
          _status = 'Téléchargé. Touche « Installer » dans la fenêtre d’Android.\n\n'
              'La première fois, Android peut demander d’autoriser Axis Free à installer des applis : active l’option puis reviens.';
        });
      case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
        _fail('Autorise Axis Free à installer des applis (Paramètres > Applis > Axis Free > Installer des applis inconnues), puis réessaie.');
      case OtaStatus.CHECKSUM_ERROR:
        _retryAfterChecksum();
      case OtaStatus.ALREADY_RUNNING_ERROR:
        setState(() => _status = 'Téléchargement déjà en cours…');
      default:
        _fail(e.value ?? 'Erreur inconnue');
    }
  }

  void _fail(String msg) {
    if (!mounted) return;
    setState(() {
      _done = true;
      _status = 'La mise à jour a échoué : $msg';
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Mise à jour ${_rel.version}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        LinearProgressIndicator(value: _progress),
        const SizedBox(height: 8),
        if (_progress != null && !_done) Text('${(_progress! * 100).round()} %'),
        if (_done || _progress == null) Text(_status),
      ]),
      actions: [
        TextButton(
          onPressed: () async {
            if (!_done) await OtaUpdate().cancel();
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(_done ? 'Fermer' : 'Annuler'),
        ),
      ],
    );
  }
}
