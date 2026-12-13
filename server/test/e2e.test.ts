import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { createHash } from 'node:crypto';
import WebSocket from 'ws';
import { buildApp } from '../src/app.ts';
import { AxisClient, decryptFile, encryptFile, encryptMessage } from '../client/axis-client.ts';

const ADMIN = 'secret-du-proprietaire-123456';
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';
let dir = '';

async function invite() {
  const r = await fetch(base + '/api/admin/invites', { method: 'POST', headers: { authorization: `Bearer ${ADMIN}` } });
  return (await r.json()).code as string;
}
async function user(name: string) {
  const c = new AxisClient(base);
  await c.register(await invite(), name);
  await c.login();
  return c;
}

before(async () => {
  dir = mkdtempSync(join(tmpdir(), 'axis-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN, turnSecret: 'turn-secret', turnUrls: ['turn:example.org:3478'], stunUrls: ['stun:example.org:3478', 'turn:example.org:3478?transport=tcp'] });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('inscription uniquement sur invitation du propriétaire', async () => {
  const c = new AxisClient(base);
  await assert.rejects(c.register('faux-code', 'intrus'), /invitation/);
  const r = await fetch(base + '/api/admin/invites', { method: 'POST', headers: { authorization: 'Bearer mauvais-secret-xxxxxx' } });
  assert.equal(r.status, 403);
  const code = await invite();
  await new AxisClient(base).register(code, 'premier');
  await assert.rejects(new AxisClient(base).register(code, 'second'), /déjà utilisé/);
});

test('connexion par signature : impossible sans la clé privée', async () => {
  const alice = await user('alice1');
  const mallory = new AxisClient(base, undefined, 'alice1'); // autre clé, même nom
  await assert.rejects(mallory.login(), /signature/);
  assert.ok(alice.token);
});

test('discussion 1:1 chiffrée de bout en bout, illisible pour le serveur', async () => {
  const alice = await user('alice2');
  const bob = await user('bob2');
  const conv = await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'bob2' });
  const secret = 'Rendez-vous à 18h, code 4242';
  await alice.send(conv.id, { type: 'text', text: secret });

  // Le serveur ne contient jamais le texte en clair.
  const db = new DatabaseSync(join(dir, 'axis.db'));
  const dump = JSON.stringify(db.prepare('SELECT payload FROM queue').all());
  db.close();
  assert.ok(!dump.includes('4242') && !dump.includes('Rendez-vous'));

  const inbox = (await bob.inbox()).filter((e) => e.content);
  assert.equal(inbox.length, 1);
  assert.equal(inbox[0].content.text, secret);
  assert.equal(inbox[0].from, 'alice2');
  assert.equal((await bob.inbox()).length, 0, 'messages supprimés du serveur après accusé de réception');
});

test('le serveur refuse un message falsifié', async () => {
  const alice = await user('alice3');
  const bob = await user('bob3');
  const conv = await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'bob3' });
  const bobKeys = await alice.call('GET', '/api/users/bob3');
  const env = encryptMessage(alice.id, alice.userId, conv.id, [bobKeys], { type: 'text', text: 'ok' });
  env.ct = Buffer.from('contenu remplacé').toString('base64');
  await assert.rejects(alice.call('POST', '/api/messages', { envelope: env }), /signature/);
  // Bob ne peut pas envoyer au nom d'Alice
  const forged = encryptMessage(bob.id, alice.userId, conv.id, [bobKeys], { type: 'text', text: 'faux' });
  await assert.rejects(bob.call('POST', '/api/messages', { envelope: forged }), /invalide/);
});

