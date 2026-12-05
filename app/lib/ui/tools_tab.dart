import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../services/image_utils.dart';
import 'scope.dart';

/// Onglet Outils : profil, notifications, connexion, appareil.
class ToolsTab extends StatefulWidget {
  final VoidCallback onLogout;
  const ToolsTab({super.key, required this.onLogout});
  @override
  State<ToolsTab> createState() => _ToolsTabState();
}

class _ToolsTabState extends State<ToolsTab> {
  bool _busy = false;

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
      showError(context, ok ? 'Notifications activées' : 'Notifications refusées : autorise-les dans les réglages de l’appareil ou du navigateur.');
      setState(() {});
    }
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
        Center(child: Text(state.myUsername ?? '', style: Theme.of(context).textTheme.titleLarge)),
        if (hasPhoto) Center(child: TextButton(onPressed: _removePhoto, child: const Text('Retirer la photo'))),
        const SizedBox(height: 8),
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
        if (android)
          SwitchListTile(
            secondary: const Icon(Icons.sync),
            title: const Text('Rester connecté en arrière-plan'),
            subtitle: const Text('Recevoir messages et appels quand l’appli est réduite, sans passer par Google'),
            value: state.backgroundService,
            onChanged: state.setBackgroundService,
          ),
        const Divider(),
        _Section('Sécurité'),
        ListTile(
          leading: const Icon(Icons.lock_outline),
          title: const Text('Chiffrement de bout en bout'),
          subtitle: const Text('Messages, fichiers et appels sont chiffrés sur ton appareil. Le serveur ne peut pas les lire.'),
        ),
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: const Text('Serveur'),
          subtitle: Text(state.api?.baseUrl ?? ''),
        ),
        const Divider(),
        ListTile(
          leading: Icon(Icons.logout, color: cs.error),
          title: Text('Se déconnecter de cet appareil', style: TextStyle(color: cs.error)),
          onTap: widget.onLogout,
        ),
        const SizedBox(height: 16),
        Center(child: Text('$appName · 1.1', style: Theme.of(context).textTheme.bodySmall)),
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
