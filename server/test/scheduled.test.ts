import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { buildApp } from '../src/app.ts';
import { AxisClient, encryptFile, encryptMessage } from '../client/axis-client.ts';

const ADMIN = 'secret-du-proprietaire-123456';
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';
let dir = '';

async function user(name: string) {
  const r = await fetch(base + '/api/admin/invites', { method: 'POST', headers: { authorization: `Bearer ${ADMIN}` } });
  const c = new AxisClient(base);
  await c.register((await r.json()).code, name);
  await c.login();
  return c;
}
const keysOf = (c: AxisClient, ids: string[]) => Promise.all(ids.map((id) => c.call('GET', `/api/users/id/${id}`)));
const direct = async (a: AxisClient, peer: string) => (await a.call('POST', '/api/conversations', { type: 'direct', peer })).id as string;
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));

before(async () => {
  dir = mkdtempSync(join(tmpdir(), 'axis-sched-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN, schedulerMs: 100 });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('message programmé : chiffré, envoyé à l’heure prévue, copie pour l’expéditeur, annulable', async () => {
  const alice = await user('sc_alice');
  const bob = await user('sc_bob');
  const conv = await direct(alice, 'sc_bob');
  const recipients = await keysOf(alice, [alice.userId, bob.userId]);
  const env = encryptMessage(alice.id, alice.userId, conv, recipients, { type: 'text', text: 'Rendez-vous 7777' });
  const sendAt = Date.now() + 600;
  const r = await alice.call('POST', '/api/scheduled', { kind: 'message', sendAt, messages: [env] });
  assert.equal(r.status, 'pending');

  const db = new DatabaseSync(join(dir, 'axis.db'));
  assert.ok(!JSON.stringify(db.prepare('SELECT payload FROM scheduled').all()).includes('7777'), 'le serveur ne lit pas le message');
  db.close();

  assert.equal((await bob.inbox()).filter((e) => e.content).length, 0, 'pas encore parti');
  await wait(900);
  const got = (await bob.inbox()).filter((e) => e.content);
  assert.equal(got.length, 1);
  assert.equal(got[0].content.text, 'Rendez-vous 7777');
  // L'expéditeur reçoit sa copie (le message apparaît dans sa discussion) et l'avis « envoyé ».
  const mine = await alice.inbox();
  assert.ok(mine.some((e) => e.content?.text === 'Rendez-vous 7777' && e.from === 'sc_alice'));
  assert.ok(mine.some((e) => e.kind === 'scheduled' && e.action === 'sent' && e.delivered === 1));
  const list = await alice.call('GET', '/api/scheduled');
  assert.equal(list[0].status, 'sent');

  // Annulation avant l'heure : rien ne part.
  const env2 = encryptMessage(alice.id, alice.userId, conv, recipients, { type: 'text', text: 'annulé' });
  const r2 = await alice.call('POST', '/api/scheduled', { kind: 'message', sendAt: Date.now() + 3600_000, messages: [env2] });
  await alice.call('DELETE', `/api/scheduled/${r2.id}`);
  await assert.rejects(alice.call('DELETE', `/api/scheduled/${r2.id}`), /déjà envoyé/);
  await assert.rejects(bob.call('DELETE', `/api/scheduled/${r.id}`), /introuvable/);

  // Heure passée, ou conversation dont on ne fait pas partie : refusé.
  await assert.rejects(alice.call('POST', '/api/scheduled', { kind: 'message', sendAt: Date.now() - 3600_000, messages: [env2] }), /passée/);
  const eve = await user('sc_eve');
  const forged = encryptMessage(eve.id, eve.userId, conv, recipients, { type: 'text', text: 'x' });
  await assert.rejects(eve.call('POST', '/api/scheduled', { kind: 'message', sendAt: Date.now() + 1000, messages: [forged] }), /introuvable/);
});

test('annonce : photos en Story + message privé aux contacts cochés, limites et annonces coupées', async () => {
  const shop = await user('sc_shop');
  const c1 = await user('sc_c1');
  const c2 = await user('sc_c2');
  const c3 = await user('sc_c3');
  const conv1 = await direct(shop, 'sc_c1');
  const conv2 = await direct(shop, 'sc_c2');
  await direct(shop, 'sc_c3'); // contact, mais pas coché : voit seulement la Story

  const enc = encryptFile(Buffer.from('photo des nouvelles chaussures'));
  const up = await shop.call('POST', '/api/blobs', undefined, enc.blob);
  const photo = { type: 'image', blob: up.id, key: enc.key, nonce: enc.nonce, caption: 'Arrivage ! 15 000 FCFA' };
  const audience = await keysOf(shop, [shop.userId, c1.userId, c2.userId, c3.userId]);
  const story = encryptMessage(shop.id, shop.userId, 'status', audience, photo);
  const msg = async (conv: string, c: AxisClient) =>
    encryptMessage(shop.id, shop.userId, conv, await keysOf(shop, [shop.userId, c.userId]), { ...photo, announce: true });

  // c2 a coupé les annonces de la boutique : il ne reçoit pas le message privé.
  await c2.call('PUT', `/api/announce/mutes/${shop.userId}`, { muted: true });
  assert.deepEqual(await c2.call('GET', '/api/announce/mutes'), [shop.userId]);

  const r = await shop.call('POST', '/api/scheduled', {
    kind: 'announce', sendAt: Date.now() + 300,
    statuses: [{ envelope: story, blob: up.id }], messages: [await msg(conv1, c1), await msg(conv2, c2)], blobs: [up.id],
  });
  assert.equal(r.recipients, 2);
  const limits = await shop.call('GET', '/api/announce/limits');
  assert.equal(limits.usedRecipients, 2);
  assert.equal(limits.usedAnnounces, 1);

  await wait(700);
  assert.equal((await c1.inbox()).filter((e) => e.content).length, 1);
  assert.equal((await c2.inbox()).filter((e) => e.content).length, 0, 'annonces coupées');
  assert.equal((await c3.inbox()).filter((e) => e.content).length, 0, 'pas coché');
  // La Story est visible par tous les contacts.
  for (const c of [c1, c2, c3]) assert.equal((await c.call('GET', '/api/statuses')).length, 1);
  assert.equal((await shop.call('GET', '/api/scheduled'))[0].result.delivered, 1);

  // Pas d'annonce dans un groupe.
  const g = await shop.call('POST', '/api/conversations', { type: 'group', name: 'Clients', members: ['sc_c1'] });
  const gm = encryptMessage(shop.id, shop.userId, g.id, await keysOf(shop, [c1.userId]), { type: 'text', text: 'promo' });
  await assert.rejects(shop.call('POST', '/api/scheduled', { kind: 'announce', sendAt: Date.now() + 60_000, messages: [gm] }), /groupe/);

  // Réactiver.
  await c2.call('PUT', `/api/announce/mutes/${shop.userId}`, { muted: false });
  assert.deepEqual(await c2.call('GET', '/api/announce/mutes'), []);
});

test('annonces limitées par jour', async () => {
  const shop = await user('sc_shop2');
  const client = await user('sc_cl2');
  const conv = await direct(shop, 'sc_cl2');
  const keys = await keysOf(shop, [shop.userId, client.userId]);
  const at = Date.now() + 3600_000;
  // Le même jour que `at`, en évitant de passer minuit pendant le test.
  const sameDay = Math.floor(at / 86_400_000) * 86_400_000 + 12 * 3600_000;
  const when = sameDay > Date.now() + 60_000 ? sameDay : at;
  for (let i = 0; i < 5; i++) {
    const env = encryptMessage(shop.id, shop.userId, conv, keys, { type: 'text', text: `promo ${i}`, announce: true });
    await shop.call('POST', '/api/scheduled', { kind: 'announce', sendAt: when, messages: [env] });
  }
  const env = encryptMessage(shop.id, shop.userId, conv, keys, { type: 'text', text: 'de trop', announce: true });
  await assert.rejects(shop.call('POST', '/api/scheduled', { kind: 'announce', sendAt: when, messages: [env] }), /par jour/);
  // Une annonce annulée libère la place.
  const first = (await shop.call('GET', '/api/scheduled'))[0];
  await shop.call('DELETE', `/api/scheduled/${first.id}`);
  await shop.call('POST', '/api/scheduled', { kind: 'announce', sendAt: when, messages: [env] });
  assert.ok(existsSync(dir));
});
