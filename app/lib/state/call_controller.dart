import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:uuid/uuid.dart';

import '../services/call_volume.dart';
import '../services/loud_audio.dart';

enum CallPhase { idle, outgoing, incoming, connecting, connected }

/// Entrée du journal d'appels (stocké uniquement sur l'appareil).
class CallLogEntry {
  final String peerId;
  final String peerName;
  final bool video;
  final bool incoming;
  final bool missed;
  final int ts; // début, millisecondes
  final int durationSec;
  final String outcome;
  /// Appel de groupe : peerId est alors l'identifiant du groupe et peerName son nom.
  final bool group;
  CallLogEntry({required this.peerId, required this.peerName, required this.video, required this.incoming, required this.missed, required this.ts, required this.durationSec, required this.outcome, this.group = false});

  Map<String, dynamic> toJson() => {'peerId': peerId, 'peerName': peerName, 'video': video, 'incoming': incoming, 'missed': missed, 'ts': ts, 'durationSec': durationSec, 'outcome': outcome, if (group) 'group': true};
  factory CallLogEntry.fromJson(Map<String, dynamic> j) => CallLogEntry(
      peerId: j['peerId'], peerName: j['peerName'] ?? '', video: j['video'] == true, incoming: j['incoming'] == true,
      missed: j['missed'] == true, ts: j['ts'] ?? 0, durationSec: j['durationSec'] ?? 0, outcome: j['outcome'] ?? '', group: j['group'] == true);
}

/// Envoie un message de signalisation chiffré de bout en bout à un utilisateur.
typedef SignalSender = Future<void> Function(String peerId, Map<String, dynamic> payload);
typedef IceServersLoader = Future<List<Map<String, dynamic>>> Function();

/// Appels audio et vidéo 1 à 1 en WebRTC.
/// Le média circule chiffré (DTLS-SRTP) directement entre les deux appareils, ou via le relais TURN
/// du propriétaire si un pare-feu bloque la connexion directe. La signalisation (offre, réponse,
/// candidats réseau) est elle-même chiffrée de bout en bout avant de passer par le serveur.
class CallController extends ChangeNotifier {
  final SignalSender send;
  final IceServersLoader iceServers;
  CallController({required this.send, required this.iceServers});

  /// Appelé à la fin de chaque appel (pour le journal et les notifications).
  void Function(CallLogEntry entry)? onFinished;
  bool _incoming = false;
  DateTime? _startedAt;

