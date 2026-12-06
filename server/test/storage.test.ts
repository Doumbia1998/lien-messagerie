import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildApp } from '../src/app.ts';
import { AxisClient } from '../client/axis-client.ts';

const ADMIN = 'secret-du-proprietaire-123456';
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';

const admin = async (method: string, path: string, body?: unknown) => {
  const r = await fetch(base + path, {
    method,
    headers: { authorization: `Bearer ${ADMIN}`, ...(body !== undefined ? { 'content-type': 'application/json' } : {}) },
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  return { status: r.status, body: await r.json() as any };
};
async function user(name: string) {
  const code = (await admin('POST', '/api/admin/invites')).body.code;
  const c = new AxisClient(base);
  await c.register(code, name);
  await c.login();
  return c;
}
const upload = (c: AxisClient, bytes: number, purpose?: string) => fetch(base + '/api/blobs', {
  method: 'POST',
  headers: { authorization: `Bearer ${c.token}`, 'content-type': 'application/octet-stream', ...(purpose ? { 'x-axis-purpose': purpose } : {}) },
  body: new Uint8Array(bytes),
});
const history = (c: AxisClient, bytes: number) => {
  const b = Buffer.alloc(bytes);
  b.write('AXH1', 0, 'latin1');
  return fetch(base + '/api/me/history', { method: 'PUT', headers: { authorization: `Bearer ${c.token}`, 'content-type': 'application/octet-stream' }, body: new Uint8Array(b) });
};

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-storage-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('1 Go gratuit par défaut, compteur de la sauvegarde et des médias importés', async () => {
  const c = await user('stock1');
  let s = await c.call('GET', '/api/me/storage');
  assert.equal(s.used, 0);
  assert.equal(s.quota, 1024 ** 3);
  assert.deepEqual(s.plans.map((p: any) => p.gb), [5, 10, 50, 100, 1024]);
  assert.equal((await history(c, 1000)).status, 200);
  assert.equal((await upload(c, 3000, 'import')).status, 200);
  assert.equal((await upload(c, 5000)).status, 200); // photo envoyée normalement : non comptée
  s = await c.call('GET', '/api/me/storage');
  assert.deepEqual([s.backup, s.imports, s.used], [1000, 3000, 4000]);
});

test('au-delà de l’espace : import et sauvegarde refusés (402), puis offre activée par le propriétaire', async () => {
  const c = await user('stock2');
  // Espace gratuit réduit à ~10 Ko pour le test.
  assert.equal((await admin('PUT', '/api/admin/storage', { freeGb: 10_000 / 1024 ** 3 })).status, 200);
  assert.equal((await upload(c, 8000, 'import')).status, 200);
  const r = await upload(c, 4000, 'import');
  assert.equal(r.status, 402);
  assert.match((await r.json() as any).error, /Espace de sauvegarde plein/);
  assert.equal((await history(c, 4000)).status, 402);
  assert.equal((await history(c, 1500)).status, 200);
  assert.equal((await history(c, 2000)).status, 200, 'la nouvelle sauvegarde remplace l’ancienne');
  assert.equal((await upload(c, 50_000)).status, 200, 'les messages normaux ne sont jamais bloqués');

  // Demande d'offre, visible par le propriétaire.
  await assert.rejects(c.call('POST', '/api/me/storage/request', { plan: 'inconnu' }), /offre/);
  const req = await c.call('POST', '/api/me/storage/request', { plan: 'p5' });
  assert.equal(req.request.plan, 'p5');
  const users = (await admin('GET', '/api/admin/users')).body as any[];
  const u = users.find((x) => x.username === 'stock2');
  assert.equal(u.storage.request.plan, 'p5');
  assert.equal(u.storage.used, 10_000);

  // Activation pour 30 jours : 5 Go, demande effacée, import de nouveau possible.
  const act = await admin('PUT', `/api/admin/users/${u.id}/storage`, { gb: 5, days: 30 });
  assert.equal(act.status, 200);
  assert.equal(act.body.quota, 5 * 1024 ** 3);
  assert.equal(act.body.request, null);
  assert.ok(act.body.extra.until > Date.now() + 29 * 86_400_000);
  assert.equal((await upload(c, 4000, 'import')).status, 200);

  // Retour au gratuit.
  const back = await admin('PUT', `/api/admin/users/${u.id}/storage`, { gb: null });
  assert.equal(back.body.extra, null);
  assert.equal((await upload(c, 4000, 'import')).status, 402);
  await admin('PUT', '/api/admin/storage', { freeGb: 1 });
});

test('le propriétaire modifie les offres et le texte de paiement ; réservé au propriétaire', async () => {
  const c = await user('stock3');
  const r = await admin('PUT', '/api/admin/storage', { plans: [{ id: 'p10', gb: 10, price: '1 000 FCFA / mois' }], payment: 'Orange Money au 70 00 00 00' });
  assert.equal(r.status, 200);
  const s = await c.call('GET', '/api/me/storage');
  assert.deepEqual(s.plans, [{ id: 'p10', gb: 10, price: '1 000 FCFA / mois' }]);
  assert.equal(s.payment, 'Orange Money au 70 00 00 00');
  assert.equal((await admin('PUT', '/api/admin/storage', { plans: [{ gb: -1, price: '' }] })).status, 400);
  const denied = await fetch(base + '/api/admin/storage', { headers: { authorization: `Bearer ${c.token}` } });
  assert.equal(denied.status, 403);
});
