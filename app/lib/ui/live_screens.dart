// Lives : diffusion en direct (caméra + micro) vers ses contacts, avec commentaires, cœurs et compteur de spectateurs.
// La vidéo passe par le serveur LiveKit installé à côté d'Axis Free ; rien n'est enregistré.
// Un Live gratuit accepte un nombre limité de spectateurs (50 par défaut) ; au-delà, l'offre Live est proposée au diffuseur.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:material_ui/material_ui.dart';

import '../services/api.dart';
import 'beta_notice.dart';
import 'scope.dart';

String _money(num n) {
  final s = n.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b FCFA';
}

String _pct(num v) => v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1).replaceAll('.', ',');

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year}';
}

/// Section « Lives » de l'onglet Story : lancer un Live, regarder ceux des contacts.
class LivesSection extends StatelessWidget {
  const LivesSection({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        leading: CircleAvatar(radius: 26, backgroundColor: Colors.red, child: const Icon(Icons.videocam_rounded, color: Colors.white)),
        title: const Text('Lancer un Live', style: TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(state.livesEnabled
            ? 'Diffuse en direct pour tes contacts, ou pour tout le monde avec l’offre Live'
            : 'Diffuse en direct pour tes contacts (à activer par le propriétaire du serveur)'),
        trailing: IconButton(
          tooltip: 'Offre Live',
          icon: const Icon(Icons.workspace_premium_outlined),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LiveOfferScreen())),
        ),
        onTap: () => startLiveFlow(context),
      ),
      for (final l in state.lives)
        ListTile(
          leading: Stack(clipBehavior: Clip.none, children: [
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.red, width: 2.5)),
              child: Avatar(l['hostName'] as String? ?? '', userId: l['hostId'] as String?, radius: 22),
            ),
            const Positioned(left: 0, right: 0, bottom: -8, child: Center(child: _LiveBadge(small: true))),
          ]),
          title: Text(l['hostName'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text([
            if ((l['title'] as String?)?.isNotEmpty == true) l['title'],
            if (l['public'] == true) '🌍 Public',
            '${l['viewers'] ?? 0} spectateur(s)',
          ].join(' · ')),
          trailing: Icon(Icons.play_circle_fill_rounded, color: cs.primary, size: 32),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => LiveRoomScreen.watch(l))),
        ),
    ]);
  }
}

/// Lancer un Live : titre facultatif, pour les contacts ou public (offre Live), puis écran de diffusion.
Future<void> startLiveFlow(BuildContext context) async {
  final state = AppScope.read(context);
  var canPublic = false;
  try {
    canPublic = (await state.liveOffer())['canPublic'] == true;
  } catch (_) {} // serveur pas encore à jour : Live pour les contacts
  if (!context.mounted) return;
  final ctrl = TextEditingController();
  var isPublic = false;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        icon: const Icon(Icons.videocam_rounded, color: Colors.red),
        title: const Text('Lancer un Live'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'Titre (facultatif)', hintText: 'Ex. : Nouveaux arrivages de la boutique'),
            ),
            SegmentedButton<bool>(
              segments: [
                const ButtonSegment(value: false, icon: Icon(Icons.people_alt_outlined), label: Text('Mes contacts')),
                ButtonSegment(
                    value: true, icon: Icon(canPublic ? Icons.public : Icons.lock_outline), label: const Text('Public')),
              ],
              selected: {isPublic},
              showSelectedIcon: false,
              onSelectionChanged: (v) {
                if (v.first && !canPublic) {
                  // Live public : réservé à l'offre Live.
                  Navigator.pop(ctx);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const LiveOfferScreen()));
                  return;
                }
                setD(() => isPublic = v.first);
              },
            ),
            const SizedBox(height: 10),
            Text(isPublic
                ? 'Tous les utilisateurs d’Axis Free sont prévenus que tu es en direct et peuvent regarder, commenter et envoyer des cœurs.'
                : canPublic
                    ? 'Seuls tes contacts sont prévenus et peuvent regarder.'
                    : 'Seuls tes contacts sont prévenus et peuvent regarder. Le Live public, visible par tous les utilisateurs, fait partie de l’offre Live.'),
            const SizedBox(height: 6),
            const Text('Le Live n’est pas enregistré.', style: TextStyle(fontSize: 12)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.fiber_manual_record),
            label: const Text('Démarrer'),
          ),
        ],
      ),
    ),
  );
  if (go != true || !context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => LiveRoomScreen.host(ctrl.text.trim(), isPublic: isPublic)));
}

