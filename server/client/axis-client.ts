// Client de référence en Node.js : implémente le protocole de chiffrement de bout en bout
// décrit dans docs/PROTOCOLE.md. Il sert aux tests automatiques et de modèle pour l'app Flutter.
import {
  createCipheriv, createDecipheriv, createPrivateKey, createPublicKey, diffieHellman,
  generateKeyPairSync, hkdfSync, randomBytes, randomUUID, sign, verify, type KeyObject,
} from 'node:crypto';

const ED_SPKI = Buffer.from('302a300506032b6570032100', 'hex');
const X_SPKI = Buffer.from('302a300506032b656e032100', 'hex');
const b64 = (b: Uint8Array) => Buffer.from(b).toString('base64');
const unb64 = (s: string) => Buffer.from(s, 'base64');

const rawPublic = (k: KeyObject) => Buffer.from(k.export({ format: 'jwk' }).x!, 'base64url');
const edPub = (raw: Buffer) => createPublicKey({ key: Buffer.concat([ED_SPKI, raw]), format: 'der', type: 'spki' });
const xPub = (raw: Buffer) => createPublicKey({ key: Buffer.concat([X_SPKI, raw]), format: 'der', type: 'spki' });

// ---------- primitives ----------
export function aeadSeal(key: Buffer, plaintext: Buffer, aad?: Buffer) {
  const nonce = randomBytes(12);
  const c = createCipheriv('chacha20-poly1305', key, nonce, { authTagLength: 16 });
  if (aad) c.setAAD(aad, { plaintextLength: plaintext.length });
  const ct = Buffer.concat([c.update(plaintext), c.final(), c.getAuthTag()]);
  return { nonce, ct };
}

export function aeadOpen(key: Buffer, nonce: Buffer, ctWithTag: Buffer, aad?: Buffer) {
  const d = createDecipheriv('chacha20-poly1305', key, nonce, { authTagLength: 16 });
  const ct = ctWithTag.subarray(0, ctWithTag.length - 16);
  d.setAuthTag(ctWithTag.subarray(ctWithTag.length - 16));
  if (aad) d.setAAD(aad, { plaintextLength: ct.length });
  return Buffer.concat([d.update(ct), d.final()]);
}

const wrapKey = (shared: Buffer, ephPub: Buffer, recipientEncPub: Buffer, recipientId: string) =>
  Buffer.from(hkdfSync('sha256', shared, Buffer.concat([ephPub, recipientEncPub]), Buffer.from(`axis-wrap-v1|${recipientId}`), 32));

// ---------- identité ----------
export interface Identity { identity: { publicKey: KeyObject; privateKey: KeyObject }; enc: { publicKey: KeyObject; privateKey: KeyObject } }

export function newIdentity(): Identity {
  return { identity: generateKeyPairSync('ed25519'), enc: generateKeyPairSync('x25519') };
}

export function publicBundle(id: Identity) {
  const encRaw = rawPublic(id.enc.publicKey);
  return {
    identityKey: b64(rawPublic(id.identity.publicKey)),
    encKey: b64(encRaw),
    encSig: b64(sign(null, Buffer.concat([Buffer.from('axis-enc-key-v1:'), encRaw]), id.identity.privateKey)),
  };
}

export interface PeerKeys { id: string; identityKey: string; encKey: string; encSig: string }

export function verifyBundle(p: PeerKeys) {
  return verify(null, Buffer.concat([Buffer.from('axis-enc-key-v1:'), unb64(p.encKey)]), edPub(unb64(p.identityKey)), unb64(p.encSig));
}

// ---------- messages ----------
export interface Envelope { v: 1; id: string; conv: string; sender: string; eph: string; nonce: string; ct: string; sig: string; keys: Record<string, { n: string; k: string }> }

export function encryptMessage(me: Identity, senderId: string, convId: string, recipients: PeerKeys[], content: object): Envelope {
  const id = randomUUID();
  const contentKey = randomBytes(32);
  const body = aeadSeal(contentKey, Buffer.from(JSON.stringify(content)), Buffer.from(`axis-msg-v1|${id}|${convId}|${senderId}`));
  const eph = generateKeyPairSync('x25519');
  const ephRaw = rawPublic(eph.publicKey);
  const keys: Envelope['keys'] = {};
  for (const r of recipients) {
    if (!verifyBundle(r)) throw new Error(`clé de ${r.id} non signée correctement`);
    const rEnc = unb64(r.encKey);
    const shared = diffieHellman({ privateKey: eph.privateKey, publicKey: xPub(rEnc) });
    const wk = aeadSeal(wrapKey(shared, ephRaw, rEnc, r.id), contentKey, Buffer.from(`axis-wrap-v1|${id}`));
    keys[r.id] = { n: b64(wk.nonce), k: b64(wk.ct) };
  }
  const env = { v: 1 as const, id, conv: convId, sender: senderId, eph: b64(ephRaw), nonce: b64(body.nonce), ct: b64(body.ct), keys, sig: '' };
  env.sig = b64(sign(null, Buffer.from(`axis-sig-v1|${env.id}|${env.conv}|${env.sender}|${env.eph}|${env.nonce}|${env.ct}`), me.identity.privateKey));
  return env;
}

