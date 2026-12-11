// Salles de classe et conférences en ligne : un formateur loue à Axis Free un espace Live pour donner un cours.
//
// Parcours :
//  1. Le formateur demande une salle : titre, classe ou conférence, date, durée, nombre de places.
//     Le prix dépend du nombre de places (prix par place réglé par le propriétaire).
//  2. Le propriétaire valide la demande (après paiement, ou gratuitement pendant la bêta) : la salle reçoit un code d'accès.
//  3. Le formateur donne le code à ses participants. Chacun, inscrit sur Axis Free, entre le code et prend une place.
//  4. À l'heure du cours, le formateur ouvre la salle : c'est un Live réservé aux participants inscrits
//     (caméra, partage d'écran, chat, parole donnée à un participant), avec la liste de présence.
//
// Le paiement suit le même parcours que le stockage et l'offre Live (table storage_payments, produit « classroom »),
// et reste fermé tant que le propriétaire ne coche pas « Paiement des salles de classe ».
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { randomInt, randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import type { Db } from './db.ts';
import { BETA_PAYMENTS_MESSAGE } from './storage.ts';
import type { ClassroomLink } from './lives.ts';

export interface ClassroomsDeps {
  db: Db;
  /** Dossier des données : les PDF des cours vont dans <dataDir>/classroom-docs. */
  dataDir: string;
  isAdmin: (req: FastifyRequest) => boolean;
  fail: (status: number, message: string) => never;
  deliver: (userId: string, payload: Record<string, unknown>) => void;
  displayName: (userId: string) => string;
  alertOwners?: (payload: Record<string, unknown>) => void;
  lives: {
    startLive: (uid: string, title: string, opts: { classroom: ClassroomLink }) => Record<string, unknown>;
    classroomLive: (classroomId: string) => { id: string } | null;
    presentIn: (classroomId: string) => Set<string>;
    endClassroom: (classroomId: string, reason?: string) => void;
    kickFromClassroom: (classroomId: string, uid: string) => void;
  };
  now?: () => number;
}

export const CLASSROOM_DEFAULTS = { seatPrice: 500, minSeats: 5, maxSeats: 300, maxHours: 8, maxSessions: 20 };
/** Le formateur peut ouvrir sa salle une heure avant l'heure prévue. */
export const OPEN_BEFORE = 60 * 60_000;
/** Dépassement toléré après la fin de la location, avant la fermeture automatique. */
export const GRACE_AFTER = 15 * 60_000;

const KINDS = ['classe', 'conference'] as const;
/** Documents du cours (PDF) : taille et nombre maximum par salle. */
export const MAX_DOC_BYTES = 20 * 1024 * 1024;
export const MAX_DOCS = 30;
const CODE_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // sans 0/O ni 1/I : facile à dicter
const PHONE_RE = /^\+?[0-9][0-9 ().-]{5,24}$/;
const tidy = (v: unknown, max: number) => String(v ?? '').replace(/[<>\u0000-\u001f]/g, '').replace(/\s+/g, ' ').trim().slice(0, max);
const fcfa = (n: number) => `${String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ' ')} FCFA`;

/** Prix d'une salle : nombre de places × prix par place × nombre de séances. */
export function classroomPrice(seats: number, seatPrice: number, sessions = 1) {
  const amount = Math.round(seats * seatPrice * sessions);
  return { amount, price: `${fcfa(amount)} (${seats} places × ${fcfa(seatPrice)}${sessions > 1 ? ` × ${sessions} séances` : ''})` };
}

/** Code d'accès lisible : 8 caractères en deux groupes, ex. « K7QM-P2XA ». */
export function newAccessCode() {
  let c = '';
  for (let i = 0; i < 8; i++) c += CODE_CHARS[randomInt(CODE_CHARS.length)];
  return `${c.slice(0, 4)}-${c.slice(4)}`;
}
/** Code saisi par un participant : majuscules, sans espaces ni tirets. */
export const normalizeCode = (v: unknown) => String(v ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '');

interface RoomRow {
  id: string; owner_id: string; title: string; kind: string; description: string | null;
  starts_at: number; duration_min: number; seats: number; price: string; amount: number;
  status: string; code: string | null; note: string | null;
  payer_name: string | null; payer_phone: string | null; reference: string | null;
  requested_at: number; decided_at: number | null;
  sessions: string | null; // séances : débuts en JSON (null : une seule séance, starts_at)
}

interface MemberRow { user_id: string; registered_at: number; first_seen: number | null; last_seen: number | null; present_ms: number }

export function migrateClassrooms(db: Db) {
  db.exec(`CREATE TABLE IF NOT EXISTS classrooms (
    id TEXT PRIMARY KEY,
    owner_id TEXT NOT NULL,
    title TEXT NOT NULL,
    kind TEXT NOT NULL DEFAULT 'classe',
    description TEXT,
    starts_at INTEGER NOT NULL,
    duration_min INTEGER NOT NULL,
    seats INTEGER NOT NULL,
    price TEXT NOT NULL,
    amount INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending',
    code TEXT,
    note TEXT,
    payer_name TEXT,
    payer_phone TEXT,
    reference TEXT,
    requested_at INTEGER NOT NULL,
    decided_at INTEGER
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS classrooms_owner ON classrooms(owner_id)');
  db.exec('CREATE UNIQUE INDEX IF NOT EXISTS classrooms_code ON classrooms(code) WHERE code IS NOT NULL');
  db.exec(`CREATE TABLE IF NOT EXISTS classroom_members (
    room_id TEXT NOT NULL,
    user_id TEXT NOT NULL,
    registered_at INTEGER NOT NULL,
    first_seen INTEGER,
    last_seen INTEGER,
    present_ms INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (room_id, user_id)
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS classroom_members_user ON classroom_members(user_id)');
  // Plusieurs séances dans une même salle (même code, mêmes inscrits) et présence par séance.
  const ccols = (db.prepare('PRAGMA table_info(classrooms)').all() as { name: string }[]).map((c) => c.name);
  if (!ccols.includes('sessions')) db.exec('ALTER TABLE classrooms ADD COLUMN sessions TEXT');
  db.exec(`CREATE TABLE IF NOT EXISTS classroom_attendance (
    room_id TEXT NOT NULL,
    user_id TEXT NOT NULL,
    session_start INTEGER NOT NULL,
    first_seen INTEGER NOT NULL,
    last_seen INTEGER NOT NULL,
    present_ms INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (room_id, user_id, session_start)
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS classroom_documents (
    id TEXT PRIMARY KEY,
    room_id TEXT NOT NULL,
    name TEXT NOT NULL,
    size INTEGER NOT NULL,
    downloadable INTEGER NOT NULL DEFAULT 1,
    created_at INTEGER NOT NULL
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS classroom_documents_room ON classroom_documents(room_id, created_at)');
  // Choix du propriétaire (1.26.1) : PDF des cours en lecture seule dans Axis Free, jamais téléchargeables.
  db.exec('UPDATE classroom_documents SET downloadable = 0 WHERE downloadable <> 0');
}

interface DocRow { id: string; room_id: string; name: string; size: number; downloadable: number; created_at: number }

export function classroomsModule(deps: ClassroomsDeps) {
  const { db, fail } = deps;
  const now = deps.now ?? Date.now;
  migrateClassrooms(db);
  const docDir = join(deps.dataDir, 'classroom-docs');
  mkdirSync(docDir, { recursive: true });
  const docPath = (id: string) => join(docDir, `${id.replace(/[^a-f0-9-]/gi, '')}.pdf`);
  const q = {
    setting: db.prepare('SELECT value FROM settings WHERE key = ?'),
    putSetting: db.prepare('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value'),
    room: db.prepare('SELECT * FROM classrooms WHERE id = ?'),
    byCode: db.prepare("SELECT * FROM classrooms WHERE code = ? AND status = 'approved'"),
    mine: db.prepare("SELECT * FROM classrooms WHERE owner_id = ? AND status IN ('pending', 'approved', 'rejected') ORDER BY starts_at DESC LIMIT 100"),
    joined: db.prepare(`SELECT c.* FROM classroom_members m JOIN classrooms c ON c.id = m.room_id
      WHERE m.user_id = ? AND c.status = 'approved' ORDER BY c.starts_at DESC LIMIT 100`),
    members: db.prepare('SELECT * FROM classroom_members WHERE room_id = ? ORDER BY registered_at'),
    memberIds: db.prepare('SELECT user_id FROM classroom_members WHERE room_id = ?'),
    isMember: db.prepare('SELECT 1 FROM classroom_members WHERE room_id = ? AND user_id = ?'),
    count: db.prepare('SELECT COUNT(*) AS n FROM classroom_members WHERE room_id = ?'),
    docCount: db.prepare('SELECT COUNT(*) AS n FROM classroom_documents WHERE room_id = ?'),
    docs: db.prepare('SELECT * FROM classroom_documents WHERE room_id = ? ORDER BY created_at'),
    doc: db.prepare('SELECT * FROM classroom_documents WHERE id = ? AND room_id = ?'),
    addMember: db.prepare('INSERT INTO classroom_members (room_id, user_id, registered_at) VALUES (?, ?, ?) ON CONFLICT DO NOTHING'),
    delMember: db.prepare('DELETE FROM classroom_members WHERE room_id = ? AND user_id = ?'),
    seen: db.prepare(`UPDATE classroom_members SET
      present_ms = present_ms + CASE WHEN last_seen IS NOT NULL AND ? - last_seen <= 60000 THEN ? - last_seen ELSE 0 END,
      first_seen = COALESCE(first_seen, ?), last_seen = ? WHERE room_id = ? AND user_id = ?`),
    seenSession: db.prepare(`INSERT INTO classroom_attendance (room_id, user_id, session_start, first_seen, last_seen) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT (room_id, user_id, session_start) DO UPDATE SET
      present_ms = present_ms + CASE WHEN excluded.last_seen - last_seen <= 60000 THEN excluded.last_seen - last_seen ELSE 0 END,
      last_seen = excluded.last_seen`),
    sessionAttendance: db.prepare('SELECT user_id, first_seen, last_seen, present_ms FROM classroom_attendance WHERE room_id = ? AND session_start = ?'),
    attendedCount: db.prepare('SELECT user_id, COUNT(*) AS n FROM classroom_attendance WHERE room_id = ? GROUP BY user_id'),
  };
  const setting = (k: string) => (q.setting.get(k) as { value: string } | undefined)?.value ?? null;
  const num = (k: string, def: number, min: number, max: number) => {
    const v = setting(k);
    const n = Number(v);
    return v !== null && Number.isFinite(n) && n >= min && n <= max ? n : def;
  };
  const paymentsOpen = () => setting('classroomPaymentsOpen') === '1';
  const settings = () => ({
    seatPrice: num('classroomSeatPrice', CLASSROOM_DEFAULTS.seatPrice, 0, 10_000_000),
    minSeats: num('classroomMinSeats', CLASSROOM_DEFAULTS.minSeats, 1, 100_000),
    maxSeats: num('classroomMaxSeats', CLASSROOM_DEFAULTS.maxSeats, 1, 100_000),
    maxHours: num('classroomMaxHours', CLASSROOM_DEFAULTS.maxHours, 1, 72),
    maxSessions: num('classroomMaxSessions', CLASSROOM_DEFAULTS.maxSessions, 1, 200),
    paymentsOpen: paymentsOpen(),
  });
  const offer = () => ({
    ...settings(),
    payment: paymentsOpen() ? setting('storagePayment') || null : null,
    notice: paymentsOpen() ? null : 'Pendant la bêta, la location est gratuite : Axis Free valide ta demande. ' + BETA_PAYMENTS_MESSAGE,
  });

  const dur = (r: RoomRow) => r.duration_min * 60_000;
  /** Débuts des séances, dans l'ordre. */
  const sessionsOf = (r: RoomRow): number[] => {
    try {
      const list = r.sessions ? (JSON.parse(r.sessions) as unknown[]).map(Number).filter(Number.isFinite) : [];
      if (list.length) return list.sort((a, b) => a - b);
    } catch { /* ancienne salle : une seule séance */ }
    return [r.starts_at];
  };
  /** Fin de la location : fin de la dernière séance. */
  const endsAt = (r: RoomRow) => sessionsOf(r).at(-1)! + dur(r);
  /** Séance qu'on peut ouvrir maintenant (une heure avant son début jusqu'à sa fin), sinon null. */
  const currentSession = (r: RoomRow, t = now()) => sessionsOf(r).find((s) => t >= s - OPEN_BEFORE && t <= s + dur(r)) ?? null;
  /** Prochaine séance (ou celle en cours) ; la dernière si tout est fini. */
  const nextSession = (r: RoomRow, t = now()) => sessionsOf(r).find((s) => s + dur(r) >= t) ?? sessionsOf(r).at(-1)!;

  /** Séances demandées : `sessions` (liste de débuts) ou `startsAt` (une seule). Triées, sans chevauchement. */
  function parseSessions(b: Record<string, unknown>, durationMin: number, keep: number[] = []): number[] {
    const raw = Array.isArray(b.sessions) ? b.sessions : [b.startsAt];
    const max = settings().maxSessions;
    if (raw.length === 0) fail(400, 'choisis au moins une date');
    if (raw.length > max) fail(400, `${max} séances au maximum par salle`);
    const list = [...new Set(raw.map((v) => Math.round(Number(v))))].sort((a, c) => a - c);
    for (const s of list) {
      if (!Number.isFinite(s)) fail(400, 'date invalide');
      if (!keep.includes(s) && s < now() - 5 * 60_000) fail(400, 'choisis une date et une heure à venir');
      if (s > now() + 366 * 86_400_000) fail(400, 'date trop lointaine (un an au plus)');
    }
    for (let i = 1; i < list.length; i++) {
      if (list[i] - list[i - 1] < durationMin * 60_000) fail(400, 'deux séances se chevauchent : espace-les d’au moins la durée du cours');
    }
    return list;
  }
  const registered = (id: string) => (q.count.get(id) as { n: number }).n;
  const getRoom = (id: unknown) => {
    const r = q.room.get(String(id ?? '')) as RoomRow | undefined;
    if (!r) fail(404, 'salle introuvable');
    return r!;
  };

  /** Fiche d'une salle. Le formateur voit le code et le paiement ; un participant voit l'essentiel. */
  function roomView(r: RoomRow, uid: string | null) {
    const owner = uid === r.owner_id;
    const live = r.status === 'approved' ? deps.lives.classroomLive(r.id) : null;
    const t = now();
    return {
      id: r.id, title: r.title, kind: r.kind, description: r.description,
      ownerId: r.owner_id, ownerName: deps.displayName(r.owner_id),
      startsAt: nextSession(r, t), firstStartsAt: sessionsOf(r)[0], durationMin: r.duration_min, endsAt: endsAt(r), seats: r.seats,
      sessions: sessionsOf(r).map((s) => ({ startsAt: s, done: s + dur(r) < t })),
      registered: registered(r.id), documents: (q.docCount.get(r.id) as { n: number }).n, status: r.status, ended: endsAt(r) + GRACE_AFTER < t,
      canOpen: r.status === 'approved' && currentSession(r, t) !== null,
      liveId: live?.id ?? null, mine: owner,
      ...(owner ? {
        code: r.code, price: r.price, amount: r.amount, note: r.note,
        payerName: r.payer_name, payerPhone: r.payer_phone, reference: r.reference,
        requestedAt: r.requested_at, decidedAt: r.decided_at,
      } : {}),
    };
  }

  /** Séance affichée dans la liste de présence : celle demandée, sinon celle en cours ou la dernière commencée. */
  function attendanceSession(r: RoomRow, wanted?: unknown) {
    const list = sessionsOf(r);
    const w = Number(wanted);
    if (wanted !== undefined && wanted !== '' && list.includes(w)) return w;
    const t = now();
    return currentSession(r, t) ?? [...list].reverse().find((s) => s <= t) ?? list[0];
  }

  /** Liste de présence d'une séance : inscrits, présent maintenant, arrivée, minutes ; et séances suivies en tout. */
  function attendance(r: RoomRow, session: number) {
    const present = currentSession(r) === session ? deps.lives.presentIn(r.id) : new Set<string>();
    const rows = new Map((q.sessionAttendance.all(r.id, session) as { user_id: string; first_seen: number; last_seen: number; present_ms: number }[]).map((a) => [a.user_id, a]));
    const counts = new Map((q.attendedCount.all(r.id) as { user_id: string; n: number }[]).map((c) => [c.user_id, c.n]));
    return (q.members.all(r.id) as unknown as MemberRow[]).map((m) => {
      const a = rows.get(m.user_id);
      return {
        userId: m.user_id, name: deps.displayName(m.user_id), registeredAt: m.registered_at,
        firstSeen: a?.first_seen ?? null, lastSeen: a?.last_seen ?? null, minutes: Math.round((a?.present_ms ?? 0) / 60_000),
        present: present.has(m.user_id), sessionsAttended: counts.get(m.user_id) ?? 0, totalMinutes: Math.round(m.present_ms / 60_000),
      };
    });
  }

  /** Live d'une séance : fermé 15 min après la fin de cette séance ; présence comptée pour cette séance. */
  function link(r: RoomRow, session: number): ClassroomLink {
    return {
      id: r.id, kind: r.kind, seats: r.seats, endsAt: session + dur(r) + GRACE_AFTER,
      allowed: (uid) => !!q.isMember.get(r.id, uid),
      audience: () => (q.memberIds.all(r.id) as { user_id: string }[]).map((m) => m.user_id),
      seen: (uid) => {
        const t = now();
        q.seen.run(t, t, t, t, r.id, uid);
        if (q.isMember.get(r.id, uid)) q.seenSession.run(r.id, uid, session, t, t);
      },
    };
  }

  // Codes faux : 10 essais par quart d'heure et par personne (évite de deviner un code).
  const tries = new Map<string, number[]>();
  const tooManyTries = (uid: string) => {
    const t = now();
    const list = (tries.get(uid) ?? []).filter((x) => x > t - 15 * 60_000);
    tries.set(uid, list);
    return list.length >= 10;
  };

  const docView = (d: DocRow) => ({ id: d.id, name: d.name, size: d.size, downloadable: false, createdAt: d.created_at });
  /** Salle visible par le formateur et ses inscrits seulement (documents accessibles à tout moment, même après le cours). */
  const roomFor = (req: FastifyRequest) => {
    const uid = req.userId!;
    const r = getRoom((req.params as any).id);
    const owner = r.owner_id === uid;
    if (!owner && (r.status !== 'approved' || !q.isMember.get(r.id, uid))) fail(404, 'salle introuvable');
    if (owner && (r.status === 'cancelled' || r.status === 'rejected')) fail(409, 'Cette salle n’est plus disponible.');
    return { r, uid, owner };
  };
  const ownDoc = (req: FastifyRequest, r: RoomRow) => {
    const d = q.doc.get(String((req.params as any).docId ?? ''), r.id) as DocRow | undefined;
    if (!d) fail(404, 'document introuvable');
    return d!;
  };

  function user(api: FastifyInstance) {
    // ----- documents du cours (PDF) : le formateur dépose, les inscrits lisent quand ils veulent -----
    api.get('/api/classrooms/:id/documents', async (req) => {
      const { r, owner } = roomFor(req);
      return { owner, documents: (q.docs.all(r.id) as unknown as DocRow[]).map(docView) };
    });

    // Dépôt : corps application/pdf, nom dans ?name=. Lecture seule dans Axis Free pour les participants.
    api.post('/api/classrooms/:id/documents', async (req) => {
      const { r, owner } = roomFor(req);
      if (!owner) fail(403, 'seul le formateur peut déposer des documents');
      const body = req.body as Buffer;
      if (!Buffer.isBuffer(body) || body.length < 5 || body.subarray(0, 5).toString('latin1') !== '%PDF-') fail(400, 'fichier PDF attendu');
      if (body.length > MAX_DOC_BYTES) fail(413, `PDF trop lourd (${MAX_DOC_BYTES / 1024 / 1024} Mo au maximum)`);
      if ((q.docCount.get(r.id) as { n: number }).n >= MAX_DOCS) fail(409, `${MAX_DOCS} documents au maximum par salle : supprimes-en un d’abord.`);
      const qs = (req.query ?? {}) as Record<string, unknown>;
      let name = tidy(qs.name, 120).replace(/[\\/:*?"|]/g, '-') || 'Document';
      if (!/\.pdf$/i.test(name)) name += '.pdf';
      const id = randomUUID();
      writeFileSync(docPath(id), body);
      db.prepare('INSERT INTO classroom_documents (id, room_id, name, size, downloadable, created_at) VALUES (?, ?, ?, ?, ?, ?)')
        .run(id, r.id, name, body.length, 0, now());
      if (r.status === 'approved') {
        for (const m of q.memberIds.all(r.id) as { user_id: string }[]) {
          deps.deliver(m.user_id, { kind: 'classroom', action: 'document', id: r.id, title: r.title, name });
        }
      }
      return docView(q.doc.get(id, r.id) as unknown as DocRow);
    });

    // Lire (ou télécharger) un document : formateur et inscrits.
    api.get('/api/classrooms/:id/documents/:docId', async (req, reply) => {
      const { r } = roomFor(req);
      const d = ownDoc(req, r);
      if (!existsSync(docPath(d.id))) fail(404, 'document introuvable');
      reply.header('content-type', 'application/pdf').header('cache-control', 'private, no-store');
      return reply.send(readFileSync(docPath(d.id)));
    });

    // Formateur : renommer un document.
    api.put('/api/classrooms/:id/documents/:docId', async (req) => {
      const { r, owner } = roomFor(req);
      if (!owner) fail(403, 'réservé au formateur');
      const d = ownDoc(req, r);
      const b = (req.body ?? {}) as Record<string, unknown>;
      if ('name' in b) {
        let name = tidy(b.name, 120).replace(/[\\/:*?"|]/g, '-');
        if (!name) fail(400, 'nom vide');
        if (!/\.pdf$/i.test(name)) name += '.pdf';
        db.prepare('UPDATE classroom_documents SET name = ? WHERE id = ?').run(name, d.id);
      }
      return docView(q.doc.get(d.id, r.id) as unknown as DocRow);
    });

    api.delete('/api/classrooms/:id/documents/:docId', async (req) => {
      const { r, owner } = roomFor(req);
      if (!owner) fail(403, 'réservé au formateur');
      const d = ownDoc(req, r);
      rmSync(docPath(d.id), { force: true });
      db.prepare('DELETE FROM classroom_documents WHERE id = ?').run(d.id);
      return { ok: true };
    });

    // Mes salles (formateur) et celles où je suis inscrit (participant), avec les prix.
    api.get('/api/classrooms', async (req) => {
      const uid = req.userId!;
      return {
        offer: offer(),
        mine: (q.mine.all(uid) as unknown as RoomRow[]).map((r) => roomView(r, uid)),
        joined: (q.joined.all(uid) as unknown as RoomRow[]).map((r) => roomView(r, uid)),
      };
    });

    // Demander une salle : le propriétaire est prévenu et valide.
    api.post('/api/classrooms', async (req) => {
      const uid = req.userId!;
      const b = (req.body ?? {}) as Record<string, unknown>;
      const s = settings();
      const title = tidy(b.title, 100);
      if (title.length < 3) fail(400, 'donne un titre à ta salle (le nom du cours ou de la conférence)');
      const kind = KINDS.includes(b.kind as any) ? String(b.kind) : 'classe';
      const description = tidy(b.description, 500) || null;
      const durationMin = Math.round(Number(b.durationMin));
      if (!Number.isFinite(durationMin) || durationMin < 15 || durationMin > s.maxHours * 60) fail(400, `durée invalide (15 minutes à ${s.maxHours} heures)`);
      const sessions = parseSessions(b, durationMin);
      const startsAt = sessions[0];
      const seats = Math.round(Number(b.seats));
      if (!Number.isFinite(seats) || seats < s.minSeats || seats > s.maxSeats) fail(400, `nombre de places invalide (${s.minSeats} à ${s.maxSeats})`);
      const u = db.prepare('SELECT username, display_name FROM users WHERE id = ?').get(uid) as { username: string; display_name: string | null };
      const payerName = tidy(b.payerName, 60) || u.display_name || u.username;
      const payerPhone = tidy(b.payerPhone, 25) || null;
      if (payerPhone && !PHONE_RE.test(payerPhone)) fail(400, 'numéro de téléphone invalide');
      const reference = tidy(b.reference, 60) || null;
      const { amount, price } = classroomPrice(seats, s.seatPrice, sessions.length);
      const id = randomUUID();
      const at = now();
      db.exec('BEGIN');
      try {
        db.prepare(`INSERT INTO classrooms (id, owner_id, title, kind, description, starts_at, duration_min, seats, price, amount, status, payer_name, payer_phone, reference, requested_at, sessions)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?, ?, ?, ?)`)
          .run(id, uid, title, kind, description, startsAt, durationMin, seats, price, amount, payerName, payerPhone, reference, at, JSON.stringify(sessions));
        // Paiements ouverts : la demande apparaît aussi dans le rapport des paiements du propriétaire.
        if (paymentsOpen() && amount > 0) {
          db.prepare(`INSERT INTO storage_payments (id, user_id, username, plan_id, gb, price, amount, payer_name, payer_phone, reference, status, requested_at, period, days, product)
            VALUES (?, ?, ?, ?, 0, ?, ?, ?, ?, ?, 'pending', ?, 'once', NULL, 'classroom')`)
            .run(randomUUID(), uid, u.username, id, `Salle de classe « ${title} » : ${price}`, amount, payerName, payerPhone, reference, at);
        }
        db.exec('COMMIT');
      } catch (e) { db.exec('ROLLBACK'); throw e; }
      deps.alertOwners?.({ kind: 'storage-request', product: 'classroom', id, name: payerName, phone: payerPhone, gb: 0, price, title, at });
      return roomView(getRoom(id), uid);
    });

    // Formateur : annuler une demande pas encore validée.
    api.delete('/api/classrooms/:id', async (req) => {
      const r = getRoom((req.params as any).id);
      if (r.owner_id !== req.userId) fail(404, 'salle introuvable');
      if (r.status === 'approved') fail(409, 'Cette salle est déjà validée : contacte Axis Free pour l’annuler.');
      db.prepare("UPDATE classrooms SET status = 'cancelled', decided_at = ? WHERE id = ?").run(now(), r.id);
      db.prepare("UPDATE storage_payments SET status = 'cancelled', decided_at = ? WHERE product = 'classroom' AND plan_id = ? AND status = 'pending'").run(now(), r.id);
      return { ok: true };
    });

    // Participant : entrer le code d'accès donné par le formateur (prend une place).
    api.post('/api/classrooms/join', async (req) => {
      const uid = req.userId!;
      if (tooManyTries(uid)) fail(429, 'Trop de codes essayés : réessaie dans un quart d’heure.');
      const raw = normalizeCode((req.body as any)?.code);
      const code = raw.length === 8 ? `${raw.slice(0, 4)}-${raw.slice(4)}` : '';
      const r = code ? (q.byCode.get(code) as RoomRow | undefined) : undefined;
      if (!r) {
        tries.get(uid)!.push(now());
        fail(404, 'Code d’accès inconnu. Vérifie-le auprès de ton formateur.');
      }
      if (r!.owner_id === uid) fail(400, 'C’est ta salle : tu y entres comme formateur.');
      if (endsAt(r!) + GRACE_AFTER < now()) fail(410, 'Cette salle est terminée.');
      if (!q.isMember.get(r!.id, uid)) {
        if (registered(r!.id) >= r!.seats) fail(409, `Cette salle est complète (${r!.seats} places).`);
        q.addMember.run(r!.id, uid, now());
        deps.deliver(r!.owner_id, { kind: 'classroom', action: 'registered', id: r!.id, userId: uid, name: deps.displayName(uid) });
      }
      return roomView(r!, uid);
    });

    // Participant : se désinscrire (libère sa place).
    api.post('/api/classrooms/:id/leave', async (req) => {
      const r = getRoom((req.params as any).id);
      deps.lives.kickFromClassroom(r.id, req.userId!);
      q.delMember.run(r.id, req.userId!);
      return { ok: true };
    });

    // Fiche d'une salle ; le formateur a aussi la liste de présence.
    api.get('/api/classrooms/:id', async (req) => {
      const uid = req.userId!;
      const r = getRoom((req.params as any).id);
      if (r.owner_id !== uid && !q.isMember.get(r.id, uid)) fail(404, 'salle introuvable');
      if (r.owner_id !== uid) return { room: roomView(r, uid) };
      const session = attendanceSession(r, (req.query as any)?.session);
      return { room: roomView(r, uid), session, attendance: attendance(r, session) };
    });

    // Formateur : ouvrir la salle (Live réservé aux inscrits).
    api.post('/api/classrooms/:id/start', async (req) => {
      const uid = req.userId!;
      const r = getRoom((req.params as any).id);
      if (r.owner_id !== uid) fail(404, 'salle introuvable');
      if (r.status !== 'approved') fail(409, r.status === 'pending' ? 'Ta demande n’est pas encore validée par Axis Free.' : 'Cette salle n’est pas disponible.');
      const t = now();
      if (t > endsAt(r)) fail(410, 'La location de cette salle est terminée.');
      const session = currentSession(r, t);
      if (session === null) fail(409, 'Trop tôt : tu pourras ouvrir la salle une heure avant le début de la séance.');
      const res = deps.lives.startLive(uid, r.title, { classroom: link(r, session!) });
      return { ...res, room: roomView(r, uid) };
    });

    // Formateur : changer les dates et heures (`sessions`, ou `startsAt` pour une salle d'une séance).
    // Avant validation comme après : même nombre de séances, même durée, mêmes places, donc même prix.
    // Les séances déjà finies ne bougent pas. Le code et les inscrits sont gardés ; les participants sont prévenus.
    api.put('/api/classrooms/:id/schedule', async (req) => {
      const uid = req.userId!;
      const r = getRoom((req.params as any).id);
      if (r.owner_id !== uid) fail(404, 'salle introuvable');
      if (r.status !== 'pending' && r.status !== 'approved') fail(409, 'Cette salle n’est plus disponible.');
      if (endsAt(r) < now()) fail(410, 'La location de cette salle est terminée.');
      if (deps.lives.classroomLive(r.id)) fail(409, 'La salle est ouverte : ferme-la avant de changer l’horaire.');
      const old = sessionsOf(r);
      const b = (req.body ?? {}) as Record<string, unknown>;
      if (!Array.isArray(b.sessions) && old.length > 1) fail(400, 'indique toutes les séances (sessions)');
      const done = old.filter((s) => s + dur(r) < now());
      const list = parseSessions(b, r.duration_min, done);
      if (list.length !== old.length) fail(400, `garde ${old.length} séance(s) : le nombre de séances fait le prix`);
      if (done.some((s) => !list.includes(s))) fail(400, 'une séance déjà finie ne peut pas être déplacée');
      db.prepare('UPDATE classrooms SET starts_at = ?, sessions = ? WHERE id = ?').run(list[0], JSON.stringify(list), r.id);
      const moved = list.filter((s) => !old.includes(s));
      if (r.status === 'approved' && moved.length) {
        for (const id of (q.memberIds.all(r.id) as { user_id: string }[]).map((m) => m.user_id)) {
          deps.deliver(id, { kind: 'classroom', action: 'rescheduled', id: r.id, title: r.title, startsAt: moved[0], moved: moved.length, name: deps.displayName(uid) });
        }
      }
      return roomView(getRoom(r.id), uid);
    });

    // Formateur : nouveau code (l'ancien ne marche plus ; les inscrits gardent leur place).
    api.post('/api/classrooms/:id/code', async (req) => {
      const r = getRoom((req.params as any).id);
      if (r.owner_id !== req.userId || r.status !== 'approved') fail(404, 'salle introuvable');
      db.prepare('UPDATE classrooms SET code = ? WHERE id = ?').run(uniqueCode(), r.id);
      return roomView(getRoom(r.id), req.userId!);
    });

    // Formateur : retirer un participant (sa place est libérée).
    api.delete('/api/classrooms/:id/members/:uid', async (req) => {
      const r = getRoom((req.params as any).id);
      if (r.owner_id !== req.userId) fail(404, 'salle introuvable');
      const who = String((req.params as any).uid);
      deps.lives.kickFromClassroom(r.id, who);
      q.delMember.run(r.id, who);
      const session = attendanceSession(r, (req.query as any)?.session);
      return { session, attendance: attendance(r, session) };
    });
  }

  function uniqueCode(): string {
    for (let i = 0; i < 20; i++) {
      const c = newAccessCode();
      if (!db.prepare('SELECT 1 FROM classrooms WHERE code = ?').get(c)) return c;
    }
    return fail(500, 'code impossible à générer');
  }

  /** Validation : la salle reçoit son code d'accès, le formateur est prévenu. Renvoie la fin de la location. */
  function approve(id: string) {
    const r = getRoom(id);
    if (r.status === 'approved') return endsAt(r);
    if (r.status !== 'pending') fail(409, 'cette demande a été annulée ou refusée');
    db.prepare("UPDATE classrooms SET status = 'approved', code = ?, decided_at = ?, note = NULL WHERE id = ?").run(uniqueCode(), now(), r.id);
    db.prepare("UPDATE storage_payments SET status = 'validated', decided_at = ?, expires_at = ? WHERE product = 'classroom' AND plan_id = ? AND status = 'pending'")
      .run(now(), endsAt(r), r.id);
    deps.deliver(r.owner_id, { kind: 'classroom', action: 'approved', id: r.id, title: r.title });
    return endsAt(r);
  }

  function reject(id: string, note?: string | null) {
    const r = getRoom(id);
    if (r.status !== 'pending') fail(409, 'cette demande n’est plus en attente');
    db.prepare("UPDATE classrooms SET status = 'rejected', decided_at = ?, note = ? WHERE id = ?").run(now(), note || null, r.id);
    db.prepare("UPDATE storage_payments SET status = 'rejected', decided_at = ? WHERE product = 'classroom' AND plan_id = ? AND status = 'pending'").run(now(), r.id);
    deps.deliver(r.owner_id, { kind: 'classroom', action: 'rejected', id: r.id, title: r.title });
  }

  function admin(app: FastifyInstance) {
    const view = () => {
      const rows = db.prepare(`SELECT * FROM classrooms WHERE status <> 'cancelled'
        ORDER BY CASE status WHEN 'pending' THEN 0 ELSE 1 END, starts_at DESC LIMIT 300`).all() as unknown as RoomRow[];
      return {
        ...settings(),
        rooms: rows.map((r) => ({
          ...roomView(r, r.owner_id), code: r.code,
          ownerUsername: (db.prepare('SELECT username FROM users WHERE id = ?').get(r.owner_id) as { username: string } | undefined)?.username ?? null,
        })),
      };
    };
    const guard = (req: FastifyRequest) => { if (!deps.isAdmin(req)) fail(403, 'réservé au propriétaire'); };

    app.get('/api/admin/classrooms', async (req) => { guard(req); return view(); });

    app.put('/api/admin/classrooms', async (req) => {
      guard(req);
      const b = (req.body ?? {}) as Record<string, unknown>;
      const writes: [string, string][] = [];
      const set = (key: string, field: string, min: number, max: number, label: string) => {
        if (!(field in b)) return;
        const n = Number(b[field]);
        if (!Number.isFinite(n) || n < min || n > max) fail(400, `${label} invalide (${min} à ${max})`);
        writes.push([key, String(Math.round(n))]);
      };
      set('classroomSeatPrice', 'seatPrice', 0, 10_000_000, 'prix par place');
      set('classroomMinSeats', 'minSeats', 1, 100_000, 'nombre minimum de places');
      set('classroomMaxSeats', 'maxSeats', 1, 100_000, 'nombre maximum de places');
      set('classroomMaxHours', 'maxHours', 1, 72, 'durée maximum');
      set('classroomMaxSessions', 'maxSessions', 1, 200, 'nombre maximum de séances');
      if ('paymentsOpen' in b) writes.push(['classroomPaymentsOpen', b.paymentsOpen === true ? '1' : '0']);
      const after = (key: string, cur: number) => Number(writes.find(([k]) => k === key)?.[1] ?? cur);
      if (after('classroomMinSeats', settings().minSeats) > after('classroomMaxSeats', settings().maxSeats)) fail(400, 'le minimum de places dépasse le maximum');
      for (const [k, v] of writes) q.putSetting.run(k, v);
      return view();
    });

    app.post('/api/admin/classrooms/:id/approve', async (req) => { guard(req); approve((req.params as any).id); return view(); });
    app.post('/api/admin/classrooms/:id/reject', async (req) => {
      guard(req);
      reject((req.params as any).id, tidy((req.body as any)?.note, 300));
      return view();
    });
    // Annuler une salle déjà validée (remboursement fait à part) : la salle se ferme, le code ne marche plus.
    app.post('/api/admin/classrooms/:id/cancel', async (req) => {
      guard(req);
      const r = getRoom((req.params as any).id);
      db.prepare("UPDATE classrooms SET status = 'cancelled', code = NULL, decided_at = ? WHERE id = ?").run(now(), r.id);
      db.prepare("UPDATE storage_payments SET status = 'cancelled', decided_at = ? WHERE product = 'classroom' AND plan_id = ? AND status = 'pending'").run(now(), r.id);
      deps.lives.endClassroom(r.id, 'cancelled');
      deps.deliver(r.owner_id, { kind: 'classroom', action: 'cancelled', id: r.id, title: r.title });
      return view();
    });
  }

  return { user, admin, approve, reject, settings };
}