test('groupes : créer, inviter, rejoindre, quitter', async () => {
  const ana = await user('ana');
  const ben = await user('ben');
  const cleo = await user('cleo');
  const dan = await user('dan');

  const g = await ana.call('POST', '/api/conversations', { type: 'group', name: 'Famille', members: ['ben'] });
  assert.equal(g.members.length, 2);
  assert.ok(g.inviteCode, 'l’admin voit le lien d’invitation');

  await ana.call('POST', `/api/conversations/${g.id}/members`, { username: 'cleo' });
  await assert.rejects(ben.call('POST', `/api/conversations/${g.id}/members`, { username: 'dan' }), /administrateur/);
  const joined = await dan.call('POST', '/api/conversations/join', { code: g.inviteCode });
  assert.equal(joined.members.length, 4);
  assert.equal(joined.inviteCode, undefined, 'un simple membre ne voit pas le lien');

  await ben.inbox(); await cleo.inbox(); await dan.inbox();
  await ana.send(g.id, { type: 'text', text: 'Bonjour le groupe' });
  for (const c of [ben, cleo, dan]) {
    const msgs = (await c.inbox()).filter((e) => e.content);
    assert.equal(msgs[0].content.text, 'Bonjour le groupe');
  }

  await cleo.call('POST', `/api/conversations/${g.id}/leave`);
  await assert.rejects(cleo.call('GET', `/api/conversations/${g.id}`), /introuvable/);
  const r = await ana.send(g.id, { type: 'text', text: 'Cléo est partie' });
  assert.equal(r.result.delivered, 2);
  assert.equal((await cleo.inbox()).filter((e) => e.content).length, 0, 'un ancien membre ne reçoit plus rien');

  // L'admin quitte : un autre membre devient admin.
  await ana.call('POST', `/api/conversations/${g.id}/leave`);
  const after = await ben.call('GET', `/api/conversations/${g.id}`);
  assert.equal(after.members.find((m: any) => m.username === 'ben').role, 'admin');
});

test('groupes : ajout par nom affiché ou majuscules, plusieurs à la fois, et lignes « a rejoint / a ajouté / a quitté »', async () => {
  const awa = await user('awa_g');
  const moussa = await user('moussa_g');
  const fanta = await user('fanta_g');
  const issa = await user('issa_g');
  await fanta.call('PUT', '/api/me/name', { name: 'Fanta Traoré' });

  const g = await awa.call('POST', '/api/conversations', { type: 'group', name: 'Équipe', members: [] });
  // Nom d'utilisateur avec majuscules et @, et nom affiché : les deux marchent, en un seul envoi.
  const v = await awa.call('POST', `/api/conversations/${g.id}/members`, { usernames: ['@Moussa_G', 'fanta traoré'] });
  assert.deepEqual(v.members.map((m: any) => m.username).sort(), ['awa_g', 'fanta_g', 'moussa_g']);
  await assert.rejects(awa.call('POST', `/api/conversations/${g.id}/members`, { username: 'personne_x' }), /inconnu : « personne_x »/);
  await assert.rejects(awa.call('POST', `/api/conversations/${g.id}/members`, { username: 'moussa_g' }), /déjà dans le groupe/);

  const added = (await moussa.inbox()).find((e) => e.kind === 'conv' && e.action === 'member_added');
  assert.equal(added.actor, awa.userId);
  assert.deepEqual([...added.targets].sort(), [moussa.userId, fanta.userId].sort());
  assert.equal(added.names[fanta.userId], 'Fanta Traoré');
  assert.equal(added.groupName, 'Équipe');
  assert.ok(added.eid && added.ts);

  // Rejoindre en collant tout le message d'invitation : le code est retrouvé ; rejoindre deux fois ne répète rien.
  await moussa.inbox();
  await issa.call('POST', '/api/conversations/join', { code: `Rejoins le groupe\nCode du groupe : ${v.inviteCode}` });
  await issa.call('POST', '/api/conversations/join', { code: v.inviteCode });
  const joins = (await moussa.inbox()).filter((e) => e.kind === 'conv' && e.action === 'member_joined');
  assert.equal(joins.length, 1);
  assert.equal(joins[0].names[issa.userId], 'issa_g');

  await issa.call('POST', `/api/conversations/${g.id}/leave`);
  const left = (await moussa.inbox()).find((e) => e.kind === 'conv' && e.action === 'member_left');
  assert.deepEqual(left.targets, [issa.userId]);
});

