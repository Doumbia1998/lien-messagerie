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
const open = async (c: AxisClient) => {
  const ws = new WebSocket(base.replace('http', 'ws') + `/api/ws?token=${c.token}`);
  const frames: any[] = [];
  ws.on('message', (m) => frames.push(JSON.parse(String(m))));
  await new Promise((r) => ws.once('open', r));
  return { ws, frames };
};
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-push-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN, push: fake });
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
