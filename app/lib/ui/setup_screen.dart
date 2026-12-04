import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import 'scope.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  // Sur le web (iPhone via Safari), l'app est servie par le serveur lui-même : on reprend son adresse.
  final _server = TextEditingController(text: kIsWeb ? Uri.base.origin : 'https://');
  final _invite = TextEditingController();
  final _username = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _busy = false;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await AppScope.read(context).register(server: _server.text, invite: _invite.text, username: _username.text);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Image.asset('assets/logo.png', height: 160, semanticLabel: appName),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('Messagerie chiffrée de bout en bout, sur ton propre serveur.',
                      textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 32),
                  TextFormField(
                    controller: _server,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(labelText: 'Adresse du serveur', hintText: 'https://chat.mondomaine.com', prefixIcon: Icon(Icons.dns_outlined)),
                    validator: (v) => (v == null || !RegExp(r'^https?://.+').hasMatch(v.trim())) ? 'Adresse invalide' : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _invite,
                    decoration: const InputDecoration(labelText: 'Code d’invitation', prefixIcon: Icon(Icons.vpn_key_outlined)),
                    validator: (v) => (v == null || v.trim().isEmpty) ? 'Demande un code au propriétaire du serveur' : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _username,
                    decoration: const InputDecoration(labelText: 'Nom d’utilisateur', prefixIcon: Icon(Icons.person_outline)),
                    validator: (v) => RegExp(r'^[a-zA-Z0-9_.-]{3,32}$').hasMatch(v?.trim() ?? '') ? null : '3 à 32 caractères : lettres, chiffres, . _ -',
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _busy ? null : _submit,
                    icon: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.lock_outline),
                    label: const Padding(padding: EdgeInsets.all(12), child: Text('Créer mon compte chiffré')),
                  ),
                  const SizedBox(height: 16),
                  Text('Tes clés de chiffrement sont créées sur cet appareil et ne le quittent jamais.',
                      textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
