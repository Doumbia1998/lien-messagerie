import 'package:flutter/foundation.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/phone.dart';
import '../state/app_state.dart';
import 'business_screens.dart';
import 'scope.dart';

/// Nouvelle discussion : par nom d'utilisateur, par numéro, ou depuis le répertoire du téléphone.
class NewChatScreen extends StatefulWidget {
  final void Function(Conversation c) onOpen;
  const NewChatScreen({super.key, required this.onOpen});
  @override
  State<NewChatScreen> createState() => _NewChatScreenState();
}

class _Match {
  final String name; // nom dans le répertoire
  final String phone;
  final String userId;
  final String username;
  _Match(this.name, this.phone, this.userId, this.username);
}

class _NewChatScreenState extends State<NewChatScreen> {
  final _ctrl = TextEditingController();
  bool _busy = false;
  bool _scanning = false;
  List<_Match>? _matches;
  List<(String name, String phone)> _others = []; // contacts qui n'ont pas encore Axis Free
  int _scanned = 0;

  static bool get _hasAddressBook =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<void> _go(Future<Conversation> Function() f) async {
    setState(() => _busy = true);
    try {
      final c = await f();
      if (!mounted) return;
      Navigator.pop(context);
      widget.onOpen(c);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    final state = AppScope.read(context);
    setState(() => _scanning = true);
    try {
      final status = await FlutterContacts.permissions.request(PermissionType.read);
      if (status != PermissionStatus.granted && status != PermissionStatus.limited) {
        if (mounted) showError(context, 'Accès au répertoire refusé. Autorise-le dans les réglages du téléphone.');
        return;
      }
      final contacts = await FlutterContacts.getAll(properties: {ContactProperty.phone});
      final names = <String, String>{}; // numéro international → nom du contact
      for (final c in contacts) {
        for (final p in c.phones) {
          final n = normalizePhone(p.normalizedNumber ?? p.number);
          if (n != null) names.putIfAbsent(n, () => c.displayName ?? n);
        }
      }
      final found = await state.lookupPhones(names.keys);
      final list = [
        for (final e in found.entries) _Match(names[e.key]!, e.key, e.value['id'] as String, e.value['username'] as String),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      final others = [
        for (final e in names.entries)
          if (!found.containsKey(e.key)) (e.value, e.key),
      ]..sort((a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
      if (mounted) {
        setState(() {
          _matches = list;
          _others = others;
          _scanned = names.length;
        });
      }
    } catch (e) {
      if (mounted) showError(context, 'Répertoire illisible : $e');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  /// Invite quelqu'un : par SMS à son numéro, ou par l'appli de son choix (WhatsApp…).
  Future<void> _invite({String? name, String? phone}) async {
    final state = AppScope.read(context);
    final how = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
              title: Text(name == null ? 'Inviter quelqu’un' : 'Inviter $name'),
              subtitle: const Text('Il pourra s’inscrire seul avec ce message.')),
          if (phone != null)
            ListTile(leading: const Icon(Icons.sms_outlined), title: const Text('Par SMS'), onTap: () => Navigator.pop(ctx, 'sms')),
          ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('WhatsApp, e-mail, autre…'),
              onTap: () => Navigator.pop(ctx, 'share')),
        ]),
      ),
    );
    if (how == null || !mounted) return;
    try {
      final msg = await state.inviteMessage(note: name);
      if (how == 'sms') {
        final ok = await launchUrl(Uri(scheme: 'sms', path: phone, queryParameters: {'body': msg}));
        if (!ok) await SharePlus.instance.share(ShareParams(text: msg));
      } else {
        await SharePlus.instance.share(ShareParams(text: msg, subject: 'Invitation Axis Free'));
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final matches = _matches;
    return Scaffold(
      appBar: AppBar(title: const Text('Nouvelle discussion')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _ctrl,
            autofocus: !_hasAddressBook,
            decoration: const InputDecoration(
              labelText: 'Nom d’utilisateur ou numéro de téléphone',
              hintText: 'moussa  ou  +223 74 74 57 58',
              prefixIcon: Icon(Icons.search),
            ),
            onSubmitted: (v) => v.trim().isEmpty ? null : _go(() => state.startDirectByNameOrPhone(v)),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : () => _ctrl.text.trim().isEmpty ? null : _go(() => state.startDirectByNameOrPhone(_ctrl.text)),
            icon: _busy
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.chat_outlined),
            label: const Text('Démarrer la discussion'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _invite(),
            icon: const Icon(Icons.person_add_alt_1_outlined),
            label: const Text('Inviter quelqu’un sur Axis Free'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BusinessDirectoryScreen())),
            icon: const Icon(Icons.storefront_outlined),
            label: const Text('Entreprises sur Axis Free'),
          ),
          if (_hasAddressBook) ...[
            const SizedBox(height: 24),
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.contacts_outlined),
              title: const Text('Mes contacts sur Axis Free'),
              subtitle: const Text('Les numéros sont comparés sous forme d’empreinte : ton répertoire n’est pas envoyé.'),
              trailing: _scanning
                  ? const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : IconButton(tooltip: 'Rechercher', icon: const Icon(Icons.refresh), onPressed: _scan),
              onTap: _scanning ? null : _scan,
            ),
            if (matches != null && matches.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('Aucun de tes $_scanned numéros n’utilise encore Axis Free.', style: TextStyle(color: cs.onSurfaceVariant)),
              ),
            for (final m in matches ?? const <_Match>[])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Avatar(m.name, userId: m.userId),
                title: Text(m.name),
                subtitle: Text('${m.username} · ${m.phone}'),
                onTap: _busy ? null : () => _go(() => state.startDirect(m.username)),
              ),
            if (_others.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Inviter sur Axis Free', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
              for (final o in _others)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Avatar(o.$1),
                  title: Text(o.$1),
                  subtitle: Text(o.$2),
                  trailing: TextButton(onPressed: () => _invite(name: o.$1, phone: o.$2), child: const Text('Inviter')),
                ),
            ],
          ],
        ],
      ),
    );
  }
}
