import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import WebSocket from 'ws';
import { buildApp } from '../src/app.ts';
import type { PushSender } from '../src/push.ts';
import { AxisClient } from '../client/axis-client.ts';

const ADMIN = 'secret-du-proprietaire-123456';
const sent: { token: string; data: Record<string, string> }[] = [];
const fake: PushSender = {
  async send(token, data) {
    sent.push({ token, data });
    return token.startsWith('perime') ? 'invalid' : 'ok';
  },
};
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';

async function user(name: string) {
  const r = await fetch(base + '/api/admin/invites', { method: 'POST', headers: { authorization: `Bearer ${ADMIN}` } });
  const c = new AxisClient(base);
  await c.register((await r.json()).code, name);
  await c.login();
  return c;
}
const open = async (c: AxisClient, frozen = false) => {
  // frozen : téléphone gelé par Android, la connexion reste ouverte mais ne répond plus.
  const ws = new WebSocket(base.replace('http', 'ws') + `/api/ws?token=${c.token}`, { autoPong: !frozen });
  const frames: any[] = [];
  ws.on('message', (m) => frames.push(JSON.parse(String(m))));
  await new Promise((r) => ws.once('open', r));
  return { ws, frames };
};
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-push-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN, push: fake, probeMs: 300 });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('appli fermée : réveil sans contenu pour un message, jetons périmés supprimés', async () => {
  const alice = await user('alice');
  const bob = await user('bob');
  await bob.call('PUT', '/api/me/push', { token: 'jeton-bob-0123456789abcdef', platform: 'android' });
  await bob.call('PUT', '/api/me/push', { token: 'perime-0123456789abcdefgh', platform: 'android' });
  const conv = await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'bob' });
  sent.length = 0;
  await alice.send(conv.id, { type: 'text', text: 'secret' });
  await wait(50);
  assert.deepEqual(sent.map((s) => s.data), [{ type: 'message' }, { type: 'message' }]);
  assert.ok(!JSON.stringify(sent).includes('secret'));
  // Rafale : un seul réveil ; le jeton périmé a été retiré.
  sent.length = 0;
  await alice.send(conv.id, { type: 'text', text: 'deux' });
  await wait(50);
  assert.equal(sent.length, 0);
  // Appli ouverte : pas de réveil.
  const { ws } = await open(bob);
  await wait(5100);
  await alice.send(conv.id, { type: 'text', text: 'trois' });
  await wait(50);
  assert.equal(sent.length, 0);
  ws.close();
  await wait(50);
  await alice.send(conv.id, { type: 'text', text: 'quatre' });
  await wait(50);
  assert.deepEqual(sent.map((s) => s.token), ['jeton-bob-0123456789abcdef']);
  // Déconnexion : le jeton de cette session est oublié.
  await bob.call('POST', '/api/auth/logout');
  await bob.login();
  sent.length = 0;
  await wait(5100);
  await alice.send(conv.id, { type: 'text', text: 'cinq' });
  await wait(50);
  assert.equal(sent.length, 0);
});

test('appel vers une appli fermée : sonnerie réveillée, signaux gardés puis livrés', async () => {
  const a = await user('awa');
  const b = await user('binta');
  await a.call('POST', '/api/conversations', { type: 'direct', peer: 'binta' });
  await b.call('PUT', '/api/me/push', { token: 'jeton-binta-0123456789abc', platform: 'android' });
  const caller = await open(a);
  sent.length = 0;
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: true, data: { n: 1 } }));
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: false, data: { n: 2 } }));
  await wait(100);
  assert.deepEqual(sent.map((s) => s.data), [{ type: 'call' }]);
  assert.ok(caller.frames.some((f) => f.type === 'signal-pushed'));
  assert.ok(!caller.frames.some((f) => f.type === 'signal-offline'));
  const callee = await open(b);
  await wait(100);
  assert.deepEqual(callee.frames.filter((f) => f.type === 'signal').map((f) => f.data.n), [1, 2]);
  caller.ws.close(); callee.ws.close();
});