test('pièce jointe chiffrée (photo, document, vocal)', async () => {
  const alice = await user('alice4');
  const bob = await user('bob4');
  const conv = await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'bob4' });
  const photo = Buffer.from('JPEG...données de la photo...'.repeat(1000));
  const enc = encryptFile(photo);
  const up = await alice.call('POST', '/api/blobs', undefined, enc.blob);
  await alice.send(conv.id, { type: 'image', name: 'plage.jpg', mime: 'image/jpeg', size: photo.length, blob: up.id, key: enc.key, nonce: enc.nonce });

  const stored = readFileSync(join(dir, 'blobs', readdirSync(join(dir, 'blobs')).find((f) => f === up.id)!));
  assert.ok(!stored.includes(Buffer.from('JPEG')), 'le fichier stocké est chiffré');

  const msg = (await bob.inbox()).find((e) => e.content)!;
  const blob = await bob.call('GET', `/api/blobs/${msg.content.blob}`);
  assert.deepEqual(decryptFile(blob, msg.content.key, msg.content.nonce), photo);
});

test('livraison instantanée par WebSocket', async () => {
  const alice = await user('alice5');
  const bob = await user('bob5');
  const conv = await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'bob5' });
  await bob.inbox();
  const ws = new WebSocket(base.replace('http', 'ws') + `/api/ws?token=${bob.token}`);
  await new Promise((r) => ws.once('open', r));
  const got = new Promise<any>((r) => ws.on('message', (d) => { const m = JSON.parse(String(d)); if (m.payload?.kind === 'message') r(m); }));
  await alice.send(conv.id, { type: 'text', text: 'en direct' });
  const m = await got;
  assert.equal(m.payload.envelope.conv, conv.id);
  ws.close();
});

test('appels : identifiants TURN temporaires et relais de signalisation', async () => {
  const alice = await user('alice6');
  const bob = await user('bob6');
  const eve = await user('eve6');
  const ice = await alice.call('GET', '/api/turn');
  const turn = ice.iceServers.find((s: any) => s.username);
  assert.match(turn.username, new RegExp(`^\\d+:${alice.userId}$`));
  const { createHmac } = await import('node:crypto');
  assert.equal(turn.credential, createHmac('sha1', 'turn-secret').update(turn.username).digest('base64'));
  for (const s of ice.iceServers) for (const u of [].concat(s.urls)) if (/^turns?:/.test(u)) assert.ok(s.username && s.credential, 'turn: toujours avec identifiants');

  await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'bob6' });
  const open = async (c: AxisClient) => { const ws = new WebSocket(base.replace('http', 'ws') + `/api/ws?token=${c.token}`); await new Promise((r) => ws.once('open', r)); return ws; };
  const wa = await open(alice);
  // Bob hors ligne : l'appelant est prévenu
  const offline = new Promise<any>((r) => wa.on('message', (d) => { const m = JSON.parse(String(d)); if (m.type === 'signal-offline') r(m); }));
  wa.send(JSON.stringify({ type: 'signal', to: bob.userId, data: { x: 1 } }));
  assert.equal((await offline).to, bob.userId);

  const wb = await open(bob);
  const got = new Promise<any>((r) => wb.on('message', (d) => { const m = JSON.parse(String(d)); if (m.type === 'signal') r(m); }));
  wa.send(JSON.stringify({ type: 'signal', to: bob.userId, data: { kind: 'offer' } }));
  const m = await got;
  assert.equal(m.from, alice.userId);
  assert.equal(m.data.kind, 'offer');

  // Eve ne partage aucune conversation avec Bob : rien n'est relayé
  const we = await open(eve);
  let leaked = false;
  wb.on('message', (d) => { if (JSON.parse(String(d)).from === eve.userId) leaked = true; });
  we.send(JSON.stringify({ type: 'signal', to: bob.userId, data: { kind: 'offer' } }));
  await new Promise((r) => setTimeout(r, 200));
  assert.equal(leaked, false);
  wa.close(); wb.close(); we.close();
});

