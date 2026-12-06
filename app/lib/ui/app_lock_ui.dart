import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../services/api.dart';
import '../services/app_lock.dart';
import 'scope.dart';

/// Couche posée au-dessus de toute l'appli : écran de verrouillage quand l'appli est verrouillée.
/// [active] : un compte est connecté sur cet appareil (sans compte, rien à protéger).
class AppLockOverlay extends StatefulWidget {
  final bool ready;
  final bool active;
  const AppLockOverlay({super.key, required this.ready, required this.active});

  @override
  State<AppLockOverlay> createState() => _AppLockOverlayState();
}

class _AppLockOverlayState extends State<AppLockOverlay> {
  @override
  void didUpdateWidget(AppLockOverlay old) {
    super.didUpdateWidget(old);
    // Compte déconnecté de l'appareil : le code est retiré avec lui.
    final lock = AppLock.instance;
    if (widget.ready && !widget.active && lock.loaded && lock.enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) => lock.disable());
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppLock.instance,
      builder: (context, _) {
        final lock = AppLock.instance;
        if (!lock.loaded) {
          // Tant que le réglage n'est pas lu, rien de l'appli n'est montré.
          return const Positioned.fill(child: ColoredBox(color: Colors.black));
        }
        if (!widget.active || !lock.locked) return const SizedBox.shrink();
        // Navigator propre à l'écran de verrouillage : champs de saisie, boîtes de dialogue et messages.
        return Positioned.fill(
          child: HeroControllerScope.none(
            child: Navigator(
              onGenerateRoute: (_) => PageRouteBuilder(pageBuilder: (_, __, ___) => const LockScreen()),
            ),
          ),
        );
      },
    );
  }
}

/// Écran « Axis Free est verrouillé ».
class LockScreen extends StatefulWidget {
  const LockScreen({super.key});
  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _pass = TextEditingController();
  String _pin = '';
  String? _error;
  bool _checking = false;
  Timer? _tick;

