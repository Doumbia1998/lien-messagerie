import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import WebSocket from 'ws';
import { buildApp } from '../src/app.ts';
import { AxisClient } from '../client/axis-client.ts';

// « écrit… » / « enregistre un vocal… » : relayé aux autres membres connectés, jamais aux étrangers.
const ADMIN = 'secret-du-proprietaire-123456';
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-typing-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN });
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

async function socket(c: AxisClient) {
  const ws = new WebSocket(base.replace('http', 'ws') + `/api/ws?token=${c.token}`);
  const frames: any[] = [];
  ws.on('message', (raw) => {
    const f = JSON.parse(String(raw));
    if (f.type === 'typing') frames.push(f);
  });
  await new Promise((r) => ws.once('open', r));
  return { ws, frames };
}

test('indicateur de saisie : relayé aux membres du groupe, pas aux autres', async () => {
  const awa = await user('awa');
  const bob = await user('bob');
  const eve = await user('eve');
  const group = await awa.call('POST', '/api/conversations', { type: 'group', name: 'Famille', members: ['bob'] });
  const a = await socket(awa), b = await socket(bob), e = await socket(eve);

  a.ws.send(JSON.stringify({ type: 'typing', conv: group.id, state: 'typing' }));
  a.ws.send(JSON.stringify({ type: 'typing', conv: group.id, state: 'recording' }));
  a.ws.send(JSON.stringify({ type: 'typing', conv: group.id, state: 'nimportequoi' }));
  // Eve n'est pas membre : rien n'est relayé.
  e.ws.send(JSON.stringify({ type: 'typing', conv: group.id, state: 'typing' }));
  await wait(200);

  assert.deepEqual(b.frames.map((f) => [f.conv, f.from, f.state]), [
    [group.id, awa.userId, 'typing'],
    [group.id, awa.userId, 'recording'],
    [group.id, awa.userId, 'idle'],
  ]);
  assert.equal(a.frames.length, 0, "l'auteur ne reçoit pas son propre état");
  assert.equal(e.frames.length, 0, 'un non-membre ne voit rien');
  for (const s of [a, b, e]) s.ws.close();
});
