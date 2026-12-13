import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildApp } from '../src/app.ts';
import { classroomPrice, newAccessCode, normalizeCode } from '../src/classrooms.ts';
import { AxisClient } from '../client/axis-client.ts';

const ADMIN = 'secret-du-proprietaire-123456';
const LK = { url: 'wss://live.exemple.test', apiKey: 'APIcle', apiSecret: 'secret-livekit-assez-long-pour-hs256' };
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
const events = async (c: AxisClient) => {
  const ev = await c.call('GET', '/api/events');
  if (ev.length) await c.call('POST', '/api/events/ack', { ids: ev.map((e: any) => e.qid) });
  return ev.map((e: any) => e.payload);
};
const inOneHour = () => Date.now() + 30 * 60_000;

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-classrooms-'));
  app = await buildApp({
    dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN, livekit: LK,
    fetch: (async () => new Response('{}')) as any,
  });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('prix selon le nombre de places, codes d’accès lisibles', () => {
  assert.deepEqual(classroomPrice(30, 500), { amount: 15_000, price: '15 000 FCFA (30 places × 500 FCFA)' });
  const c = newAccessCode();
  assert.match(c, /^[A-Z2-9]{4}-[A-Z2-9]{4}$/);
  assert.doesNotMatch(c, /[01OI]/);
  assert.equal(normalizeCode(' k7qm p2xa '), 'K7QMP2XA');
});

