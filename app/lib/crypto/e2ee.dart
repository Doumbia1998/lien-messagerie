// Chiffrement de bout en bout d'Axis (protocole v1, voir docs/PROTOCOLE.md).
// Les clés privées ne quittent jamais l'appareil ; le serveur ne reçoit que des données chiffrées.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:uuid/uuid.dart';

final _ed = Ed25519();
final _x = X25519();
final _aead = Chacha20.poly1305Aead();
final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
final _rng = Random.secure();

String b64(List<int> b) => base64.encode(b);
Uint8List unb64(String s) => base64.decode(s);
Uint8List _utf8(String s) => Uint8List.fromList(utf8.encode(s));

Uint8List randomBytes(int n) => Uint8List.fromList(List<int>.generate(n, (_) => _rng.nextInt(256)));

class CryptoException implements Exception {
  final String message;
  CryptoException(this.message);
  @override
  String toString() => message;
}

/// Identité d'un appareil : une paire Ed25519 (signer) et une paire X25519 (déchiffrer).
class Identity {
  final SimpleKeyPair signing;
  final SimpleKeyPair encryption;
  final Uint8List signingSeed;
  final Uint8List encryptionSeed;
  Identity._(this.signing, this.encryption, this.signingSeed, this.encryptionSeed);

  static Future<Identity> generate() => fromSeeds(randomBytes(32), randomBytes(32));

  static Future<Identity> fromSeeds(Uint8List signingSeed, Uint8List encryptionSeed) async {
    final s = await _ed.newKeyPairFromSeed(signingSeed);
    final e = await _x.newKeyPairFromSeed(encryptionSeed);
    return Identity._(s, e, signingSeed, encryptionSeed);
  }

  Map<String, String> toJson() => {'sign': b64(signingSeed), 'enc': b64(encryptionSeed)};
  static Future<Identity> fromJson(Map<String, dynamic> j) => fromSeeds(unb64(j['sign']), unb64(j['enc']));

  Future<Uint8List> signingPublic() async => Uint8List.fromList((await signing.extractPublicKey()).bytes);
  Future<Uint8List> encryptionPublic() async => Uint8List.fromList((await encryption.extractPublicKey()).bytes);

  Future<String> sign(List<int> message) async => b64((await _ed.sign(message, keyPair: signing)).bytes);

  /// Clés publiques envoyées au serveur lors de l'inscription.
  Future<Map<String, String>> publicBundle() async {
    final encPub = await encryptionPublic();
    return {
      'identityKey': b64(await signingPublic()),
      'encKey': b64(encPub),
      'encSig': await sign([..._utf8('axis-enc-key-v1:'), ...encPub]),
    };
  }

  Future<String> signLogin(String nonce) => sign(_utf8('axis-login-v1:$nonce'));
}

/// Clés publiques d'un autre utilisateur, telles que publiées par le serveur.
class PeerKeys {
  final String id;
  final String username;
  final String identityKey;
  final String encKey;
  final String encSig;
  final String? displayName;
  PeerKeys({required this.id, required this.username, required this.identityKey, required this.encKey, required this.encSig, this.displayName});

  /// Nom à afficher : nom choisi, sinon nom d'utilisateur.
  String get name => displayName ?? username;

  factory PeerKeys.fromJson(Map<String, dynamic> j) => PeerKeys(
      id: j['id'],
      username: j['username'] ?? '',
      identityKey: j['identityKey'],
      encKey: j['encKey'],
      encSig: j['encSig'],
      displayName: j['displayName'] as String?);
}

Future<bool> _verify(String publicKeyB64, List<int> message, String signatureB64) async {
  try {
    final pub = SimplePublicKey(unb64(publicKeyB64), type: KeyPairType.ed25519);
    return await _ed.verify(message, signature: Signature(unb64(signatureB64), publicKey: pub));
  } catch (_) {
    return false;
  }
}

Future<bool> verifyBundle(PeerKeys p) => _verify(p.identityKey, [..._utf8('axis-enc-key-v1:'), ...unb64(p.encKey)], p.encSig);

/// Empreinte de sécurité : 12 groupes de 5 chiffres, identique sur les deux appareils.
/// La comparer de vive voix permet de détecter une substitution de clés par le serveur.
Future<String> safetyNumber(String identityKeyA, String identityKeyB) async {
  final keys = [identityKeyA, identityKeyB]..sort();
  final h = await Sha512().hash(_utf8('axis-safety-v1|${keys[0]}|${keys[1]}'));
  final groups = <String>[];
  for (var i = 0; i < 12; i++) {
    final b = h.bytes.sublist(i * 5, i * 5 + 5);
    final n = b.fold<int>(0, (acc, x) => (acc * 256 + x) % 100000);
    groups.add(n.toString().padLeft(5, '0'));
  }
  return groups.join(' ');
}

