import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:file_picker/file_picker.dart';

import '../services/whatsapp_import.dart';
import '../services/translator.dart';
import 'business_screens.dart';
import 'profile_screen.dart';
import 'scope.dart';
import 'storage_screen.dart';
import 'translate_ui.dart';

class ConversationInfoScreen extends StatelessWidget {
  final String convId;
  const ConversationInfoScreen({super.key, required this.convId});

  Future<void> _guard(BuildContext context, Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  void _showSafety(BuildContext context, String userId, String username) async {
    final number = await AppScope.read(context).safetyNumberWith(userId);
    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Vérifier $username'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Comparez ce numéro de sécurité de vive voix ou en personne. S’il est identique sur vos deux appareils, '
              'personne (pas même le serveur) ne s’est glissé entre vous.'),
          const SizedBox(height: 16),
          SelectableText(number, style: const TextStyle(fontFamily: 'monospace', fontSize: 18, letterSpacing: 1.2)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = state.conv(convId);
    if (c == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('Conversation introuvable')));
    final admin = c.isAdmin(state.myId!);
    return Scaffold(
      appBar: AppBar(title: Text(c.isGroup ? 'Infos du groupe' : 'Infos du contact')),
      body: ListView(children: [
        const SizedBox(height: 16),
        Center(child: Avatar(c.title(state.myId!), userId: c.other(state.myId!)?.id, group: c.isGroup, radius: 40)),
        const SizedBox(height: 8),
        Center(
            child: NameWithBadge(c.title(state.myId!),
                verified: c.other(state.myId!)?.verified == true, style: Theme.of(context).textTheme.titleLarge)),
        const SizedBox(height: 16),
        if (!c.isGroup && c.other(state.myId!) != null)
          ListTile(
            leading: const Icon(Icons.person_outline_rounded),
            title: const Text('Voir le profil'),
            subtitle: const Text('Suivis, abonnés, J’aime et bouton S’abonner'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => ProfileScreen(userId: c.other(state.myId!)!.id))),
          ),
        ListTile(
          leading: const Icon(Icons.download_outlined),
          title: const Text('Importer une discussion WhatsApp'),
          subtitle: const Text('Fichier « Exporter la discussion » (.zip ou .txt)'),
          onTap: () => importWhatsAppFlow(context, c.id),
        ),
        if (Translations.available)
          ListenableBuilder(
            listenable: state.translations,
            builder: (context, _) {
              final tr = state.translations;
              return Column(children: [
                SwitchListTile(
                  secondary: const Icon(Icons.translate),
                  title: const Text('Traduire automatiquement'),
                  subtitle: Text('Les messages reçus s’affichent aussi en ${languageName(tr.target).toLowerCase()}, '
                      'traduits sur ce téléphone'),
                  value: tr.isAuto(c.id),
                  onChanged: (v) => tr.setAuto(c.id, v),
                ),
                ListTile(
                  leading: const Icon(Icons.language),
                  title: const Text('Langue de traduction'),
                  subtitle: Text(languageName(tr.target)),
                  onTap: () async {
                    final lang = await pickTranslationLanguage(context, tr.target);
                    if (lang != null) await tr.setTarget(lang);
                  },
                ),
              ]);
            },
          ),
        if (!c.isGroup && c.other(state.myId!) != null)
          SwitchListTile(
            secondary: const Icon(Icons.campaign_outlined),
            title: const Text('Recevoir ses annonces'),
            subtitle: const Text('Annonces programmées (nouveautés, promos) envoyées en message privé'),
            value: !state.announceMutes.contains(c.other(state.myId!)!.id),
            onChanged: (v) async {
              try {
                await state.setAnnounceMute(c.other(state.myId!)!.id, !v);
              } catch (e) {
                if (context.mounted) showError(context, e);
              }
            },
          ),
        if (c.other(state.myId!)?.verified == true)
          ListTile(
            leading: const Icon(Icons.storefront_outlined),
            title: const Text('Profil Business et catalogue'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => BusinessProfileScreen(userId: c.other(state.myId!)!.id, username: c.other(state.myId!)!.username),
              ),
            ),
          ),
        if (c.isGroup && admin && c.inviteCode != null)
          ListTile(
            leading: const Icon(Icons.link),
            title: const Text('Code d’invitation du groupe'),
            subtitle: SelectableText(c.inviteCode!),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: 'Copier',
                icon: const Icon(Icons.copy),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: c.inviteCode!));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copié')));
                },
              ),
              IconButton(
                  tooltip: 'Générer un nouveau code',
                  icon: const Icon(Icons.refresh),
                  onPressed: () => _guard(context, () => state.resetInvite(c.id))),
            ]),
          ),
        if (c.isGroup && admin)
          ListTile(
            leading: const Icon(Icons.person_add),
            title: const Text('Ajouter un membre'),
            onTap: () async {
              final name = await askText(context, title: 'Ajouter un membre', label: 'Nom d’utilisateur', action: 'Ajouter');
              if (name != null && name.trim().isNotEmpty && context.mounted) await _guard(context, () => state.addMember(c.id, name));
            },
          ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text('${c.members.length} membres', style: Theme.of(context).textTheme.titleSmall),
        ),
        for (final m in c.members)
          ListTile(
            leading: Avatar(m.name, userId: m.id),
            title: Text(m.id == state.myId ? '${m.name} (moi)' : m.name),
            subtitle: m.role == 'admin' ? const Text('Administrateur') : null,
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(userId: m.id))),
            trailing: m.id == state.myId
                ? null
                : PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'profile') {
                        Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(userId: m.id)));
                      }
                      if (v == 'verify') _showSafety(context, m.id, m.name);
                      if (v == 'remove') _guard(context, () => state.removeMember(c.id, m.id));
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'profile', child: Text('Voir le profil')),
                      const PopupMenuItem(value: 'verify', child: Text('Vérifier le numéro de sécurité')),
                      if (c.isGroup && admin) const PopupMenuItem(value: 'remove', child: Text('Retirer du groupe')),
                    ],
                  ),
          ),
        if (c.isGroup) ...[
          const Divider(),
          ListTile(
            leading: Icon(Icons.exit_to_app, color: Theme.of(context).colorScheme.error),
            title: Text('Quitter le groupe', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () => _guard(context, () async {
              await state.leaveGroup(c.id);
              if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
            }),
          ),
        ],
      ]),
    );
  }
}