test('salle de classe : demande, validation, code d’accès, places, Live réservé aux inscrits, présence', async () => {
  const prof = await user('formatrice');
  const p1 = await user('eleve1');
  const p2 = await user('eleve2');
  const p3 = await user('eleve3');
  const outsider = await user('curieux');

  // Prix par défaut : 500 FCFA par place, de 5 à 300 places. Pendant la bêta, pas de paiement.
  let list = await prof.call('GET', '/api/classrooms');
  assert.equal(list.offer.seatPrice, 500);
  assert.equal(list.offer.paymentsOpen, false);
  assert.match(list.offer.notice, /gratuite/);

  await assert.rejects(prof.call('POST', '/api/classrooms', { title: 'Excel', startsAt: inOneHour(), durationMin: 120, seats: 2 }), /places invalide \(5 à 300\)/);
  await assert.rejects(prof.call('POST', '/api/classrooms', { title: 'Excel', startsAt: Date.now() - 3_600_000, durationMin: 120, seats: 10 }), /à venir/);
  await assert.rejects(prof.call('POST', '/api/classrooms', { title: 'Excel', startsAt: inOneHour(), durationMin: 60 * 9, seats: 10 }), /durée invalide/);

  // Pour le test : 2 places au minimum.
  assert.equal((await admin('PUT', '/api/admin/classrooms', { minSeats: 2, seatPrice: 1000 })).status, 200);
  assert.equal((await admin('PUT', '/api/admin/classrooms', { minSeats: 500 })).status, 400);
  const room = await prof.call('POST', '/api/classrooms', { title: 'Initiation à Excel', kind: 'classe', startsAt: inOneHour(), durationMin: 120, seats: 2 });
  assert.equal(room.status, 'pending');
  assert.equal(room.amount, 2000);
  assert.equal(room.code, null);
  await assert.rejects(prof.call('POST', `/api/classrooms/${room.id}/start`), /pas encore validée/);

  // Le propriétaire voit la demande et la valide : un code d'accès est créé, la formatrice est prévenue.
  let a = await admin('GET', '/api/admin/classrooms');
  assert.equal(a.body.rooms[0].id, room.id);
  assert.equal(a.body.rooms[0].status, 'pending');
  a = await admin('POST', `/api/admin/classrooms/${room.id}/approve`, {});
  assert.equal(a.status, 200);
  assert.ok((await events(prof)).some((e: any) => e.kind === 'classroom' && e.action === 'approved'));
  list = await prof.call('GET', '/api/classrooms');
  const mine = list.mine.find((r: any) => r.id === room.id);
  assert.equal(mine.status, 'approved');
  assert.match(mine.code, /^[A-Z2-9]{4}-[A-Z2-9]{4}$/);
  assert.equal(mine.canOpen, true);

  // Participants : code faux refusé, code juste (même mal tapé) accepté, salle complète au-delà des places.
  await assert.rejects(p1.call('POST', '/api/classrooms/join', { code: 'AAAA-BBBB' }), /Code d’accès inconnu/);
  const joined = await p1.call('POST', '/api/classrooms/join', { code: mine.code.toLowerCase().replace('-', ' ') });
  assert.equal(joined.title, 'Initiation à Excel');
  assert.equal(joined.code, undefined, 'un participant ne voit pas le code');
  await p2.call('POST', '/api/classrooms/join', { code: mine.code });
  await assert.rejects(p3.call('POST', '/api/classrooms/join', { code: mine.code }), /complète \(2 places\)/);
  await assert.rejects(prof.call('POST', '/api/classrooms/join', { code: mine.code }), /C’est ta salle/);
  assert.equal((await p1.call('GET', '/api/classrooms')).joined[0].id, room.id);

  // Ouverture : Live réservé aux inscrits, limité aux places louées.
  const start = await prof.call('POST', `/api/classrooms/${room.id}/start`);
  const liveId = start.live.id;
  assert.equal(start.live.limit, 2);
  assert.equal(start.live.classroom.id, room.id);
  assert.ok((await events(p1)).some((e: any) => e.kind === 'live' && e.action === 'start' && e.classroomId === room.id));
  assert.equal((await events(outsider)).filter((e: any) => e.kind === 'live').length, 0);
  assert.ok((await p1.call('GET', '/api/lives')).lives.some((l: any) => l.id === liveId));
  assert.ok(!(await outsider.call('GET', '/api/lives')).lives.some((l: any) => l.id === liveId));
  await assert.rejects(outsider.call('POST', `/api/lives/${liveId}/join`), /terminé/);
  await p1.call('POST', `/api/lives/${liveId}/join`);
  assert.equal((await p1.call('GET', `/api/classrooms/${room.id}`)).room.liveId, liveId);

  // Donner la parole : l'invité peut aussi partager son écran.
  await prof.call('POST', `/api/lives/${liveId}/stage/invite`, { userId: p1.userId });
  const stage = await p1.call('POST', `/api/lives/${liveId}/stage/join`);
  const payload = JSON.parse(Buffer.from(stage.token.split('.')[1], 'base64url').toString());
  assert.ok(payload.video.canPublishSources.includes('screen_share'));

  // Liste de présence : inscrits, présents maintenant.
  const detail = await prof.call('GET', `/api/classrooms/${room.id}`);
  const att = Object.fromEntries(detail.attendance.map((m: any) => [m.name, m]));
  assert.equal(att.eleve1.present, true);
  assert.ok(att.eleve1.firstSeen);
  assert.equal(att.eleve2.present, false);
  assert.equal(att.eleve2.firstSeen, null);
  assert.equal((await p1.call('GET', `/api/classrooms/${room.id}`)).attendance, undefined);

  // Retirer un participant : place libérée, un autre peut entrer.
  await prof.call('DELETE', `/api/classrooms/${room.id}/members/${p2.userId}`);
  await p3.call('POST', '/api/classrooms/join', { code: mine.code });

  // Salle ouverte : pas de changement d'horaire. Fermée : nouvel horaire, code gardé, inscrits prévenus.
  await assert.rejects(prof.call('PUT', `/api/classrooms/${room.id}/schedule`, { startsAt: inOneHour() + 86_400_000 }), /ferme-la/);
  await prof.call('DELETE', `/api/lives/${liveId}`);
  await events(p1);
  await assert.rejects(p1.call('PUT', `/api/classrooms/${room.id}/schedule`, { startsAt: inOneHour() }), /introuvable/);
  await assert.rejects(prof.call('PUT', `/api/classrooms/${room.id}/schedule`, { startsAt: Date.now() - 3_600_000 }), /à venir/);
  const later = inOneHour() + 86_400_000;
  const moved = await prof.call('PUT', `/api/classrooms/${room.id}/schedule`, { startsAt: later });
  assert.equal(moved.startsAt, later);
  assert.equal(moved.code, mine.code);
  assert.equal(moved.registered, 2);
  assert.equal(moved.canOpen, false);
  assert.ok((await events(p1)).some((e: any) => e.kind === 'classroom' && e.action === 'rescheduled' && e.startsAt === later));
  await prof.call('PUT', `/api/classrooms/${room.id}/schedule`, { startsAt: inOneHour() });
  await prof.call('POST', `/api/classrooms/${room.id}/start`);

  // Nouveau code : l'ancien ne marche plus.
  const fresh = await prof.call('POST', `/api/classrooms/${room.id}/code`);
  assert.notEqual(fresh.code, mine.code);
  await assert.rejects(p2.call('POST', '/api/classrooms/join', { code: mine.code }), /inconnu/);

  // Annulation par le propriétaire : la salle se ferme.
  await admin('POST', `/api/admin/classrooms/${room.id}/cancel`, {});
  await assert.rejects(p1.call('POST', `/api/lives/${liveId}/ping`), /terminé/);
});