  CallPhase phase = CallPhase.idle;
  String? callId;
  String? peerId;
  String peerName = '';
  bool video = false;
  bool micOn = true;
  bool cameraOn = true;
  bool speakerOn = false;
  /// Haut-parleur réglable sur téléphone : appli Android/iPhone, et version web ouverte sur un téléphone (iPhone).
  /// Sur PC, le son sort déjà des enceintes.
  bool get canToggleSpeaker =>
      kIsWeb ? speakerChoiceOnWeb : (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
  /// Petit message sous les boutons (ex. le navigateur ne permet pas de changer la sortie du son).
  String? audioNote;
  Timer? _audioNoteTimer;
  /// Web : l'utilisateur a choisi lui-même la sortie (haut-parleur ou écouteur).
  bool _webRouted = false;
  MediaStream? _remoteStream;
  DateTime? connectedAt;
  String? endReason; // dernier motif de fin, affiché brièvement
  /// Appel sortant : où en est le téléphone de l'autre (affiché sous « Ça sonne… »). null : tout va bien.
  String? reachNote;
  bool _peerReached = false;
  /// Le serveur a donné des nouvelles de l'appel (sonne, réveil en cours, injoignable).
  bool serverAnswered = false;
  /// Son téléphone a confirmé que l'appel sonne chez lui.
  bool get peerRinging => _peerReached;
  Map<String, dynamic>? _invite;
  final List<Map<String, dynamic>> _sentIce = []; // renvoyés avec l'invitation si elle doit repartir

  /// Appelé quand une invitation arrive : l'appli confirme au serveur et à l'appelant que ça sonne.
  void Function(String fromId)? onInviteReceived;
  static const ringDuration = Duration(seconds: 60);

  final localRenderer = RTCVideoRenderer();
  final remoteRenderer = RTCVideoRenderer();
  bool _renderersReady = false;
  RTCPeerConnection? _pc;
  MediaStream? _local;
  Map<String, dynamic>? _pendingOffer;
  final List<RTCIceCandidate> _pendingCandidates = [];
  bool _remoteSet = false;
  Timer? _ringTimeout;
  /// Abandon si la connexion ne s'établit pas ou ne revient pas.
  Timer? _giveUp;
  Timer? _restart;
  int _offerSeq = 0;
  /// Réseau perdu en plein appel : on le rétablit sans raccrocher.
  bool reconnecting = false;
  /// Prévient l'appli que le réseau a peut-être changé (elle vérifie sa connexion au serveur).
  void Function()? onConnectionLost;
  static const reconnectDuration = Duration(seconds: 45);

  bool get active => phase != CallPhase.idle;
  bool get hasRemoteVideo => remoteRenderer.srcObject?.getVideoTracks().isNotEmpty == true;
  bool get sendingVideo => _local?.getVideoTracks().isNotEmpty == true;

  Future<void> _ensureRenderers() async {
    if (_renderersReady) return;
    await localRenderer.initialize();
    await remoteRenderer.initialize();
    _renderersReady = true;
  }

  // ---------- appel sortant ----------
  Future<void> startCall({required String peerId, required String peerName, required bool video}) async {
    if (active) throw StateError('Un appel est déjà en cours');
    unlockLoudAudio(); // pendant le toucher : le navigateur n'autorise l'amplificateur qu'à ce moment-là
    await _ensureRenderers();
    callId = const Uuid().v4();
    this.peerId = peerId;
    this.peerName = peerName;
    this.video = video;
    endReason = null;
    reachNote = null;
    _peerReached = false;
    serverAnswered = false;
    _incoming = false;
    _startedAt = DateTime.now();
    phase = CallPhase.outgoing;
    notifyListeners();
    try {
      if (!await _openMedia()) return;
      await _createPeer();
      final offer = await _pc!.createOffer({'offerToReceiveAudio': true, 'offerToReceiveVideo': video});
      await _pc!.setLocalDescription(offer);
      _invite = {'kind': 'invite', 'callId': callId, 'video': video, 'sdp': offer.sdp, 'type': offer.type};
      await send(peerId, _invite!);
      _ringTimeout = Timer(ringDuration, () => hangup(
          reason: _peerReached
              ? 'Pas de réponse'
              : '$peerName n’a pas répondu. Son téléphone est peut-être éteint, sans Internet, ou bloque Axis Free en arrière-plan '
                  '(optimisation de la batterie).'));
    } catch (e) {
      await _cleanup('Appel impossible : $e');
    }
  }

  // ---------- appel entrant ----------
  Future<void> accept() async {
    final offer = _pendingOffer;
    if (phase != CallPhase.incoming || offer == null) return;
    unlockLoudAudio();
    _ringTimeout?.cancel(); // sinon l'appel décroché serait coupé 60 s après le début de la sonnerie
    phase = CallPhase.connecting;
    notifyListeners();
    try {
      if (!await _openMedia()) return;
      await _createPeer();
      await _pc!.setRemoteDescription(RTCSessionDescription(offer['sdp'], offer['type']));
      await _remoteReady();
      final answer = await _pc!.createAnswer({'offerToReceiveAudio': true, 'offerToReceiveVideo': video});
      await _pc!.setLocalDescription(answer);
      await send(peerId!, {'kind': 'answer', 'callId': callId, 'sdp': answer.sdp, 'type': answer.type});
      if (phase == CallPhase.connecting) _startGiveUp();
    } catch (e) {
      await hangup(reason: 'Erreur : $e');
    }
  }

  Future<void> decline() async {
    if (phase != CallPhase.incoming) return;
    await send(peerId!, {'kind': 'reject', 'callId': callId, 'reason': 'declined'});
    await _cleanup('Appel refusé');
  }

  Future<void> hangup({String reason = 'Appel terminé'}) async {
    if (!active) return;
    final id = peerId, cid = callId;
    if (id != null) {
      try {
        await send(id, {'kind': 'hangup', 'callId': cid});
      } catch (_) {}
    }
    await _cleanup(reason);
  }

  // ---------- signalisation reçue (déjà déchiffrée et authentifiée) ----------
  Future<void> onSignal(String fromId, String fromName, Map<String, dynamic> m) async {
    final kind = m['kind'];
    if (kind == 'invite') {
      if (m['callId'] == callId && fromId == peerId) {
        // Même appel reçu deux fois (le serveur le renvoie tant qu'on n'a pas confirmé) : on reconfirme.
        if (phase == CallPhase.incoming) onInviteReceived?.call(fromId);
        return;
      }
      if (active) {
        await send(fromId, {'kind': 'reject', 'callId': m['callId'], 'reason': 'busy'});
        return;
      }
      await _ensureRenderers();
      callId = m['callId'];
      peerId = fromId;
      peerName = fromName;
      video = m['video'] == true;
      endReason = null;
      _pendingOffer = m;
      _incoming = true;
      _startedAt = DateTime.now();
      phase = CallPhase.incoming;
      _ringTimeout = Timer(ringDuration, () => _cleanup('Appel manqué'));
      notifyListeners();
      onInviteReceived?.call(fromId);
      return;
    }
    if (m['callId'] != callId || fromId != peerId) return; // ancien appel ou autre personne
    switch (kind) {
      case 'answer':
        _ringTimeout?.cancel();
        reachNote = null;
        if (phase != CallPhase.outgoing) return; // déjà répondu depuis un autre appareil
        phase = CallPhase.connecting;
        _startGiveUp();
        notifyListeners();
        await _pc?.setRemoteDescription(RTCSessionDescription(m['sdp'], m['type']));
        await _remoteReady();
      case 'ice':
        final c = RTCIceCandidate(m['candidate'], m['sdpMid'], m['sdpMLineIndex']);
        if (_pc != null && _remoteSet) {
          await _pc!.addCandidate(c);
        } else {
          _pendingCandidates.add(c);
        }
      case 'reoffer':
        // L'autre vient d'activer sa caméra pendant l'appel, ou rétablit la connexion (« restart »).
        await _pc?.setRemoteDescription(RTCSessionDescription(m['sdp'], m['type']));
        final answer = await _pc!.createAnswer({'offerToReceiveAudio': true, 'offerToReceiveVideo': true});
        await _pc!.setLocalDescription(answer);
        await send(fromId, {'kind': 'reanswer', 'callId': callId, 'seq': m['seq'], 'sdp': answer.sdp, 'type': answer.type});
        if (m['restart'] != true && !speakerOn) await _setSpeaker(true);
        notifyListeners();
      case 'reanswer':
        if (m['seq'] != null && m['seq'] != _offerSeq) return; // réponse à une offre déjà remplacée
        await _pc?.setRemoteDescription(RTCSessionDescription(m['sdp'], m['type']));
        notifyListeners();
      case 'reject':
        if (phase != CallPhase.outgoing) return; // refusé sur un autre appareil alors qu'on se parle déjà
        await _cleanup(m['reason'] == 'busy' ? '$peerName est déjà en appel' : 'Appel refusé');
      case 'hangup':
        await _cleanup(phase == CallPhase.incoming ? 'Appel manqué' : 'Appel terminé');
    }
  }

  /// Le serveur n'a pas (encore) pu réveiller son téléphone. On n'abandonne pas : l'appel reste en attente
  /// sur le serveur et sonne chez lui dès que son téléphone se reconnecte, tant que ça sonne ici.
  void onPeerOffline(String id, String? reason) {
    if (phase != CallPhase.outgoing || id != peerId || _peerReached) return;
    serverAnswered = true;
    reachNote = switch (reason) {
      'no-device' => 'Son téléphone n’est pas inscrit pour être prévenu appli fermée. Sur iPhone, il doit ajouter Axis Free '
          'à l’écran d’accueil puis toucher Outils > « Activer les notifications ». L’appel sonnera dès qu’il ouvre Axis Free.',
      'no-push' => 'Le serveur ne peut pas réveiller les téléphones (Firebase non configuré). '
          'L’appel sonnera dès qu’il ouvre Axis Free.',
      _ => 'Son téléphone ne répond pas encore. On continue d’essayer…',
    };
    notifyListeners();
  }

  /// Son téléphone a reçu le réveil : la sonnerie va démarrer chez lui.
  void onPeerWaking(String id) {
    if (phase != CallPhase.outgoing || id != peerId || _peerReached) return;
    serverAnswered = true;
    reachNote = null;
    notifyListeners();
  }

  /// Il est connecté et l'invitation lui est arrivée : ça sonne chez lui.
  void onPeerRinging(String id) {
    if (phase != CallPhase.outgoing || id != peerId) return;
    _peerReached = true;
    serverAnswered = true;
    reachNote = null;
    notifyListeners();
  }

  /// Après une reconnexion de notre côté : l'invitation est renvoyée si l'autre ne l'a pas encore confirmée
  /// (elle a pu partir dans une connexion morte). L'autre appli ignore les doublons.
  Future<void> resendInvite() async {
    final inv = _invite;
    if (phase != CallPhase.outgoing || _peerReached || inv == null || peerId == null) return;
    try {
      await send(peerId!, inv);
      for (final ice in List.of(_sentIce)) {
        await send(peerId!, ice);
      }
    } catch (_) {}
  }

  // ---------- commandes pendant l'appel ----------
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

  /// Passe un appel audio en vidéo (comme dans les messageries courantes) : on ajoute la caméra
  /// et on renégocie la connexion ; l'autre voit l'image et peut activer sa caméra à son tour.
  Future<void> enableVideo() async {
    if (phase != CallPhase.connected || _pc == null || sendingVideo) return;
    try {
      final cam = await navigator.mediaDevices.getUserMedia({'audio': false, 'video': {'facingMode': 'user', 'width': 1280, 'height': 720}});
      final track = cam.getVideoTracks().first;
      await _local!.addTrack(track);
      await _pc!.addTrack(track, _local!);
      localRenderer.srcObject = _local;
      video = true;
      cameraOn = true;
      await _setSpeaker(true);
      final offer = await _pc!.createOffer({'offerToReceiveAudio': true, 'offerToReceiveVideo': true});
      await _pc!.setLocalDescription(offer);
      await send(peerId!, {'kind': 'reoffer', 'callId': callId, 'seq': ++_offerSeq, 'sdp': offer.sdp, 'type': offer.type});
      notifyListeners();
    } catch (e) {
      endReason = 'Caméra indisponible : $e';
      notifyListeners();
    }
  }

  Future<void> toggleSpeaker() => kIsWeb ? _setSpeakerWeb(!speakerOn) : _setSpeaker(!speakerOn, auto: false);

  /// Choix automatique (début d'appel, passage en vidéo). Sur le web, seulement au toucher du bouton :
  /// Safari refuse de changer la sortie sans geste de l'utilisateur.
  Future<void> _setSpeaker(bool on, {bool auto = true}) async {
    if (kIsWeb || !canToggleSpeaker) return;
    speakerOn = on;
    notifyListeners();
    final loud = await CallVolume.speaker(on, auto: auto);
    if (!active || loud == speakerOn) return;
    speakerOn = loud; // le bouton montre la vraie sortie (ex. casque branché)
    notifyListeners();
  }

  /// Version web (iPhone) : le navigateur choisit la sortie du son avec setSinkId, s'il donne la liste
  /// des sorties du téléphone. Sinon, on explique pourquoi on ne peut pas changer.
  Future<void> _setSpeakerWeb(bool on) async {
    if (!canToggleSpeaker || phase == CallPhase.idle) return;
    final id = audioOutputFor(on);
    final ok = id != null && await remoteRenderer.audioOutput(id);
    if (!ok) {
      _showAudioNote(webSpeakerUnavailable);
      prepareAudioOutputs(); // la liste a peut-être changé : on la relit pour le prochain essai
      return;
    }
    _webRouted = true;
    speakerOn = on;
    _applyWebBoost();
    notifyListeners();
  }

  /// Message affiché quand Safari ne laisse pas la page choisir la sortie du son.
  static const webSpeakerUnavailable = 'Sur ce téléphone, le navigateur ne permet pas encore à Axis Free de passer '
      'du haut-parleur à l’écouteur (limite de Safari, à jour avec iOS 26). Le son reste sur la sortie choisie par '
      'l’iPhone : règle-le avec les boutons de volume.';

  void _showAudioNote(String text) {
    audioNote = text;
    _audioNoteTimer?.cancel();
    _audioNoteTimer = Timer(const Duration(seconds: 8), () {
      audioNote = null;
      notifyListeners();
    });
    notifyListeners();
  }

  /// Web : amplificateur quand le son sort du haut-parleur ; à l'écouteur (téléphone à l'oreille),
  /// on garde la sortie normale du navigateur, qui suit le choix fait avec setSinkId.
  void _applyWebBoost() {
    final stream = _remoteStream;
    if (stream == null) return;
    if (_webRouted && !speakerOn) {
      stopCallBoost();
      remoteRenderer.muted = false;
      return;
    }
    final boosted = boostCallAudio(stream, onLost: () => remoteRenderer.muted = false);
    remoteRenderer.muted = boosted; // l'amplificateur remplace la sortie normale (pas de son en double)
  }

  /// Son de l'autre plus fort : amplificateur avec limiteur sur le web (iPhone), gain WebRTC sur Android/iPhone natif.
  void _louder(MediaStream stream) {
    if (kIsWeb) {
      _remoteStream = stream;
      _applyWebBoost();
      return;
    }
    for (final t in stream.getAudioTracks()) {
      Helper.setVolume(remoteGain, t).catchError((Object e) => debugPrint('Volume de l’appel : $e'));
    }
  }

  /// Gain du son reçu en appel (1 = normal, jusqu'à 10 dans WebRTC) : environ +12 dB.
  /// Le mélangeur audio de WebRTC a son propre limiteur, la voix ne sature pas.
  static const remoteGain = 4.0;

  Future<void> switchCamera() async {
    final tracks = _local?.getVideoTracks() ?? [];
    if (tracks.isNotEmpty) await Helper.switchCamera(tracks.first);
  }

  // ---------- interne ----------
  /// Micro (et caméra). Renvoie false si l'appel s'est terminé pendant la demande d'autorisation.
  Future<bool> _openMedia() async {
    final id = callId;
    final media = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': video ? {'facingMode': 'user', 'width': 1280, 'height': 720} : false,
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
      // Safari sur iPhone met le son de l'appel sur le haut-parleur ; le changement se fait au toucher du bouton.
      speakerOn = true;
      _webRouted = false;
      await prepareAudioOutputs(); // les noms des sorties ne sont donnés qu'après l'accès au micro
    } else {
      await _setSpeaker(video); // vidéo : haut-parleur ; audio : écouteur, comme un appel classique
    }
    if (active && callId == id) return true;
    await CallVolume.end(); // raccroché entre-temps
    return false;
  }

