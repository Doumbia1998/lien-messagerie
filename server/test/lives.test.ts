import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createHmac } from 'node:crypto';
import { buildApp } from '../src/app.ts';
import { liveOfferPrices } from '../src/lives.ts';
import { AxisClient } from '../client/axis-client.ts';

const ADMIN = 'secret-du-proprietaire-123456';
const LK = { url: 'wss://live.exemple.test', apiKey: 'APIcle', apiSecret: 'secret-livekit-assez-long-pour-hs256' };
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';
const livekitCalls: string[] = [];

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
const jwt = (t: string) => {
  const [h, p, s] = t.split('.');
  assert.equal(createHmac('sha256', LK.apiSecret).update(`${h}.${p}`).digest('base64url'), s, 'signature LiveKit valide');
  return JSON.parse(Buffer.from(p, 'base64url').toString());
};

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-lives-'));
  app = await buildApp({
    dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN, livekit: LK,
    fetch: (async (url: string) => { livekitCalls.push(String(url)); return new Response('{}'); }) as any,
  });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('prix de l’offre Live : 2 000 FCFA par mois, un an avec 10 % de remise', () => {
  const o = liveOfferPrices(2000, 10);
  assert.equal(o.yearAmount, 21_600);
  assert.equal(o.yearSaving, 2_400);
  assert.equal(o.price, '2 000 FCFA / mois');
  assert.equal(o.yearPrice, '21 600 FCFA / an');
});

test('Live : contacts seulement, limite de spectateurs, diffuseur prévenu, offre Live payée puis validée', async () => {
  const host = await user('diffuseur');
  const v1 = await user('fan1');
  const v2 = await user('fan2');
  const v3 = await user('fan3');
  const stranger = await user('inconnu');
  for (const v of ['fan1', 'fan2', 'fan3']) await host.call('POST', '/api/conversations', { type: 'direct', peer: v });

  // Réglages par défaut : 50 spectateurs, 2 000 FCFA, 10 %.
  let a = await admin('GET', '/api/admin/lives');
  assert.deepEqual([a.body.enabled, a.body.freeViewers, a.body.monthAmount, a.body.yearDiscount, a.body.yearAmount], [true, 50, 2000, 10, 21_600]);
  // Pour le test : 2 spectateurs gratuits.
  a = await admin('PUT', '/api/admin/lives', { freeViewers: 2 });
  assert.equal(a.body.freeViewers, 2);
  assert.equal((await admin('PUT', '/api/admin/lives', { yearDiscount: 95 })).status, 400);

  const start = await host.call('POST', '/api/lives', { title: 'Mon premier Live' });
  assert.equal(start.url, LK.url);
  const ht = jwt(start.token);
  assert.equal(ht.video.room, start.live.id);
  assert.equal(ht.video.canPublish, true);
  assert.equal(ht.iss, LK.apiKey);
  assert.equal(start.live.limit, 2);
  const id = start.live.id;

  // Les contacts voient le Live ; une personne sans discussion commune ne le voit pas et ne peut pas entrer.
  assert.equal((await v1.call('GET', '/api/lives')).lives[0].title, 'Mon premier Live');
  assert.equal((await stranger.call('GET', '/api/lives')).lives.length, 0);
  await assert.rejects(stranger.call('POST', `/api/lives/${id}/join`), /terminé/);

  const j1 = await v1.call('POST', `/api/lives/${id}/join`);
  assert.equal(jwt(j1.token).video.canPublish, false);
  assert.equal(jwt(j1.token).video.canPublishData, true); // commentaires et cœurs
  await v2.call('POST', `/api/lives/${id}/join`);
  await v1.call('POST', `/api/lives/${id}/join`); // revenir ne prend pas une 2e place

  // 3e spectateur : complet, le diffuseur est prévenu.
  await assert.rejects(v3.call('POST', `/api/lives/${id}/join`), /complet \(2 spectateurs maximum\)/);
  const events = await host.call('GET', '/api/events');
  const full = events.find((e: any) => e.payload.kind === 'live-full');
  assert.ok(full, 'événement live-full reçu');
  assert.equal(full.payload.limit, 2);
  let st = await host.call('POST', `/api/lives/${id}/ping`, { hearts: 3 });
  assert.deepEqual([st.viewers, st.full, st.refused, st.hearts], [2, true, 1, 3]);
  assert.match(st.offer.notice, /Pas disponible pour le moment/);

  // Bêta : paiement fermé.
  await assert.rejects(host.call('POST', '/api/me/live-offer/request', { period: 'year' }), /pas disponible pour le moment/);

  // Paiements ouverts : demande d'un an, visible dans l'onglet Paiements, validée.
  await admin('PUT', '/api/admin/settings', { livePaymentsOpen: true, storagePaymentsOpen: true });
  const o = await host.call('POST', '/api/me/live-offer/request', { period: 'year', payerName: 'Awa', payerPhone: '70 00 00 00' });
  assert.equal(o.request.period, 'year');
  const pay = (await admin('GET', '/api/admin/payments?status=pending')).body.payments.find((p: any) => p.product === 'live');
  assert.equal(pay.amount, 21_600);
  assert.match(pay.price, /Offre Live/);
  assert.equal(pay.days, 365);
  // Une demande de stockage n'annule pas la demande d'offre Live.
  await host.call('POST', '/api/me/storage/request', { plan: 'p5' });
  await host.call('DELETE', '/api/me/storage/request');
  assert.equal((await admin('POST', `/api/admin/payments/${pay.id}/validate`, {})).status, 200);
  const offer = await host.call('GET', '/api/me/live-offer');
  assert.equal(offer.active, true);
  assert.equal(offer.request, null);
  assert.ok(offer.until > Date.now() + 364 * 86_400_000);
  assert.equal(offer.limit, 300);
  // L'espace de stockage n'a pas changé.
  assert.equal((await host.call('GET', '/api/me/storage')).extra, null);

  // Le 3e spectateur peut maintenant entrer, pendant le même Live.
  await v3.call('POST', `/api/lives/${id}/join`);
  st = await host.call('POST', `/api/lives/${id}/ping`);
  assert.deepEqual([st.viewers, st.full, st.limit], [3, false, 300]);

  // Fin du Live : salle LiveKit fermée, Live retiré de la liste.
  await v1.call('POST', `/api/lives/${id}/leave`);
  const end = await host.call('DELETE', `/api/lives/${id}`);
  assert.equal(end.peak, 3);
  assert.ok(livekitCalls.some((u) => u.endsWith('/twirp/livekit.RoomService/DeleteRoom')));
  assert.equal((await v1.call('GET', '/api/lives')).lives.length, 0);
  await assert.rejects(v2.call('POST', `/api/lives/${id}/ping`), /terminé/);
  await admin('PUT', '/api/admin/settings', { livePaymentsOpen: false, storagePaymentsOpen: false });
});