test('salle de classe : refus, annulation, paiement ouvert passant par le rapport des paiements', async () => {
  const prof = await user('conferencier');
  const r1 = await prof.call('POST', '/api/classrooms', { title: 'Conférence IA', kind: 'conference', startsAt: inOneHour(), durationMin: 60, seats: 10 });
  await admin('POST', `/api/admin/classrooms/${r1.id}/reject`, { note: 'Date indisponible' });
  const rej = (await prof.call('GET', '/api/classrooms')).mine.find((r: any) => r.id === r1.id);
  assert.equal(rej.status, 'rejected');
  assert.equal(rej.note, 'Date indisponible');

  const r2 = await prof.call('POST', '/api/classrooms', { title: 'À annuler', startsAt: inOneHour(), durationMin: 60, seats: 10 });
  // Avant validation : changement direct, la demande reste en attente.
  const t2 = inOneHour() + 2 * 86_400_000;
  const r2b = await prof.call('PUT', `/api/classrooms/${r2.id}/schedule`, { startsAt: t2 });
  assert.deepEqual([r2b.status, r2b.startsAt, r2b.amount], ['pending', t2, r2.amount]);
  await prof.call('DELETE', `/api/classrooms/${r2.id}`);
  assert.ok(!(await prof.call('GET', '/api/classrooms')).mine.some((r: any) => r.id === r2.id));

  // Paiements ouverts : la demande apparaît dans le rapport ; la valider là active la salle.
  await admin('PUT', '/api/admin/classrooms', { paymentsOpen: true });
  const r3 = await prof.call('POST', '/api/classrooms', { title: 'Formation Word', startsAt: inOneHour(), durationMin: 90, seats: 20, payerPhone: '+223 70 00 00 00', reference: 'OM-123' });
  const pays = (await admin('GET', '/api/admin/payments?status=pending')).body.payments;
  const pay = pays.find((p: any) => p.product === 'classroom' && p.plan === r3.id);
  assert.ok(pay);
  assert.equal(pay.amount, 20_000);
  assert.equal((await admin('POST', `/api/admin/payments/${pay.id}/validate`, {})).status, 200);
  const ok = (await prof.call('GET', '/api/classrooms')).mine.find((r: any) => r.id === r3.id);
  assert.equal(ok.status, 'approved');
  assert.ok(ok.code);
  const paid = (await admin('GET', '/api/admin/payments?status=validated')).body.payments.find((p: any) => p.id === pay.id);
  assert.equal(paid.status, 'validated');
});

test('documents du cours : le formateur dépose des PDF, les inscrits les lisent à tout moment', async () => {
  await admin('PUT', '/api/admin/classrooms', { paymentsOpen: false, minSeats: 2 });
  const prof = await user('profpdf');
  const eleve = await user('elevepdf');
  const autre = await user('autrepdf');
  const room = await prof.call('POST', '/api/classrooms', { title: 'Cours PDF', startsAt: inOneHour(), durationMin: 60, seats: 5 });
  const up = async (c: AxisClient, body: Buffer, qs = 'name=Programme') => {
    const r = await fetch(`${base}/api/classrooms/${room.id}/documents?${qs}`, { method: 'POST', headers: { authorization: `Bearer ${c.token}`, 'content-type': 'application/pdf' }, body: new Uint8Array(body) });
    return { status: r.status, body: await r.json() as any };
  };
  const pdf = Buffer.from('%PDF-1.4\n% programme du cours\n%%EOF\n');
  // Avant validation, le formateur peut déjà préparer ses documents.
  const d1 = await up(prof, pdf, 'name=Programme%20du%20cours&downloadable=1');
  assert.equal(d1.status, 200);
  assert.deepEqual([d1.body.name, d1.body.downloadable, d1.body.size], ['Programme du cours.pdf', false, pdf.length]);
  assert.equal((await up(prof, Buffer.from('pas un pdf'))).status, 400);
  await admin('POST', `/api/admin/classrooms/${room.id}/approve`, {});
  const code = (await prof.call('GET', '/api/classrooms')).mine.find((r: any) => r.id === room.id).code;

  // Pas inscrit : rien. Inscrit : liste, lecture, et prévenu des nouveaux documents.
  await assert.rejects(autre.call('GET', `/api/classrooms/${room.id}/documents`), /introuvable/);
  await eleve.call('POST', '/api/classrooms/join', { code });
  await events(eleve);
  assert.equal((await up(eleve, pdf)).status, 403);
  const d2 = await up(prof, pdf, 'name=Exercices.pdf');
  assert.ok((await events(eleve)).some((e: any) => e.kind === 'classroom' && e.action === 'document' && e.name === 'Exercices.pdf'));
  const list = await eleve.call('GET', `/api/classrooms/${room.id}/documents`);
  assert.equal(list.owner, false);
  assert.deepEqual(list.documents.map((d: any) => [d.name, d.downloadable]), [['Programme du cours.pdf', false], ['Exercices.pdf', false]]);
  assert.equal((await eleve.call('GET', '/api/classrooms')).joined[0].documents, 2);
  const r = await fetch(`${base}/api/classrooms/${room.id}/documents/${d1.body.id}`, { headers: { authorization: `Bearer ${eleve.token}` } });
  assert.equal(r.headers.get('content-type'), 'application/pdf');
  assert.deepEqual(Buffer.from(await r.arrayBuffer()), pdf);

  // Lecture seule : le téléchargement ne peut pas être autorisé. Formateur : renommer, supprimer.
  await assert.rejects(eleve.call('PUT', `/api/classrooms/${room.id}/documents/${d1.body.id}`, { name: 'x' }), /réservé/);
  const renamed = await prof.call('PUT', `/api/classrooms/${room.id}/documents/${d1.body.id}`, { downloadable: true, name: 'Plan' });
  assert.deepEqual([renamed.name, renamed.downloadable], ['Plan.pdf', false]);
  await prof.call('DELETE', `/api/classrooms/${room.id}/documents/${d2.body.id}`);
  assert.equal((await eleve.call('GET', `/api/classrooms/${room.id}/documents`)).documents.length, 1);
});

