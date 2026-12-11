// Lives : diffusion en direct (caméra + micro) vers ses contacts, avec commentaires, cœurs et compteur de spectateurs.
// La vidéo passe par le serveur LiveKit installé à côté d'Axis Free ; rien n'est enregistré.
// Un Live gratuit accepte un nombre limité de spectateurs (50 par défaut) ; au-delà, l'offre Live est proposée au diffuseur.
// Invités : le diffuseur peut inviter un spectateur à monter en direct avec lui (écran partagé, 3 invités au plus),
// et un spectateur peut demander à monter ; le diffuseur accepte ou refuse.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:material_ui/material_ui.dart';

import '../services/api.dart';
import 'beta_notice.dart';
import 'classroom_screens.dart' show ClassroomAttendanceSheet, ClassroomDocumentsScreen, ClassroomsTile;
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
      const ClassroomsTile(),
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
            if (l['classroom'] != null) '🎓 Salle de classe',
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
  /// Salle de classe / conférence louée : Live réservé aux inscrits, partage d'écran, liste de présence.
  final String? classroomId;
  const LiveRoomScreen.host(this.title, {super.key, this.isPublic = false})
      : isHost = true,
        live = null,
        classroomId = null;
  /// Formateur : ouvrir sa salle de classe.
  const LiveRoomScreen.classroom(String this.classroomId, this.title, {super.key})
      : isHost = true,
        isPublic = false,
        live = null;
  LiveRoomScreen.watch(Map<String, dynamic> this.live, {super.key})
      : isHost = false,
        isPublic = live['public'] == true,
        classroomId = (live['classroom'] as Map?)?['id'] as String?,
        title = live['title'] as String? ?? '';
  bool get isClassroom => classroomId != null;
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
  bool _sharing = false; // partage d'écran (salle de classe)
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
  // Invités (écran partagé).
  bool _onStage = false; // spectateur monté en direct
  bool _requested = false; // demande envoyée au diffuseur
  bool _switching = false; // changement de connexion (monter / descendre) : ce n'est pas la fin du Live
  final _requests = <String, String>{}; // diffuseur : demandes reçues (id → nom)
  StreamSubscription<Map<String, dynamic>>? _stageSub;

  String? get _hostId => widget.isHost ? _state.myId : widget.live?['hostId'] as String?;
  bool get _publishing => widget.isHost || _onStage;

  @override
  void initState() {
    super.initState();
    _start();
    if (widget.isHost) _state.liveFull.addListener(_onFull);
    _stageSub = _state.liveStage.stream.listen(_onStageEvent);
  }

  @override
  void dispose() {
    _stageSub?.cancel();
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
      final r = widget.isHost
          ? widget.isClassroom
              ? await _state.startClassroom(widget.classroomId!)
              : await _state.startLive(widget.title, isPublic: widget.isPublic)
          : await _state.joinLive(widget.live!['id'] as String);
      final live = Map<String, dynamic>.from(r['live'] as Map);
      _liveId = live['id'] as String;
      _limit = live['limit'] as int?;
      _hearts = (live['hearts'] as num?)?.toInt() ?? 0;
      await _connect(r['url'] as String, r['token'] as String, publish: widget.isHost);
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

  /// Connexion à la salle LiveKit ; [publish] : caméra + micro (diffuseur ou invité).
  /// Monter en direct ou en redescendre change de jeton : on se reconnecte sans fermer l'écran.
  Future<void> _connect(String url, String token, {required bool publish}) async {
    final old = _room;
    if (old != null) {
      _switching = true;
      _listener?.dispose();
      try {
        await old.disconnect();
      } catch (_) {}
      await old.dispose();
    }
    final room = lk.Room(roomOptions: const lk.RoomOptions(adaptiveStream: true, dynacast: true));
    _room = room;
    _listener = room.createListener()
      ..on<lk.ParticipantConnectedEvent>((_) => _refreshCount())
      ..on<lk.ParticipantDisconnectedEvent>((_) => _refreshCount())
      ..on<lk.TrackSubscribedEvent>((_) => _refreshCount())
      ..on<lk.TrackUnsubscribedEvent>((_) => _refreshCount())
      ..on<lk.TrackPublishedEvent>((_) => _refreshCount())
      ..on<lk.TrackUnpublishedEvent>((_) => _refreshCount())
      ..on<lk.LocalTrackPublishedEvent>((_) => _refreshCount())
      ..on<lk.DataReceivedEvent>(_onData)
      ..on<lk.RoomDisconnectedEvent>((_) => _onDisconnected());
    try {
      await room.connect(url, token);
    } finally {
      _switching = false;
    }
    _sharing = false;
    if (publish) {
      _micOn = true;
      _front = true;
      await room.localParticipant?.setCameraEnabled(true);
      await room.localParticipant?.setMicrophoneEnabled(true);
    }
    _refreshCount();
  }

  // ---------- invités ----------
  void _snack(String text, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), action: action));
  }

  void _onStageEvent(Map<String, dynamic> p) {
    if (p['liveId'] != _liveId || !mounted || _ended) return;
    final who = p['userId'] as String? ?? '';
    final name = p['name'] as String? ?? '';
    switch (p['action']) {
      case 'request': // diffuseur : un spectateur demande à monter
        setState(() => _requests[who] = name);
        _snack('$name demande à te rejoindre en direct', action: SnackBarAction(label: 'Voir', onPressed: _openStage));
      case 'invite': // spectateur : le diffuseur l'invite
        _askInvite(p['hostName'] as String? ?? '');
      case 'accepted': // spectateur : sa demande est acceptée
        _snack('${p['hostName'] ?? 'Le diffuseur'} a accepté : tu passes en direct !');
        unawaited(_goOnStage());
      case 'declined':
        setState(() => _requested = false);
        _snack('Le diffuseur n’a pas accepté ta demande pour le moment.');
      case 'invite-declined':
        _snack('$name a refusé ton invitation.');
      case 'joined':
        setState(() => _requests.remove(who));
        if (widget.isHost) _snack('$name est en direct avec toi');
      case 'removed':
        if (who == _state.myId && _onStage) {
          _snack('Tu n’es plus en direct : tu regardes à nouveau le Live.');
          unawaited(_leaveStage(notifyServer: false));
        }
    }
  }

  Future<void> _askInvite(String hostName) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.connected_tv_rounded, color: Colors.red),
        title: const Text('Invitation en direct'),
        content: Text('$hostName t’invite à le rejoindre en direct.\n\n'
            'Ta caméra et ton micro seront vus et entendus par tous les spectateurs du Live. Tu peux redescendre quand tu veux.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Refuser')),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.videocam_rounded),
            label: const Text('Rejoindre'),
          ),
        ],
      ),
    );
    final id = _liveId;
    if (id == null || !mounted || _ended) return;
    if (ok == true) {
      await _goOnStage();
    } else {
      unawaited(_state.declineLiveStage(id).catchError((_) {}));
    }
  }

  /// Spectateur : demander au diffuseur de monter en direct.
  Future<void> _requestStage() async {
    final id = _liveId;
    if (id == null) return;
    try {
      await _state.requestLiveStage(id);
      if (!mounted) return;
      setState(() => _requested = true);
      _snack('Demande envoyée : le diffuseur va te répondre.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Spectateur invité (ou demande acceptée) : reconnexion avec caméra + micro.
  Future<void> _goOnStage() async {
    final id = _liveId;
    if (id == null || _onStage) return;
    try {
      final r = await _state.joinLiveStage(id);
      if (!mounted) return;
      setState(() {
        _onStage = true;
        _requested = false;
      });
      await _connect(r['url'] as String, r['token'] as String, publish: true);
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted) return;
      setState(() => _onStage = false);
      showError(context, 'Impossible de passer en direct : $e');
    }
  }

  /// Invité : redescendre (ou retiré par le diffuseur) ; il redevient spectateur.
  Future<void> _leaveStage({bool notifyServer = true}) async {
    final id = _liveId;
    if (id == null || !_onStage) return;
    setState(() => _onStage = false);
    try {
      if (notifyServer) await _state.leaveLiveStage(id);
      final r = await _state.joinLive(id);
      if (!mounted) return;
      await _connect(r['url'] as String, r['token'] as String, publish: false);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Diffuseur : invités en direct, demandes, et spectateurs à inviter.
  Future<void> _openStage() async {
    final id = _liveId;
    if (id == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _StageSheet(
        liveId: id,
        viewers: () => {
          for (final p in _room?.remoteParticipants.values ?? const <lk.RemoteParticipant>[])
            p.identity: p.name.isNotEmpty ? p.name : p.identity,
        },
        onChanged: (requests) {
          if (mounted) setState(() => _requests..clear()..addAll(requests));
        },
      ),
    );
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
    if (_ended || !mounted || _switching) return;
    setState(() => _ended = true);
    if (!widget.isHost) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(widget.isClassroom ? 'Séance terminée' : 'Live terminé'),
          content: Text(widget.isClassroom ? 'Le formateur a fermé la salle. Merci d’avoir participé !' : 'Ce Live est terminé. Merci d’avoir regardé !'),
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
    if (widget.isClassroom) {
      _snack('Ta salle est complète (${p['limit']} places) : un participant n’a pas pu entrer.');
      return;
    }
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

  /// Partage d'écran possible depuis un ordinateur (version web ou appli Windows / Mac / Linux).
  bool get _canShareScreen =>
      kIsWeb ? !lk.lkPlatformIsWebMobile() : const [TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux].contains(defaultTargetPlatform);

  Future<void> _toggleScreenShare() async {
    if (!_canShareScreen) {
      _snack('Le partage d’écran se fait depuis un ordinateur : ouvre Axis Free dans un navigateur sur ton PC.');
      return;
    }
    try {
      await _room?.localParticipant?.setScreenShareEnabled(!_sharing, captureScreenAudio: true);
      _sharing = !_sharing;
    } catch (e) {
      _sharing = false;
      if (mounted) showError(context, 'Partage d’écran impossible : $e');
    }
    if (mounted) setState(() {});
  }

  Future<void> _openAttendance() async {
    final id = widget.classroomId;
    if (id == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ClassroomAttendanceSheet(classroomId: id),
    );
  }

  Future<void> _end() async {
    if (widget.isHost && !_ended) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(widget.isClassroom ? 'Fermer la salle ?' : 'Terminer le Live ?'),
          content: Text(widget.isClassroom
              ? 'Les participants seront déconnectés. Tu pourras rouvrir la salle tant que la location n’est pas finie.'
              : 'Tes spectateurs seront déconnectés.'),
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
          if (mounted) {
            showError(
                context,
                widget.isClassroom
                    ? 'Salle fermée : ${r['peak'] ?? 0} participant(s) au maximum.'
                    : 'Live terminé : ${r['peak'] ?? 0} spectateur(s) au maximum, ${r['hearts'] ?? _hearts} cœur(s).');
          }
        } catch (_) {}
      }
    }
    if (mounted) Navigator.pop(context);
  }

  /// Vidéos à l'écran : un écran partagé d'abord (salle de classe), puis le diffuseur, puis ses invités.
  List<_Tile> get _tiles {
    final room = _room;
    if (room == null) return const [];
    final tiles = <_Tile>[];
    final local = room.localParticipant;
    if (_publishing && local != null) {
      for (final pub in local.videoTrackPublications) {
        final t = pub.track;
        if (t == null) continue;
        if (pub.isScreenShare) {
          tiles.add(_Tile(t, _state.myName, local.identity, mine: true, screen: true));
        } else if (!tiles.any((x) => x.mine && !x.screen)) {
          tiles.add(_Tile(t, _state.myName, local.identity, mine: true));
        }
      }
    }
    for (final p in room.remoteParticipants.values) {
      var camera = false;
      for (final pub in p.videoTrackPublications) {
        final t = pub.track;
        if (!pub.subscribed || t == null) continue;
        final name = p.name.isNotEmpty ? p.name : p.identity;
        if (pub.isScreenShare) {
          tiles.add(_Tile(t, name, p.identity, screen: true));
        } else if (!camera) {
          camera = true;
          tiles.add(_Tile(t, name, p.identity));
        }
      }
    }
    final host = _hostId;
    int rank(_Tile t) => t.screen ? 0 : t.identity == host ? 1 : 2;
    tiles.sort((a, b) => rank(a).compareTo(rank(b)));
    return tiles;
  }

  Widget _tileView(_Tile t, {required bool labelled}) => Stack(fit: StackFit.expand, children: [
        lk.VideoTrackRenderer(t.track,
            // Écran partagé : tout le contenu visible (pas de recadrage).
            fit: t.screen ? lk.VideoViewFit.contain : lk.VideoViewFit.cover,
            mirrorMode: t.mine && _front && !t.screen ? lk.VideoViewMirrorMode.mirror : lk.VideoViewMirrorMode.off),
        if (labelled)
          Positioned(
            left: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
              child: Text('${t.mine ? 'Toi' : t.name}${t.screen ? ' · écran' : ''}', style: const TextStyle(color: Colors.white, fontSize: 12)),
            ),
          ),
      ]);

  /// 1 vidéo : plein écran ; 2 : l'une au-dessus de l'autre ; 3 ou 4 : grille 2 × 2.
  Widget _videos(List<_Tile> tiles) {
    if (tiles.length == 1) return _tileView(tiles.first, labelled: false);
    if (tiles.length == 2) {
      return Column(children: [
        for (final t in tiles) Expanded(child: _tileView(t, labelled: true)),
      ]);
    }
    Widget row(Iterable<_Tile> ts) => Expanded(
          child: Row(children: [for (final t in ts) Expanded(child: _tileView(t, labelled: true))]),
        );
    return Column(children: [row(tiles.take(2)), row(tiles.skip(2).take(2))]);
  }

  @override
  Widget build(BuildContext context) {
    final hostName = widget.isHost ? _state.myName : (widget.live?['hostName'] as String? ?? '');
    final tiles = _tiles;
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
                if (tiles.isNotEmpty)
                  _videos(tiles)
                else
                  Center(
                    child: _connecting || _publishing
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
                    if (widget.isHost && _full && !widget.isClassroom) _fullBanner(),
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
          if (widget.isHost && !widget.isClassroom)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.favorite, color: Colors.pinkAccent, size: 16),
                const SizedBox(width: 2),
                Text('$_hearts', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ]),
            ),
          if (widget.isClassroom)
            IconButton(
              tooltip: 'Documents du cours',
              icon: const Icon(Icons.picture_as_pdf_outlined, color: Colors.white),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => ClassroomDocumentsScreen(classroomId: widget.classroomId!, title: widget.title))),
            ),
          if (widget.isHost && widget.isClassroom)
            IconButton(
              tooltip: 'Liste de présence',
              icon: const Icon(Icons.fact_check_outlined, color: Colors.white),
              onPressed: _openAttendance,
            ),
          IconButton(
            tooltip: widget.isHost ? (widget.isClassroom ? 'Fermer la salle' : 'Terminer le Live') : 'Quitter',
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
                hintText: widget.isClassroom ? 'Écrire dans le chat…' : 'Ajouter un commentaire…',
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
          if (widget.isHost)
            IconButton(
              tooltip: widget.isClassroom ? 'Donner la parole' : 'Inviter en direct',
              icon: Badge(
                isLabelVisible: _requests.isNotEmpty,
                label: Text('${_requests.length}'),
                child: const Icon(Icons.group_add_outlined, color: Colors.white),
              ),
              onPressed: _openStage,
            )
          else if (_onStage)
            IconButton(
              tooltip: 'Quitter le direct',
              icon: const Icon(Icons.call_end_rounded, color: Colors.redAccent),
              onPressed: () => _leaveStage(),
            )
          else
            IconButton(
              tooltip: _requested ? 'Demande envoyée' : widget.isClassroom ? 'Lever la main (demander la parole)' : 'Demander à rejoindre le direct',
              icon: Icon(
                  _requested
                      ? Icons.hourglass_top_rounded
                      : widget.isClassroom
                          ? Icons.back_hand_outlined
                          : Icons.person_add_alt_1_outlined,
                  color: Colors.white),
              onPressed: _requested || _connecting ? null : _requestStage,
            ),
          if (_publishing) ...[
            IconButton(
              tooltip: _micOn ? 'Couper le micro' : 'Activer le micro',
              icon: Icon(_micOn ? Icons.mic : Icons.mic_off, color: Colors.white),
              onPressed: _toggleMic,
            ),
            if (widget.isClassroom)
              IconButton(
                tooltip: _sharing ? 'Arrêter le partage d’écran' : 'Partager mon écran',
                icon: Icon(_sharing ? Icons.stop_screen_share_outlined : Icons.screen_share_outlined,
                    color: _sharing ? Colors.lightGreenAccent : Colors.white),
                onPressed: _toggleScreenShare,
              )
            else
              IconButton(
                  tooltip: 'Changer de caméra', icon: const Icon(Icons.cameraswitch_outlined, color: Colors.white), onPressed: _switchCamera),
          ],
          if (!widget.isClassroom)
            IconButton(
              tooltip: 'Envoyer un cœur',
              iconSize: 32,
              icon: const Icon(Icons.favorite, color: Colors.pinkAccent),
              onPressed: _sendHeart,
            ),
        ]),
      );
}