  AppLock get _lock => AppLock.instance;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _lock.waitLeft > Duration.zero) setState(() {});
    });
    // Propose aussitôt l'empreinte ou le visage.
    WidgetsBinding.instance.addPostFrameCallback((_) => _bio());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _bio() async {
    if (!_lock.useBiometrics) return;
    await _lock.unlockWithBiometrics();
  }

  Future<void> _submit(String code) async {
    if (_checking || code.isEmpty) return;
    setState(() => _checking = true);
    final ok = await _lock.unlockWithCode(code);
    if (!mounted) return;
    setState(() {
      _checking = false;
      if (!ok) {
        HapticFeedback.mediumImpact();
        _pin = '';
        _pass.clear();
        _error = _lock.waitLeft > Duration.zero ? null : 'Code incorrect';
      }
    });
  }

  void _digit(String d) {
    if (_checking || _lock.waitLeft > Duration.zero) return;
    setState(() {
      _error = null;
      if (_pin.length < _lock.pinLength) _pin += d;
    });
    if (_pin.length == _lock.pinLength) _submit(_pin);
  }

  void _erase() {
    if (_pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _forgot() async {
    final state = AppScope.read(context);
    if (!state.hasBackup || state.api == null) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Code oublié'),
          content: const Text('Ton compte n’a pas de mot de passe de reconnexion, donc le code ne peut pas être réinitialisé ici.\n\n'
              'Dernière solution : te déconnecter de cet appareil. Attention, sans mot de passe de reconnexion, '
              'le compte ne pourra pas être retrouvé.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                await AppLock.instance.disable();
                await state.logoutAndWipe();
              },
              child: Text('Se déconnecter', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            ),
          ],
        ),
      );
      return;
    }
    final ctrl = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Code oublié'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Saisis le mot de passe de reconnexion du compte « ${state.myUsername} ». '
              'Le verrouillage sera retiré et tu pourras choisir un nouveau code dans Outils. Connexion Internet nécessaire.'),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            obscureText: true,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Mot de passe de reconnexion'),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Déverrouiller')),
        ],
      ),
    );
    if (password == null || password.isEmpty || !mounted) return;
    setState(() => _checking = true);
    try {
      final ok = await _lock.recoverWithAccountPassword(
        server: state.api!.baseUrl,
        username: state.myUsername!,
        userId: state.myId!,
        password: password,
      );
      if (!mounted) return;
      if (!ok) {
        setState(() => _error = 'Mot de passe de reconnexion incorrect');
      } else {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Verrouillage retiré. Choisis un nouveau code dans Outils › Verrouillage de l’appli.')));
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Serveur injoignable : vérifie ta connexion Internet');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final wait = _lock.waitLeft;
    final blocked = wait > Duration.zero;
    final pin = _lock.kind == LockKind.pin;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Image.asset('assets/icon-rounded.png', height: 72),
                const SizedBox(height: 16),
                Text('$appName est verrouillé', style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(pin ? 'Saisis ton code' : 'Saisis ton mot de passe', style: TextStyle(color: cs.onSurfaceVariant)),
                const SizedBox(height: 24),
                if (pin)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < _lock.pinLength; i++)
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 8),
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i < _pin.length ? cs.primary : null,
                            border: Border.all(color: cs.primary, width: 2),
                          ),
                        ),
                    ],
                  )
                else
                  TextField(
                    controller: _pass,
                    obscureText: true,
                    autofocus: true,
                    enabled: !blocked && !_checking,
                    decoration: const InputDecoration(labelText: 'Mot de passe'),
                    onSubmitted: _submit,
                  ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 40,
                  child: Center(
                    child: _checking
                        ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(
                            blocked ? 'Trop d’essais. Réessaie dans ${_fmt(wait)}.' : (_error ?? ''),
                            style: TextStyle(color: cs.error),
                            textAlign: TextAlign.center,
                          ),
                  ),
                ),
                if (pin) _Keypad(onDigit: _digit, onErase: _erase, onBio: _lock.useBiometrics ? _bio : null),
                if (!pin) ...[
                  FilledButton(
                    onPressed: blocked || _checking ? null : () => _submit(_pass.text),
                    child: const Text('Déverrouiller'),
                  ),
                  if (_lock.useBiometrics) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _bio,
                      icon: const Icon(Icons.fingerprint),
                      label: const Text('Empreinte ou visage'),
                    ),
                  ],
                ],
                const SizedBox(height: 16),
                TextButton(onPressed: _checking ? null : _forgot, child: Text(pin ? 'Code oublié ?' : 'Mot de passe oublié ?')),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  static String _fmt(Duration d) {
    final s = d.inSeconds + 1;
    return s >= 60 ? '${(s / 60).ceil()} min' : '$s s';
  }
}

class _Keypad extends StatelessWidget {
  final void Function(String) onDigit;
  final VoidCallback onErase;
  final VoidCallback? onBio;
  const _Keypad({required this.onDigit, required this.onErase, this.onBio});

  @override
  Widget build(BuildContext context) {
    Widget key(Widget child, VoidCallback? onTap, {String? label}) => Padding(
          padding: const EdgeInsets.all(8),
          child: SizedBox.square(
            dimension: 72,
            child: Semantics(
              label: label,
              button: true,
              child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: Center(child: child)),
            ),
          ),
        );
    Widget digit(String d) => key(Text(d, style: Theme.of(context).textTheme.headlineMedium), () => onDigit(d));
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (final row in const [
        ['1', '2', '3'],
        ['4', '5', '6'],
        ['7', '8', '9'],
      ])
        Row(mainAxisSize: MainAxisSize.min, children: [for (final d in row) digit(d)]),
      Row(mainAxisSize: MainAxisSize.min, children: [
        onBio == null ? key(const SizedBox(), null) : key(const Icon(Icons.fingerprint, size: 32), onBio, label: 'Empreinte ou visage'),
        digit('0'),
        key(const Icon(Icons.backspace_outlined), onErase, label: 'Effacer'),
      ]),
    ]);
  }
}