test('plusieurs séances : prix × séances, ouverture séance par séance, présence par séance, même code', async () => {
  await admin('PUT', '/api/admin/classrooms', { paymentsOpen: false, minSeats: 2, seatPrice: 1000 });
  const prof = await user('profseances');
  const eleve = await user('eleveseances');
  const H = 3_600_000;
  const s1 = Date.now() + 30 * 60_000; // ouvrable tout de suite (une heure avant)
  const s2 = s1 + 7 * 24 * H;
  const s3 = s2 + 7 * 24 * H;
  await assert.rejects(prof.call('POST', '/api/classrooms', { title: 'Chevauche', durationMin: 120, seats: 3, sessions: [s1, s1 + H] }), /chevauchent/);
  await assert.rejects(prof.call('POST', '/api/classrooms', { title: 'Passé', durationMin: 60, seats: 3, sessions: [s1, Date.now() - 2 * H] }), /à venir/);
  const room = await prof.call('POST', '/api/classrooms', { title: 'Excel en 3 lundis', durationMin: 120, seats: 3, sessions: [s3, s1, s2] });
  assert.equal(room.amount, 9000);
  assert.match(room.price, /3 places × 1 000 FCFA × 3 séances/);
  assert.deepEqual(room.sessions.map((s: any) => s.startsAt), [s1, s2, s3]);
  assert.equal(room.startsAt, s1);
  await admin('POST', `/api/admin/classrooms/${room.id}/approve`, {});
  const mine = (await prof.call('GET', '/api/classrooms')).mine.find((r: any) => r.id === room.id);
  assert.equal(mine.canOpen, true);
  await eleve.call('POST', '/api/classrooms/join', { code: mine.code });

  // Séance 1 : présence comptée pour cette séance.
  const live = await prof.call('POST', `/api/classrooms/${room.id}/start`);
  assert.ok(Math.abs(live.live.classroom.endsAt - (s1 + 2 * H + 15 * 60_000)) < 1000, 'le Live se ferme après la séance, pas après la dernière');
  await eleve.call('POST', `/api/lives/${live.live.id}/join`);
  let att = await prof.call('GET', `/api/classrooms/${room.id}`);
  assert.equal(att.session, s1);
  assert.equal(att.attendance[0].present, true);
  assert.equal(att.attendance[0].sessionsAttended, 1);
  att = await prof.call('GET', `/api/classrooms/${room.id}?session=${s2}`);
  assert.equal(att.session, s2);
  assert.equal(att.attendance[0].firstSeen, null);
  assert.equal(att.attendance[0].present, false);
  await prof.call('DELETE', `/api/lives/${live.live.id}`);

  // Déplacer une séance : même nombre (le prix ne change pas), inscrits prévenus.
  await events(eleve);
  await assert.rejects(prof.call('PUT', `/api/classrooms/${room.id}/schedule`, { sessions: [s1, s2] }), /garde 3 séance/);
  await assert.rejects(prof.call('PUT', `/api/classrooms/${room.id}/schedule`, { startsAt: s1 }), /toutes les séances/);
  const s3b = s3 + 24 * H;
  const moved = await prof.call('PUT', `/api/classrooms/${room.id}/schedule`, { sessions: [s1, s2, s3b] });
  assert.deepEqual(moved.sessions.map((s: any) => s.startsAt), [s1, s2, s3b]);
  assert.equal(moved.amount, 9000);
  assert.equal(moved.code, mine.code);
  assert.ok((await events(eleve)).some((e: any) => e.action === 'rescheduled' && e.startsAt === s3b));
});
