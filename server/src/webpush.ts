import { createECDH, createCipheriv, createPrivateKey, createSign, hkdfSync, randomBytes } from 'node:crypto';

/// Notifications « Web Push » pour la version web (iPhone avec Axis Free sur l'écran d'accueil, navigateurs).
/// Aucun compte Firebase n'est nécessaire : le serveur signe lui-même ses envois (clés VAPID générées
/// une fois et gardées dans la base). Le contenu envoyé est seulement le type de réveil (appel, message…),
/// chiffré pour le navigateur (RFC 8291) : Apple, Google ou Mozilla ne voient rien.

export interface VapidKeys { publicKey: string; privateKey: string } // base64url : point non compressé (65 o), scalaire (32 o)
export interface WebSubscription { endpoint: string; keys: { p256dh: string; auth: string } }

const b64u = (b: Buffer | Uint8Array | string) => Buffer.from(b).toString('base64url');
const unb64u = (s: string) => Buffer.from(s.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''), 'base64url');

export function generateVapidKeys(): VapidKeys {
  const ecdh = createECDH('prime256v1');
  ecdh.generateKeys();
  return { publicKey: b64u(ecdh.getPublicKey()), privateKey: b64u(ecdh.getPrivateKey()) };
}

/// Abonnement envoyé par le navigateur (JSON de PushSubscription), vérifié.
export function parseSubscription(token: string): WebSubscription | null {
  try {
    const s = JSON.parse(token);
    const url = new URL(s?.endpoint);
    if (url.protocol !== 'https:') return null;
    if (unb64u(s.keys.p256dh).length !== 65 || unb64u(s.keys.auth).length < 16) return null;
    return { endpoint: url.href, keys: { p256dh: s.keys.p256dh, auth: s.keys.auth } };
  } catch {
    return null;
  }
}

/// Chiffrement « aes128gcm » du contenu pour un abonnement (RFC 8291 + RFC 8188, un seul enregistrement).
export function encryptPayload(sub: WebSubscription, payload: Buffer, salt = randomBytes(16)) {
  const local = createECDH('prime256v1');
  local.generateKeys();
  const uaPublic = unb64u(sub.keys.p256dh);
  const auth = unb64u(sub.keys.auth);
  const asPublic = local.getPublicKey();
  const shared = local.computeSecret(uaPublic);
  const keyInfo = Buffer.concat([Buffer.from('WebPush: info\0'), uaPublic, asPublic]);
  const ikm = Buffer.from(hkdfSync('sha256', shared, auth, keyInfo, 32));
  const cek = Buffer.from(hkdfSync('sha256', ikm, salt, Buffer.from('Content-Encoding: aes128gcm\0'), 16));
  const nonce = Buffer.from(hkdfSync('sha256', ikm, salt, Buffer.from('Content-Encoding: nonce\0'), 12));
  const cipher = createCipheriv('aes-128-gcm', cek, nonce);
  const ct = Buffer.concat([cipher.update(Buffer.concat([payload, Buffer.from([2])])), cipher.final(), cipher.getAuthTag()]);
  const rs = Buffer.alloc(4);
  rs.writeUInt32BE(4096);
  return Buffer.concat([salt, rs, Buffer.from([asPublic.length]), asPublic, ct]);
}

/// Jeton VAPID (JWT ES256) pour le service de notifications de l'abonnement.
export function vapidAuthorization(endpoint: string, keys: VapidKeys, subject: string, expSeconds = 12 * 3600) {
  const pub = unb64u(keys.publicKey);
  const jwk = { kty: 'EC', crv: 'P-256', x: b64u(pub.subarray(1, 33)), y: b64u(pub.subarray(33, 65)), d: keys.privateKey };
  const key = createPrivateKey({ key: jwk, format: 'jwk' });
  const header = b64u(JSON.stringify({ typ: 'JWT', alg: 'ES256' }));
  const claims = b64u(JSON.stringify({ aud: new URL(endpoint).origin, exp: Math.floor(Date.now() / 1000) + expSeconds, sub: subject }));
  const sig = createSign('SHA256').update(`${header}.${claims}`).sign({ key, dsaEncoding: 'ieee-p1363' });
  return `vapid t=${header}.${claims}.${b64u(sig)}, k=${keys.publicKey}`;
}

export class WebPushSender {
  lastError: string | null = null;
  keys: VapidKeys;
  subject: () => string;
  doFetch: typeof fetch;
  constructor(keys: VapidKeys, subject: () => string, doFetch: typeof fetch = fetch) {
    this.keys = keys;
    this.subject = subject;
    this.doFetch = doFetch;
  }

  async send(token: string, data: Record<string, string>, opts: { ttlSeconds?: number } = {}): Promise<'ok' | 'invalid' | 'error'> {
    const sub = parseSubscription(token);
    if (!sub) return 'invalid';
    try {
      const r = await this.doFetch(sub.endpoint, {
        method: 'POST',
        headers: {
          authorization: vapidAuthorization(sub.endpoint, this.keys, this.subject()),
          'content-encoding': 'aes128gcm',
          'content-type': 'application/octet-stream',
          ttl: String(opts.ttlSeconds ?? 3600),
          urgency: 'high',
        },
        body: encryptPayload(sub, Buffer.from(JSON.stringify(data))),
      });
      if (r.ok) return 'ok';
      if (r.status === 404 || r.status === 410) return 'invalid'; // abonnement expiré ou retiré
      this.lastError = `notification web refusée (${r.status} ${(await r.text().catch(() => '')).slice(0, 200)})`;
      return 'error';
    } catch (e) {
      this.lastError = `service de notification web injoignable : ${(e as Error).message}`;
      return 'error';
    }
  }
}