Future<(Uint8List nonce, Uint8List ct)> _seal(List<int> key, List<int> plaintext, [List<int> aad = const []]) async {
  final nonce = randomBytes(12);
  final box = await _aead.encrypt(plaintext, secretKey: SecretKey(key), nonce: nonce, aad: aad);
  return (nonce, Uint8List.fromList([...box.cipherText, ...box.mac.bytes]));
}

Future<Uint8List> _open(List<int> key, List<int> nonce, List<int> ctWithTag, [List<int> aad = const []]) async {
  if (ctWithTag.length < 16) throw CryptoException('données chiffrées tronquées');
  final box = SecretBox(ctWithTag.sublist(0, ctWithTag.length - 16), nonce: nonce, mac: Mac(ctWithTag.sublist(ctWithTag.length - 16)));
  try {
    return Uint8List.fromList(await _aead.decrypt(box, secretKey: SecretKey(key), aad: aad));
  } on SecretBoxAuthenticationError {
    throw CryptoException('déchiffrement impossible (données modifiées ou mauvaise clé)');
  }
}

Future<List<int>> _wrapKey(List<int> shared, List<int> ephPub, List<int> recipientEncPub, String recipientId) async {
  final k = await _hkdf.deriveKey(secretKey: SecretKey(shared), nonce: [...ephPub, ...recipientEncPub], info: _utf8('axis-wrap-v1|$recipientId'));
  return k.extractBytes();
}

String _sigInput(Map<String, dynamic> e) => 'axis-sig-v1|${e['id']}|${e['conv']}|${e['sender']}|${e['eph']}|${e['nonce']}|${e['ct']}';

/// Chiffre un contenu (texte, fichier...) pour chaque destinataire et signe l'enveloppe.
Future<Map<String, dynamic>> encryptMessage(Identity me, String senderId, String convId, List<PeerKeys> recipients, Map<String, dynamic> content) async {
  final id = const Uuid().v4();
  final contentKey = randomBytes(32);
  final (nonce, ct) = await _seal(contentKey, _utf8(jsonEncode(content)), _utf8('axis-msg-v1|$id|$convId|$senderId'));
  final eph = await _x.newKeyPair();
  final ephPub = (await eph.extractPublicKey()).bytes;
  final keys = <String, dynamic>{};
  for (final r in recipients) {
    if (!await verifyBundle(r)) throw CryptoException('la clé de ${r.username} n’est pas signée correctement');
    final rEnc = unb64(r.encKey);
    final shared = await _x.sharedSecretKey(keyPair: eph, remotePublicKey: SimplePublicKey(rEnc, type: KeyPairType.x25519));
    final wk = await _wrapKey(await shared.extractBytes(), ephPub, rEnc, r.id);
    final (n, k) = await _seal(wk, contentKey, _utf8('axis-wrap-v1|$id'));
    keys[r.id] = {'n': b64(n), 'k': b64(k)};
  }
  final env = <String, dynamic>{'v': 1, 'id': id, 'conv': convId, 'sender': senderId, 'eph': b64(ephPub), 'nonce': b64(nonce), 'ct': b64(ct), 'keys': keys};
  env['sig'] = await me.sign(_utf8(_sigInput(env)));
  return env;
}

/// Vérifie la signature de l'expéditeur puis déchiffre l'enveloppe.
Future<Map<String, dynamic>> decryptMessage(Identity me, String myId, Map<String, dynamic> env, PeerKeys sender) async {
  if (env['sender'] != sender.id || !await _verify(sender.identityKey, _utf8(_sigInput(env)), env['sig'])) {
    throw CryptoException('signature invalide : message rejeté');
  }
  final k = (env['keys'] as Map)[myId];
  if (k == null) throw CryptoException('message non chiffré pour cet appareil');
  final ephPub = unb64(env['eph']);
  final shared = await _x.sharedSecretKey(keyPair: me.encryption, remotePublicKey: SimplePublicKey(ephPub, type: KeyPairType.x25519));
  final wk = await _wrapKey(await shared.extractBytes(), ephPub, await me.encryptionPublic(), myId);
  final contentKey = await _open(wk, unb64(k['n']), unb64(k['k']), _utf8('axis-wrap-v1|${env['id']}'));
  final plain = await _open(contentKey, unb64(env['nonce']), unb64(env['ct']), _utf8('axis-msg-v1|${env['id']}|${env['conv']}|${env['sender']}'));
  return jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
}

/// Chiffre une pièce jointe avec une clé à usage unique (envoyée ensuite dans le message chiffré).
/// Le chiffrement se fait dans un fil séparé (isolate) : l'écran ne se fige pas pendant une grosse photo.
Future<({Uint8List blob, String key, String nonce})> encryptFile(List<int> data) async {
  final key = randomBytes(32);
  final nonce = randomBytes(12);
  final ct = await compute(_sealFileJob, <Object>[key, nonce, data]);
  return (blob: ct, key: b64(key), nonce: b64(nonce));
}

