import 'package:flutter/foundation.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:material_ui/material_ui.dart';

import '../services/phone.dart';
import '../state/app_state.dart';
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
  int _scanned = 0;

  static bool get _hasAddressBook =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS);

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
      if (mounted) {
        setState(() {
          _matches = list;
          _scanned = names.length;
        });
      }
    } catch (e) {
      if (mounted) showError(context, 'Répertoire illisible : $e');
    } finally {
      if (mounted) setState(() => _scanning = false);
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
            icon: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.chat_outlined),
            label: const Text('Démarrer la discussion'),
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
          ],
        ],
      ),
    );
  }
}