class _Tile {
  final lk.VideoTrack track;
  final String name, identity;
  final bool mine, screen;
  _Tile(this.track, this.name, this.identity, {this.mine = false, this.screen = false});
}

/// Diffuseur : personnes en direct avec lui, demandes reçues, spectateurs à inviter.
class _StageSheet extends StatefulWidget {
  final String liveId;
  final Map<String, String> Function() viewers; // participants LiveKit : identifiant → nom
  final void Function(Map<String, String> requests) onChanged;
  const _StageSheet({required this.liveId, required this.viewers, required this.onChanged});
  @override
  State<_StageSheet> createState() => _StageSheetState();
}

class _StageSheetState extends State<_StageSheet> {
  Map<String, dynamic>? _info;
  final _busy = <String>{};
  StreamSubscription<Map<String, dynamic>>? _sub;
  late final _state = AppScope.read(context);

  @override
  void initState() {
    super.initState();
    _load();
    _sub = _state.liveStage.stream.listen((p) {
      if (p['liveId'] == widget.liveId) _load();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final i = await _state.liveStageInfo(widget.liveId);
      if (!mounted) return;
      setState(() => _info = i);
      widget.onChanged({for (final r in _list('requests')) r['id'] as String: r['name'] as String? ?? ''});
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  List<Map<String, dynamic>> _list(String k) => [for (final x in (_info?[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  Future<void> _do(String id, Future<void> Function() action) async {
    setState(() => _busy.add(id));
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    }
    _busy.remove(id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final guests = _list('guests');
    final requests = _list('requests');
    final invited = {for (final i in _list('invites')) i['id'] as String};
    final onStage = {for (final g in guests) g['id'] as String};
    final asked = {for (final r in requests) r['id'] as String};
    final viewers = widget.viewers().entries.where((e) => !onStage.contains(e.key) && !asked.contains(e.key)).toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    final max = _info?['max'] as int? ?? 3;
    final full = guests.length >= max;
    Widget head(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(t, style: Theme.of(context).textTheme.titleSmall),
        );
    Widget busyOr(String id, Widget w) =>
        _busy.contains(id) ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)) : w;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: _info == null
            ? const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
            : ListView(shrinkWrap: true, children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Text('Invite des spectateurs à passer en direct avec toi : l’écran est partagé entre vous.'),
                ),
                head('En direct avec toi (${guests.length} / $max)'),
                if (guests.isEmpty)
                  const ListTile(dense: true, title: Text('Personne pour le moment.')),
                for (final g in guests)
                  ListTile(
                    leading: Avatar(g['name'] as String? ?? '', userId: g['id'] as String?),
                    title: Text(g['name'] as String? ?? ''),
                    trailing: busyOr(g['id'] as String, TextButton(
                      onPressed: () => _do(g['id'] as String, () => _state.leaveLiveStage(widget.liveId, g['id'] as String)),
                      child: const Text('Retirer'),
                    )),
                  ),
                if (requests.isNotEmpty) head('Demandent à te rejoindre'),
                for (final r in requests)
                  ListTile(
                    leading: Avatar(r['name'] as String? ?? '', userId: r['id'] as String?),
                    title: Text(r['name'] as String? ?? ''),
                    trailing: busyOr(r['id'] as String, Row(mainAxisSize: MainAxisSize.min, children: [
                      TextButton(
                        onPressed: () => _do(r['id'] as String, () => _state.declineLiveStage(widget.liveId, r['id'] as String)),
                        child: const Text('Refuser'),
                      ),
                      FilledButton(
                        onPressed: full ? null : () => _do(r['id'] as String, () => _state.acceptLiveRequest(widget.liveId, r['id'] as String)),
                        child: const Text('Accepter'),
                      ),
                    ])),
                  ),
                head('Spectateurs'),
                if (viewers.isEmpty)
                  const ListTile(dense: true, title: Text('Aucun spectateur pour le moment.')),
                for (final v in viewers)
                  ListTile(
                    leading: Avatar(v.value, userId: v.key),
                    title: Text(v.value),
                    trailing: busyOr(v.key, invited.contains(v.key)
                        ? const Text('Invité')
                        : OutlinedButton(
                            onPressed: full ? null : () => _do(v.key, () => _state.inviteToLive(widget.liveId, v.key)),
                            child: const Text('Inviter'),
                          )),
                  ),
                if (full)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('$max invités au maximum : retires-en un pour en inviter un autre.',
                        style: const TextStyle(fontStyle: FontStyle.italic)),
                  ),
              ]),
      ),
    );
  }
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
