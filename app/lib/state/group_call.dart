import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:uuid/uuid.dart';

import '../services/call_volume.dart';
import '../services/loud_audio.dart';
import 'call_controller.dart';

/// Une personne présente dans l'appel de groupe (connexion directe avec elle).
class GroupPeer {
  final String id;
  String name;
  RTCPeerConnection? pc;
  final RTCVideoRenderer renderer = RTCVideoRenderer();
  bool rendererReady = false;
  bool connected = false;
  bool remoteSet = false;
  bool offered = false;
  Future<void>? setup; // création de la connexion (une seule, même si deux signaux arrivent en même temps)
  final List<RTCIceCandidate> pending = [];
  GroupPeer(this.id, this.name);

  bool get hasVideo => renderer.srcObject?.getVideoTracks().isNotEmpty == true;
}

/// Appels audio et vidéo de groupe, sans serveur vidéo : chaque participant est relié directement à chacun
/// des autres (maillage WebRTC), via le relais TURN du propriétaire si un pare-feu bloque.
/// Le média reste chiffré (DTLS-SRTP) et la signalisation est chiffrée de bout en bout comme pour les appels à deux.
/// Le maillage convient aux petits groupes : au-delà de [maxParticipants], l'appel est annoncé complet.
///
/// Signaux (tous préfixés « g- » : les anciennes versions de l'appli les ignorent) :
///  g-invite  : l'appel commence, ça sonne chez chaque membre
///  g-join    : j'entre dans l'appel (envoyé à tous les membres)
///  g-here    : je suis déjà dans l'appel (réponse à g-join)
///  g-offer / g-answer / g-ice : connexion entre deux participants ; seul celui dont l'identifiant est le plus
///             petit fait l'offre, donc jamais deux offres croisées
///  g-leave   : je quitte l'appel ; g-decline : je refuse (ou je suis déjà en appel)
class GroupCallController extends ChangeNotifier {
  final SignalSender send;
  final IceServersLoader iceServers;
  final String Function() myId;
  /// Membres actuels du groupe (sans moi), d'après la liste des discussions de l'appareil. null : groupe inconnu.
  final List<({String id, String name})>? Function(String convId) membersOf;
  GroupCallController({required this.send, required this.iceServers, required this.myId, required this.membersOf});

  static const maxParticipants = 8;
  static const ringDuration = Duration(seconds: 60);

  void Function(CallLogEntry entry)? onFinished;
  void Function(String fromId)? onInviteReceived;