class _LiveBadge extends StatelessWidget {
  final bool small;
  const _LiveBadge({this.small = false});
  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: small ? 4 : 8, vertical: small ? 1 : 3),
        decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(4)),
        child: Text('EN DIRECT',
            style: TextStyle(color: Colors.white, fontSize: small ? 8 : 12, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
      );
}

class _Comment {
  final String name, text;
  _Comment(this.name, this.text);
}

/// Écran du Live : diffuseur ([isHost]) ou spectateur.
class LiveRoomScreen extends StatefulWidget {
  final bool isHost;
  final String title;
  final Map<String, dynamic>? live; // Live regardé (spectateur)
  final bool isPublic; // Live public (offre Live), sinon pour les contacts
  const LiveRoomScreen.host(this.title, {super.key, this.isPublic = false})
      : isHost = true,
        live = null;
  LiveRoomScreen.watch(Map<String, dynamic> this.live, {super.key})
      : isHost = false,
        isPublic = live['public'] == true,
        title = live['title'] as String? ?? '';
  @override
  State<LiveRoomScreen> createState() => _LiveRoomScreenState();
}

class _LiveRoomScreenState extends State<LiveRoomScreen> {
  lk.Room? _room;
  lk.EventsListener<lk.RoomEvent>? _listener;
  String? _liveId;
  String? _error;
  bool _connecting = true;
  bool _ended = false;
  bool _micOn = true;
  bool _front = true;
  int _viewers = 0;
  int _hearts = 0; // cœurs reçus pendant ce Live
  int _heartsToReport = 0;
  int? _limit;
  bool _full = false;
  Timer? _ping;
  final _comments = <_Comment>[];
  final _floating = <int>[]; // identifiants des cœurs qui montent à l'écran
  int _nextHeart = 0;
  final _input = TextEditingController();
  late final _state = AppScope.read(context);

  @override
  void initState() {
    super.initState();
    _start();
    if (widget.isHost) _state.liveFull.addListener(_onFull);
  }

