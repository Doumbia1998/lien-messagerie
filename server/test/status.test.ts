import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { buildApp } from '../src/app.ts';
import { AxisClient, decryptFile, decryptMessage, encryptFile, encryptMessage } from '../client/axis-client.ts';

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

before(async () => {
  dir = mkdtempSync(join(tmpdir(), 'axis-status-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('statut chiffré visible par les contacts seulement, avec la liste des vues', async () => {
  const alice = await user('st_alice');
  const bob = await user('st_bob');
  const eve = await user('st_eve'); // pas en contact avec Alice
  await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'st_bob' });

  const photo = Buffer.from('photo secrète du statut');
  const enc = encryptFile(photo);
  const up = await alice.call('POST', '/api/blobs', undefined, enc.blob);
  // Alice chiffre aussi pour Eve : le serveur doit retirer sa clé (pas un contact).
  const recipients = await keysOf(alice, [alice.userId, bob.userId, eve.userId]);
  const env = encryptMessage(alice.id, alice.userId, 'status', recipients, { type: 'image', blob: up.id, key: enc.key, nonce: enc.nonce, caption: 'Coucou 4242' });
  const r = await alice.call('POST', '/api/statuses', { envelope: env, blob: up.id });
  assert.equal(r.audience, 1);

  const db = new DatabaseSync(join(dir, 'axis.db'));
  assert.ok(!JSON.stringify(db.prepare('SELECT envelope FROM statuses').all()).includes('4242'), 'le serveur ne lit pas le statut');
  db.close();

  assert.equal((await eve.call('GET', '/api/statuses')).length, 0);
  const list = await bob.call('GET', '/api/statuses');
  assert.equal(list.length, 1);
  assert.equal(list[0].seen, false);
  assert.deepEqual(Object.keys(list[0].envelope.keys), [bob.userId]);
  const aliceKeys = (await keysOf(bob, [alice.userId]))[0];
  const content = decryptMessage(bob.id, bob.userId, list[0].envelope, aliceKeys);
  assert.equal(content.caption, 'Coucou 4242');
  const blob = await bob.call('GET', `/api/blobs/${content.blob}`);
  assert.equal(decryptFile(blob, content.key, content.nonce).toString(), photo.toString());

  // Mon propre statut, avec le nombre de vues.
  const mine = await alice.call('GET', '/api/statuses');
  assert.equal(mine[0].views, 0);
  await bob.call('POST', `/api/statuses/${r.id}/view`);
  await bob.call('POST', `/api/statuses/${r.id}/view`); // compté une seule fois
  assert.equal((await bob.call('GET', '/api/statuses'))[0].seen, true);
  const views = await alice.call('GET', `/api/statuses/${r.id}/views`);
  assert.equal(views.length, 1);
  assert.equal(views[0].username, 'st_bob');
  await assert.rejects(bob.call('GET', `/api/statuses/${r.id}/views`), /introuvable/);
  await assert.rejects(eve.call('POST', `/api/statuses/${r.id}/view`), /introuvable/);

  // Bob est prévenu du nouveau statut ; Alice de la vue.
  assert.ok((await bob.inbox()).some((e) => e.kind === 'status' && e.action === 'new'));
  assert.ok((await alice.inbox()).some((e) => e.kind === 'status' && e.action === 'view'));

  // Suppression : statut et photo effacés du serveur.
  await assert.rejects(bob.call('DELETE', `/api/statuses/${r.id}`), /introuvable/);
  await alice.call('DELETE', `/api/statuses/${r.id}`);
  assert.equal((await bob.call('GET', '/api/statuses')).length, 0);
  assert.ok(!existsSync(join(dir, 'blobs', up.id)));
});

test('un statut expire au bout de 24 h, avec sa pièce jointe', async () => {
  const alice = await user('st_alice2');
  const bob = await user('st_bob2');
  await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'st_bob2' });
  const enc = encryptFile(Buffer.from('vidéo'));
  const up = await alice.call('POST', '/api/blobs', undefined, enc.blob);
  const env = encryptMessage(alice.id, alice.userId, 'status', await keysOf(alice, [alice.userId, bob.userId]), { type: 'video', blob: up.id, key: enc.key, nonce: enc.nonce });
  const r = await alice.call('POST', '/api/statuses', { envelope: env, blob: up.id });
  assert.ok(r.expiresAt - r.createdAt === 24 * 3600 * 1000);
  // Le statut est daté d'il y a plus de 24 h.
  const db = new DatabaseSync(join(dir, 'axis.db'));
  db.prepare('UPDATE statuses SET expires_at = ? WHERE id = ?').run(Date.now() - 1, r.id);
  db.close();
  assert.equal((await bob.call('GET', '/api/statuses')).length, 0);
  assert.ok(!existsSync(join(dir, 'blobs', up.id)));
});