/// Réglages : Outils › Verrouillage de l'appli.
class AppLockSettingsScreen extends StatefulWidget {
  const AppLockSettingsScreen({super.key});
  @override
  State<AppLockSettingsScreen> createState() => _AppLockSettingsScreenState();
}

class _AppLockSettingsScreenState extends State<AppLockSettingsScreen> {
  AppLock get _lock => AppLock.instance;

  @override
  void initState() {
    super.initState();
    _lock.refreshBiometricAvailability();
  }

  Future<void> _enable() async {
    final state = AppScope.read(context);
    if (!state.hasBackup) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Mot de passe de reconnexion d’abord'),
          content: const Text('Si tu oublies ton code, c’est ton mot de passe de reconnexion qui permet de débloquer l’appli. '
              'Définis-le d’abord dans Outils › Compte, puis reviens ici.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
      return;
    }
    final r = await Navigator.push<(LockKind, String)>(context, MaterialPageRoute(builder: (_) => const _ChooseCodeScreen()));
    if (r == null) return;
    await _lock.setCode(r.$1, r.$2);
    if (_lock.biometricAvailable && mounted) {
      final bio = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Empreinte ou visage'),
          content: const Text('Veux-tu aussi déverrouiller avec ton empreinte ou ton visage ? Le code restera toujours possible.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Non merci')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Oui')),
          ],
        ),
      );
      if (bio == true) await _setBio(true);
    }
    if (mounted) showError(context, 'Verrouillage activé');
  }

  /// Demande le code actuel avant une modification sensible.
  Future<bool> _confirmCurrent() async {
    final ctrl = TextEditingController();
    final pin = _lock.kind == LockKind.pin;
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(pin ? 'Code actuel' : 'Mot de passe actuel'),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          keyboardType: pin ? TextInputType.number : TextInputType.visiblePassword,
          inputFormatters: pin ? [FilteringTextInputFormatter.digitsOnly] : null,
          decoration: InputDecoration(labelText: pin ? 'Code' : 'Mot de passe'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Valider')),
        ],
      ),
    );
    if (v == null || v.isEmpty) return false;
    final ok = await _lock.checkCode(v);
    if (!ok && mounted) showError(context, pin ? 'Code incorrect' : 'Mot de passe incorrect');
    return ok;
  }

  Future<void> _disable() async {
    if (!await _confirmCurrent()) return;
    await _lock.disable();
    if (mounted) showError(context, 'Verrouillage désactivé');
  }

  Future<void> _change() async {
    if (!await _confirmCurrent() || !mounted) return;
    final r = await Navigator.push<(LockKind, String)>(context, MaterialPageRoute(builder: (_) => const _ChooseCodeScreen()));
    if (r == null) return;
    await _lock.setCode(r.$1, r.$2);
    if (mounted) showError(context, 'Nouveau code enregistré');
  }

  Future<void> _setBio(bool v) async {
    if (v && !await _lock.confirmBiometrics()) {
      if (mounted) showError(context, 'Empreinte ou visage non reconnu');
      return;
    }
    await _lock.setBiometrics(v);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Verrouillage de l’appli')),
      body: ListenableBuilder(
        listenable: _lock,
        builder: (context, _) => ListView(children: [
          SwitchListTile(
            secondary: const Icon(Icons.lock_outline),
            title: const Text('Verrouiller l’appli'),
            subtitle: const Text('Demander un code à l’ouverture d’Axis Free'),
            value: _lock.enabled,
            onChanged: (v) => v ? _enable() : _disable(),
          ),
          if (_lock.enabled) ...[
            ListTile(
              leading: const Icon(Icons.password),
              title: Text(_lock.kind == LockKind.pin ? 'Changer le code' : 'Changer le mot de passe'),
              subtitle: Text(_lock.kind == LockKind.pin ? 'Code à ${_lock.pinLength} chiffres' : 'Mot de passe'),
              onTap: _change,
            ),
            if (_lock.biometricAvailable)
              SwitchListTile(
                secondary: const Icon(Icons.fingerprint),
                title: const Text('Empreinte ou visage'),
                subtitle: const Text('Déverrouiller sans taper le code'),
                value: _lock.biometrics,
                onChanged: _setBio,
              ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text('Verrouillage automatique',
                  style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600)),
            ),
            RadioGroup<int>(
              groupValue: _lock.delaySeconds,
              onChanged: (v) {
                if (v != null) _lock.setDelay(v);
              },
              child: Column(children: [
                for (final s in AppLock.delays) RadioListTile<int>(value: s, title: Text(AppLock.delayLabel(s))),
              ]),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Le délai compte à partir du moment où tu quittes l’appli. L’appli est toujours verrouillée quand elle redémarre.',
                  style: TextStyle(fontSize: 12)),
            ),
          ],
          const Divider(),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
                'Le code reste sur cet appareil : il n’est jamais envoyé au serveur. '
                'Si tu l’oublies, touche « Code oublié ? » sur l’écran de verrouillage et saisis ton mot de passe de reconnexion. '
                'Les appels entrants s’affichent même quand l’appli est verrouillée.',
                style: TextStyle(fontSize: 12)),
          ),
        ]),
      ),
    );
  }
}

