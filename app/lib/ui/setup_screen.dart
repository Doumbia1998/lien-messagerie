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
  final _username = TextEditingController(); // seulement pour une invitation à nom imposé
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _login = TextEditingController(); // connexion : numéro ou nom d'utilisateur
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  bool _signIn = false; // false : créer un compte ; true : j'ai déjà un compte
  bool _reserved = false; // nom imposé par l'invitation
  bool? _open; // inscriptions libres (null : pas encore vérifié)
  bool _showPassword = false;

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
    } catch (_) {
      if (mounted) setState(() => _open = false);
    }
  }

  /// Le code d'invitation n'est demandé que si les inscriptions sont fermées (ou s'il a été reçu).
  bool get _needCode => _open == false || _invite.text.trim().isNotEmpty;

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
      if (_signIn) {
        await state.restore(server: _server.text, username: _login.text, password: _password.text);
      } else {
        await state.register(
            server: _server.text,
            invite: _invite.text,
            username: _reserved ? _username.text : '',
            name: _name.text,
            password: _password.text,
            phone: _phone.text);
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
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: Image.asset('assets/logo.png', height: 120, semanticLabel: appName),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(_signIn ? 'Content de te revoir !' : 'Crée ton compte en 30 secondes : ton nom, ton numéro et un mot de passe.',
                        textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 20),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('Créer un compte'), icon: Icon(Icons.person_add_alt_1)),
                        ButtonSegment(value: true, label: Text('Me connecter'), icon: Icon(Icons.login)),
                      ],
                      selected: {_signIn},
                      onSelectionChanged: (v) => setState(() => _signIn = v.first),
                    ),
                    const SizedBox(height: 20),
                    if (!_signIn) ...[
                      if (_needCode) ...[
                        TextFormField(
                          controller: _invite,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            labelText: _open == true ? 'Code d’invitation (facultatif)' : 'Code d’invitation',
                            hintText: 'XXXX-XXXX-XXXX',
                            prefixIcon: const Icon(Icons.vpn_key_outlined),
                            suffixIcon:
                                IconButton(tooltip: 'Coller le code reçu', icon: const Icon(Icons.content_paste), onPressed: _pasteCode),
                            helperText: _open == true ? null : 'Copie le message d’invitation reçu, puis touche l’icône pour coller',
                          ),
                          validator: (v) =>
                              (_open != true && (v == null || v.trim().isEmpty)) ? 'Demande un code au propriétaire du serveur' : null,
                          onChanged: (v) {
                            if (v.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').length == 12) _checkInvite(v);
                          },
                        ),
                        gap,
                      ],
                      if (_reserved) ...[
                        TextFormField(
                          controller: _username,
                          readOnly: true,
                          decoration: const InputDecoration(
                            labelText: 'Nom d’utilisateur',
                            prefixIcon: Icon(Icons.alternate_email),
                            helperText: 'Choisi par le propriétaire pour cette invitation',
                          ),
                        ),
                        gap,
                      ],
                      TextFormField(
                        controller: _name,
                        textCapitalization: TextCapitalization.words,
                        autofillHints: const [AutofillHints.name],
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                            labelText: 'Ton nom', hintText: 'Ex. : Awa Traoré', prefixIcon: Icon(Icons.person_outline)),
                        validator: (v) {
                          final t = (v ?? '').trim();
                          if (t.length < 2) return 'Écris ton nom';
                          return t.length > 40 ? '40 caractères maximum' : null;
                        },
                      ),
                      gap,
                      TextFormField(
                        controller: _phone,
                        keyboardType: TextInputType.phone,
                        autofillHints: const [AutofillHints.telephoneNumber],
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Numéro de téléphone',
                          hintText: '74 74 57 58',
                          prefixIcon: Icon(Icons.phone_outlined),
                          helperText: 'Tu te connecteras avec ce numéro. Indicatif +223 ajouté tout seul.',
                          helperMaxLines: 2,
                        ),
                        validator: (v) => normalizePhone(v ?? '') != null ? null : 'Numéro invalide',
                      ),
                    ] else
                      TextFormField(
                        controller: _login,
                        keyboardType: TextInputType.phone,
                        autofillHints: const [AutofillHints.telephoneNumber, AutofillHints.username],
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Numéro de téléphone',
                          hintText: '74 74 57 58',
                          prefixIcon: Icon(Icons.phone_outlined),
                          helperText: 'Ou ton nom d’utilisateur si tu n’as pas mis de numéro',
                        ),
                        validator: (v) => (v ?? '').trim().length >= 3 ? null : 'Écris ton numéro',
                      ),
                    gap,
                    TextFormField(
                      controller: _password,
                      obscureText: !_showPassword,
                      autofillHints: [_signIn ? AutofillHints.password : AutofillHints.newPassword],
                      onFieldSubmitted: (_) => _busy ? null : _submit(),
                      decoration: InputDecoration(
                        labelText: 'Mot de passe',
                        prefixIcon: const Icon(Icons.password),
                        suffixIcon: IconButton(
                          tooltip: _showPassword ? 'Cacher' : 'Afficher',
                          icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                          onPressed: () => setState(() => _showPassword = !_showPassword),
                        ),
                        helperText: _signIn ? null : '6 caractères minimum. Garde-le bien : il sert à te reconnecter.',
                        helperMaxLines: 2,
                      ),
                      validator: (v) => (v ?? '').length >= 6 ? null : '6 caractères minimum',
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: _busy || (!_signIn && _open == null) ? null : _submit,
                      icon: _busy
                          ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Icon(_signIn ? Icons.login : Icons.check_rounded),
                      label: Padding(padding: const EdgeInsets.all(12), child: Text(_signIn ? 'Me connecter' : 'Créer mon compte')),
                    ),
                    const SizedBox(height: 8),
                    // Adresse du serveur : rarement utile, rangée ici pour ne pas fatiguer.
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text('Autre serveur', style: Theme.of(context).textTheme.bodySmall),
                      children: [
                        TextFormField(
                          controller: _server,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                              labelText: 'Adresse du serveur',
                              hintText: 'https://chat.mondomaine.com',
                              prefixIcon: Icon(Icons.dns_outlined)),
                          validator: (v) => (v == null || !RegExp(r'^https?://.+').hasMatch(v.trim())) ? 'Adresse invalide' : null,
                          onChanged: (_) => _checkOpen(),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                        _signIn
                            ? 'Tes clés sont récupérées chiffrées puis déchiffrées sur cet appareil avec ton mot de passe. '
                                'Tes discussions sauvegardées reviennent automatiquement.'
                            : 'Tes messages sont chiffrés de bout en bout. Ton numéro n’est jamais stocké en clair sur le serveur.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