test('le serveur refuse un statut falsifié ou publié au nom d’un autre', async () => {
  const alice = await user('st_alice3');
  const bob = await user('st_bob3');
  const env = encryptMessage(alice.id, alice.userId, 'status', await keysOf(alice, [alice.userId]), { type: 'text', text: 'ok' });
  await assert.rejects(bob.call('POST', '/api/statuses', { envelope: env }), /invalide/);
  env.ct = Buffer.from('autre').toString('base64');
  await assert.rejects(alice.call('POST', '/api/statuses', { envelope: env }), /signature/);
  const other = encryptMessage(alice.id, alice.userId, 'conv-x', await keysOf(alice, [alice.userId]), { type: 'text', text: 'ok' });
  await assert.rejects(alice.call('POST', '/api/statuses', { envelope: other }), /invalide/);
});

test('réactions et commentaires chiffrés sur une story', async () => {
  const alice = await user('st_alice4');
  const bob = await user('st_bob4');
  const eve = await user('st_eve4');
  await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'st_bob4' });
  const env = encryptMessage(alice.id, alice.userId, 'status', await keysOf(alice, [alice.userId, bob.userId]), { type: 'text', text: 'Story' });
  const r = await alice.call('POST', '/api/statuses', { envelope: env });

  await assert.rejects(bob.call('PUT', `/api/statuses/${r.id}/reaction`, { emoji: '💩' }), /inconnue/);
  await assert.rejects(eve.call('PUT', `/api/statuses/${r.id}/reaction`, { emoji: '❤️' }), /introuvable/);
  await assert.rejects(alice.call('PUT', `/api/statuses/${r.id}/reaction`, { emoji: '❤️' }), /propre/);
  await bob.call('PUT', `/api/statuses/${r.id}/reaction`, { emoji: '👍' });
  await bob.call('PUT', `/api/statuses/${r.id}/reaction`, { emoji: '❤️' }); // remplace la précédente
  assert.equal((await bob.call('GET', '/api/statuses'))[0].myReaction, '❤️');

  const ak = await keysOf(bob, [alice.userId, bob.userId]);
  const c = encryptMessage(bob.id, bob.userId, `story-comment:${r.id}`, ak, { type: 'text', text: 'Trop beau 4242' });
  await bob.call('POST', `/api/statuses/${r.id}/comments`, { envelope: c });
  const wrong = encryptMessage(bob.id, bob.userId, 'story-comment:autre', ak, { type: 'text', text: 'x' });
  await assert.rejects(bob.call('POST', `/api/statuses/${r.id}/comments`, { envelope: wrong }), /invalide/);

  const db = new DatabaseSync(join(dir, 'axis.db'));
  assert.ok(!JSON.stringify(db.prepare('SELECT envelope FROM status_comments').all()).includes('4242'));
  db.close();

  // Enregistrer et partager : comptés une fois par personne, nombres visibles par tous.
  await bob.call('POST', `/api/statuses/${r.id}/actions`, { kind: 'save' });
  await bob.call('POST', `/api/statuses/${r.id}/actions`, { kind: 'save' });
  await bob.call('POST', `/api/statuses/${r.id}/actions`, { kind: 'share' });
  await alice.call('POST', `/api/statuses/${r.id}/actions`, { kind: 'share' });
  await assert.rejects(bob.call('POST', `/api/statuses/${r.id}/actions`, { kind: 'pirate' }), /inconnue/);
  await assert.rejects(eve.call('POST', `/api/statuses/${r.id}/actions`, { kind: 'save' }), /introuvable/);
  const seenByBob = (await bob.call('GET', '/api/statuses'))[0];
  assert.equal(seenByBob.likes, 1);
  assert.equal(seenByBob.saves, 1);
  assert.equal(seenByBob.shares, 2);
  assert.equal(seenByBob.saved, true);
  assert.equal(seenByBob.views, undefined, 'les vues restent réservées à l’auteur');
  assert.equal(seenByBob.comments, undefined, 'les commentaires restent privés');

  const mine = (await alice.call('GET', '/api/statuses'))[0];
  assert.equal(mine.saved, false);
  assert.equal(mine.views, 1);
  assert.equal(mine.reactions, 1);
  assert.equal(mine.comments, 1);
  const views = await alice.call('GET', `/api/statuses/${r.id}/views`);
  assert.equal(views[0].reaction, '❤️');
  const comments = await alice.call('GET', `/api/statuses/${r.id}/comments`);
  const bobKeys = (await keysOf(alice, [bob.userId]))[0];
  assert.equal(decryptMessage(alice.id, alice.userId, comments[0].envelope, bobKeys).text, 'Trop beau 4242');
  assert.equal((await bob.call('GET', `/api/statuses/${r.id}/comments`)).length, 1);

  await bob.call('PUT', `/api/statuses/${r.id}/reaction`, { emoji: '' });
  assert.equal((await alice.call('GET', '/api/statuses'))[0].reactions, 0);
  // Story supprimée : réactions et commentaires effacés avec elle.
  await alice.call('DELETE', `/api/statuses/${r.id}`);
  const db2 = new DatabaseSync(join(dir, 'axis.db'));
  assert.equal((db2.prepare('SELECT COUNT(*) AS n FROM status_comments WHERE status_id = ?').get(r.id) as any).n, 0);
  db2.close();
});