  @override
  void dispose() {
    _ping?.cancel();
    if (widget.isHost) _state.liveFull.removeListener(_onFull);
    _listener?.dispose();
    final room = _room;
    if (room != null) unawaited(room.disconnect().then((_) => room.dispose()));
    final id = _liveId;
    if (id != null && !_ended) {
      if (widget.isHost) {
        unawaited(_state.endLive(id).catchError((_) => <String, dynamic>{}));
      } else {
        unawaited(_state.leaveLive(id));
      }
    }
    _input.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final r = widget.isHost ? await _state.startLive(widget.title, isPublic: widget.isPublic) : await _state.joinLive(widget.live!['id'] as String);
      final live = Map<String, dynamic>.from(r['live'] as Map);
      _liveId = live['id'] as String;
      _limit = live['limit'] as int?;
      _hearts = (live['hearts'] as num?)?.toInt() ?? 0;
      final room = lk.Room(roomOptions: const lk.RoomOptions(adaptiveStream: true, dynacast: true));
      _room = room;
      _listener = room.createListener()
        ..on<lk.ParticipantConnectedEvent>((_) => _refreshCount())
        ..on<lk.ParticipantDisconnectedEvent>((_) => _refreshCount())
        ..on<lk.TrackSubscribedEvent>((_) => _refreshCount())
        ..on<lk.TrackUnpublishedEvent>((_) => _refreshCount())
        ..on<lk.DataReceivedEvent>(_onData)
        ..on<lk.RoomDisconnectedEvent>((_) => _onDisconnected());
      await room.connect(r['url'] as String, r['token'] as String);
      if (widget.isHost) {
        await room.localParticipant?.setCameraEnabled(true);
        await room.localParticipant?.setMicrophoneEnabled(true);
      }
      _ping = Timer.periodic(const Duration(seconds: 20), (_) => _sendPing());
      if (mounted) setState(() => _connecting = false);
      _refreshCount();
    } catch (e) {
      if (!mounted) return;
      final full = e is ApiException && e.status == 409;
      setState(() {
        _connecting = false;
        _error = full ? '$e' : 'Impossible de ${widget.isHost ? 'démarrer' : 'rejoindre'} le Live : $e';
      });
    }
  }

  Future<void> _sendPing() async {
    final id = _liveId;
    if (id == null || _ended) return;
    try {
      final n = _heartsToReport;
      _heartsToReport = 0;
      final s = await _state.pingLive(id, hearts: n);
      if (!mounted) return;
      setState(() {
        if (widget.isHost) {
          _limit = s['limit'] as int?;
          _full = s['full'] == true;
          _hearts = math.max(_hearts, (s['hearts'] as num?)?.toInt() ?? 0);
        }
      });
    } on ApiException catch (e) {
      if (e.status == 404 && mounted) _onDisconnected();
    } catch (_) {}
  }

  void _refreshCount() {
    if (!mounted) return;
    // Spectateur : les autres participants = diffuseur + autres spectateurs, plus moi. Diffuseur : tous les autres.
    setState(() => _viewers = _room?.remoteParticipants.length ?? 0);
  }

  void _onData(lk.DataReceivedEvent e) {
    if (e.topic != 'live') return;
    try {
      final m = jsonDecode(utf8.decode(e.data)) as Map<String, dynamic>;
      final name = e.participant?.name.isNotEmpty == true ? e.participant!.name : (e.participant?.identity ?? '');
      if (m['t'] == 'heart') {
        _showHeart();
        if (widget.isHost) _hearts++;
      } else if (m['t'] == 'comment') {
        _addComment(_Comment(name, '${m['text']}'.substring(0, math.min('${m['text']}'.length, 200))));
      }
    } catch (_) {}
  }

  void _onDisconnected() {
    if (_ended || !mounted) return;
    setState(() => _ended = true);
    if (!widget.isHost) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Live terminé'),
          content: const Text('Ce Live est terminé. Merci d’avoir regardé !'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      ).then((_) {
        if (mounted) Navigator.pop(context);
      });
    }
  }

  /// Diffuseur : un spectateur n'a pas pu entrer, la limite gratuite est atteinte.
  void _onFull() {
    final p = _state.liveFull.value;
    if (p == null || p['liveId'] != _liveId || !mounted) return;
    _state.liveFull.value = null;
    setState(() => _full = true);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.groups_rounded, color: Colors.orange),
        title: const Text('Limite de spectateurs atteinte'),
        content: Text('Ton Live a atteint ${p['limit']} spectateurs, la limite du Live gratuit. '
            'D’autres personnes essaient de te suivre mais ne peuvent pas entrer.\n\n'
            'Avec l’offre Live, tu peux avoir beaucoup plus de spectateurs.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Plus tard')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const LiveOfferScreen()));
            },
            child: const Text('Voir l’offre Live'),
          ),
        ],
      ),
    );
  }

  void _addComment(_Comment c) {
    if (!mounted) return;
    setState(() {
      _comments.add(c);
      if (_comments.length > 50) _comments.removeAt(0);
    });
  }

  void _showHeart() {
    if (!mounted) return;
    final id = _nextHeart++;
    setState(() => _floating.add(id));
    Future.delayed(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => _floating.remove(id));
    });
  }

  Future<void> _publish(Map<String, dynamic> m) async {
    try {
      await _room?.localParticipant?.publishData(utf8.encode(jsonEncode(m)), reliable: true, topic: 'live');
    } catch (_) {}
  }

  void _sendHeart() {
    _showHeart();
    _heartsToReport++;
    if (widget.isHost) _hearts++;
    unawaited(_publish({'t': 'heart'}));
  }

  void _sendComment() {
    final t = _input.text.trim();
    if (t.isEmpty) return;
    _input.clear();
    _addComment(_Comment(_state.myName, t));
    unawaited(_publish({'t': 'comment', 'text': t}));
  }

  Future<void> _toggleMic() async {
    _micOn = !_micOn;
    await _room?.localParticipant?.setMicrophoneEnabled(_micOn);
    if (mounted) setState(() {});
  }

  Future<void> _switchCamera() async {
    final track = _room?.localParticipant?.videoTrackPublications.firstOrNull?.track;
    if (track == null) return;
    _front = !_front;
    try {
      await track.setCameraPosition(_front ? lk.CameraPosition.front : lk.CameraPosition.back);
    } catch (e) {
      if (mounted) showError(context, 'Changement de caméra impossible : $e');
    }
    if (mounted) setState(() {});
  }

  Future<void> _end() async {
    if (widget.isHost && !_ended) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Terminer le Live ?'),
          content: const Text('Tes spectateurs seront déconnectés.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Continuer')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Terminer')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      final id = _liveId;
      _ended = true;
      if (id != null) {
        try {
          final r = await _state.endLive(id);
          if (mounted) showError(context, 'Live terminé : ${r['peak'] ?? 0} spectateur(s) au maximum, ${r['hearts'] ?? _hearts} cœur(s).');
        } catch (_) {}
      }
    }
    if (mounted) Navigator.pop(context);
  }

  lk.VideoTrack? get _video {
    final room = _room;
    if (room == null) return null;
    if (widget.isHost) return room.localParticipant?.videoTrackPublications.firstOrNull?.track;
    for (final p in room.remoteParticipants.values) {
      for (final pub in p.videoTrackPublications) {
        if (pub.subscribed && pub.track != null) return pub.track;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final hostName = widget.isHost ? _state.myName : (widget.live?['hostName'] as String? ?? '');
    final video = _video;
    return PopScope(
      canPop: !widget.isHost || _ended || _error != null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _end();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: _error != null
            ? _ErrorView(message: _error!, onClose: () => Navigator.pop(context))
            : Stack(fit: StackFit.expand, children: [
                if (video != null)
                  lk.VideoTrackRenderer(video,
                      fit: lk.VideoViewFit.cover,
                      mirrorMode: widget.isHost && _front ? lk.VideoViewMirrorMode.mirror : lk.VideoViewMirrorMode.off)
                else
                  Center(
                    child: _connecting || widget.isHost
                        ? const CircularProgressIndicator(color: Colors.white)
                        : const Text('En attente de la vidéo…', style: TextStyle(color: Colors.white70)),
                  ),
                // Dégradés pour lire le texte sur la vidéo.
                const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x99000000), Colors.transparent, Colors.transparent, Color(0xB3000000)],
                        stops: [0, 0.2, 0.6, 1],
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  child: Column(children: [
                    _topBar(hostName),
                    if (widget.isHost && _full) _fullBanner(),
                    const Spacer(),
                    _commentsList(),
                    _bottomBar(),
                  ]),
                ),
                // Cœurs qui montent à droite.
                for (final id in _floating) _FloatingHeart(key: ValueKey(id), seed: id),
              ]),
      ),
    );
  }

  Widget _topBar(String hostName) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(children: [
          Avatar(hostName, userId: widget.isHost ? _state.myId : widget.live?['hostId'] as String?, radius: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(hostName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
              if (widget.title.isNotEmpty)
                Text(widget.title, style: const TextStyle(color: Colors.white70, fontSize: 12), overflow: TextOverflow.ellipsis),
            ]),
          ),
          const _LiveBadge(),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(4)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.visibility_outlined, color: Colors.white, size: 14),
              const SizedBox(width: 4),
              Text(widget.isHost && _limit != null ? '$_viewers / $_limit' : '$_viewers',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
            ]),
          ),
          if (widget.isHost)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.favorite, color: Colors.pinkAccent, size: 16),
                const SizedBox(width: 2),
                Text('$_hearts', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ]),
            ),
          IconButton(
            tooltip: widget.isHost ? 'Terminer le Live' : 'Quitter',
            icon: const Icon(Icons.close, color: Colors.white),
            onPressed: _end,
          ),
        ]),
      );

  Widget _fullBanner() => Material(
        color: Colors.orange.shade800,
        child: InkWell(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LiveOfferScreen())),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(children: [
              const Icon(Icons.groups_rounded, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Limite de $_limit spectateurs atteinte : d’autres personnes ne peuvent pas entrer.',
                    style: const TextStyle(color: Colors.white)),
              ),
              const Text('Offre Live', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      );

  Widget _commentsList() => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.32),
        child: ListView.builder(
          reverse: true,
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 72, 4),
          itemCount: _comments.length,
          itemBuilder: (_, i) {
            final c = _comments[_comments.length - 1 - i];
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: '${c.name}  ', style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white70)),
                  TextSpan(text: c.text, style: const TextStyle(color: Colors.white)),
                ]),
                style: const TextStyle(shadows: [Shadow(blurRadius: 4)]),
              ),
            );
          },
        ),
      );

  Widget _bottomBar() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _input,
              style: const TextStyle(color: Colors.white),
              maxLength: 200,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendComment(),
              decoration: InputDecoration(
                counterText: '',
                hintText: 'Ajouter un commentaire…',
                hintStyle: const TextStyle(color: Colors.white60),
                filled: true,
                fillColor: Colors.white24,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                suffixIcon: IconButton(icon: const Icon(Icons.send, color: Colors.white), onPressed: _sendComment),
              ),
            ),
          ),
          if (widget.isHost) ...[
            IconButton(
              tooltip: _micOn ? 'Couper le micro' : 'Activer le micro',
              icon: Icon(_micOn ? Icons.mic : Icons.mic_off, color: Colors.white),
              onPressed: _toggleMic,
            ),
            IconButton(tooltip: 'Changer de caméra', icon: const Icon(Icons.cameraswitch_outlined, color: Colors.white), onPressed: _switchCamera),
          ],
          IconButton(
            tooltip: 'Envoyer un cœur',
            iconSize: 32,
            icon: const Icon(Icons.favorite, color: Colors.pinkAccent),
            onPressed: _sendHeart,
          ),
        ]),
      );
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onClose;
  const _ErrorView({required this.message, required this.onClose});
  @override
  Widget build(BuildContext context) => SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.videocam_off_outlined, color: Colors.white70, size: 56),
              const SizedBox(height: 16),
              Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
              const SizedBox(height: 24),
              FilledButton(onPressed: onClose, child: const Text('Fermer')),
            ]),
          ),
        ),
      );
}

