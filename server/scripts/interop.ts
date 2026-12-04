// Vérifie que l'app Flutter et le client de référence Node parlent exactement le même protocole.
//   node scripts/interop.ts make   <fichier>  : écrit un message chiffré Node -> Dart
//   node scripts/interop.ts check  <fichier>  : déchiffre le message écrit par Dart
import { readFileSync, writeFileSync } from 'node:fs';
import { createPrivateKey, createPublicKey } from 'node:crypto';
import { decryptMessage, encryptMessage, newIdentity, publicBundle, type Identity } from '../client/axis-client.ts';

const seed = (k: any) => k.export({ format: 'jwk' }).d as string;
const fromSeeds = (s: string, e: string): Identity => {
  const priv = (crv: string, d: string) => createPrivateKey({ key: { kty: 'OKP', crv, d, x: '' } as any, format: 'jwk' });
  const sk = priv('Ed25519', s), ek = priv('X25519', e);
  return { identity: { privateKey: sk, publicKey: createPublicKey(sk) }, enc: { privateKey: ek, publicKey: createPublicKey(ek) } };
};

const [mode, file] = process.argv.slice(2);
if (mode === 'make') {
  const alice = newIdentity(), bob = newIdentity();
  const bobKeys = { id: 'bob-id-0001', ...publicBundle(bob) };
  const env = encryptMessage(alice, 'alice-id-0001', 'conv-0001', [bobKeys], { type: 'text', text: 'Bonjour depuis Node 🔐' });
  writeFileSync(file, JSON.stringify({
    alice: { id: 'alice-id-0001', sign: seed(alice.identity.privateKey), enc: seed(alice.enc.privateKey), ...publicBundle(alice) },
    bob: { id: 'bob-id-0001', sign: seed(bob.identity.privateKey), enc: seed(bob.enc.privateKey), ...publicBundle(bob) },
    envelope: env,
  }, null, 2));
} else {
  const f = JSON.parse(readFileSync(file, 'utf8'));
  const a = f.alice;
  const alice = fromSeeds(a.sign, a.enc);
  const out = decryptMessage(alice, a.id, f.fromDart, { id: f.bob.id, identityKey: f.bob.identityKey, encKey: f.bob.encKey, encSig: f.bob.encSig });
  if (out.text !== 'Réponse depuis Dart ✅') throw new Error('contenu inattendu');
  console.log('INTEROP OK :', out.text);
}
