import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../services/image_utils.dart';
import '../services/search_text.dart';
import '../services/app_lock.dart';
import '../services/appearance.dart';
import '../services/updater.dart';
import 'app_lock_ui.dart';
import 'business_screens.dart';
import 'chats_settings_screen.dart';
import 'owner_screen.dart';
import 'update_ui.dart';
import 'wake_guide.dart';
import 'wallpaper_screen.dart';
import 'whats_new.dart';
import 'cotisation_screens.dart';
import 'scheduled_screens.dart';
import 'profile_screen.dart';
import 'scope.dart';
import 'storage_screen.dart';
import 'store_screens.dart' show AxisStoreScreen;

/// Onglet Outils : profil en haut, barre de recherche, puis les réglages
/// rangés par rubriques (Compte, Confidentialité, Discussions…).
class ToolsTab extends StatefulWidget {
  final VoidCallback onLogout;
  const ToolsTab({super.key, required this.onLogout});
  @override
  State<ToolsTab> createState() => _ToolsTabState();
}

class _ToolsTabState extends State<ToolsTab> {
  final _busy = ValueNotifier(false); // photo ou mot de passe en cours d'enregistrement
  final _query = TextEditingController();
  ValueNotifier<int>? _tab;

  // Infos de sauvegarde rechargées à chaque ouverture de l'onglet Outils.
  void _onTab() {
    if (_tab?.value == 3 && mounted) {
      setState(() {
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
    _busy.dispose();
    _query.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final state = AppScope.read(context);
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty || !mounted) return;
    _busy.value = true;
    try {
      final bytes = await picked.first.readAsBytes();
      await state.setMyAvatar(await squareThumbnail(bytes));
    } catch (e) {
      if (mounted) showError(context, 'Photo non enregistrée : $e');
    } finally {
      if (mounted) _busy.value = false;
    }
  }

  int _storageTick = 0;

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

  Future<void> _deleteAccount() async {
    final confirm = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          icon: Icon(Icons.delete_forever_outlined, color: Theme.of(ctx).colorScheme.error),
          title: const Text('Supprimer mon compte'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Ton compte, ton nom, ta photo, ta sauvegarde, tes fichiers envoyés et tes messages en attente '
                'seront effacés définitivement du serveur et de ce téléphone. Tu ne pourras pas revenir en arrière.'),
            const SizedBox(height: 12),
            TextField(
              controller: confirm,
              decoration: const InputDecoration(labelText: 'Écris SUPPRIMER pour confirmer'),
              onChanged: (_) => setLocal(() {}),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
              onPressed: confirm.text.trim().toUpperCase() == 'SUPPRIMER' ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Supprimer'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).deleteAccount();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _askNotifications() async {
    final state = AppScope.read(context);
    // iPhone dans Safari : l'autorisation n'existe qu'une fois Axis Free ajoutée à l'écran d'accueil.
    if (kIsWeb && state.webPushStatus == 'ios-install') {
      final err = await state.enableWebPush();
      if (mounted) showError(context, err!);
      return;
    }
    final ok = await state.notifier.requestPermission();
    if (kIsWeb && ok) {
      // Version web : abonnement aux notifications quand Axis Free est fermée (iPhone, navigateurs).
      final err = await state.enableWebPush();
      if (mounted) {
        showError(context, err ?? 'Notifications activées : tu seras prévenu des appels et messages même appli fermée.');
        setState(() {});
      }
      return;
    }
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
    _busy.value = true;
    try {
      await AppScope.read(context).setBackupPassword(p1.text);
      if (mounted) showError(context, 'Mot de passe enregistré : tu peux te reconnecter partout');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) _busy.value = false;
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

  /// Toutes les options des Outils, chacune rangée dans une rubrique.
  /// La recherche en haut de l'onglet parcourt cette liste.
  List<_Option> _options() {
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return [
      // Compte
      _Option(_Topic.account, 'Mon profil', 'profil abonnes abonnements suivis suivre followers jaime', (ctx) => ListTile(
            leading: const Icon(Icons.person_outline_rounded),
            title: const Text('Mon profil'),
            subtitle: const Text('Suivis, abonnés et J’aime'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => ProfileScreen(userId: AppScope.read(ctx).myId!))),
          )),
      _Option(_Topic.account, 'Mot de passe', 'reconnexion connexion compte perdu securite', (ctx) {
        final state = AppScope.of(ctx);
        return ValueListenableBuilder<bool>(
          valueListenable: _busy,
          builder: (_, busy, __) => ListTile(
            leading: const Icon(Icons.password),
            title: Text(state.hasBackup ? 'Changer le mot de passe' : 'Définir un mot de passe'),
            subtitle: const Text('Pour te reconnecter sur un autre appareil'),
            onTap: busy ? null : _setPassword,
          ),
        );
      }),
      _Option(_Topic.account, 'Numéro de téléphone', 'telephone numero contacts trouver', (ctx) {
        final state = AppScope.of(ctx);
        return ListTile(
          leading: const Icon(Icons.phone_outlined),
          title: Text(state.hasPhone ? 'Changer mon numéro' : 'Ajouter mon numéro de téléphone'),
          subtitle: const Text('Pour que tes contacts te trouvent. Le serveur n’en garde qu’une empreinte.'),
          onTap: _setPhone,
        );
      }),
      _Option(_Topic.account, 'Mon nom', 'nom pseudo profil modifier affiche', (ctx) {
        final state = AppScope.of(ctx);
        return ListTile(
          leading: const Icon(Icons.badge_outlined),
          title: const Text('Modifier mon nom'),
          subtitle: Text(state.myName),
          onTap: _editName,
        );
      }),
      _Option(_Topic.account, 'Photo de profil', 'photo avatar image profil retirer changer', (ctx) {
        final state = AppScope.of(ctx);
        final hasPhoto = state.avatarVers[state.myId] != null;
        return ValueListenableBuilder<bool>(
          valueListenable: _busy,
          builder: (_, busy, __) => ListTile(
            leading: const Icon(Icons.account_circle_outlined),
            title: const Text('Photo de profil'),
            subtitle: Text(hasPhoto ? 'Changer ou retirer ta photo' : 'Ajouter une photo'),
            trailing: busy
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                : hasPhoto
                    ? TextButton(onPressed: _removePhoto, child: const Text('Retirer'))
                    : null,
            onTap: busy ? null : _pickPhoto,
          ),
        );
      }),
      _Option(_Topic.account, 'Supprimer mon compte', 'supprimer effacer compte definitivement fermer quitter', (ctx) => ListTile(
            leading: Icon(Icons.delete_forever_outlined, color: Theme.of(ctx).colorScheme.error),
            title: Text('Supprimer mon compte', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            subtitle: const Text('Efface définitivement ton compte et tes données'),
            onTap: _deleteAccount,
          )),
      // Confidentialité et sécurité
      _Option(_Topic.privacy, 'Chiffrement de bout en bout', 'chiffrement securite prive confidentialite serveur', (_) => const ListTile(
            leading: Icon(Icons.lock_outline),
            title: Text('Chiffrement de bout en bout'),
            subtitle: Text('Messages, fichiers et appels sont chiffrés sur ton appareil. Le serveur ne peut pas les lire.'),
          )),
      _Option(_Topic.privacy, 'Verrouillage de l’appli', 'verrouillage code empreinte face id securite cadenas', (ctx) => ListenableBuilder(
            listenable: AppLock.instance,
            builder: (context, _) => ListTile(
              leading: const Icon(Icons.phonelink_lock_outlined),
              title: const Text('Verrouillage de l’appli'),
              subtitle: Text(AppLock.instance.enabled
                  ? 'Activé · ${AppLock.delayLabel(AppLock.instance.delaySeconds).toLowerCase()}'
                  : 'Désactivé · demander un code à l’ouverture'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const AppLockSettingsScreen())),
            ),
          )),
      // Discussions
      _Option(_Topic.chats, 'Réglages des discussions', 'discussions taille texte police sauvegarde import whatsapp historique', (ctx) => ListTile(
            leading: const Icon(Icons.chat_outlined),
            title: const Text('Réglages des discussions'),
            subtitle: const Text('Fond d’écran, taille du texte, sauvegarde, Cloud'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const ChatsSettingsScreen())),
          )),
      _Option(_Topic.chats, 'Cotisations du grin', 'cotisation cotiser grin bapteme mariage deces tontine argent rappel evenement', (ctx) => ListTile(
            leading: const Icon(Icons.volunteer_activism_outlined),
            title: const Text('Cotisations du grin'),
            subtitle: const Text('Baptêmes, mariages… de tous tes groupes'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const CotisationsScreen())),
          )),
      _Option(_Topic.chats, 'Fond d’écran', 'fond ecran wallpaper arriere plan theme photo image couleur', (ctx) => ListTile(
            leading: const Icon(Icons.wallpaper),
            title: const Text('Fond d’écran'),
            subtitle: const Text('Axis Free, couleur ou ta photo'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const WallpaperScreen())),
          )),
      // Notifications et appels
      _Option(_Topic.notifications, 'Activer les notifications', 'notifications alertes autoriser permission', (ctx) {
        final state = AppScope.of(ctx);
        if (kIsWeb) {
          final st = state.webPushStatus;
          return ListTile(
            leading: Icon(st == 'granted' ? Icons.notifications_active : Icons.notifications_active_outlined),
            title: const Text('Activer les notifications'),
            subtitle: Text(switch (st) {
              'ios-install' => 'iPhone : ajoute d’abord Axis Free à l’écran d’accueil (Partager > Sur l’écran d’accueil)',
              'granted' => 'Activées : appels et messages signalés même appli fermée. Touche pour vérifier.',
              'denied' => 'Refusées : autorise-les dans les réglages, puis touche ici',
              'unsupported' => 'Ce navigateur ne prévient pas quand Axis Free est fermée',
              _ => 'Pour être prévenu des appels et messages même quand Axis Free est fermée',
            }),
            onTap: _askNotifications,
          );
        }
        return state.notifier.webNeedsPermission
            ? ListTile(
                leading: const Icon(Icons.notifications_active_outlined),
                title: const Text('Activer les notifications'),
                subtitle: const Text('Messages et appels, même quand l’onglet est en arrière-plan'),
                onTap: _askNotifications,
              )
            : ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('Autoriser les notifications'),
                subtitle: const Text('Si tu ne reçois rien, touche ici puis vérifie les réglages de l’appareil'),
                onTap: _askNotifications,
              );
      }),
      _Option(_Topic.notifications, 'Recevoir les appels appli fermée', 'appels sonnerie batterie arriere-plan fermee guide', (ctx) => ListTile(
            leading: const Icon(Icons.ring_volume_outlined),
            title: const Text('Recevoir les appels appli fermée'),
            subtitle: Text(android
                ? 'Guide batterie et autorisations, pour que ton téléphone sonne comme un vrai appel'
                : 'Ce qui marche sur iPhone et sur ordinateur'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const WakeGuideScreen())),
          )),
      _Option(_Topic.notifications, 'Tester la sonnerie et les notifications', 'tester sonnerie son notification', (ctx) => ListTile(
            leading: const Icon(Icons.music_note_outlined),
            title: const Text('Tester la sonnerie et les notifications'),
            onTap: () async {
              final st = AppScope.read(ctx);
              await st.notifier.requestPermission();
              final err = await st.notifier.test();
              await st.ringer.ring();
              await Future.delayed(const Duration(seconds: 3));
              await st.ringer.stop();
              if (mounted) showError(context, err ?? 'Notification envoyée et sonnerie jouée.');
            },
          )),
      if (android)
        _Option(_Topic.notifications, 'Rester connecté en arrière-plan', 'arriere-plan connexion service batterie google', (ctx) {
          final state = AppScope.of(ctx);
          return SwitchListTile(
            secondary: const Icon(Icons.sync),
            title: const Text('Rester connecté en arrière-plan'),
            subtitle: const Text('Recevoir messages et appels quand l’appli est réduite, sans passer par Google'),
            value: state.backgroundService,
            onChanged: state.setBackgroundService,
          );
        }),
      // Apparence
      _Option(_Topic.look, 'Mode sombre et style', 'theme sombre clair nuit couleur style gradient neutre apparence',
          (_) => const _AppearanceSettings()),
      // Stockage et Cloud
      _Option(_Topic.storage, 'Espace de stockage', 'stockage espace memoire plein quota acheter', (ctx) {
        final state = AppScope.of(ctx);
        return StorageTile(refresh: _storageTick + state.storageVersion * 1000);
      }),
      _Option(_Topic.storage, 'Cloud', 'cloud sauvegarde sauvegarder importer restaurer whatsapp', (ctx) => ListTile(
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('Cloud'),
            subtitle: const Text('Sauvegarder tes discussions ou en importer (WhatsApp)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const CloudScreen())),
          )),
      // Commerce
      _Option(_Topic.business, 'Axis Store', 'store boutique acheter vendre produits panier magasin', (ctx) => ListTile(
            leading: const Icon(Icons.shopping_basket_outlined),
            title: const Text('Axis Store (bêta)'),
            subtitle: const Text('Acheter, ou vendre tes produits dans ta propre boutique'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
                ctx, MaterialPageRoute(settings: const RouteSettings(name: 'axis-store'), builder: (_) => const AxisStoreScreen())),
          )),
      _Option(_Topic.business, 'Compte Business', 'business badge certifie professionnel catalogue commerce entreprise', (ctx) => ListTile(
            leading: const Icon(Icons.storefront_outlined),
            title: const Text('Compte Business'),
            subtitle: const Text('Badge ✓, profil pro et catalogue pour ton commerce'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const MyBusinessScreen())),
          )),
      _Option(_Topic.business, 'Publication programmée', 'programmer programmee annonce story message heure clients', (ctx) => ListTile(
            leading: const Icon(Icons.schedule_send_outlined),
            title: const Text('Publication programmée'),
            subtitle: const Text('Annonce tes nouveautés à l’heure choisie : Story et message à tes clients'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const ScheduledScreen())),
          )),
      // Aide et mises à jour
      _Option(_Topic.help, 'Nouveautés', 'nouveautes nouveau quoi de neuf', (ctx) => ListTile(
            leading: const Icon(Icons.new_releases_outlined),
            title: const Text('Nouveautés'),
            subtitle: const Text('Ce qui vient d’être ajouté dans Axis Free'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const WhatsNewScreen())),
          )),
      _Option(_Topic.help, 'Rechercher une mise à jour', 'mise a jour version installer telecharger update', (ctx) => ListTile(
            leading: const Icon(Icons.system_update_outlined),
            title: const Text('Rechercher une mise à jour'),
            subtitle: FutureBuilder<String>(
              future: Updater.installedVersion(),
              builder: (_, v) => Text('Version installée : ${v.data ?? '…'}'),
            ),
            onTap: () => checkForUpdateManually(ctx),
          )),
      // Propriétaire du serveur
      _Option(_Topic.owner, 'Espace propriétaire', 'proprietaire admin administration invitations comptes serveur', (ctx) {
        final state = AppScope.of(ctx);
        return ListTile(
          leading: const Icon(Icons.admin_panel_settings_outlined),
          title: const Text('Espace propriétaire'),
          subtitle: Text(state.ownerSecret != null ? 'Invitations et comptes du serveur' : 'Réservé au propriétaire du serveur'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _owner,
        );
      }),
    ];
  }

  void _openTopic(_Topic topic) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _TopicScreen(topic: topic, options: () => _options().where((o) => o.topic == topic).toList()),
      ),
    );
  }

  Widget _profileHeader(BuildContext context) {
    final state = AppScope.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(children: [
        GestureDetector(
          onTap: _pickPhoto,
          child: Stack(children: [
            Avatar(state.myUsername ?? '', userId: state.myId, radius: 36),
            Positioned(
              right: 0,
              bottom: 0,
              child: ValueListenableBuilder<bool>(
                valueListenable: _busy,
                builder: (_, busy, __) => CircleAvatar(
                  radius: 13,
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  child: busy
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.photo_camera, size: 14, color: Colors.white),
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(state.myName, style: text.titleLarge, overflow: TextOverflow.ellipsis),
            if (state.myDisplayName != null)
              Text('Identifiant : ${state.myUsername}', style: text.bodySmall, overflow: TextOverflow.ellipsis),
          ]),
        ),
        IconButton(tooltip: 'Modifier mon nom', icon: const Icon(Icons.edit_outlined), onPressed: _editName),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final query = _query.text.trim();
    final options = _options();
    final found = query.isEmpty
        ? const <_Option>[]
        : options.where((o) => allWordsMatch([o.title, o.words, o.topic.title, o.topic.summary], query)).toList();
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      children: [
        _profileHeader(context),
        if (!state.hasBackup)
          Card(
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            color: cs.errorContainer,
            child: ListTile(
              leading: Icon(Icons.warning_amber_rounded, color: cs.onErrorContainer),
              title: Text('Protège ton compte', style: TextStyle(color: cs.onErrorContainer, fontWeight: FontWeight.w600)),
              subtitle: Text('Sans mot de passe, ce compte est perdu si tu te déconnectes ou changes d’appareil.',
                  style: TextStyle(color: cs.onErrorContainer)),
              onTap: _setPassword,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            controller: _query,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Rechercher un réglage',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Effacer',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _query.clear();
                        FocusScope.of(context).unfocus();
                        setState(() {});
                      },
                    ),
              filled: true,
              fillColor: cs.surfaceContainerHighest,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
            ),
          ),
        ),
        if (query.isNotEmpty) ...[
          if (found.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Text('Aucun réglage ne correspond à « $query ».', textAlign: TextAlign.center),
            ),
          for (final topic in _Topic.values)
            if (found.any((o) => o.topic == topic)) ...[
              _Section(topic.title),
              for (final o in found.where((o) => o.topic == topic)) o.build(context),
            ],
        ] else ...[
          for (final topic in _Topic.values)
            if (options.any((o) => o.topic == topic))
              ListTile(
                leading: Icon(topic.icon),
                title: Text(topic.title),
                subtitle: Text(topic.summary),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openTopic(topic),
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
      ],
    );
  }
}

/// Les rubriques des Outils, dans l'ordre d'affichage.
enum _Topic {
  account(Icons.key_outlined, 'Compte', 'Mot de passe, numéro, nom et photo'),
  privacy(Icons.lock_outline, 'Confidentialité et sécurité', 'Chiffrement, verrouillage de l’appli'),
  chats(Icons.chat_outlined, 'Discussions', 'Cotisations, fond d’écran, taille du texte, sauvegarde'),
  notifications(Icons.notifications_outlined, 'Notifications et appels', 'Sonnerie, appels appli fermée'),
  look(Icons.palette_outlined, 'Apparence', 'Mode sombre, style'),
  storage(Icons.cloud_outlined, 'Stockage et Cloud', 'Espace utilisé, sauvegarder, importer'),
  business(Icons.storefront_outlined, 'Commerce', 'Axis Store, Compte Business, Publication programmée'),
  help(Icons.help_outline, 'Aide et mises à jour', 'Nouveautés, rechercher une mise à jour'),
  owner(Icons.admin_panel_settings_outlined, 'Propriétaire du serveur', 'Invitations et comptes');

  final IconData icon;
  final String title;
  final String summary;
  const _Topic(this.icon, this.title, this.summary);
}

/// Une option des Outils : sa rubrique, des mots pour la retrouver, et son affichage.
class _Option {
  final _Topic topic;
  final String title;
  final String words;
  final Widget Function(BuildContext) build;
  const _Option(this.topic, this.title, this.words, this.build);
}

/// Page d'une rubrique (ex. Outils › Compte).
class _TopicScreen extends StatelessWidget {
  final _Topic topic;
  final List<_Option> Function() options;
  const _TopicScreen({required this.topic, required this.options});

  @override
  Widget build(BuildContext context) {
    AppScope.of(context); // se met à jour quand le compte change
    return Scaffold(
      appBar: AppBar(title: Text(topic.title)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [for (final o in options()) o.build(context)],
      ),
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