/// Cœur qui monte en ondulant puis disparaît.
class _FloatingHeart extends StatefulWidget {
  final int seed;
  const _FloatingHeart({super.key, required this.seed});
  @override
  State<_FloatingHeart> createState() => _FloatingHeartState();
}

class _FloatingHeartState extends State<_FloatingHeart> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2000))..forward();
  late final _rand = math.Random(widget.seed);
  late final _phase = _rand.nextDouble() * math.pi * 2;
  late final _color = [Colors.pinkAccent, Colors.redAccent, Colors.purpleAccent, Colors.orangeAccent][_rand.nextInt(4)];

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, __) {
          final t = _c.value;
          return Positioned(
            right: 24 + math.sin(t * math.pi * 3 + _phase) * 18,
            bottom: 80 + t * 320,
            child: IgnorePointer(
              child: Opacity(
                opacity: (1 - t).clamp(0.0, 1.0),
                child: Transform.scale(scale: 0.6 + t * 0.6, child: Icon(Icons.favorite, color: _color, size: 32)),
              ),
            ),
          );
        },
      );
}

/// Offre Live : plus de spectateurs, par mois ou un an avec remise. Même parcours de paiement que le stockage.
class LiveOfferScreen extends StatefulWidget {
  const LiveOfferScreen({super.key});
  @override
  State<LiveOfferScreen> createState() => _LiveOfferScreenState();
}

