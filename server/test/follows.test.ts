import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildApp } from '../src/app.ts';
import { AxisClient, encryptMessage } from '../client/axis-client.ts';

const ADMIN = 'secret-du-proprietaire-123456';
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';

async function user(name: string) {
  const r = await fetch(base + '/api/admin/invites', { method: 'POST', headers: { authorization: `Bearer ${ADMIN}` } });
  const c = new AxisClient(base);
  await c.register((await r.json()).code, name);
  await c.login();
  return c;
}

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-follows-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('suivre, ne plus suivre, compteurs et listes', async () => {
  const alice = await user('fo_alice');
  const bob = await user('fo_bob');
  const carol = await user('fo_carol');

  let p = await bob.call('GET', `/api/profiles/${alice.userId}`);
  assert.deepEqual([p.following, p.followers, p.likes, p.isFollowing], [0, 0, 0, false]);

  p = await bob.call('PUT', `/api/follows/${alice.userId}`);
  assert.equal(p.followers, 1);
  assert.equal(p.isFollowing, true);
  // Deux fois : compté une seule fois.
  p = await bob.call('PUT', `/api/follows/${alice.userId}`);
  assert.equal(p.followers, 1);
  await carol.call('PUT', `/api/follows/${alice.userId}`);
  await alice.call('PUT', `/api/follows/${bob.userId}`);

  p = await alice.call('GET', `/api/profiles/${alice.userId}`);
  assert.deepEqual([p.following, p.followers], [1, 2]);
  p = await alice.call('GET', `/api/profiles/${bob.userId}`);
  assert.equal(p.followsMe, true);
  assert.equal(p.isFollowing, true);

  const followers = await carol.call('GET', `/api/profiles/${alice.userId}/followers`);
  assert.deepEqual(followers.map((f: any) => f.username).sort(), ['fo_bob', 'fo_carol']);
  assert.equal(followers.find((f: any) => f.username === 'fo_carol').isMe, true);
  const following = await carol.call('GET', `/api/profiles/${alice.userId}/following`);
  assert.deepEqual(following.map((f: any) => f.username), ['fo_bob']);

  await assert.rejects(alice.call('PUT', `/api/follows/${alice.userId}`), /soi-même/);

  p = await carol.call('DELETE', `/api/follows/${alice.userId}`);
  assert.equal(p.followers, 1);
  assert.equal(p.isFollowing, false);

  // Alice retire Bob de ses abonnés.
  p = await alice.call('DELETE', `/api/followers/${bob.userId}`);
  assert.equal(p.followers, 0);
});

test('les « J’aime » reçus sur les stories restent comptés sur le profil', async () => {
  const dana = await user('fo_dana');
  const eric = await user('fo_eric');
  await dana.call('POST', '/api/conversations', { type: 'direct', peer: 'fo_eric' });
  const keys = await Promise.all([dana.userId, eric.userId].map((id) => dana.call('GET', `/api/users/id/${id}`)));
  const env = encryptMessage(dana.id, dana.userId, 'status', keys, { type: 'text', text: 'Bonjour' });
  const st = await dana.call('POST', '/api/statuses', { envelope: env });

  await eric.call('PUT', `/api/statuses/${st.id}/reaction`, { emoji: '❤️' });
  await eric.call('PUT', `/api/statuses/${st.id}/reaction`, { emoji: '🔥' }); // changement : pas un J'aime de plus
  let p = await eric.call('GET', `/api/profiles/${dana.userId}`);
  assert.equal(p.likes, 1);
  await eric.call('PUT', `/api/statuses/${st.id}/reaction`, { emoji: '' });
  p = await eric.call('GET', `/api/profiles/${dana.userId}`);
  assert.equal(p.likes, 0);
  await eric.call('PUT', `/api/statuses/${st.id}/reaction`, { emoji: '👍' });
  // La story supprimée, le J'aime reste sur le profil.
  await dana.call('DELETE', `/api/statuses/${st.id}`);
  p = await eric.call('GET', `/api/profiles/${dana.userId}`);
  assert.equal(p.likes, 1);
});