test('Live public : réservé à l’offre Live, visible et annoncé à tous les utilisateurs', async () => {
  const host = await user('star');
  const contact = await user('ami');
  const other = await user('public1');
  await host.call('POST', '/api/conversations', { type: 'direct', peer: 'ami' });
  // Sans l'offre : refusé, mais le Live pour les contacts reste possible.
  assert.equal((await host.call('GET', '/api/me/live-offer')).canPublic, false);
  await assert.rejects(host.call('POST', '/api/lives', { public: true }), /offre Live/);
  const priv = await host.call('POST', '/api/lives', { title: 'privé' });
  assert.equal(priv.live.public, false);
  assert.equal((await other.call('GET', '/api/lives')).lives.length, 0);
  await host.call('DELETE', `/api/lives/${priv.live.id}`);

  // Offre Live validée : Live public.
  await admin('PUT', '/api/admin/settings', { livePaymentsOpen: true });
  await host.call('POST', '/api/me/live-offer/request', { period: 'month' });
  const pay = (await admin('GET', '/api/admin/payments?status=pending')).body.payments.find((p: any) => p.product === 'live' && p.username === 'star');
  assert.equal((await admin('POST', `/api/admin/payments/${pay.id}/validate`, {})).status, 200);
  assert.equal((await host.call('GET', '/api/me/live-offer')).canPublic, true);
  await other.call('GET', '/api/events').then((ev: any[]) => other.call('POST', '/api/events/ack', { ids: ev.map((e) => e.qid) }));
  const pub = await host.call('POST', '/api/lives', { title: 'Pour tout le monde', public: true });
  assert.equal(pub.live.public, true);
  // Une personne sans discussion avec le diffuseur est prévenue, voit le Live et peut entrer.
  const ev = await other.call('GET', '/api/events');
  assert.ok(ev.some((e: any) => e.payload.kind === 'live' && e.payload.action === 'start' && e.payload.public === true));
  assert.equal((await other.call('GET', '/api/lives')).lives[0].title, 'Pour tout le monde');
  await other.call('POST', `/api/lives/${pub.live.id}/join`);
  await contact.call('POST', `/api/lives/${pub.live.id}/join`);
  await host.call('DELETE', `/api/lives/${pub.live.id}`);
  await admin('PUT', '/api/admin/settings', { livePaymentsOpen: false });
});

test('sans LiveKit : Lives désactivés avec un message clair', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-lives2-'));
  const app2 = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN });
  await app2.listen({ port: 0, host: '127.0.0.1' });
  const b2 = `http://127.0.0.1:${(app2.server.address() as any).port}`;
  const code = (await (await fetch(b2 + '/api/admin/invites', { method: 'POST', headers: { authorization: `Bearer ${ADMIN}` } })).json() as any).code;
  const c = new AxisClient(b2);
  await c.register(code, 'solo');
  await c.login();
  assert.equal((await c.call('GET', '/api/lives')).enabled, false);
  await assert.rejects(c.call('POST', '/api/lives', {}), /pas encore activés/);
  await app2.close();
});