  Future<void> _createPeer() async {
    _pc = await createPeerConnection({'iceServers': await iceServers(), 'sdpSemantics': 'unified-plan'});
    for (final t in _local!.getTracks()) {
      await _pc!.addTrack(t, _local!);
    }
    _pc!.onIceCandidate = (c) {
      if (c.candidate == null || peerId == null) return;
      final ice = {'kind': 'ice', 'callId': callId, 'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex};
      if (phase == CallPhase.outgoing) _sentIce.add(ice);
      send(peerId!, ice);
    };
    _pc!.onTrack = (e) {
      if (e.streams.isNotEmpty) {
        // Réaffecter le flux rafraîchit l'affichage quand une piste vidéo arrive en cours d'appel.
        remoteRenderer.srcObject = null;
        remoteRenderer.srcObject = e.streams.first;
        _louder(e.streams.first);
        notifyListeners();
      }
    };
    final pc = _pc!;
    pc.onConnectionState = (s) {
      if (pc != _pc || !active) return; // appel précédent
      switch (s) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          _onConnected();
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          // Souvent une coupure d'une ou deux secondes qui se répare toute seule.
          _onLost(const Duration(seconds: 3));
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          _onLost(Duration.zero);
        default:
      }
    };
  }

  void _onConnected() {
    _giveUp?.cancel();
    _restart?.cancel();
    _restart = null;
    reconnecting = false;
    if (phase != CallPhase.connected) {
      phase = CallPhase.connected;
      connectedAt = DateTime.now();
      CallVolume.connected();
      // La tonalité d'attente a pu remettre la sortie du son par défaut : on réapplique le choix en cours.
      _setSpeaker(speakerOn);
    }
    notifyListeners();
  }