test('photo de profil : envoi, lecture par un contact, suppression', async () => {
  const alice = await user('alice9');
  const bob = await user('bob9');
  const conv = await alice.call('POST', '/api/conversations', { type: 'direct', peer: 'bob9' });
  const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(32, 7)]);
  const put = (body: Buffer, type: string) =>
    fetch(base + '/api/me/avatar', { method: 'PUT', headers: { authorization: `Bearer ${alice.token}`, 'content-type': type }, body: new Uint8Array(body) });
  assert.equal((await put(Buffer.from('pas une image'), 'image/png')).status, 400);
  const r = await put(png, 'image/png');
  assert.equal(r.status, 200);
  const { avatarVer } = await r.json();
  assert.ok(avatarVer > 0);
  const view = await bob.call('GET', `/api/conversations/${conv.id}`);
  assert.equal(view.members.find((m: any) => m.username === 'alice9').avatarVer, avatarVer);
  const img = await fetch(base + `/api/users/id/${alice.userId}/avatar`, { headers: { authorization: `Bearer ${bob.token}` } });
  assert.equal(img.headers.get('content-type'), 'image/png');
  assert.deepEqual(Buffer.from(await img.arrayBuffer()), png);
  assert.equal((await fetch(base + `/api/users/id/${alice.userId}/avatar`)).status, 401);
  const events = await bob.call('GET', '/api/events');
  assert.ok(events.some((e: any) => e.payload.kind === 'profile' && e.payload.userId === alice.userId));
  await fetch(base + '/api/me/avatar', { method: 'DELETE', headers: { authorization: `Bearer ${alice.token}` } });
  assert.equal((await fetch(base + `/api/users/id/${alice.userId}/avatar`, { headers: { authorization: `Bearer ${bob.token}` } })).status, 404);
});

test('invitations du propriétaire : code lisible, nom réservé, révocation', async () => {
  const admin = (method: string, path: string, body?: object) =>
    fetch(base + path, { method, headers: { authorization: `Bearer ${ADMIN}`, ...(body ? { 'content-type': 'application/json' } : {}) }, body: body ? JSON.stringify(body) : undefined });
  assert.equal((await fetch(base + '/api/admin/check', { headers: { authorization: 'Bearer mauvais-secret-xxxxxx' } })).status, 403);
  assert.equal((await admin('GET', '/api/admin/check')).status, 200);
  const inv = await (await admin('POST', '/api/admin/invites', { username: 'moussa', note: 'Moussa (frère)' })).json();
  assert.match(inv.code, /^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$/);
  assert.deepEqual(await (await fetch(base + `/api/invites/${inv.code}`)).json(), { valid: true, username: 'moussa' });
  // Nom réservé : un autre nom est refusé ; le code tapé en minuscules sans tirets est accepté.
  await assert.rejects(new AxisClient(base).register(inv.code, 'autre'), /réservée/);
  const m = new AxisClient(base);
  await m.register(inv.code.toLowerCase().replace(/-/g, ' '), 'moussa');
  assert.equal((await fetch(base + `/api/invites/${inv.code}`)).status, 404);
  const inv2 = await (await admin('POST', '/api/admin/invites', {})).json();
  assert.ok((await (await admin('GET', '/api/admin/invites')).json()).some((i: any) => i.code === inv2.code));
  await admin('DELETE', `/api/admin/invites/${inv2.code}`);
  assert.ok(!(await (await admin('GET', '/api/admin/invites')).json()).some((i: any) => i.code === inv2.code));
});

test('en-têtes de sécurité : pas d’affichage dans le cadre d’un autre site', async () => {
  const r = await fetch(base + '/health');
  assert.equal(r.headers.get('x-frame-options'), 'DENY');
  assert.equal(r.headers.get('x-content-type-options'), 'nosniff');
  assert.equal(r.headers.get('content-security-policy'), "frame-ancestors 'none'");
});

