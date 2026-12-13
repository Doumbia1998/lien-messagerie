import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildApp } from '../src/app.ts';
import { openDb } from '../src/db.ts';
import { cotisationsModule } from '../src/cotisations.ts';
import { AxisClient } from '../client/axis-client.ts';

const ADMIN = 'secret-du-proprietaire-123456';
const DAY = 86_400_000;
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';

async function user(name: string) {
  const r = await fetch(base + '/api/admin/invites', { method: 'POST', headers: { authorization: `Bearer ${ADMIN}` } });
  const c = new AxisClient(base);
  await c.register((await r.json()).code, name);
  await c.login();
  return c;
}
const fails = async (p: Promise<unknown>, re: RegExp) => assert.rejects(p, (e: Error) => re.test(e.message));

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-cot-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('cotisation de baptême : annonce au groupe, qui a payé, totaux, relance de ceux qui n’ont pas payé', async () => {
  const fatoumata = await user('fatoumata');
  const moussa = await user('moussa');
  const mohamed = await user('mohamed');
  const awa = await user('awa_cot');
  const g = await fatoumata.call('POST', '/api/conversations', { type: 'group', name: 'Grin des amis', members: ['moussa', 'mohamed', 'awa_cot'] });
  await Promise.all([fatoumata, moussa, mohamed, awa].map((c) => c.inbox()));

  // Fatoumata annonce le baptême du bébé de Moussa : 5 000 F conseillés.
  const eventAt = Date.now() + 5 * DAY;
  const c = await fatoumata.call('POST', `/api/conversations/${g.id}/cotisations`, {
    kind: 'bapteme', title: 'Baptême chez Moussa', beneficiaryId: moussa.userId, eventAt, amount: 5000,
  });
  assert.equal(c.expectedCount, 3, 'Moussa (le bénéficiaire) ne cotise pas');
  assert.equal(c.expectedTotal, 15000);
  assert.equal(c.remaining, 15000);
  assert.equal(c.collector.name, 'fatoumata');

  const seen = (await mohamed.inbox()).find((e) => e.kind === 'cotisation');
  assert.equal(seen.action, 'created');
  assert.equal(seen.title, 'Baptême chez Moussa');
  assert.equal(seen.beneficiary, 'moussa');
  assert.equal(seen.due, true);
  assert.equal((await moussa.inbox()).find((e) => e.kind === 'cotisation').due, false);

  // Seul le collecteur coche les paiements.
  await fails(mohamed.call('PUT', `/api/cotisations/${c.id}/payments/${mohamed.userId}`, {}), /collecteur/);
  let d = await fatoumata.call('PUT', `/api/cotisations/${c.id}/payments/${mohamed.userId}`, {});
  assert.equal(d.total, 5000);
  d = await fatoumata.call('PUT', `/api/cotisations/${c.id}/payments/${fatoumata.userId}`, { amount: 10000 });
  assert.equal(d.total, 15000);
  assert.equal(d.paidCount, 2);
  assert.equal(d.unpaidCount, 1);
  assert.equal(d.remaining, 5000);
  assert.equal(d.people[0].name, 'awa_cot', 'ceux qui n’ont pas payé en premier');
  assert.equal(d.people[0].paid, false);
  const paidNote = (await mohamed.inbox()).find((e) => e.kind === 'cotisation' && e.action === 'paid');
  assert.equal(paidNote.paidAmount, 5000);
  assert.equal(paidNote.paid, true);

  // Mohamed voit qu'il a payé.
  const list = await mohamed.call('GET', `/api/conversations/${g.id}/cotisations`);
  assert.equal(list[0].me.paid, true);
  assert.equal((await mohamed.call('GET', '/api/cotisations')).length, 1);

  // Relance : seule Awa (pas encore payé) est prévenue ; pas deux fois dans l'heure.
  await awa.inbox();
  const r = await fatoumata.call('POST', `/api/cotisations/${c.id}/remind`);
  assert.equal(r.reminded, 1);
  const rem = (await awa.inbox()).find((e) => e.kind === 'cotisation' && e.action === 'reminder');
  assert.equal(rem.step, 'relance');
  assert.equal(rem.paid, false);
  assert.ok(!(await mohamed.inbox()).some((e) => e.action === 'reminder'));
  await fails(fatoumata.call('POST', `/api/cotisations/${c.id}/remind`), /moins d’une heure/);

  // Quelqu'un hors du groupe ne voit rien.
  const ali = await user('ali_cot');
  await fails(ali.call('GET', `/api/cotisations/${c.id}`), /introuvable/);

  // Annulation : le groupe est prévenu.
  await fatoumata.call('DELETE', `/api/cotisations/${c.id}`);
  assert.equal((await awa.inbox()).find((e) => e.kind === 'cotisation').action, 'cancelled');
  assert.equal((await mohamed.call('GET', '/api/cotisations')).length, 0);
});

