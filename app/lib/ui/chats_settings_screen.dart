import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../services/appearance.dart';
import '../services/chat_wallpaper.dart';
import '../services/whatsapp_import.dart';
import 'home_screen.dart' show formatTime;
import 'scope.dart';
import 'share_gate.dart' show importWhatsAppExport;
import 'storage_screen.dart';
import 'wallpaper_screen.dart';

/// Outils › Discussions : taille du texte, fond d'écran, glisser pour répondre, sauvegarde et Cloud.
class ChatsSettingsScreen extends StatelessWidget {
  const ChatsSettingsScreen({super.key});

  Future<void> _pickTextSize(BuildContext context) async {
    final look = Appearance.instance;
    final t = await showDialog<ChatTextSize>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Taille du texte'),
        children: [
          RadioGroup<ChatTextSize>(
            groupValue: look.textSize,
            onChanged: (x) => Navigator.pop(ctx, x),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final v in ChatTextSize.values) RadioListTile<ChatTextSize>(value: v, title: Text(Appearance.textSizeLabel(v))),
            ]),
          ),
        ],
      ),
    );
    if (t != null) await look.setTextSize(t);
  }

  void _openCloud(BuildContext context, int tab) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => CloudScreen(initialTab: tab)));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Discussions')),
      body: ListenableBuilder(
        listenable: Appearance.instance,
        builder: (context, _) => ListView(children: [
          ListTile(
            leading: const Icon(Icons.format_size),
            title: const Text('Taille du texte'),
            subtitle: Text(Appearance.textSizeLabel(Appearance.instance.textSize)),
            onTap: () => _pickTextSize(context),
          ),
          // Aperçu de la taille choisie.
          Padding(
            padding: const EdgeInsets.fromLTRB(72, 0, 16, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
                child: Text('Salut, ça va ?', style: TextStyle(fontSize: Appearance.instance.chatFontSize)),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: ChatWallpaper.instance,
            builder: (context, _) => ListTile(
              leading: const Icon(Icons.wallpaper),
              title: const Text('Fond d\'écran'),
              subtitle: Text(ChatWallpaper.instance.label),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WallpaperScreen())),
            ),
          ),
          const ListTile(
            leading: Icon(Icons.reply),
            title: Text('Glisser pour répondre'),
            subtitle: Text('Dans une discussion, fais glisser un message vers la droite pour y répondre.'),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.cloud_upload_outlined),
            title: const Text('Sauvegarde des discussions'),
            subtitle: const Text('Dans ton Cloud Axis Free, chiffrée'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openCloud(context, 0),
          ),
          ListTile(
            leading: const Icon(Icons.cloud_download_outlined),
            title: const Text('Importer des discussions'),
            subtitle: const Text('Depuis WhatsApp ou depuis ta sauvegarde'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openCloud(context, 1),
          ),
          ListTile(
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('Stockage dans le cloud'),
            subtitle: const Text('Espace utilisé et espace disponible'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StorageScreen())),
          ),
        ]),
      ),
    );
  }
}

/// Cloud Axis Free : deux onglets, Sauvegarder et Importer.
class CloudScreen extends StatelessWidget {
  final int initialTab;
  const CloudScreen({super.key, this.initialTab = 0});

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        initialIndex: initialTab,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Cloud'),
            bottom: const TabBar(tabs: [
              Tab(icon: Icon(Icons.cloud_upload_outlined), text: 'Sauvegarder'),
              Tab(icon: Icon(Icons.cloud_download_outlined), text: 'Importer'),
            ]),
          ),
          body: const TabBarView(children: [_BackupTab(), _ImportTab()]),
        ),
      );
}

class _BackupTab extends StatefulWidget {
  const _BackupTab();
  @override
  State<_BackupTab> createState() => _BackupTabState();
}

class _BackupTabState extends State<_BackupTab> {
  Future<Map<String, dynamic>>? _info;
  int _tick = 0;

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
          _info = null;
          _tick++;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    String size(int b) => b > 1024 * 1024 ? '${(b / 1024 / 1024).toStringAsFixed(1)} Mo' : '${(b / 1024).ceil()} Ko';
    return ListView(children: [
      StorageTile(refresh: _tick + state.storageVersion * 1000),
      const Divider(),
      FutureBuilder<Map<String, dynamic>>(
        future: _info ??= state.historyBackupInfo(),
        builder: (_, snap) {
          final info = snap.data;
          final exists = info?['exists'] == true;
          return ListTile(
            leading: const Icon(Icons.cloud_upload_outlined),
            title: const Text('Sauvegarder maintenant'),
            subtitle: Text(info == null
                ? 'Messages, vocaux, photos et vidéos'
                : exists
                    ? 'Dernière sauvegarde : ${formatTime(info['updatedAt'] as int)} · ${size(info['size'] as int)}'
                    : 'Aucune sauvegarde pour l’instant'),
            trailing: state.backingUp
                ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))
                : FilledButton(onPressed: _backup, child: const Text('Sauvegarder')),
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
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Text(
            'Ta sauvegarde est chiffrée sur ton téléphone avant d’être envoyée dans ton Cloud Axis Free : '
            'ni le serveur ni personne d’autre ne peut la lire. 1 Go est offert. '
            'Sur un nouveau téléphone, reconnecte-toi avec ton mot de passe : tes discussions reviennent toutes seules.',
            style: TextStyle(fontSize: 12)),
      ),
    ]);
  }
}

class _ImportTab extends StatefulWidget {
  const _ImportTab();
  @override
  State<_ImportTab> createState() => _ImportTabState();
}

class _ImportTabState extends State<_ImportTab> {
  bool _busy = false;

  Future<void> _fromWhatsApp() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final WaExport ex;
      try {
        ex = parseWhatsAppExport(picked.first.name, await picked.first.readAsBytes());
      } catch (e) {
        if (mounted) showError(context, 'Fichier non reconnu : ${e is FormatException ? e.message : e}');
        return;
      }
      if (!mounted) return;
      await importWhatsAppExport(context, ex, fileNames: [picked.first.name]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    setState(() => _busy = true);
    try {
      final n = await AppScope.read(context).restoreHistory();
      if (mounted) showError(context, n == 0 ? 'Rien de nouveau à restaurer.' : '$n messages restaurés.');
    } catch (e) {
      if (mounted) showError(context, 'Restauration impossible : $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Depuis WhatsApp', style: text.titleMedium),
            const SizedBox(height: 8),
            const Text('1. Dans WhatsApp, ouvre la discussion › ⋮ › Plus › Exporter la discussion › « Inclure les médias ».\n'
                '2. Enregistre le fichier (.zip) sur ton téléphone ou dans ton Drive.\n'
                '3. Touche « Choisir le fichier » : la discussion est ajoutée chez le bon contact.'),
            const SizedBox(height: 8),
            Text('Rien n’est envoyé à l’autre personne. Les photos et vidéos importées comptent dans ton espace Cloud.',
                style: text.bodySmall),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _fromWhatsApp,
              icon: const Icon(Icons.upload_file),
              label: const Text('Choisir le fichier'),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Depuis ma sauvegarde Axis Free', style: text.titleMedium),
            const SizedBox(height: 8),
            const Text('Ajoute les messages de ta sauvegarde Cloud à ceux de cet appareil.'),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _restore,
              icon: const Icon(Icons.settings_backup_restore),
              label: const Text('Restaurer'),
            ),
          ]),
        ),
      ),
      if (_busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
    ]);
  }
}