  void _startGiveUp() {
    _giveUp?.cancel();
    _giveUp = Timer(reconnectDuration, () => hangup(
        reason: connectedAt == null
            ? 'La connexion entre les deux téléphones n’a pas pu s’établir. Vérifie Internet des deux côtés.'
            : 'Connexion perdue'));
  }

  /// Réseau coupé (Wi-Fi vers 4G, zone faible…) : au lieu de raccrocher, l'appelant relance la recherche d'un
  /// chemin (« ICE restart ») jusqu'au retour du réseau. Un seul des deux le fait : jamais d'offres croisées.
  void _onLost(Duration wait) {
    if (!reconnecting) {
      reconnecting = true;
      if (phase == CallPhase.connected) _startGiveUp();
      onConnectionLost?.call();
      notifyListeners();
    } else if (wait > Duration.zero) {
      return;
    }
    if (_incoming) return;
    _restart?.cancel();
    _restart = Timer(wait, _restartIce);
  }

  Future<void> _restartIce() async {
    final pc = _pc;
    if (pc == null || !reconnecting) return;
    // Sans réponse (signal perdu, réseau pas encore revenu), on recommence.
    _restart = Timer(const Duration(seconds: 8), _restartIce);
    try {
      await pc.restartIce();
      final offer = await pc.createOffer({'mandatory': <String, dynamic>{}, 'optional': []});
      await pc.setLocalDescription(offer);
      if (pc != _pc) return;
      await send(peerId!, {'kind': 'reoffer', 'restart': true, 'callId': callId, 'seq': ++_offerSeq, 'sdp': offer.sdp, 'type': offer.type});
    } catch (e) {
      debugPrint('Reprise de l’appel : $e');
    }
  }