test('appelé sans téléphone inscrit : l’appelant garde la sonnerie et l’appel arrive dès l’ouverture', async () => {
  const a = await user('adama');
  const b = await user('bakary');
  await a.call('POST', '/api/conversations', { type: 'direct', peer: 'bakary' });
  const caller = await open(a);
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: true, data: { n: 1 } }));
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: false, data: { n: 2 } }));
  await wait(100);
  const off = caller.frames.find((f) => f.type === 'signal-offline');
  assert.equal(off?.reason, 'no-device');
  // Il ouvre l'appli pendant que ça sonne : il reçoit l'appel, l'appelant en est prévenu.
  const callee = await open(b);
  await wait(100);
  assert.deepEqual(callee.frames.filter((f) => f.type === 'signal').map((f) => f.data.n), [1, 2]);
  // Son appli confirme que ça sonne : l'appelant le sait, l'appel n'est plus gardé.
  callee.ws.send(JSON.stringify({ type: 'ringing', to: a.userId }));
  await wait(100);
  assert.ok(caller.frames.some((f) => f.type === 'signal-ringing' && f.to === b.userId));
  const again = await open(b);
  await wait(100);
  assert.equal(again.frames.filter((f) => f.type === 'signal').length, 0);
  caller.ws.close(); callee.ws.close(); again.ws.close();
});

test('téléphone gelé en arrière-plan : appel et message réveillés par Firebase', async () => {
  const a = await user('aicha');
  const b = await user('boubacar');
  const conv = await a.call('POST', '/api/conversations', { type: 'direct', peer: 'boubacar' });
  await b.call('PUT', '/api/me/push', { token: 'jeton-boubacar-0123456789', platform: 'android' });
  const caller = await open(a);
  const frozen = await open(b, true);
  sent.length = 0;
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: true, data: { n: 1 } }));
  await wait(50);
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: false, data: { n: 2 } }));
  await wait(500);
  assert.deepEqual(sent.map((s) => s.data), [{ type: 'call' }]);
  assert.ok(caller.frames.some((f) => f.type === 'signal-pushed'));
  // Le téléphone se réveille et se reconnecte : il reçoit tout l'appel.
  const awake = await open(b);
  await wait(100);
  assert.deepEqual(awake.frames.filter((f) => f.type === 'signal').map((f) => f.data.n), [1, 2]);
  awake.ws.close();
  // Même chose pour un message : le téléphone gelé est réveillé.
  await wait(50);
  const frozen2 = await open(b, true);
  sent.length = 0;
  await wait(5100);
  await a.send(conv.id, { type: 'text', text: 'coucou' });
  await wait(500);
  assert.deepEqual(sent.map((s) => s.data), [{ type: 'message' }]);
  // Un téléphone qui répond n'est pas réveillé inutilement.
  const ok = await open(b);
  sent.length = 0;
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: true, data: { n: 3 } }));
  await wait(500);
  assert.equal(sent.length, 0);
  caller.ws.close(); ok.ws.close(); frozen.ws.close(); frozen2.ws.close();
});

test('connexion changée au mauvais moment : l’appel est renvoyé jusqu’à ce que le téléphone confirme', async () => {
  const a = await user('assetou');
  const b = await user('bintou');
  await a.call('POST', '/api/conversations', { type: 'direct', peer: 'bintou' });
  const caller = await open(a);
  const first = await open(b);
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: true, data: { n: 1 } }));
  await wait(50);
  assert.equal(first.frames.filter((f) => f.type === 'signal').length, 1);
  // L'appli a perdu cette connexion avant de traiter l'invitation : la suivante la reçoit quand même.
  first.ws.close();
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: false, data: { n: 2 } }));
  const second = await open(b);
  await wait(100);
  assert.deepEqual(second.frames.filter((f) => f.type === 'signal').map((f) => f.data.n), [1, 2]);
  // Il décroche : plus rien n'est gardé.
  second.ws.send(JSON.stringify({ type: 'signal', to: a.userId, data: { n: 'answer' } }));
  await wait(50);
  const third = await open(b);
  await wait(100);
  assert.equal(third.frames.filter((f) => f.type === 'signal').length, 0);
  caller.ws.close(); second.ws.close(); third.ws.close();
});

test('appel raccroché avant d’arriver : notification « Appel manqué » et événement gardé', async () => {
  const a = await user('alou');
  const b = await user('bah');
  await a.call('POST', '/api/conversations', { type: 'direct', peer: 'bah' });
  await b.call('PUT', '/api/me/push', { token: 'jeton-bah-0123456789abcdef', platform: 'android' });
  const caller = await open(a);
  sent.length = 0;
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: true, data: { n: 1 } }));
  await wait(50);
  caller.ws.send(JSON.stringify({ type: 'signal', to: b.userId, ring: false, end: true, data: { n: 2 } }));
  await wait(100);
  assert.deepEqual(sent.map((s) => s.data.type), ['call', 'missed']);
  const callee = await open(b);
  await wait(100);
  assert.equal(callee.frames.filter((f) => f.type === 'signal').length, 0);
  const missed = callee.frames.find((f) => f.type === 'event' && f.payload.kind === 'missed-call');
  assert.equal(missed?.payload.from, a.userId);
  caller.ws.close(); callee.ws.close();
});