Future<Uint8List> _sealFileJob(List<Object> a) async {
  final box = await _aead.encrypt(a[2] as List<int>, secretKey: SecretKey(a[0] as List<int>), nonce: a[1] as List<int>);
  final out = Uint8List(box.cipherText.length + 16)
    ..setAll(0, box.cipherText)
    ..setAll(box.cipherText.length, box.mac.bytes);
  return out;
}

/// Déchiffrement d'une pièce jointe, lui aussi hors du fil principal.
Future<Uint8List> decryptFile(List<int> blob, String key, String nonce) =>
    compute(_openFileJob, <Object>[unb64(key), unb64(nonce), blob]);

Future<Uint8List> _openFileJob(List<Object> a) => _open(a[0] as List<int>, a[1] as List<int>, a[2] as List<int>);

// ---------- sauvegarde des clés protégée par mot de passe ----------
// Mot de passe → PBKDF2-HMAC-SHA256 (512 bits) → 32 octets pour chiffrer la sauvegarde
// + 32 octets « auth » envoyés au serveur pour prouver qu'on connaît le mot de passe.
// Le serveur ne garde que l'empreinte de « auth » : il ne peut pas déchiffrer la sauvegarde.
const backupIterations = 210000;

Future<List<int>> _pbkdf2(List<Object> args) async {
  final kdf = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: args[2] as int, bits: 512);
  return (await kdf.deriveKeyFromPassword(password: args[0] as String, nonce: args[1] as List<int>)).extractBytes();
}

Future<(Uint8List enc, String auth)> _backupKeys(String password, List<int> salt, int iterations) async {
  // Calcul lourd (~1-3 s) : dans un isolat séparé pour ne pas figer l'écran (sur le web, WebCrypto).
  final k = await compute(_pbkdf2, <Object>[password, salt, iterations]);
  return (Uint8List.fromList(k.sublist(0, 32)), base64Url.encode(k.sublist(32)).replaceAll('=', ''));
}

/// Prépare la sauvegarde chiffrée à envoyer au serveur (PUT /api/me/backup).
Future<Map<String, dynamic>> createKeyBackup(Identity id, String userId, String username, String password) async {
  final salt = randomBytes(16);
  final (key, auth) = await _backupKeys(password, salt, backupIterations);
  final plain = _utf8(jsonEncode({...id.toJson(), 'userId': userId, 'username': username}));
  final (nonce, ct) = await _seal(key, plain, _utf8('axis-backup-v1|$userId'));
  return {'kdf': 'pbkdf2-sha256', 'iter': backupIterations, 'salt': b64(salt), 'nonce': b64(nonce), 'ct': b64(ct), 'auth': auth};
}

/// Calcule la preuve « auth » à partir des paramètres publics de la sauvegarde.
Future<(Uint8List enc, String auth)> backupKeysFor(String password, Map<String, dynamic> params) =>
    _backupKeys(password, unb64(params['salt']), params['iter'] as int);

/// Déchiffre la sauvegarde récupérée et renvoie l'identité.
Future<Identity> openKeyBackup(Uint8List key, Map<String, dynamic> backup) async {
  final plain = await _open(key, unb64(backup['nonce']), unb64(backup['ct']), _utf8('axis-backup-v1|${backup['userId']}'));
  return Identity.fromJson(jsonDecode(utf8.decode(plain)) as Map<String, dynamic>);
}

// ---------- sauvegarde des discussions ----------
// Clé tirée des clés secrètes du compte (elles-mêmes protégées par le mot de passe de reconnexion) :
// seul le titulaire du compte peut relire sa sauvegarde, le serveur ne voit que des octets chiffrés.
Future<List<int>> _historyKey(Identity me, String userId) async {
  final k = await _hkdf.deriveKey(
    secretKey: SecretKey([...me.signingSeed, ...me.encryptionSeed]),
    nonce: _utf8('axis-history-salt-v1'),
    info: _utf8('axis-history-v1|$userId'),
  );
  return k.extractBytes();
}

/// Format : « AXH1 » + nonce (12 octets) + données chiffrées (ChaCha20-Poly1305).
Future<Uint8List> sealHistory(Identity me, String userId, List<int> data) async {
  final (nonce, ct) = await _seal(await _historyKey(me, userId), data, _utf8('axis-history-v1|$userId'));
  return Uint8List.fromList([..._utf8('AXH1'), ...nonce, ...ct]);
}

Future<Uint8List> openHistory(Identity me, String userId, List<int> blob) async {
  if (blob.length < 32 || utf8.decode(blob.sublist(0, 4), allowMalformed: true) != 'AXH1') throw CryptoException('sauvegarde illisible');
  return _open(await _historyKey(me, userId), blob.sublist(4, 16), blob.sublist(16), _utf8('axis-history-v1|$userId'));
}
