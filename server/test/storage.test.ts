import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildApp } from '../src/app.ts';
import { DEFAULT_PLANS, priceAmount } from '../src/storage.ts';
import WebSocket from 'ws';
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

test('bêta : paiements fermés par défaut, demande refusée, 1 Go gratuit, puis ouverture par le propriétaire', async () => {
  const c = await user('beta1');
  let s = await c.call('GET', '/api/me/storage');
  assert.equal(s.paymentsOpen, false);
  assert.equal(s.quota, 1024 ** 3);
  assert.equal(s.payment, null);
  assert.match(s.notice, /bêta/);
  await admin('PUT', '/api/admin/storage', { payment: 'Orange Money au 70 00 00 00' });
  assert.equal((await c.call('GET', '/api/me/storage')).payment, null); // texte de paiement caché pendant la bêta
  await assert.rejects(c.call('POST', '/api/me/storage/request', { plan: 'p5' }), /bêta/);
  assert.match((await c.call('GET', '/api/business/info')).notice, /bêta/);
  assert.equal((await c.call('GET', '/api/business/info')).payment, null);

  // Chaque paiement a sa propre case : ouvrir le Business ou le Live n'ouvre pas le stockage.
  let r = await admin('PUT', '/api/admin/settings', { paymentsOpen: true, livePaymentsOpen: true });
  assert.equal(r.body.storagePaymentsOpen, false);
  assert.equal((await c.call('GET', '/api/me/storage')).paymentsOpen, false);
  await assert.rejects(c.call('POST', '/api/me/storage/request', { plan: 'p5' }), /bêta/);
  assert.equal((await c.call('GET', '/api/me/live-offer')).paymentsOpen, true);
  r = await admin('PUT', '/api/admin/settings', { livePaymentsOpen: false, storagePaymentsOpen: true });
  assert.equal(r.body.paymentsOpen, true);
  assert.equal(r.body.storagePaymentsOpen, true);
  assert.equal(r.body.livePaymentsOpen, false);
  assert.equal((await c.call('GET', '/api/me/live-offer')).paymentsOpen, false);
  s = await c.call('GET', '/api/me/storage');
  assert.equal(s.paymentsOpen, true);
  assert.equal(s.notice, null);
  assert.match(s.payment, /Orange Money/);
  assert.equal((await c.call('GET', '/api/business/info')).paymentsOpen, true);
  await c.call('DELETE', '/api/me/storage/request');
  await admin('PUT', '/api/admin/storage', { payment: '' });
});
after(() => app.close());

test('1 Go gratuit par défaut, compteur de la sauvegarde, des médias envoyés et importés', async () => {
  const c = await user('stock1');
  let s = await c.call('GET', '/api/me/storage');
  assert.equal(s.used, 0);
  assert.equal(s.quota, 1024 ** 3);
  assert.deepEqual(s.plans.map((p: any) => p.gb), [5, 10, 50, 100, 1024]);
  assert.equal((await history(c, 1000)).status, 200);
  assert.equal((await upload(c, 3000, 'import')).status, 200);
  assert.equal((await upload(c, 5000)).status, 200); // photo, vidéo ou vocal envoyé : compté aussi
  s = await c.call('GET', '/api/me/storage');
  assert.deepEqual([s.backup, s.imports, s.media, s.used, s.level], [1000, 3000, 5000, 9000, 'ok']);
});

