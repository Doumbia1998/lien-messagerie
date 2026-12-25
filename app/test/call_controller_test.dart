import 'package:axis/state/call_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Téléphone simulé : WebRTC et la partie Android (axis/audio) répondent sans vrai micro ni réseau.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const codec = StandardMethodCodec();
  late List<MethodCall> audio;
  late List<Map<String, dynamic>> sent;
  late bool speakerWorks;
  late CallController calls;

  setUp(() {
    audio = [];
    sent = [];
    speakerWorks = true;
    messenger.setMockMethodCallHandler(const MethodChannel('axis/audio'), (call) async {
      audio.add(call);
      if (call.method == 'callSpeaker') return speakerWorks && call.arguments['on'] == true;
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async => switch (call.method) {
          'createVideoRenderer' => {'textureId': 1},
          'getUserMedia' => {
              'streamId': 's',
              'audioTracks': [
                {'id': 'a', 'label': 'micro', 'kind': 'audio', 'enabled': true}
              ],
              'videoTracks': [],
            },
          'createPeerConnection' => {'peerConnectionId': 'pc'},
          'addTrack' => {
              'senderId': 'x',
              'ownsTrack': true,
              'track': {'id': 'a', 'label': 'micro', 'kind': 'audio', 'enabled': true},
              'rtpParameters': {'transactionId': '', 'encodings': [], 'headerExtensions': [], 'codecs': [], 'rtcp': {'cname': '', 'reducedSize': true}},
            },
          'createOffer' => {'sdp': 'offre', 'type': 'offer'},
          'createAnswer' => {'sdp': 'réponse', 'type': 'answer'},
          _ => null,
        });
    for (final name in ['FlutterWebRTC.Event', 'FlutterWebRTC/Texture1', 'FlutterWebRTC/peerConnectionEventpc']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    calls = CallController(send: (_, m) async => sent.add(m), iceServers: () async => []);
  });

  Future<void> network(String state) => messenger.handlePlatformMessage('FlutterWebRTC/peerConnectionEventpc',
      codec.encodeSuccessEnvelope({'event': 'peerConnectionState', 'state': state}), (_) {});

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 30; i++) {
      await t.pump();
    }
  }

  Future<void> incoming(WidgetTester t) async {
    calls.onSignal('awa', 'Awa', {'kind': 'invite', 'callId': 'c1', 'video': false, 'sdp': 'offre', 'type': 'offer'});
    await settle(t);
    calls.accept();
    await settle(t);
    await network('connected');
    await settle(t);
    expect(calls.phase, CallPhase.connected);
  }

  Future<void> outgoing(WidgetTester t) async {
    calls.startCall(peerId: 'awa', peerName: 'Awa', video: false);
    await settle(t);
    calls.onSignal('awa', 'Awa', {'kind': 'answer', 'callId': calls.callId, 'sdp': 'réponse', 'type': 'answer'});
    await settle(t);
    await network('connected');
    await settle(t);
    expect(calls.phase, CallPhase.connected);
  }

  Future<void> finish(WidgetTester t) async {
    calls.hangup();
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    expect(calls.phase, CallPhase.idle);
    expect(audio.any((c) => c.method == 'callEnd'), isTrue);
  }

  testWidgets('un appel décroché n’est pas coupé quand le délai de sonnerie est passé', (t) async {
    await incoming(t);
    await t.pump(const Duration(minutes: 10));
    expect(calls.phase, CallPhase.connected);
    await finish(t);
  });

  testWidgets('réseau perdu : l’appelant rétablit la connexion sans raccrocher', (t) async {
    await outgoing(t);
    await network('failed');
    await settle(t);
    await t.pump(const Duration(milliseconds: 10));
    await settle(t);
    expect(calls.phase, CallPhase.connected);
    expect(calls.reconnecting, isTrue);
    expect(sent.last['kind'], 'reoffer');
    expect(sent.last['restart'], isTrue);
    await network('connected');
    await settle(t);
    expect(calls.reconnecting, isFalse);
    await t.pump(const Duration(minutes: 2));
    expect(calls.phase, CallPhase.connected);
    await finish(t);
  });

  testWidgets('réseau perdu pour de bon : l’appel finit par s’arrêter', (t) async {
    await incoming(t);
    await network('failed');
    await settle(t);
    await t.pump(CallController.reconnectDuration);
    await settle(t);
    expect(calls.phase, CallPhase.idle);
    expect(calls.endReason, 'Connexion perdue');
  });

  testWidgets('un refus venu d’un autre appareil ne coupe pas un appel en cours', (t) async {
    await outgoing(t);
    await calls.onSignal('awa', 'Awa', {'kind': 'reject', 'callId': calls.callId, 'reason': 'declined'});
    expect(calls.phase, CallPhase.connected);
    await finish(t);
  });

  testWidgets('le bouton Haut-parleur change vraiment la sortie du son', (t) async {
    await outgoing(t);
    expect(calls.speakerOn, isFalse); // appel audio : écouteur
    calls.toggleSpeaker();
    await settle(t);
    final c = audio.lastWhere((c) => c.method == 'callSpeaker');
    expect(c.arguments, {'on': true, 'auto': false});
    expect(calls.speakerOn, isTrue);
    calls.toggleSpeaker();
    await settle(t);
    expect(calls.speakerOn, isFalse);
    speakerWorks = false; // le téléphone refuse : le bouton ne doit pas s'allumer pour rien
    calls.toggleSpeaker();
    await settle(t);
    expect(calls.speakerOn, isFalse);
    await finish(t);
  });
}