test('rappels automatiques : 3 jours avant (pas encore payé), la veille et le jour J (tout le monde)', () => {
  const db = openDb(':memory:');
  let t = Date.UTC(2026, 11, 1, 8);
  const sent: { to: string; step: string; paid: boolean }[] = [];
  const m = cotisationsModule({ db, fail: (s, msg) => { throw new Error(`${s} ${msg}`); }, now: () => t,
    notify: (to, p: any, wake) => { if (wake && p.action === 'reminder') sent.push({ to, step: p.step, paid: p.paid }); } });
  for (const [id, name] of [['u1', 'fatoumata'], ['u2', 'moussa'], ['u3', 'mohamed']]) {
    db.prepare("INSERT INTO users (id, username, identity_key, enc_key, enc_sig, created_at) VALUES (?, ?, 'k', 'k', 's', 0)").run(id, name);
  }
  db.prepare("INSERT INTO conversations (id, type, name, created_by, created_at) VALUES ('g', 'group', 'Grin', 'u1', 0)").run();
  for (const id of ['u1', 'u2', 'u3']) db.prepare("INSERT INTO members (conv_id, user_id, role, joined_at) VALUES ('g', ?, 'member', 0)").run(id);
  const event = t + 10 * DAY;
  db.prepare(`INSERT INTO cotisations (id, conv_id, created_by, kind, title, beneficiary_id, collector_id, event_at, amount, created_at)
    VALUES ('c', 'g', 'u1', 'mariage', 'Mariage de Mohamed', 'u3', 'u1', ?, 2000, ?)`).run(event, t);
  db.prepare("INSERT INTO cotisation_payments VALUES ('c', 'u1', 2000, 'u1', ?)").run(t);

  assert.equal(m.remindDue(), 0);
  t = event - 3 * DAY;
  m.remindDue();
  assert.deepEqual(sent, [{ to: 'u2', step: 'j3', paid: false }], 'seul Moussa n’a pas payé');
  m.remindDue();
  assert.equal(sent.length, 1, 'jamais deux fois');
  sent.length = 0;
  t = event - DAY;
  m.remindDue();
  assert.deepEqual(sent.map((s) => s.to).sort(), ['u1', 'u2', 'u3']);
  assert.ok(sent.every((s) => s.step === 'veille'));
  sent.length = 0;
  t = event - 2 * 3600_000;
  m.remindDue();
  assert.equal(sent.length, 3);
  assert.ok(sent.every((s) => s.step === 'jour'));
  sent.length = 0;
  t = event + 1;
  m.remindDue();
  assert.equal(sent.length, 0, 'rien après l’événement');

  // Annoncé la veille : pas de rappel « 3 jours avant » ni « veille » en retard, mais celui du jour J.
  db.prepare(`INSERT INTO cotisations (id, conv_id, created_by, kind, title, beneficiary_name, collector_id, event_at, created_at)
    VALUES ('d', 'g', 'u1', 'deces', 'Décès', 'Famille Doumbia', 'u1', ?, ?)`).run(t + 20 * 3600_000, t);
  m.remindDue();
  assert.equal(sent.length, 0);
  t += 18 * 3600_000;
  m.remindDue();
  assert.equal(sent.length, 3);
  assert.ok(sent.every((s) => s.step === 'jour'));
  db.close();
});