test('au-delà de l’espace : envoi, import et sauvegarde refusés (402), alertes 80/95 %, puis offre activée par le propriétaire', async () => {
  const c = await user('stock2');
  // Espace gratuit réduit à ~10 Ko pour le test.
  assert.equal((await admin('PUT', '/api/admin/storage', { freeGb: 10_000 / 1024 ** 3 })).status, 200);
  assert.equal((await upload(c, 8000, 'import')).status, 200);
  const r = await upload(c, 4000, 'import');
  assert.equal(r.status, 402);
  assert.match((await r.json() as any).error, /Espace de stockage plein/);
  assert.equal((await history(c, 4000)).status, 402);
  assert.equal((await history(c, 1500)).status, 200);
  assert.equal((await history(c, 1500)).status, 200, 'la nouvelle sauvegarde remplace l’ancienne');
  assert.equal((await c.call('GET', '/api/me/storage')).level, 'critical'); // 9 500 / 10 000
  // Espace plein : les photos, vidéos et vocaux ne partent plus, ni les messages texte.
  assert.equal((await upload(c, 1000)).status, 402);
  assert.equal((await history(c, 2000)).status, 200);
  assert.equal((await c.call('GET', '/api/me/storage')).level, 'full');
  const peer = await user('stock2b');
  const conv = await c.call('POST', '/api/conversations', { type: 'direct', peer: 'stock2b' });
  await assert.rejects(c.send(conv.id, { type: 'text', text: 'bonjour' }), /Espace de stockage plein/);
  // L'appareil du propriétaire n'est jamais bloqué.
  await peer.call('PUT', '/api/me/owner-alerts', { secret: ADMIN, on: true });
  assert.equal((await upload(peer, 20_000)).status, 200);
  await peer.call('PUT', '/api/me/owner-alerts', { secret: ADMIN, on: false });

  // Demande d'offre, visible par le propriétaire.
  await assert.rejects(c.call('POST', '/api/me/storage/request', { plan: 'inconnu' }), /offre/);
  const req = await c.call('POST', '/api/me/storage/request', { plan: 'p5' });
  assert.equal(req.request.plan, 'p5');
  const users = (await admin('GET', '/api/admin/users')).body as any[];
  const u = users.find((x) => x.username === 'stock2');
  assert.equal(u.storage.request.plan, 'p5');
  assert.equal(u.storage.used, 10_000);
  assert.equal(u.storage.level, 'full');

  // Activation pour 30 jours : 5 Go, demande effacée, import de nouveau possible.
  const act = await admin('PUT', `/api/admin/users/${u.id}/storage`, { gb: 5, days: 30 });
  assert.equal(act.status, 200);
  assert.equal(act.body.quota, 5 * 1024 ** 3);
  assert.equal(act.body.request, null);
  assert.ok(act.body.extra.until > Date.now() + 29 * 86_400_000);
  assert.equal((await upload(c, 4000, 'import')).status, 200);
  await c.send(conv.id, { type: 'text', text: 'ça repart' });
  assert.ok((await c.call('GET', '/api/me/storage')).messages > 0);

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
  assert.equal(s.plans.length, 1);
  const p = s.plans[0];
  // Remise annuelle par défaut de 8 % dès 10 Go : 1 000 × 12 × 0,92 = 11 040 FCFA.
  assert.deepEqual([p.id, p.gb, p.price, p.yearDiscount, p.monthAmount, p.yearAmount, p.yearFull, p.yearPrice],
    ['p10', 10, '1 000 FCFA / mois', 8, 1000, 11040, 12000, '11 040 FCFA / an']);
  // Remise modifiable par le propriétaire.
  const r2 = await admin('PUT', '/api/admin/storage', { plans: [{ id: 'p10', gb: 10, price: '1 000 FCFA / mois', yearDiscount: 20 }] });
  assert.equal(r2.body.plans[0].yearAmount, 9600);
  assert.equal((await admin('PUT', '/api/admin/storage', { plans: [{ gb: 10, price: '1 000', yearDiscount: 95 }] })).status, 400);
  assert.equal(s.payment, 'Orange Money au 70 00 00 00');
  assert.equal((await admin('PUT', '/api/admin/storage', { plans: [{ gb: -1, price: '' }] })).status, 400);
  const denied = await fetch(base + '/api/admin/storage', { headers: { authorization: `Bearer ${c.token}` } });
  assert.equal(denied.status, 403);
});