  CallPhase phase = CallPhase.idle;
  String? callId;
  String? convId;
  String groupName = '';
  String? initiatorId;
  String initiatorName = '';
  bool video = false;
  bool micOn = true;
  bool cameraOn = true;
  bool speakerOn = false;
  DateTime? connectedAt;
  String? endReason;
  /// Haut-parleur réglable sur téléphone, y compris la version web ouverte sur un iPhone.
  bool get canToggleSpeaker =>
      kIsWeb ? speakerChoiceOnWeb : (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
  /// Petit message sous les boutons (ex. le navigateur ne permet pas de changer la sortie du son).
  String? audioNote;
  Timer? _audioNoteTimer;
  /// Web : sortie choisie par l'utilisateur (identifiant setSinkId), appliquée aussi aux nouveaux arrivants.
  String? _webSink;

  final localRenderer = RTCVideoRenderer();
  bool _localReady = false;
  MediaStream? _local;
  final Map<String, GroupPeer> peers = {};
  /// Pendant la sonnerie : qui est déjà dans l'appel (pour arrêter de sonner si tout le monde est parti).
  final Set<String> _present = {};
  bool _incoming = false;
  DateTime? _startedAt;
  Timer? _timeout;

  bool get active => phase != CallPhase.idle;
  bool get sendingVideo => _local?.getVideoTracks().isNotEmpty == true;
  List<GroupPeer> get connectedPeers => peers.values.where((p) => p.connected).toList();

  // ---------- démarrer ----------
  Future<void> start({required String convId, required String groupName, required bool video}) async {
    if (active) throw StateError('Un appel est déjà en cours');
    final members = membersOf(convId);
    if (members == null || members.isEmpty) throw StateError('Personne d’autre dans ce groupe');
    unlockLoudAudio();
    await _reset(convId: convId, groupName: groupName, video: video, callId: const Uuid().v4());
    initiatorId = myId();
    initiatorName = '';
    _incoming = false;
    phase = CallPhase.outgoing;
    notifyListeners();
    try {
      if (!await _openMedia()) return;
      final invite = {
        'kind': 'g-invite',
        'callId': callId,
        'conv': convId,
        'video': video,
        'name': groupName,
      };
      for (final m in members) {
        unawaited(send(m.id, invite).catchError((Object e) => debugPrint('Invitation de groupe : $e')));
      }
      _timeout = Timer(ringDuration, () {
        if (phase == CallPhase.outgoing) hangup(reason: 'Personne n’a répondu');
      });
    } catch (e) {
      await _cleanup('Appel impossible : $e');
    }
  }

  // ---------- répondre ----------
  Future<void> accept() async {
    if (phase != CallPhase.incoming) return;
    if (_present.length >= maxParticipants) {
      await _cleanup('Appel complet ($maxParticipants personnes au plus)');
      return;
    }
    unlockLoudAudio();
    _timeout?.cancel();
    phase = CallPhase.connecting;
    notifyListeners();
    try {
      if (!await _openMedia()) return;
      await _broadcast({'kind': 'g-join', 'callId': callId, 'conv': convId});
      // Ceux déjà présents se présentent (g-here) et la connexion s'établit avec chacun.
      for (final id in _present.toList()) {
        await _meet(id);
      }
      _timeout = Timer(const Duration(seconds: 25), () {
        if (phase == CallPhase.connecting) hangup(reason: 'L’appel est déjà terminé');
      });
    } catch (e) {
      await hangup(reason: 'Erreur : $e');
    }
  }

  Future<void> decline() async {
    if (phase != CallPhase.incoming) return;
    final to = initiatorId;
    if (to != null) unawaited(send(to, {'kind': 'g-decline', 'callId': callId, 'reason': 'declined'}).catchError((_) {}));
    await _cleanup('Appel refusé');
  }

  Future<void> hangup({String reason = 'Appel terminé'}) async {
    if (!active) return;
    if (phase != CallPhase.incoming) {
      final still = connectedPeers.map((p) => p.id).toList();
      await _broadcast({'kind': 'g-leave', 'callId': callId, 'present': still});
    }
    await _cleanup(reason);
  }

  // ---------- signaux reçus (déjà déchiffrés et authentifiés) ----------
  static bool handles(Map<String, dynamic> m) => '${m['kind']}'.startsWith('g-');

  Future<void> onSignal(String fromId, String fromName, Map<String, dynamic> m, {required bool otherCallActive}) async {
    final kind = m['kind'];
    final cid = m['callId'];
    if (kind == 'g-invite') {
      final conv = m['conv'];
      if (conv is! String || cid is! String) return;
      final members = membersOf(conv);
      if (members == null || !members.any((x) => x.id == fromId)) return; // pas un membre de ce groupe
      if (cid == callId) {
        if (phase == CallPhase.incoming) onInviteReceived?.call(fromId);
        return;
      }
      if (active || otherCallActive) {
        await send(fromId, {'kind': 'g-decline', 'callId': cid, 'reason': 'busy'});
        return;
      }
      await _reset(convId: conv, groupName: '${m['name'] ?? 'Groupe'}', video: m['video'] == true, callId: cid);
      initiatorId = fromId;
      initiatorName = fromName;
      _present.add(fromId);
      _incoming = true;
      phase = CallPhase.incoming;
      _timeout = Timer(ringDuration, () {
        if (phase == CallPhase.incoming) _cleanup('Appel manqué');
      });
      notifyListeners();
      onInviteReceived?.call(fromId);
      return;
    }
    if (cid != callId || !active) return;
    final members = membersOf(convId!);
    if (members == null || !members.any((x) => x.id == fromId)) return;
    final name = members.firstWhere((x) => x.id == fromId).name;
    switch (kind) {
      case 'g-join':
        if (phase == CallPhase.incoming) {
          _present.add(fromId);
          return;
        }
        await send(fromId, {'kind': 'g-here', 'callId': callId});
        await _meet(fromId, name: name);
      case 'g-here':
        if (phase == CallPhase.incoming) return;
        await _meet(fromId, name: name);
      case 'g-offer':
        if (phase == CallPhase.incoming) return;
        final p = peers.putIfAbsent(fromId, () => GroupPeer(fromId, name));
        await _ensurePc(p);
        if (p.pc == null) return;
        await p.pc!.setRemoteDescription(RTCSessionDescription(m['sdp'], m['type']));
        await _flush(p);
        final answer = await p.pc!.createAnswer({'offerToReceiveAudio': true, 'offerToReceiveVideo': video});
        await p.pc!.setLocalDescription(answer);
        await send(fromId, {'kind': 'g-answer', 'callId': callId, 'sdp': answer.sdp, 'type': answer.type});
      case 'g-answer':
        final p = peers[fromId];
        if (p?.pc == null) return;
        await p!.pc!.setRemoteDescription(RTCSessionDescription(m['sdp'], m['type']));
        await _flush(p);
      case 'g-ice':
        if (phase == CallPhase.incoming) return;
        final c = RTCIceCandidate(m['candidate'], m['sdpMid'], m['sdpMLineIndex']);
        final p = peers.putIfAbsent(fromId, () => GroupPeer(fromId, name));
        if (p.pc != null && p.remoteSet) {
          await p.pc!.addCandidate(c);
        } else {
          p.pending.add(c);
        }
      case 'g-leave':
        if (phase == CallPhase.incoming) {
          _present.remove(fromId);
          final still = m['present'];
          if (still is List && fromId == initiatorId) _present.addAll(still.whereType<String>().where((id) => id != myId()));
          if (_present.isEmpty) await _cleanup('Appel manqué');
          return;
        }
        await _drop(fromId);
      case 'g-decline':
        if (phase == CallPhase.outgoing && m['reason'] == 'busy') {
          endReason = '$name est déjà en appel';
          notifyListeners();
        }
    }
  }

  // ---------- commandes ----------
  void toggleMic() {
    micOn = !micOn;
    for (final t in _local?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = micOn;
    }
    notifyListeners();
  }

  void toggleCamera() {
    cameraOn = !cameraOn;
    for (final t in _local?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = cameraOn;
    }
    notifyListeners();
  }

  Future<void> switchCamera() async {
    final tracks = _local?.getVideoTracks() ?? [];
    if (tracks.isNotEmpty) await Helper.switchCamera(tracks.first);
  }

  Future<void> toggleSpeaker() => kIsWeb ? _setSpeakerWeb(!speakerOn) : _setSpeaker(!speakerOn, auto: false);

  Future<void> _setSpeaker(bool on, {bool auto = true}) async {
    if (kIsWeb || !canToggleSpeaker) return; // sur le web, seulement au toucher du bouton
    speakerOn = on;
    notifyListeners();
    final loud = await CallVolume.speaker(on, auto: auto);
    if (!active || loud == speakerOn) return;
    speakerOn = loud; // le bouton montre la vraie sortie (ex. casque branché)
    notifyListeners();
  }

  /// Version web (iPhone) : chaque participant passe sur la sortie choisie (setSinkId), si le navigateur le permet.
  Future<void> _setSpeakerWeb(bool on) async {
    if (!canToggleSpeaker || phase == CallPhase.idle) return;
    final id = audioOutputFor(on);
    var ok = id != null;
    if (ok) {
      final results = await Future.wait([for (final p in peers.values) p.renderer.audioOutput(id)]);
      ok = results.every((r) => r);
    }
    if (!ok) {
      audioNote = CallController.webSpeakerUnavailable;
      _audioNoteTimer?.cancel();
      _audioNoteTimer = Timer(const Duration(seconds: 8), () {
        audioNote = null;
        notifyListeners();
      });
      prepareAudioOutputs();
      notifyListeners();
      return;
    }
    _webSink = id;
    speakerOn = on;
    notifyListeners();
  }

  // ---------- interne ----------
  Future<void> _reset({required String convId, required String groupName, required bool video, required String callId}) async {
    if (!_localReady) {
      await localRenderer.initialize();
      _localReady = true;
    }
    this.callId = callId;
    this.convId = convId;
    this.groupName = groupName;
    this.video = video;
    endReason = null;
    connectedAt = null;
    _present.clear();
    _startedAt = DateTime.now();
  }

  /// Micro (et caméra). Renvoie false si l'appel s'est terminé pendant la demande d'autorisation.
  Future<bool> _openMedia() async {
    final id = callId;
    final media = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      // Image plus petite qu'à deux : chaque téléphone envoie sa vidéo à tous les autres.
      'video': video ? {'facingMode': 'user', 'width': 640, 'height': 480, 'frameRate': 24} : false,
    });
    if (!active || callId != id) {
      for (final t in media.getTracks()) {
        await t.stop();
      }
      await media.dispose();
      return false;
    }
    _local = media;
    localRenderer.srcObject = _local;
    micOn = true;
    cameraOn = true;
    await CallVolume.start();
    if (kIsWeb) {
      speakerOn = true; // Safari sur iPhone : haut-parleur par défaut
      _webSink = null;
      await prepareAudioOutputs();
    } else {
      await _setSpeaker(true); // appel de groupe : haut-parleur, comme une réunion
    }
    if (active && callId == id) return true;
    await CallVolume.end(); // raccroché entre-temps
    return false;
  }

  Future<void> _broadcast(Map<String, dynamic> payload) async {
    final members = membersOf(convId!) ?? [];
    await Future.wait([for (final m in members) send(m.id, payload).catchError((Object e) => debugPrint('Signal de groupe : $e'))]);
  }

  /// Fait connaissance avec un participant : celui dont l'identifiant est le plus petit fait l'offre.
  Future<void> _meet(String id, {String? name}) async {
    if (id == myId()) return;
    if (peers[id]?.offered == true || peers[id]?.setup != null) return;
    if (peers.length >= maxParticipants - 1 && !peers.containsKey(id)) return;
    final members = membersOf(convId!);
    final p = peers.putIfAbsent(id, () => GroupPeer(id, name ?? members?.where((m) => m.id == id).firstOrNull?.name ?? ''));
    notifyListeners();
    // Pas connecté au bout de 30 s (parti entre-temps, réseau bloqué) : on le retire de l'écran.
    Timer(const Duration(seconds: 30), () {
      if (peers[id] == p && !p.connected) _drop(id);
    });
    if (myId().compareTo(id) >= 0) return; // c'est à l'autre de faire l'offre
    p.offered = true;
    await _ensurePc(p);
    if (p.pc == null) return;
    final offer = await p.pc!.createOffer({'offerToReceiveAudio': true, 'offerToReceiveVideo': video});
    await p.pc!.setLocalDescription(offer);
    await send(id, {'kind': 'g-offer', 'callId': callId, 'sdp': offer.sdp, 'type': offer.type});
  }

  Future<void> _ensurePc(GroupPeer p) => p.setup ??= _createPc(p);

  Future<void> _createPc(GroupPeer p) async {
    if (!p.rendererReady) {
      await p.renderer.initialize();
      p.rendererReady = true;
    }
    final pc = await createPeerConnection({'iceServers': await iceServers(), 'sdpSemantics': 'unified-plan'});
    if (!active || peers[p.id] != p) {
      await pc.close(); // parti ou appel fini pendant la création
      return;
    }
    p.pc = pc;
    for (final t in _local?.getTracks() ?? <MediaStreamTrack>[]) {
      await pc.addTrack(t, _local!);
    }
    pc.onIceCandidate = (c) {
      if (c.candidate == null || !active) return;
      send(p.id, {'kind': 'g-ice', 'callId': callId, 'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex})
          .catchError((Object e) => debugPrint('Signal de groupe : $e'));
    };
    pc.onTrack = (e) {
      if (e.streams.isEmpty) return;
      p.renderer.srcObject = null;
      p.renderer.srcObject = e.streams.first;
      if (kIsWeb) {
        final sink = _webSink;
        if (sink != null) p.renderer.audioOutput(sink); // nouvel arrivant : même sortie que les autres
      } else {
        for (final t in e.streams.first.getAudioTracks()) {
          Helper.setVolume(CallController.remoteGain, t).catchError((Object e) => debugPrint('Volume de l’appel : $e'));
        }
      }
      notifyListeners();
    };
    pc.onConnectionState = (s) {
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        p.connected = true;
        _timeout?.cancel();
        if (phase != CallPhase.connected) {
          phase = CallPhase.connected;
          connectedAt = DateTime.now();
          CallVolume.connected();
          _setSpeaker(speakerOn); // la tonalité d'attente a pu changer la sortie du son
        }
        notifyListeners();
      } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _drop(p.id);
      }
    };
  }

  Future<void> _flush(GroupPeer p) async {
    p.remoteSet = true;
    for (final c in p.pending) {
      await p.pc?.addCandidate(c);
    }
    p.pending.clear();
  }

  Future<void> _drop(String id) async {
    final p = peers.remove(id);
    if (p == null) return;
    await _closePeer(p);
    notifyListeners();
    // Plus personne avec moi : l'appel est fini.
    if (peers.isEmpty && phase == CallPhase.connected) await _cleanup('Appel terminé');
  }

  Future<void> _closePeer(GroupPeer p) async {
    try {
      await p.pc?.close();
    } catch (_) {}
    p.renderer.srcObject = null;
    if (p.rendererReady) await p.renderer.dispose();
  }

  Future<void> _cleanup(String reason) async {
    _timeout?.cancel();
    if (phase != CallPhase.idle && convId != null) {
      final answered = connectedAt != null;
      onFinished?.call(CallLogEntry(
        peerId: convId!,
        peerName: groupName,
        video: video,
        incoming: _incoming,
        missed: _incoming && !answered && reason != 'Appel refusé',
        ts: (_startedAt ?? DateTime.now()).millisecondsSinceEpoch,
        durationSec: answered ? DateTime.now().difference(connectedAt!).inSeconds : 0,
        outcome: reason,
        group: true,
      ));
    }
    for (final p in peers.values.toList()) {
      await _closePeer(p);
    }
    peers.clear();
    for (final t in _local?.getTracks() ?? <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _local?.dispose();
    _local = null;
    localRenderer.srcObject = null;
    _present.clear();
    await CallVolume.end();
    _webSink = null;
    _audioNoteTimer?.cancel();
    audioNote = null;
    connectedAt = null;
    phase = CallPhase.idle;
    endReason = reason;
    notifyListeners();
  }
}
