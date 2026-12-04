import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:axis/crypto/e2ee.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _seed(String s) => base64Url.decode(base64Url.normalize(s));

void main() {
  test('chiffrement puis déchiffrement entre deux appareils Dart', () async {
    final alice = await Identity.generate();
    final bob = await Identity.generate();
    final bobKeys = PeerKeys.fromJson({'id': 'bob', 'username': 'bob', ...await bob.publicBundle()});
    final aliceKeys = PeerKeys.fromJson({'id': 'alice', 'username': 'alice', ...await alice.publicBundle()});
    expect(await verifyBundle(bobKeys), isTrue);

    final env = await encryptMessage(alice, 'alice', 'c1', [bobKeys], {'type': 'text', 'text': 'salut'});
    expect(jsonEncode(env).contains('salut'), isFalse);
    final out = await decryptMessage(bob, 'bob', env, aliceKeys);
    expect(out['text'], 'salut');

    // Message modifié : rejeté
    final tampered = Map<String, dynamic>.from(env)..['ct'] = b64(randomBytes(40));
    expect(() => decryptMessage(bob, 'bob', tampered, aliceKeys), throwsA(isA<CryptoException>()));

    // Une identité restaurée depuis le stockage déchiffre toujours
    final restored = await Identity.fromJson(bob.toJson());
    expect((await decryptMessage(restored, 'bob', env, aliceKeys))['text'], 'salut');

    expect(await safetyNumber(aliceKeys.identityKey, bobKeys.identityKey), await safetyNumber(bobKeys.identityKey, aliceKeys.identityKey));
  });

  test('pièce jointe chiffrée', () async {
    final data = utf8.encode('photo' * 1000);
    final enc = await encryptFile(data);
    expect(await decryptFile(enc.blob, enc.key, enc.nonce), data);
  });

  test('interopérabilité avec le serveur / client Node', () async {
    final path = Platform.environment['AXIS_INTEROP_FILE'];
    if (path == null) return markTestSkipped('AXIS_INTEROP_FILE non défini');
    final f = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    final a = f['alice'], b = f['bob'];
    final bob = await Identity.fromSeeds(_seed(b['sign']), _seed(b['enc']));
    expect((await bob.publicBundle())['encKey'], b['encKey'], reason: 'mêmes clés publiques que Node');
    final aliceKeys = PeerKeys.fromJson(a);
    final out = await decryptMessage(bob, b['id'], Map<String, dynamic>.from(f['envelope']), aliceKeys);
    expect(out['text'], 'Bonjour depuis Node 🔐');

    f['fromDart'] = await encryptMessage(bob, b['id'], 'conv-0001', [aliceKeys], {'type': 'text', 'text': 'Réponse depuis Dart ✅'});
    File(path).writeAsStringSync(jsonEncode(f));
  });
}