  Future<void> _remoteReady() async {
    _remoteSet = true;
    for (final c in _pendingCandidates) {
      await _pc?.addCandidate(c);
    }
    _pendingCandidates.clear();
  }

  Future<void> _cleanup(String reason) async {
    _ringTimeout?.cancel();
    _giveUp?.cancel();
    _restart?.cancel();
    reconnecting = false;
    if (phase != CallPhase.idle && peerId != null) {
      final answered = connectedAt != null;
      onFinished?.call(CallLogEntry(
        peerId: peerId!,
        peerName: peerName,
        video: video,
        incoming: _incoming,
        missed: _incoming && !answered && reason != 'Appel refusé',
        ts: (_startedAt ?? DateTime.now()).millisecondsSinceEpoch,
        durationSec: answered ? DateTime.now().difference(connectedAt!).inSeconds : 0,
        outcome: reason,
      ));
    }
    for (final t in _local?.getTracks() ?? <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _local?.dispose();
    await _pc?.close();
    _pc = null;
    _local = null;
    localRenderer.srcObject = null;
    remoteRenderer.srcObject = null;
    if (kIsWeb) {
      stopCallBoost();
      remoteRenderer.muted = false;
      _remoteStream = null;
      _webRouted = false;
    }
    await CallVolume.end();
    _audioNoteTimer?.cancel();
    audioNote = null;
    _pendingOffer = null;
    _pendingCandidates.clear();
    _remoteSet = false;
    connectedAt = null;
    reachNote = null;
    _peerReached = false;
    serverAnswered = false;
    _invite = null;
    _sentIce.clear();
    phase = CallPhase.idle;
    endReason = reason;
    notifyListeners();
  }
}
