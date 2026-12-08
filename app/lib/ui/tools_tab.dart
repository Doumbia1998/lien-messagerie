import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../services/image_utils.dart';
import '../services/app_lock.dart';
import '../services/appearance.dart';
import '../services/updater.dart';
import 'app_lock_ui.dart';
import 'business_screens.dart';
import 'home_screen.dart' show formatTime;
import 'owner_screen.dart';
import 'update_ui.dart';
import 'wake_guide.dart';
import 'whats_new.dart';
import 'scheduled_screens.dart';
import 'scope.dart';
import 'storage_screen.dart';
import 'store_screens.dart' show AxisStoreScreen;

/// Onglet Outils : profil, notifications, connexion, appareil.
class ToolsTab extends StatefulWidget {
  final VoidCallback onLogout;
  const ToolsTab({super.key, required this.onLogout});
  @override
  State<ToolsTab> createState() => _ToolsTabState();
}

class _ToolsTabState extends State<ToolsTab> {
  bool _busy = false;
  ValueNotifier<int>? _tab;

  // Infos de sauvegarde rechargées à chaque ouverture de l'onglet Outils.
  void _onTab() {
    if (_tab?.value == 3 && mounted) {
      setState(() {
        _backupInfo = null;
        _storageTick++;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _tab = AppScope.read(context).tab..addListener(_onTab);
  }

  @override
  void dispose() {
    _tab?.removeListener(_onTab);
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final state = AppScope.read(context);
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final bytes = await picked.first.readAsBytes();
      await state.setMyAvatar(await squareThumbnail(bytes));
    } catch (e) {
      if (mounted) showError(context, 'Photo non enregistrée : $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Map<String, dynamic>>? _backupInfo;
  int _storageTick = 0;

  Future<void> _backup() async {
    try {
      final n = await AppScope.read(context).backupHistory();
      if (mounted) showError(context, 'Sauvegarde terminée : $n messages.');
    } catch (e) {
      if (!mounted) return;
      if (isStorageFull(e)) {
        await showStorageFullDialog(context, e);
      } else {
        showError(context, 'Sauvegarde impossible : $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _backupInfo = null;
          _storageTick++;
        });
      }
    }
  }

  Future<void> _restore() async {
    try {
      final n = await AppScope.read(context).restoreHistory();
      if (mounted) showError(context, n == 0 ? 'Rien de nouveau à restaurer.' : '$n messages restaurés.');
    } catch (e) {
      if (mounted) showError(context, 'Restauration impossible : $e');
    }
  }

  Future<void> _editName() async {
    final state = AppScope.read(context);
    final c = TextEditingController(text: state.myName);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mon nom'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: c,
            autofocus: true,
            maxLength: 40,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Nom affiché', hintText: 'Ex. : Tiguida Maïga'),
          ),
          Text('C’est le nom que voient tes contacts. Pour te reconnecter, ton identifiant reste « ${state.myUsername} ».',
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
      await state.setMyName(c.text.trim() == state.myUsername ? '' : c.text.trim());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _removePhoto() async {
    try {
      await AppScope.read(context).removeMyAvatar();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _askNotifications() async {
    final ok = await AppScope.read(context).notifier.requestPermission();
    if (mounted) {
      showError(context,
          ok ? 'Notifications activées' : 'Notifications refusées : autorise-les dans les réglages de l’appareil ou du navigateur.');
      setState(() {});
    }
  }

  Future<void> _setPassword() async {
    final p1 = TextEditingController(), p2 = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mot de passe de reconnexion'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Il permet de retrouver ton compte sur un autre appareil ou après une déconnexion. '
              'Personne ne peut le récupérer pour toi : note-le bien.'),
          const SizedBox(height: 12),
          TextField(
              controller: p1,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Mot de passe (8 caractères minimum)')),
          const SizedBox(height: 12),
          TextField(controller: p2, obscureText: true, decoration: const InputDecoration(labelText: 'Confirme le mot de passe')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (p1.text.length < 8 || p1.text != p2.text) {
      showError(context, p1.text.length < 8 ? '8 caractères minimum' : 'Les deux mots de passe sont différents');
      return;
    }
    setState(() => _busy = true);
    try {
      await AppScope.read(context).setBackupPassword(p1.text);
      if (mounted) showError(context, 'Mot de passe enregistré : tu peux te reconnecter partout');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPhone() async {
    final v = await askText(context, title: 'Mon numéro de téléphone', label: 'Numéro', hint: '+223 74 74 57 58', action: 'Enregistrer');
    if (v == null || v.trim().isEmpty || !mounted) return;
    try {
      await AppScope.read(context).setPhone(v);
      if (mounted) showError(context, 'Numéro enregistré : tes contacts peuvent te trouver');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _owner() async {
    final state = AppScope.read(context);
    if (state.ownerSecret == null) {
      final secret = await askText(context,
          title: 'Espace propriétaire', label: 'Secret du propriétaire', hint: 'valeur de AXIS_ADMIN_TOKEN', action: 'Déverrouiller');
      if (secret == null || secret.trim().isEmpty || !mounted) return;
      try {
        await state.unlockOwner(secret);
      } catch (e) {
        if (mounted) showError(context, e);
        return;
      }
    }
    if (mounted) await Navigator.push(context, MaterialPageRoute(builder: (_) => const OwnerScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final hasPhoto = state.avatarVers[state.myId] != null;
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: [
        Center(
          child: Stack(children: [
            Avatar(state.myUsername ?? '', userId: state.myId, radius: 56),
            Positioned(
              right: 0,
              bottom: 0,
              child: _busy
                  ? const SizedBox(width: 40, height: 40, child: CircularProgressIndicator())
                  : IconButton.filled(tooltip: 'Changer la photo', icon: const Icon(Icons.photo_camera), onPressed: _pickPhoto),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Center(
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: Text(state.myName, style: Theme.of(context).textTheme.titleLarge, overflow: TextOverflow.ellipsis)),
            IconButton(tooltip: 'Modifier mon nom', icon: const Icon(Icons.edit_outlined, size: 20), onPressed: _editName),
          ]),
        ),
        if (state.myDisplayName != null)
          Center(child: Text('Identifiant de connexion : ${state.myUsername}', style: Theme.of(context).textTheme.bodySmall)),
        if (hasPhoto) Center(child: TextButton(onPressed: _removePhoto, child: const Text('Retirer la photo'))),
        const SizedBox(height: 8),
        if (!state.hasBackup)
          Card(
            margin: const EdgeInsets.all(16),
            color: cs.errorContainer,
            child: ListTile(
              leading: Icon(Icons.warning_amber_rounded, color: cs.onErrorContainer),
              title: Text('Protège ton compte', style: TextStyle(color: cs.onErrorContainer, fontWeight: FontWeight.w600)),
              subtitle: Text('Sans mot de passe, ce compte est perdu si tu te déconnectes ou changes d’appareil.',
                  style: TextStyle(color: cs.onErrorContainer)),
              onTap: _setPassword,
            ),
          ),
        const Divider(),
        _Section('Compte'),
        ListTile(
          leading: const Icon(Icons.password),
          title: Text(state.hasBackup ? 'Changer le mot de passe' : 'Définir un mot de passe'),
          subtitle: const Text('Pour te reconnecter sur un autre appareil'),
          onTap: _busy ? null : _setPassword,
        ),
        ListTile(
          leading: const Icon(Icons.phone_outlined),
          title: Text(state.hasPhone ? 'Changer mon numéro' : 'Ajouter mon numéro de téléphone'),
          subtitle: const Text('Pour que tes contacts te trouvent. Le serveur n’en garde qu’une empreinte.'),
          onTap: _setPhone,
        ),
        ListTile(
          leading: const Icon(Icons.shopping_basket_outlined),
          title: const Text('Axis Store (bêta)'),
          subtitle: const Text('Acheter, ou vendre tes produits dans ta propre boutique'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
              context, MaterialPageRoute(settings: const RouteSettings(name: 'axis-store'), builder: (_) => const AxisStoreScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.storefront_outlined),
          title: const Text('Compte Business'),
          subtitle: const Text('Badge ✓, profil pro et catalogue pour ton commerce'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyBusinessScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.schedule_send_outlined),
          title: const Text('Publication programmée'),
          subtitle: const Text('Annonce tes nouveautés à l’heure choisie : Story et message à tes clients'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ScheduledScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.admin_panel_settings_outlined),
          title: const Text('Espace propriétaire'),
          subtitle: Text(state.ownerSecret != null ? 'Invitations et comptes du serveur' : 'Réservé au propriétaire du serveur'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _owner,
        ),
        const Divider(),
        _Section('Général'),
        const _AppearanceSettings(),
        const Divider(),
        _Section('Notifications'),
        if (state.notifier.webNeedsPermission)
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: const Text('Activer les notifications'),
            subtitle: const Text('Messages et appels, même quand l’onglet est en arrière-plan'),
            onTap: _askNotifications,
          )
        else
          ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: const Text('Autoriser les notifications'),
            subtitle: const Text('Si tu ne reçois rien, touche ici puis vérifie les réglages de l’appareil'),
            onTap: _askNotifications,
          ),
        ListTile(
          leading: const Icon(Icons.ring_volume_outlined),
          title: const Text('Recevoir les appels appli fermée'),
          subtitle: Text(android
              ? 'Guide batterie et autorisations, pour que ton téléphone sonne comme un vrai appel'
              : 'Ce qui marche sur iPhone et sur ordinateur'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WakeGuideScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.music_note_outlined),
          title: const Text('Tester la sonnerie et les notifications'),
          onTap: () async {
            final st = AppScope.read(context);
            await st.notifier.requestPermission();
            final err = await st.notifier.test();
            await st.ringer.ring();
            await Future.delayed(const Duration(seconds: 3));
            await st.ringer.stop();
            if (context.mounted) showError(context, err ?? 'Notification envoyée et sonnerie jouée.');
          },
        ),
        if (android)
          SwitchListTile(
            secondary: const Icon(Icons.sync),
            title: const Text('Rester connecté en arrière-plan'),
            subtitle: const Text('Recevoir messages et appels quand l’appli est réduite, sans passer par Google'),
            value: state.backgroundService,
            onChanged: state.setBackgroundService,
          ),
        const Divider(),
        _Section('Sauvegarde des discussions'),
        StorageTile(refresh: _storageTick + state.storageVersion * 1000),
        FutureBuilder<Map<String, dynamic>>(
          future: _backupInfo ??= state.historyBackupInfo(),
          builder: (_, snap) {
            final info = snap.data;
            final exists = info?['exists'] == true;
            String size(int b) => b > 1024 * 1024 ? '${(b / 1024 / 1024).toStringAsFixed(1)} Mo' : '${(b / 1024).ceil()} Ko';
            return ListTile(
              leading: const Icon(Icons.cloud_upload_outlined),
              title: const Text('Sauvegarder maintenant'),
              subtitle: Text(info == null
                  ? 'Messages, vocaux, photos et vidéos, chiffrés sur ton appareil'
                  : exists
                      ? 'Dernière sauvegarde : ${formatTime(info['updatedAt'] as int)} · ${size(info['size'] as int)}'
                      : 'Aucune sauvegarde pour l’instant'),
              trailing: state.backingUp ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)) : null,
              onTap: state.backingUp ? null : _backup,
            );
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.schedule),
          title: const Text('Sauvegarde automatique chaque jour'),
          subtitle: const Text('Quand l’appli est ouverte, au plus une fois par jour'),
          value: state.autoBackup,
          onChanged: state.setAutoBackup,
        ),
        ListTile(
          leading: const Icon(Icons.settings_backup_restore),
          title: const Text('Restaurer depuis la sauvegarde'),
          subtitle: const Text('Ajoute les messages sauvegardés à ceux de cet appareil'),
          onTap: _restore,
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
              'La sauvegarde est chiffrée avec les clés de ton compte : ni le serveur ni personne d’autre ne peut la lire. '
              'Sur un nouveau téléphone, reconnecte-toi avec ton mot de passe : tes discussions reviennent toutes seules.',
              style: TextStyle(fontSize: 12)),
        ),
        const Divider(),
        _Section('Sécurité'),
        ListTile(
          leading: const Icon(Icons.lock_outline),
          title: const Text('Chiffrement de bout en bout'),
          subtitle: const Text('Messages, fichiers et appels sont chiffrés sur ton appareil. Le serveur ne peut pas les lire.'),
        ),
        ListenableBuilder(
          listenable: AppLock.instance,
          builder: (context, _) => ListTile(
            leading: const Icon(Icons.phonelink_lock_outlined),
            title: const Text('Verrouillage de l’appli'),
            subtitle: Text(AppLock.instance.enabled
                ? 'Activé · ${AppLock.delayLabel(AppLock.instance.delaySeconds).toLowerCase()}'
                : 'Désactivé · demander un code à l’ouverture'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AppLockSettingsScreen())),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.new_releases_outlined),
          title: const Text('Nouveautés'),
          subtitle: const Text('Ce qui vient d’être ajouté dans Axis Free'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WhatsNewScreen())),
        ),
        ListTile(
            leading: const Icon(Icons.system_update_outlined),
            title: const Text('Rechercher une mise à jour'),
            subtitle: FutureBuilder<String>(
              future: Updater.installedVersion(),
              builder: (_, v) => Text('Version installée : ${v.data ?? '…'}'),
            ),
            onTap: () => checkForUpdateManually(context),
          ),
        const Divider(),
        ListTile(
          leading: Icon(Icons.logout, color: cs.error),
          title: Text('Se déconnecter de cet appareil', style: TextStyle(color: cs.error)),
          onTap: widget.onLogout,
        ),
        const SizedBox(height: 16),
        Center(
          child: FutureBuilder<String>(
            future: Updater.installedVersion(),
            builder: (_, v) => Text('$appName · ${v.data ?? ''}', style: Theme.of(context).textTheme.bodySmall),
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  const _Section(this.title);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(title, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600)),
      );
}

/// Outils › Général : mode sombre (clair, automatique, sombre) et style (Gradient, Neutre).
class _AppearanceSettings extends StatelessWidget {
  const _AppearanceSettings();

  @override
  Widget build(BuildContext context) {
    final look = Appearance.instance;
    return ListenableBuilder(
      listenable: look,
      builder: (context, _) => Column(children: [
        ListTile(
          leading: const Icon(Icons.contrast),
          title: const Text('Mode sombre'),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined), tooltip: 'Clair'),
                  ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_outlined), tooltip: 'Automatique (comme le téléphone)'),
                  ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined), tooltip: 'Sombre'),
                ],
                selected: {look.mode},
                onSelectionChanged: (v) => look.setMode(v.first),
              ),
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.lightbulb_outline),
          title: const Text('Style'),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<AppStyle>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: AppStyle.gradient, label: Text('Gradient')),
                  ButtonSegment(value: AppStyle.neutral, label: Text('Neutre')),
                ],
                selected: {look.style},
                onSelectionChanged: (v) => look.setStyle(v.first),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