/// Choix du type de secret, puis saisie en double.
class _ChooseCodeScreen extends StatefulWidget {
  const _ChooseCodeScreen();
  @override
  State<_ChooseCodeScreen> createState() => _ChooseCodeScreenState();
}

class _ChooseCodeScreenState extends State<_ChooseCodeScreen> {
  LockKind _kind = LockKind.pin;
  final _c1 = TextEditingController(), _c2 = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _c1.dispose();
    _c2.dispose();
    super.dispose();
  }

  void _save() {
    final a = _c1.text, b = _c2.text;
    String? err;
    if (_kind == LockKind.pin && !RegExp(r'^\d{4,6}$').hasMatch(a)) {
      err = 'Le code doit avoir 4 à 6 chiffres';
    } else if (_kind == LockKind.password && a.length < 6) {
      err = 'Le mot de passe doit avoir au moins 6 caractères';
    } else if (a != b) {
      err = 'Les deux saisies sont différentes';
    }
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, (_kind, a));
  }

  @override
  Widget build(BuildContext context) {
    final pin = _kind == LockKind.pin;
    return Scaffold(
      appBar: AppBar(title: const Text('Choisir un code')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        SegmentedButton<LockKind>(
          segments: const [
            ButtonSegment(value: LockKind.pin, icon: Icon(Icons.dialpad), label: Text('Code chiffré')),
            ButtonSegment(value: LockKind.password, icon: Icon(Icons.abc), label: Text('Mot de passe')),
          ],
          selected: {_kind},
          onSelectionChanged: (s) => setState(() {
            _kind = s.first;
            _c1.clear();
            _c2.clear();
            _error = null;
          }),
        ),
        const SizedBox(height: 16),
        TextField(
          key: ValueKey('c1-$_kind'),
          controller: _c1,
          obscureText: true,
          autofocus: true,
          keyboardType: pin ? TextInputType.number : TextInputType.visiblePassword,
          inputFormatters: pin ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)] : null,
          decoration: InputDecoration(labelText: pin ? 'Code (4 à 6 chiffres)' : 'Mot de passe (6 caractères minimum)'),
        ),
        const SizedBox(height: 12),
        TextField(
          key: ValueKey('c2-$_kind'),
          controller: _c2,
          obscureText: true,
          keyboardType: pin ? TextInputType.number : TextInputType.visiblePassword,
          inputFormatters: pin ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)] : null,
          decoration: InputDecoration(labelText: pin ? 'Confirme le code' : 'Confirme le mot de passe', errorText: _error),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 16),
        const Text('Ce code ne sert qu’à ouvrir l’appli sur cet appareil. Il est différent de ton mot de passe de reconnexion.',
            style: TextStyle(fontSize: 12)),
        const SizedBox(height: 16),
        FilledButton(onPressed: _save, child: const Text('Enregistrer')),
      ]),
    );
  }
}