test('achat de stockage : demande avec nom et numéro, alerte du propriétaire, validation, rapport des paiements', async () => {
  await admin('PUT', '/api/admin/storage', { plans: DEFAULT_PLANS });
  assert.deepEqual(['500 FCFA / mois', '1 000 FCFA / mois', '15 000 FCFA / mois', 'gratuit'].map(priceAmount), [500, 1000, 15000, null]);
  // L'activation à la main d'une demande (test précédent) figure aussi dans le rapport, comme payée.
  const before = (await admin('GET', '/api/admin/payments')).body.payments;
  assert.ok(before.some((p: any) => p.username === 'stock2' && p.status === 'validated' && p.gb === 5));
  const owner = await user('patron1');
  const c = await user('client1');
  // L'appareil du propriétaire s'abonne aux alertes avec le secret.
  await assert.rejects(owner.call('PUT', '/api/me/owner-alerts', { secret: 'mauvais', on: true }), /secret/);
  assert.equal((await owner.call('PUT', '/api/me/owner-alerts', { secret: ADMIN, on: true })).on, true);
  const events: any[] = [];
  const ws = new WebSocket(base.replace('http', 'ws') + '/api/ws?token=' + owner.token);
  ws.onmessage = (e) => { const f = JSON.parse(String(e.data)); if (f.type === 'event') events.push(f.payload); };
  await new Promise((r) => { ws.onopen = r; });

  await assert.rejects(c.call('POST', '/api/me/storage/request', { plan: 'p10', payerPhone: 'abc' }), /numéro/);
  await c.call('POST', '/api/me/storage/request', { plan: 'p5', payerName: 'Client Un', payerPhone: '+223 70 11 22 33' });
  // Nouvelle demande : la précédente est annulée, une seule reste en attente.
  let s = await c.call('POST', '/api/me/storage/request', { plan: 'p10', payerName: 'Client Un', payerPhone: '+223 70 11 22 33', reference: 'OM-123' });
  assert.equal(s.request.plan, 'p10');
  await new Promise((r) => setTimeout(r, 100));
  const alert = events.filter((e) => e.kind === 'storage-request').at(-1);
  assert.deepEqual([alert.name, alert.phone, alert.gb, alert.price], ['Client Un', '+223 70 11 22 33', 10, '1 000 FCFA / mois']);
  ws.close();

  let r = (await admin('GET', '/api/admin/payments')).body;
  const mine = r.payments.filter((p: any) => p.userId === c.userId);
  assert.deepEqual(mine.map((p: any) => p.status), ['pending', 'cancelled']);
  const pending = mine[0];
  assert.deepEqual([pending.payerName, pending.payerPhone, pending.gb, pending.amount, pending.reference, pending.username],
    ['Client Un', '+223 70 11 22 33', 10, 1000, 'OM-123', 'client1']);
  assert.equal(r.summary.pending, 1);
  assert.equal(r.summary.pendingAmount, 1000);

  const v = (await admin('POST', `/api/admin/payments/${pending.id}/validate`, {})).body;
  assert.equal(v.status, 'validated');
  assert.ok(v.expiresAt > Date.now() + 29 * 86_400_000);
  assert.equal((await admin('POST', `/api/admin/payments/${pending.id}/validate`, {})).status, 409);
  s = await c.call('GET', '/api/me/storage');
  assert.equal(s.quota, 10 * 1024 ** 3);
  assert.equal(s.request, null);

  r = (await admin('GET', '/api/admin/payments?status=validated')).body;
  assert.ok(r.payments.every((p: any) => p.status === 'validated'));
  assert.ok(r.summary.monthAmount >= 1000);

  // Renouvellement de la même offre : les jours s'ajoutent.
  await c.call('POST', '/api/me/storage/request', { plan: 'p10' });
  const again = (await admin('GET', '/api/admin/payments?status=pending')).body.payments.find((p: any) => p.userId === c.userId);
  assert.equal(again.payerName, 'client1'); // nom du compte par défaut
  const v2 = (await admin('POST', `/api/admin/payments/${again.id}/validate`, { days: 30 })).body;
  assert.ok(v2.expiresAt > Date.now() + 59 * 86_400_000);

  // Achat d'une année d'un coup : 1 To à 15 000 / mois, remise 15 % → 153 000 FCFA, 365 jours.
  s = await c.call('GET', '/api/me/storage');
  assert.deepEqual(s.plans.map((p: any) => p.yearDiscount), [5, 8, 10, 10, 15]);
  assert.deepEqual(s.plans.map((p: any) => p.yearAmount), [5700, 11040, 27000, 43200, 153000]);
  await c.call('POST', '/api/me/storage/request', { plan: 'p1024', period: 'year', payerPhone: '70112233' });
  const yr = (await admin('GET', '/api/admin/payments?status=pending')).body.payments.find((p: any) => p.userId === c.userId);
  assert.deepEqual([yr.period, yr.days, yr.amount, yr.price], ['year', 365, 153000, '153 000 FCFA / an (remise 15 %)']);
  const vy = (await admin('POST', `/api/admin/payments/${yr.id}/validate`, {})).body;
  assert.ok(vy.expiresAt > Date.now() + 364 * 86_400_000);
  assert.equal((await c.call('GET', '/api/me/storage')).quota, 1024 * 1024 ** 3);

  // Refus : la demande disparaît chez la personne.
  await c.call('POST', '/api/me/storage/request', { plan: 'p50' });
  const third = (await admin('GET', '/api/admin/payments?status=pending')).body.payments.find((p: any) => p.userId === c.userId);
  assert.equal((await admin('POST', `/api/admin/payments/${third.id}/reject`)).body.status, 'rejected');
  assert.equal((await c.call('GET', '/api/me/storage')).request, null);
  assert.equal((await admin('GET', '/api/admin/payments')).status, 200);
  assert.equal((await fetch(base + '/api/admin/payments')).status, 403);
});