test('sauvegarde chiffrée des clés : reconnexion avec mot de passe, essais limités', async () => {
  const a = await user('awa');
  const auth = 'A'.repeat(43);
  const backup = { kdf: 'pbkdf2-sha256', iter: 200000, salt: 'c2FsdA==', nonce: 'bm9uY2U=', ct: 'Y2hpZmZyw6k=', auth };
  assert.equal((await a.call('PUT', '/api/me/backup', backup)).ok, true);
  assert.equal((await a.call('GET', '/api/me')).hasBackup, true);
  const post = (path: string, body: object) => fetch(base + path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
  assert.deepEqual(await (await post('/api/backup/params', { username: 'awa' })).json(), { salt: 'c2FsdA==', iter: 200000, kdf: 'pbkdf2-sha256' });
  // Connexion par numéro de téléphone (empreinte) au lieu du nom d'utilisateur.
  const ph = createHash('sha256').update('axis-phone-v1:+22370112233').digest('hex');
  assert.equal((await post('/api/backup/params', { phoneHash: ph })).status, 404);
  await a.call('PUT', '/api/me/phone', { phoneHash: ph });
  // Le numéro seul ne révèle pas le nom du compte : il faut le bon mot de passe (fetch).
  const byPhoneParams = await (await post('/api/backup/params', { phoneHash: ph })).json();
  assert.equal(byPhoneParams.salt, backup.salt);
  assert.equal(byPhoneParams.username, undefined);
  const byPhone = await (await post('/api/backup/fetch', { phoneHash: ph, auth })).json();
  assert.equal(byPhone.username, 'awa');
  assert.equal(byPhone.ct, backup.ct);
  assert.equal((await post('/api/backup/fetch', { username: 'awa', auth: 'faux' })).status, 401);
  const ok = await (await post('/api/backup/fetch', { username: 'awa', auth })).json();
  assert.equal(ok.ct, backup.ct);
  assert.equal(ok.userId, a.userId);
  assert.equal(ok.authHash, undefined);
  for (let i = 0; i < 10; i++) await post('/api/backup/fetch', { username: 'awa', auth: 'faux' });
  assert.equal((await post('/api/backup/fetch', { username: 'awa', auth })).status, 429);
});

test('numéro de téléphone : empreinte seulement, recherche par contacts', async () => {
  const h = (n: string) => createHash('sha256').update('axis-phone-v1:' + n).digest('hex');
  const a = await user('fanta');
  const b = await user('ibrahim');
  await b.call('PUT', '/api/me/phone', { phoneHash: h('+22374745758') });
  await assert.rejects(a.call('PUT', '/api/me/phone', { phoneHash: h('+22374745758') }), /déjà utilisé/);
  const found = await a.call('POST', '/api/users/lookup', { hashes: [h('+22374745758'), h('+22300000000')] });
  assert.deepEqual(found.map((u: any) => u.username), ['ibrahim']);
  const db = new DatabaseSync(join(dir, 'axis.db'));
  assert.ok(!JSON.stringify(db.prepare('SELECT * FROM users').all()).includes('74745758'));
  db.close();
  // Essayer tous les numéros pour retrouver ceux des comptes : limité à 10 000 numéros différents par jour.
  const batch = (from: number) => Array.from({ length: 5000 }, (_, i) => h(`+2237${String(from + i).padStart(7, '0')}`));
  await a.call('POST', '/api/users/lookup', { hashes: batch(0) });
  await a.call('POST', '/api/users/lookup', { hashes: batch(0) }); // mêmes numéros : ne compte pas deux fois
  await a.call('POST', '/api/users/lookup', { hashes: batch(5000).slice(2) }); // 2 + 5 000 + 4 998 = 10 000
  await assert.rejects(a.call('POST', '/api/users/lookup', { hashes: batch(10_000) }), /trop de numéros/);
  assert.equal((await a.call('POST', '/api/users/lookup', { hashes: [h('+22374745758')] })).length, 1); // déjà cherché : toujours permis
});

test('un membre invite un proche : inscription autonome et discussion créée', async () => {
  const k = await user('kadi');
  const { code } = await k.call('POST', '/api/invites', { note: 'Maman' });
  assert.match(code, /^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$/);
  const m = new AxisClient(base);
  await m.register(code, 'maman');
  await m.login();
  const convs = await m.call('GET', '/api/conversations');
  assert.equal(convs.length, 1);
  assert.deepEqual(convs[0].members.map((x: any) => x.username).sort(), ['kadi', 'maman']);
  for (let i = 0; i < 19; i++) await k.call('POST', '/api/invites', {});
  await assert.rejects(k.call('POST', '/api/invites', {}), /limite/);
});

test('compte Business : demande, activation par le propriétaire, badge et catalogue visibles', async () => {
  const shop = await user('boutique');
  const client = await user('cliente');
  const adm = (path: string, init: RequestInit = {}) =>
    fetch(base + path, { ...init, headers: { authorization: `Bearer ${ADMIN}`, 'content-type': 'application/json', ...(init.headers ?? {}) } });
  await adm('/api/admin/settings', { method: 'PUT', body: JSON.stringify({ businessPayment: '5 000 FCFA par Orange Money au 70 00 00 00', paymentsOpen: true }) });
  assert.match((await client.call('GET', '/api/business/info')).payment, /Orange Money/);

  const p = await shop.call('PUT', '/api/business/me', { name: 'Boutique Awa', category: 'Mode', hours: '8h-20h' });
  assert.equal(p.status, 'pending');
  const item = await shop.call('POST', '/api/business/me/catalog', { name: 'Robe wax', price: '15 000 FCFA' });
  const png = Buffer.from('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082', 'hex');
  const r = await fetch(`${base}/api/business/me/catalog/${item.id}/image`, { method: 'PUT', headers: { authorization: `Bearer ${shop.token}`, 'content-type': 'image/png' }, body: new Uint8Array(png) });
  assert.equal(r.status, 200);

  // Pas encore visible : en attente de paiement.
  await assert.rejects(client.call('GET', `/api/business/${shop.userId}`), /Business/);
  assert.equal((await client.call('GET', '/api/businesses')).length, 0);
  assert.equal((await fetch(base + '/api/admin/businesses', { headers: { authorization: 'Bearer mauvais-secret-xxxxxx' } })).status, 403);

  const list = await (await adm('/api/admin/businesses')).json();
  assert.equal(list[0].username, 'boutique');
  assert.equal(list[0].status, 'pending');
  assert.equal((await adm(`/api/admin/businesses/${shop.userId}/status`, { method: 'POST', body: JSON.stringify({ status: 'active' }) })).status, 200);

  const pub = await client.call('GET', `/api/business/${shop.userId}`);
  assert.equal(pub.profile.verified, true);
  assert.equal(pub.catalog[0].price, '15 000 FCFA');
  const img = await fetch(`${base}/api/business/catalog/${item.id}/image`, { headers: { authorization: `Bearer ${client.token}` } });
  assert.equal(img.status, 200);
  assert.deepEqual((await client.call('GET', '/api/businesses?q=awa')).map((b: any) => b.name), ['Boutique Awa']);
  const conv = await client.call('POST', '/api/conversations', { type: 'direct', peer: 'boutique' });
  assert.equal(conv.members.find((m: any) => m.username === 'boutique').business, 'Boutique Awa');
  assert.equal((await client.call('GET', `/api/users/id/${shop.userId}`)).business, 'Boutique Awa');
  // Un client ne peut pas modifier le catalogue d'un autre.
  await assert.rejects(client.call('DELETE', `/api/business/me/catalog/${item.id}`), /introuvable/);
});

test('inscriptions libres : interrupteur du propriétaire', async () => {
  const set = (open: boolean) => fetch(base + '/api/admin/settings', { method: 'PUT', headers: { authorization: `Bearer ${ADMIN}`, 'content-type': 'application/json' }, body: JSON.stringify({ openRegistration: open }) });
  assert.equal((await (await fetch(base + '/api/registration')).json()).open, false);
  await assert.rejects(new AxisClient(base).register('', 'libre1'), /invitation/);
  await set(true);
  assert.equal((await (await fetch(base + '/api/registration')).json()).open, true);
  const c = new AxisClient(base);
  await c.register('', 'libre1');
  await c.login();
  await assert.rejects(new AxisClient(base).register('FAUX-CODE-XXXX', 'libre2'), /invitation/); // un code donné doit être valide
  await set(false);
  await assert.rejects(new AxisClient(base).register('', 'libre3'), /invitation/);
});

test('nom affiché : modifié par l’utilisateur ou le propriétaire, visible par ses contacts', async () => {
  const t = await user('tikidamaiga');
  const m = await user('moussa9');
  const conv = await m.call('POST', '/api/conversations', { type: 'direct', peer: 'tikidamaiga' });
  await t.call('PUT', '/api/me/name', { name: '  Tiguida   Maïga ' });
  let c = await m.call('GET', `/api/conversations/${conv.id}`);
  assert.equal(c.members.find((x: any) => x.id === t.userId).displayName, 'Tiguida Maïga');
  assert.equal(c.members.find((x: any) => x.id === t.userId).username, 'tikidamaiga'); // connexion inchangée
  const r = await fetch(`${base}/api/admin/users/${t.userId}/name`, { method: 'PUT', headers: { authorization: `Bearer ${ADMIN}`, 'content-type': 'application/json' }, body: JSON.stringify({ name: 'Tiguida' }) });
  assert.equal(r.status, 200);
  assert.equal((await m.call('GET', `/api/users/id/${t.userId}`)).displayName, 'Tiguida');
  await assert.rejects(t.call('PUT', '/api/me/name', { name: 'x'.repeat(41) }), /trop long/);
  const ev = (await m.call('GET', '/api/events')).filter((e: any) => e.payload.kind === 'profile' && e.payload.userId === t.userId);
  assert.ok(ev.length >= 2);
  await t.login(); // toujours possible avec le nom d'utilisateur
});

test('sauvegarde des discussions : stockée chiffrée, réservée à son propriétaire', async () => {
  const a = await user('sauve1');
  const b = await user('sauve2');
  assert.equal((await a.call('GET', '/api/me/history/info')).exists, false);
  await assert.rejects(a.call('PUT', '/api/me/history', undefined, Buffer.from('texte en clair')), /chiffrée/);
  const blob = Buffer.concat([Buffer.from('AXH1'), Buffer.alloc(60, 7)]);
  await a.call('PUT', '/api/me/history', undefined, blob);
  const info = await a.call('GET', '/api/me/history/info');
  assert.equal(info.size, 64);
  const r = await fetch(base + '/api/me/history', { headers: { authorization: `Bearer ${a.token}` } });
  assert.deepEqual(Buffer.from(await r.arrayBuffer()), blob);
  assert.equal((await b.call('GET', '/api/me/history/info')).exists, false);
});

test('un utilisateur peut supprimer son compte (exigé par Google Play)', async () => {
  const del = await user('partant1');
  const reste = await user('reste1');
  const g = await del.call('POST', '/api/conversations', { type: 'group', name: 'Club', members: ['reste1'] });
  await del.call('POST', '/api/conversations', { type: 'group', name: 'Seul' });
  await del.call('POST', '/api/blobs', undefined, Buffer.from('fichier'));
  assert.deepEqual(await del.call('DELETE', '/api/me'), { ok: true });
  await assert.rejects(del.call('GET', '/api/me'), (e: any) => e.status === 401);
  // La discussion de groupe reste pour les autres membres.
  const convs = await reste.call('GET', '/api/conversations');
  assert.ok(JSON.stringify(convs).includes(g.id));
  const r = await fetch(base + '/api/users/partant1', { headers: { authorization: `Bearer ${reste.token}` } });
  assert.equal(r.status, 404);
});
