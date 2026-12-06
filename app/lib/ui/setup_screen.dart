import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show Clipboard;
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../services/api.dart';
import '../services/phone.dart';
import 'scope.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  // Sur le web (iPhone via Safari), l'app est servie par le serveur lui-même : on reprend son adresse.
  final _server = TextEditingController(text: kIsWeb ? Uri.base.origin : 'https://chat.axis-ml.com');
  final _invite = TextEditingController();
  final _username = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _password2 = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  bool _login = false; // false : créer un compte ; true : j'ai déjà un compte
  bool _reserved = false; // nom imposé par l'invitation
  bool _open = false; // inscriptions libres : code facultatif

  @override
  void initState() {
    super.initState();
    // Lien d'invitation : https://serveur/?invite=XXXX-XXXX-XXXX
    final q = kIsWeb ? Uri.base.queryParameters : const <String, String>{};
    final code = q['invite'];
    if (code != null && code.isNotEmpty) {
      _invite.text = code;
      _checkInvite(code);
    } else if (!kIsWeb) {
      _pasteCode(silent: true); // code copié depuis le message d'invitation
    }
    _checkOpen();
  }

  Future<void> _checkOpen() async {
    try {
      final r = await Api(_server.text.trim()).get('/api/registration');
      if (mounted) setState(() => _open = r['open'] == true);
    } catch (_) {}
  }

  /// Retrouve un code XXXX-XXXX-XXXX dans le presse-papiers (code seul ou message d'invitation entier).
  Future<void> _pasteCode({bool silent = false}) async {
    final text = (await Clipboard.getData('text/plain'))?.text ?? '';
    // Message entier : code avec tirets. Code seul : 12 caractères, tirets facultatifs.
    final m = RegExp(r'\b([A-Z2-9]{4})-([A-Z2-9]{4})-([A-Z2-9]{4})\b').firstMatch(text) ??
        RegExp(r'^\s*([A-Za-z2-9]{4})-?([A-Za-z2-9]{4})-?([A-Za-z2-9]{4})\s*$').firstMatch(text);
    if (m == null) {
      if (!silent && mounted) showError(context, 'Aucun code d’invitation copié. Copie le message reçu puis réessaie.');
      return;
    }
    final code = '${m[1]}-${m[2]}-${m[3]}'.toUpperCase();
    if (!mounted) return;
    setState(() => _invite.text = code);
    _checkInvite(code);
  }

  Future<void> _checkInvite(String code) async {
    try {
      final r = await Api(_server.text).get('/api/invites/${Uri.encodeComponent(code.trim())}');
      final name = r['username'] as String?;
      if (name != null && mounted) {
        setState(() {
          _username.text = name;
          _reserved = true;
        });
      }
    } catch (_) {}
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final state = AppScope.read(context);
      if (_login) {
        await state.restore(server: _server.text, username: _username.text, password: _password.text);
      } else {
        await state.register(
            server: _server.text, invite: _invite.text, username: _username.text, password: _password.text, phone: _phone.text);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const gap = SizedBox(height: 14);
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
                      child: Image.asset('assets/logo.png', height: 140, semanticLabel: appName),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('Messagerie chiffrée de bout en bout, sur ton propre serveur.',
                      textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 20),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Créer un compte'), icon: Icon(Icons.person_add_alt_1)),
                      ButtonSegment(value: true, label: Text('J’ai déjà un compte'), icon: Icon(Icons.login)),
                    ],
                    selected: {_login},
                    onSelectionChanged: (v) => setState(() => _login = v.first),
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    controller: _server,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(labelText: 'Adresse du serveur', hintText: 'https://chat.mondomaine.com', prefixIcon: Icon(Icons.dns_outlined)),
                    validator: (v) => (v == null || !RegExp(r'^https?://.+').hasMatch(v.trim())) ? 'Adresse invalide' : null,
                  ),
                  if (!_login) ...[
                    gap,
                    TextFormField(
                      controller: _invite,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        labelText: _open ? 'Code d’invitation (facultatif)' : 'Code d’invitation',
                        hintText: 'XXXX-XXXX-XXXX',
                        prefixIcon: const Icon(Icons.vpn_key_outlined),
                        suffixIcon: IconButton(tooltip: 'Coller le code reçu', icon: const Icon(Icons.content_paste), onPressed: _pasteCode),
                        helperText: _open ? null : 'Copie le message d’invitation reçu, puis touche l’icône pour coller',
                      ),
                      validator: (v) => (!_open && (v == null || v.trim().isEmpty)) ? 'Demande un code au propriétaire du serveur' : null,
                      onChanged: (v) {
                        if (v.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').length == 12) _checkInvite(v);
                      },
                    ),
                  ],
                  gap,
                  TextFormField(
                    controller: _username,
                    readOnly: _reserved && !_login,
                    decoration: InputDecoration(
                      labelText: 'Nom d’utilisateur',
                      prefixIcon: const Icon(Icons.person_outline),
                      helperText: _reserved && !_login ? 'Nom choisi par le propriétaire pour cette invitation' : null,
                    ),
                    validator: (v) => RegExp(r'^[a-zA-Z0-9_.-]{3,32}$').hasMatch(v?.trim() ?? '') ? null : '3 à 32 caractères : lettres, chiffres, . _ -',
                  ),
                  if (!_login) ...[
                    gap,
                    TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Numéro de téléphone (facultatif)',
                        hintText: '+223 74 74 57 58',
                        prefixIcon: Icon(Icons.phone_outlined),
                        helperText: 'Pour que tes contacts te trouvent par ton numéro',
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty || normalizePhone(v) != null) ? null : 'Numéro invalide',
                    ),
                  ],
                  gap,
                  TextFormField(
                    controller: _password,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'Mot de passe',
                      prefixIcon: const Icon(Icons.password),
                      helperText: _login ? null : 'Sert à te reconnecter sur un autre appareil. 8 caractères minimum.',
                      helperMaxLines: 2,
                    ),
                    validator: (v) => (v ?? '').length >= 8 ? null : '8 caractères minimum',
                  ),
                  if (!_login) ...[
                    gap,
                    TextFormField(
                      controller: _password2,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Confirme le mot de passe', prefixIcon: Icon(Icons.password)),
                      validator: (v) => v == _password.text ? null : 'Les deux mots de passe sont différents',
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _busy ? null : _submit,
                    icon: _busy
                        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : Icon(_login ? Icons.login : Icons.lock_outline),
                    label: Padding(padding: const EdgeInsets.all(12), child: Text(_login ? 'Se connecter' : 'Créer mon compte chiffré')),
                  ),
                  const SizedBox(height: 16),
                  Text(
                      _login
                          ? 'Tes clés sont récupérées chiffrées puis déchiffrées sur cet appareil avec ton mot de passe. '
                              'Tes discussions sauvegardées reviennent automatiquement.'
                          : 'Tes clés de chiffrement sont créées sur cet appareil. Le serveur n’en garde qu’une copie chiffrée par ton mot de passe, qu’il ne peut pas lire.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
