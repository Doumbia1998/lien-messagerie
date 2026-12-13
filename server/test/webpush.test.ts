import { test, after, before } from 'node:test';
import assert from 'node:assert/strict';
import { createDecipheriv, createECDH, createPublicKey, createVerify, hkdfSync, randomBytes } from 'node:crypto';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import WebSocket from 'ws';
import { buildApp } from '../src/app.ts';
import { generateVapidKeys, WebPushSender } from '../src/webpush.ts';
import { AxisClient } from '../client/axis-client.ts';

// Côté navigateur (comme Safari) : clés de l'abonnement et déchiffrement selon RFC 8291.
function browser() {
  const ua = createECDH('prime256v1');
  ua.generateKeys();
  const auth = randomBytes(16);
  const sub = { endpoint: 'https://web.push.apple.com/QGuQyavXutnMH', keys: { p256dh: ua.getPublicKey().toString('base64url'), auth: auth.toString('base64url') } };
  const decrypt = (body: Buffer) => {
    const salt = body.subarray(0, 16);
    const idlen = body[20];
    const asPublic = body.subarray(21, 21 + idlen);
    const ct = body.subarray(21 + idlen);
    const shared = ua.computeSecret(asPublic);
    const ikm = Buffer.from(hkdfSync('sha256', shared, auth, Buffer.concat([Buffer.from('WebPush: info\0'), ua.getPublicKey(), asPublic]), 32));
    const cek = Buffer.from(hkdfSync('sha256', ikm, salt, Buffer.from('Content-Encoding: aes128gcm\0'), 16));
    const nonce = Buffer.from(hkdfSync('sha256', ikm, salt, Buffer.from('Content-Encoding: nonce\0'), 12));
    const d = createDecipheriv('aes-128-gcm', cek, nonce);
    d.setAuthTag(ct.subarray(ct.length - 16));
    const plain = Buffer.concat([d.update(ct.subarray(0, ct.length - 16)), d.final()]);
    assert.equal(plain[plain.length - 1], 2, 'délimiteur du dernier enregistrement');
    return JSON.parse(plain.subarray(0, -1).toString());
  };
  return { sub, decrypt };
}

test('Web Push : contenu chiffré pour le navigateur, jeton VAPID signé et valide', async () => {
  const keys = generateVapidKeys();
  const b = browser();
  let req: { url: string; init: RequestInit } | null = null;
  const sender = new WebPushSender(keys, () => 'https://chat.exemple.com', (async (url: string, init: RequestInit) => {
    req = { url, init };
    return new Response(null, { status: 201 });
  }) as any);
  assert.equal(await sender.send(JSON.stringify(b.sub), { type: 'call' }, { ttlSeconds: 45 }), 'ok');
  const h = req!.init.headers as Record<string, string>;
  assert.equal(req!.url, b.sub.endpoint);
  assert.equal(h['content-encoding'], 'aes128gcm');
  assert.equal(h.ttl, '45');
  assert.deepEqual(b.decrypt(req!.init.body as Buffer), { type: 'call' });
  // JWT VAPID : bon destinataire, signé par la clé annoncée.
  const m = /^vapid t=([^.]+)\.([^.]+)\.([^,]+), k=(.+)$/.exec(h.authorization)!;
  assert.equal(m[4], keys.publicKey);
  const claims = JSON.parse(Buffer.from(m[2], 'base64url').toString());
  assert.equal(claims.aud, 'https://web.push.apple.com');
  assert.equal(claims.sub, 'https://chat.exemple.com');
  const pub = Buffer.from(keys.publicKey, 'base64url');
  const key = createPublicKey({ key: { kty: 'EC', crv: 'P-256', x: pub.subarray(1, 33).toString('base64url'), y: pub.subarray(33).toString('base64url') }, format: 'jwk' });
  assert.ok(createVerify('SHA256').update(`${m[1]}.${m[2]}`).verify({ key, dsaEncoding: 'ieee-p1363' }, Buffer.from(m[3], 'base64url')));
  // Abonnement retiré par l'utilisateur : oublié.
  const gone = new WebPushSender(keys, () => 'x', (async () => new Response(null, { status: 410 })) as any);
  assert.equal(await gone.send(JSON.stringify(b.sub), { type: 'message' }), 'invalid');
  assert.equal(await gone.send('{"endpoint":"http://pas-https"}', { type: 'message' }), 'invalid');
});

const ADMIN = 'secret-du-proprietaire-123456';
const webSent: { token: string; data: Record<string, string> }[] = [];
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';
before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-webpush-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN, probeMs: 300,
    webPush: { async send(token, data) { webSent.push({ token, data }); return 'ok'; } } });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('iPhone (version web) : abonné aux notifications, appel et message le réveillent même sans Firebase', async () => {
  const user = async (name: string) => {
    const r = await fetch(base + '/api/admin/invites', { method: 'POST', headers: { authorization: `Bearer ${ADMIN}` } });
    const c = new AxisClient(base);
    await c.register((await r.json()).code, name);
    await c.login();
    return c;
  };
  const a = await user('amadou');
  const b = await user('bineta');
  const conv = await a.call('POST', '/api/conversations', { type: 'direct', peer: 'bineta' });
  const key = await b.call('GET', '/api/push/web-key');
  assert.equal(Buffer.from(key.publicKey, 'base64url').length, 65);
  // Abonnement mal formé refusé.
  await assert.rejects(b.call('PUT', '/api/me/push', { token: 'n-importe-quoi-0123456789', platform: 'web' }));
  const sub = JSON.stringify(browser().sub);
  await b.call('PUT', '/api/me/push', { token: sub, platform: 'web' });
  const ws = new WebSocket(base.replace('http', 'ws') + `/api/ws?token=${a.token}`);
  const frames: any[] = [];
  ws.on('message', (m) => frames.push(JSON.parse(String(m))));
  await new Promise((r) => ws.once('open', r));
  ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: true, data: { n: 1 } }));
  await new Promise((r) => setTimeout(r, 100));
  assert.deepEqual(webSent.map((s) => [s.token, s.data.type]), [[sub, 'call']]);
  assert.ok(frames.some((f) => f.type === 'signal-pushed'));
  webSent.length = 0;
  await a.send(conv.id, { type: 'text', text: 'coucou' });
  await new Promise((r) => setTimeout(r, 100));
  assert.deepEqual(webSent.map((s) => s.data.type), ['message']);
  ws.close();
});
