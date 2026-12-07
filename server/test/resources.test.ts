import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildApp } from '../src/app.ts';
import { detectPlan, level } from '../src/resources.ts';
import { AxisClient } from '../client/axis-client.ts';

const ADMIN = 'secret-du-proprietaire-123456';
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-res-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('offre Hostinger devinée d’après la mémoire, ou choisie', () => {
  const GB = 1024 ** 3;
  assert.equal(detectPlan(3.8 * GB).name, 'KVM 1');
  assert.equal(detectPlan(7.7 * GB).name, 'KVM 2');
  assert.equal(detectPlan(15.6 * GB).name, 'KVM 4');
  assert.equal(detectPlan(64 * GB).name, 'KVM 8');
  assert.equal(detectPlan(3.8 * GB, 'kvm2').name, 'KVM 2');
  assert.equal(level(50), 'ok');
  assert.equal(level(75), 'bientot');
  assert.equal(level(90), 'changer');
});

test('tableau des ressources : réservé au propriétaire, avec les utilisateurs actifs', async () => {
  assert.equal((await fetch(base + '/api/admin/resources')).status, 403);

  const r = await fetch(base + '/api/admin/invites', { method: 'POST', headers: { authorization: `Bearer ${ADMIN}` } });
  const c = new AxisClient(base);
  await c.register((await r.json()).code, 'res_alice');
  await c.login();
  await c.call('GET', '/api/me'); // une requête connectée : compte actif aujourd'hui

  const res = await fetch(base + '/api/admin/resources', { headers: { authorization: `Bearer ${ADMIN}` } });
  assert.equal(res.status, 200);
  const j = await res.json();
  assert.ok(j.plan.name.startsWith('KVM'));
  assert.equal(j.users.total, 1);
  assert.equal(j.users.active30d, 1);
  assert.equal(j.users.activeToday, 1);
  assert.ok(j.memory.total > 0);
  assert.ok(['ok', 'bientot', 'changer'].includes(j.status));
  assert.equal(typeof j.advice, 'string');
  assert.equal(j.checks.length, 5);
});
