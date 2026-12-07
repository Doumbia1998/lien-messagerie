import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import WebSocket from 'ws';
import { buildApp } from '../src/app.ts';
import { AxisClient } from '../client/axis-client.ts';

// Connexion lente (4G chargée) : gardée tant qu'elle répond, même en retard ; connexion morte : coupée.
const ADMIN = 'secret-du-proprietaire-123456';
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-hb-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN, heartbeatMs: 100, probeMs: 50 });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

async function user(name: string) {
  const r = await fetch(base + '/api/admin/invites', { method: 'POST', headers: { authorization: `Bearer ${ADMIN}` } });
  const c = new AxisClient(base);
  await c.register((await r.json()).code, name);
  await c.login();
  return c;
}

test('battement de cœur : une réponse lente ne coupe pas, une connexion muette est coupée', async () => {
  const alice = await user('alice');
  const bob = await user('bob');
  const conv = await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'bob' });
  // Bob répond aux pings avec ~250 ms de retard (plus de deux battements) (plus d'un battement).
  const slow = new WebSocket(base.replace('http', 'ws') + `/api/ws?token=${bob.token}`, { autoPong: false });
  slow.on('ping', () => setTimeout(() => { try { slow.pong(); } catch { /* fermée */ } }, 250));
  let slowClosed = false;
  slow.on('close', () => { slowClosed = true; });
  await new Promise((r) => slow.once('open', r));
  // Des messages arrivent pendant ce temps (chacun déclenche une vérification rapide).
  for (let i = 0; i < 5; i++) {
    await alice.send(conv.id, { type: 'text', text: `m${i}` });
    await wait(120);
  }
  await wait(300);
  assert.equal(slowClosed, false, 'connexion lente coupée à tort');
  slow.close();

  // Connexion qui ne répond plus du tout : coupée après ~3 battements.
  const dead = new WebSocket(base.replace('http', 'ws') + `/api/ws?token=${bob.token}`, { autoPong: false });
  let deadClosed = false;
  dead.on('close', () => { deadClosed = true; });
  await new Promise((r) => dead.once('open', r));
  await wait(700);
  assert.equal(deadClosed, true, 'connexion morte gardée');
});