/// Import d'un export WhatsApp dans une discussion : choix du fichier, de « qui est moi », puis import.
Future<void> importWhatsAppFlow(BuildContext context, String convId) async {
  final help = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Importer depuis WhatsApp'),
      content: const Text('1. Dans WhatsApp, ouvre la discussion > ⋮ > Plus > Exporter la discussion > « Inclure les médias ».\n'
          '2. Sur Android, choisis simplement « Axis Free » dans la liste de partage.\n'
          '   Sinon, enregistre le fichier (.zip) dans ton téléphone, puis touche « Choisir le fichier ».\n\n'
          'Les messages sont ajoutés seulement sur ton appareil (et dans ta sauvegarde) : rien n’est envoyé à l’autre personne.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Choisir le fichier')),
      ],
    ),
  );
  if (help != true) return;
  final picked = await FilePicker.pickFiles();
  if (picked.isEmpty || !context.mounted) return;
  final WaExport ex;
  try {
    ex = parseWhatsAppExport(picked.first.name, await picked.first.readAsBytes());
  } catch (e) {
    if (context.mounted) showError(context, 'Fichier non reconnu : ${e is FormatException ? e.message : e}');
    return;
  }
  if (!context.mounted) return;
  final contact = whatsAppContactFromFileName(ex.chatFileName ?? '');
  await runWhatsAppImport(context, convId, ex, me: contact == null ? null : guessMe(ex, contact));
}

/// Fin de l'import : « lequel c'est toi ? », progression, résultat.
Future<bool> runWhatsAppImport(BuildContext context, String convId, WaExport ex, {String? me}) async {
  final state = AppScope.read(context);
  final senders = ex.senders;
  me ??= await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text('${ex.messages.length} messages trouvés. Lequel de ces noms, c’est toi ?'),
      children: [
        for (final n in senders) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, n), child: Text(n)),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Aucun (je ne suis pas dans cette discussion)')),
      ],
    ),
  );
  if (me == null || !context.mounted) return false;
  final progress = ValueNotifier<(int, int)>((0, ex.messages.length));
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: const Text('Import en cours…'),
      content: ValueListenableBuilder<(int, int)>(
        valueListenable: progress,
        builder: (_, p, __) => Column(mainAxisSize: MainAxisSize.min, children: [
          LinearProgressIndicator(value: p.$2 == 0 ? null : p.$1 / p.$2),
          const SizedBox(height: 8),
          Text('${p.$1} / ${p.$2}'),
        ]),
      ),
    ),
  );
  try {
    final n = await state.importWhatsApp(convId, ex, me, progress: (d, t) => progress.value = (d, t));
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      showError(context, n == 0 ? 'Rien de nouveau : ces messages étaient déjà importés.' : '$n nouveaux messages importés de WhatsApp.');
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      if (isStorageFull(e)) {
        await showStorageFullDialog(context, '$e\n\nLes messages déjà importés sont gardés : relance l’import après avoir agrandi ton espace, il reprendra là où il s’est arrêté.');
      } else {
        showError(context, 'Import interrompu : $e');
      }
    }
    return false;
  }
}