class _LiveOfferScreenState extends State<LiveOfferScreen> {
  Map<String, dynamic>? _o;
  Object? _error;
  int _seenVersion = -1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final o = await AppScope.read(context).liveOffer();
      if (mounted) {
        setState(() {
          _o = o;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _choose() async {
    final state = AppScope.read(context);
    final o = _o!;
    final payment = o['payment'] as String?;
    final name = TextEditingController(text: state.myName);
    final phone = TextEditingController(text: state.myPhone ?? '');
    final ref = TextEditingController();
    final form = GlobalKey<FormState>();
    var year = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('Offre Live'),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(value: false, label: Text('1 mois\n${o['price']}', textAlign: TextAlign.center)),
                    ButtonSegment(
                        value: true, label: Text('1 an (−${_pct(o['yearDiscount'] as num)} %)\n${o['yearPrice']}', textAlign: TextAlign.center)),
                  ],
                  selected: {year},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setDialog(() => year = v.first),
                ),
                if (year)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('Tu économises ${_money(o['yearSaving'] as num)} sur l’année.',
                        style: const TextStyle(color: Colors.green, fontWeight: FontWeight.w600)),
                  ),
                const SizedBox(height: 12),
                Text(payment == null || payment.isEmpty
                    ? '1. Paie par Mobile Money (Orange Money, Moov, Wave…) au numéro du propriétaire.'
                    : '1. Paie par Mobile Money :\n$payment'),
                const SizedBox(height: 8),
                const Text('2. Indique ci-dessous le nom et le numéro qui ont payé, puis envoie ta demande. '
                    'L’offre est activée dès que le propriétaire valide.'),
                const SizedBox(height: 16),
                TextFormField(
                  controller: name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Nom', prefixIcon: Icon(Icons.person_outline)),
                  validator: (v) => (v ?? '').trim().length >= 2 ? null : 'Écris ton nom',
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: phone,
                  keyboardType: TextInputType.phone,
                  decoration:
                      const InputDecoration(labelText: 'Numéro qui a payé', hintText: '74 74 57 58', prefixIcon: Icon(Icons.phone_outlined)),
                  validator: (v) => RegExp(r'^\+?[0-9][0-9 ().-]{5,24}$').hasMatch((v ?? '').trim()) ? null : 'Numéro invalide',
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: ref,
                  decoration: const InputDecoration(
                      labelText: 'Référence du paiement (facultatif)',
                      hintText: 'Ex. : ID de transaction du SMS',
                      prefixIcon: Icon(Icons.receipt_long_outlined)),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(
                onPressed: () {
                  if (form.currentState!.validate()) Navigator.pop(ctx, true);
                },
                child: const Text('Envoyer ma demande')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final o = await state.requestLiveOffer(payerName: name.text, payerPhone: phone.text, reference: ref.text, year: year);
      if (!mounted) return;
      setState(() => _o = o);
      showError(context, 'Demande envoyée : le propriétaire est prévenu et va valider ton paiement.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _cancel() async {
    try {
      await AppScope.read(context).cancelLiveOffer();
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (_seenVersion != state.liveVersion) {
      // Le propriétaire vient de valider ou de refuser la demande : on recharge.
      if (_seenVersion != -1) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
      _seenVersion = state.liveVersion;
    }
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final o = _o;
    return Scaffold(
      appBar: AppBar(title: const Text('Offre Live')),
      body: o == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Indisponible (serveur pas encore à jour ?) : $_error', textAlign: TextAlign.center)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        const Icon(Icons.groups_rounded, size: 32, color: Colors.red),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                              o['active'] == true
                                  ? 'Offre Live active : jusqu’à ${o['paidViewers']} spectateurs'
                                  : 'Live gratuit : jusqu’à ${o['freeViewers']} spectateurs',
                              style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        ),
                      ]),
                      const SizedBox(height: 8),
                      if (o['active'] == true && o['until'] != null)
                        Text('Valable jusqu’au ${_date(o['until'] as int)}. Tu peux aussi lancer un Live public, visible par tous les utilisateurs d’Axis Free.'),
                      if (o['active'] != true)
                        Text('Sans l’offre, ton Live est visible par tes contacts, jusqu’à ${o['freeViewers']} spectateurs. '
                            'Au-delà, les personnes suivantes ne peuvent pas entrer et tu es prévenu.\n\n'
                            'Avec l’offre Live :\n• jusqu’à ${o['paidViewers']} spectateurs en même temps ;\n'
                            '• Live public : tous les utilisateurs d’Axis Free sont prévenus que tu es en direct et peuvent te regarder.'),
                      if (o['expired'] == true)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('Ton offre Live précédente a expiré.', style: TextStyle(color: cs.error)),
                        ),
                    ]),
                  ),
                ),
                const SizedBox(height: 16),
                if (o['paymentsOpen'] != true) ...[
                  const BetaNotice(extra: 'L’offre Live n’est pas disponible pour le moment. Tes Lives gratuits restent disponibles.'),
                  const SizedBox(height: 16),
                ],
                Card(
                  shape: o['request'] != null
                      ? RoundedRectangleBorder(side: BorderSide(color: cs.primary, width: 2), borderRadius: BorderRadius.circular(12))
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Offre Live', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      Text('${o['price']}', style: text.titleLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
                      Text('ou ${o['yearPrice']} pour un an (−${_pct(o['yearDiscount'] as num)} %, '
                          'tu économises ${_money(o['yearSaving'] as num)})'),
                      const SizedBox(height: 12),
                      if (o['request'] != null) ...[
                        Text('⏳ Demande envoyée${(o['request'] as Map)['period'] == 'year' ? ' (1 an)' : ''}, en attente de validation'),
                        Align(alignment: Alignment.centerRight, child: TextButton(onPressed: _cancel, child: const Text('Annuler la demande'))),
                      ] else if (o['paymentsOpen'] == true)
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: _choose,
                            child: Text(o['active'] == true ? 'Prolonger l’offre Live' : 'Choisir l’offre Live'),
                          ),
                        )
                      else
                        Text('Pas disponible pour le moment', style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ),
                if (o['paymentsOpen'] == true)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                        'Comment ça marche : paie par Mobile Money au numéro indiqué, puis envoie ta demande. '
                        'Le propriétaire est prévenu aussitôt et active ton offre dès qu’il voit ton paiement.',
                        style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ),
              ]),
            ),
    );
  }
}