export function decryptMessage(me: Identity, myId: string, env: Envelope, sender: PeerKeys): any {
  const signed = Buffer.from(`axis-sig-v1|${env.id}|${env.conv}|${env.sender}|${env.eph}|${env.nonce}|${env.ct}`);
  if (env.sender !== sender.id || !verify(null, signed, edPub(unb64(sender.identityKey)), unb64(env.sig))) throw new Error('signature invalide');
  const k = env.keys[myId];
  if (!k) throw new Error('message non chiffré pour moi');
  const ephRaw = unb64(env.eph);
  const myEnc = rawPublic(me.enc.publicKey);
  const shared = diffieHellman({ privateKey: me.enc.privateKey, publicKey: xPub(ephRaw) });
  const contentKey = aeadOpen(wrapKey(shared, ephRaw, myEnc, myId), unb64(k.n), unb64(k.k), Buffer.from(`axis-wrap-v1|${env.id}`));
  return JSON.parse(aeadOpen(contentKey, unb64(env.nonce), unb64(env.ct), Buffer.from(`axis-msg-v1|${env.id}|${env.conv}|${env.sender}`)).toString());
}

// ---------- pièces jointes ----------
export function encryptFile(data: Buffer) {
  const key = randomBytes(32);
  const { nonce, ct } = aeadSeal(key, data);
  return { blob: ct, key: b64(key), nonce: b64(nonce) };
}
export const decryptFile = (blob: Buffer, key: string, nonce: string) => aeadOpen(unb64(key), unb64(nonce), blob);

// ---------- API ----------
export class AxisClient {
  token = '';
  userId = '';
  baseUrl: string;
  id: Identity;
  username: string;
  constructor(baseUrl: string, id: Identity = newIdentity(), username = '') {
    this.baseUrl = baseUrl; this.id = id; this.username = username;
  }

  async call(method: string, path: string, body?: unknown, raw?: Buffer): Promise<any> {
    const headers: Record<string, string> = {};
    if (this.token) headers.authorization = `Bearer ${this.token}`;
    if (raw) headers['content-type'] = 'application/octet-stream';
    else if (body !== undefined) headers['content-type'] = 'application/json';
    const res = await fetch(this.baseUrl + path, { method, headers, body: raw ? new Uint8Array(raw) : (body !== undefined ? JSON.stringify(body) : undefined) });
    if (path.startsWith('/api/blobs/') && method === 'GET' && res.ok) return Buffer.from(await res.arrayBuffer());
    const json = await res.json();
    if (!res.ok) throw Object.assign(new Error(json.error ?? res.statusText), { status: res.status });
    return json;
  }

  async register(invite: string, username: string) {
    this.username = username;
    const r = await this.call('POST', '/api/register', { invite, username, ...publicBundle(this.id) });
    this.userId = r.id;
    return r;
  }

  async login() {
    const { nonce } = await this.call('POST', '/api/auth/challenge', { username: this.username });
    const signature = b64(sign(null, Buffer.from('axis-login-v1:' + nonce), this.id.identity.privateKey));
    const r = await this.call('POST', '/api/auth/login', { username: this.username, nonce, signature });
    this.token = r.token;
    this.userId = r.user.id;
    return r;
  }

  async send(convId: string, content: object) {
    const conv = await this.call('GET', `/api/conversations/${convId}`);
    const recipients: PeerKeys[] = await Promise.all(
      conv.members.filter((m: any) => m.id !== this.userId).map((m: any) => this.call('GET', `/api/users/id/${m.id}`)),
    );
    const envelope = encryptMessage(this.id, this.userId, convId, recipients, content);
    return { envelope, result: await this.call('POST', '/api/messages', { envelope }) };
  }

  async inbox() {
    const events = await this.call('GET', '/api/events');
    const out: any[] = [];
    for (const e of events) {
      if (e.payload.kind === 'message') {
        const env = e.payload.envelope as Envelope;
        const sender = await this.call('GET', `/api/users/id/${env.sender}`);
        out.push({ from: sender.username, conv: env.conv, content: decryptMessage(this.id, this.userId, env, sender) });
      } else out.push(e.payload);
    }
    await this.call('POST', '/api/events/ack', { ids: events.map((e: any) => e.qid) });
    return out;
  }
}
