// Cotisations du grin : baptême, mariage, décès… Dans un groupe, un membre annonce un événement pour un
// membre (par exemple le père du nouveau-né), avec la date et un montant conseillé (ou libre).
// Tout le groupe est prévenu, le collecteur coche qui a cotisé (pas de paiement dans l'appli pour l'instant),
// et le serveur envoie les rappels : 3 jours avant à ceux qui n'ont pas encore cotisé, la veille et le jour J
// à tout le monde. Le collecteur peut aussi relancer à la main ceux qui n'ont pas payé.
//
// Ces informations (titre, date, montants, qui a cotisé) sont gardées en clair sur le serveur : il en a besoin
// pour faire les calculs et envoyer les rappels à l'heure, même téléphones éteints. Les messages restent chiffrés.
import type { FastifyInstance } from 'fastify';
import { randomUUID } from 'node:crypto';
import type { Db } from './db.ts';

export const KINDS = ['bapteme', 'mariage', 'deces', 'autre'] as const;
export const MAX_OPEN_PER_GROUP = 50;
export const MAX_AMOUNT = 100_000_000; // en FCFA
export const MAX_AHEAD = 366 * 86_400_000;
export const REMIND_EVERY = 3600_000; // relance manuelle : une fois par heure au plus
const DAY = 86_400_000;
const HOUR = 3600_000;

/** Rappels automatiques : moment (avant l'événement) et à qui. */
export const STEPS = [
  { key: 'j3', before: 3 * DAY, unpaidOnly: true },
  { key: 'veille', before: DAY, unpaidOnly: false },
  { key: 'jour', before: 3 * HOUR, unpaidOnly: false },
] as const;

export interface CotisationsDeps {
  db: Db;
  fail: (status: number, message: string) => never;
  /** Prévient un membre ; `wake` : réveille aussi son téléphone (notification). */
  notify: (userId: string, payload: object, wake: boolean) => void;
  now?: () => number;
}

interface Row {
  id: string; conv_id: string; created_by: string; kind: string; title: string;
  beneficiary_id: string | null; beneficiary_name: string | null; collector_id: string;
  event_at: number; amount: number | null; note: string | null; status: string;
  created_at: number; reminders: string; last_manual_remind: number | null;
}
interface Pay { user_id: string; amount: number; marked_by: string; at: number }

export function cotisationsModule(deps: CotisationsDeps) {
  const { db, fail } = deps;
  const now = deps.now ?? Date.now;
  db.exec(`CREATE TABLE IF NOT EXISTS cotisations (
    id                 TEXT PRIMARY KEY,
    conv_id            TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    created_by         TEXT NOT NULL,
    kind               TEXT NOT NULL,             -- bapteme | mariage | deces | autre
    title              TEXT NOT NULL,
    beneficiary_id     TEXT,                      -- membre qui reçoit l'argent (ex. le père du nouveau-né)
    beneficiary_name   TEXT,                      -- ou un nom libre
    collector_id       TEXT NOT NULL,             -- membre qui ramasse l'argent et coche qui a cotisé
    event_at           INTEGER NOT NULL,
    amount             INTEGER,                   -- montant conseillé par personne (FCFA) ; vide = libre
    note               TEXT,
    status             TEXT NOT NULL DEFAULT 'open', -- open | closed | cancelled
    created_at         INTEGER NOT NULL,
    reminders          TEXT NOT NULL DEFAULT '[]',   -- rappels automatiques déjà envoyés
    last_manual_remind INTEGER
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS cotisations_conv ON cotisations(conv_id, event_at)');
  db.exec('CREATE INDEX IF NOT EXISTS cotisations_due ON cotisations(status, event_at)');
  db.exec(`CREATE TABLE IF NOT EXISTS cotisation_payments (
    cotisation_id TEXT NOT NULL REFERENCES cotisations(id) ON DELETE CASCADE,
    user_id       TEXT NOT NULL,
    amount        INTEGER NOT NULL,
    marked_by     TEXT NOT NULL,
    at            INTEGER NOT NULL,
    PRIMARY KEY (cotisation_id, user_id)
  )`);

  const nameOf = (id: string | null) => {
    if (!id) return null;
    const u = db.prepare('SELECT username, display_name FROM users WHERE id = ?').get(id) as { username: string; display_name: string | null } | undefined;
    return u ? (u.display_name || u.username) : 'Ancien membre';
  };
  const members = (convId: string) =>
    (db.prepare('SELECT user_id AS id, role FROM members WHERE conv_id = ? ORDER BY joined_at').all(convId) as { id: string; role: string }[]);
  const isMember = (convId: string, uid: string) => !!db.prepare('SELECT 1 FROM members WHERE conv_id = ? AND user_id = ?').get(convId, uid);
  const requireGroup = (convId: string, uid: string) => {
    const c = db.prepare('SELECT id, type, name FROM conversations WHERE id = ?').get(convId) as { id: string; type: string; name: string | null } | undefined;
    if (!c || !isMember(convId, uid)) fail(404, 'groupe introuvable');
    if (c!.type !== 'group') fail(400, 'les cotisations se font dans un groupe');
    return c!;
  };
  const get = (id: string, uid: string) => {
    const r = db.prepare('SELECT * FROM cotisations WHERE id = ?').get(id) as unknown as Row | undefined;
    if (!r || !isMember(r.conv_id, uid)) fail(404, 'cotisation introuvable');
    return r!;
  };
  /** Créateur, collecteur ou administrateur du groupe. */
  const canManage = (r: Row, uid: string) =>
    uid === r.created_by || uid === r.collector_id
    || (db.prepare('SELECT role FROM members WHERE conv_id = ? AND user_id = ?').get(r.conv_id, uid) as { role: string } | undefined)?.role === 'admin';
  const requireManager = (r: Row, uid: string) => {
    if (!canManage(r, uid)) fail(403, 'seul le collecteur, la personne qui a annoncé ou un administrateur du groupe peut faire ça');
  };
  const payments = (id: string) => db.prepare('SELECT * FROM cotisation_payments WHERE cotisation_id = ? ORDER BY at').all(id) as unknown as Pay[];
  /** Ceux qui doivent cotiser : les membres du groupe, sauf le bénéficiaire. */
  const expected = (r: Row) => members(r.conv_id).map((m) => m.id).filter((id) => id !== r.beneficiary_id);

  /** Calculs : total collecté, qui a payé, reste à collecter. */
  function summary(r: Row, viewer: string) {
    const pays = payments(r.id);
    const due = expected(r);
    const paidIds = new Set(pays.map((p) => p.user_id));
    const total = pays.reduce((s, p) => s + p.amount, 0);
    const unpaid = due.filter((id) => !paidIds.has(id));
    const mine = pays.find((p) => p.user_id === viewer);
    const group = db.prepare('SELECT name FROM conversations WHERE id = ?').get(r.conv_id) as { name: string | null } | undefined;
    return {
      id: r.id, convId: r.conv_id, groupName: group?.name ?? null, kind: r.kind, title: r.title,
      beneficiary: { id: r.beneficiary_id, name: r.beneficiary_id ? nameOf(r.beneficiary_id) : r.beneficiary_name },
      collector: { id: r.collector_id, name: nameOf(r.collector_id) },
      createdBy: { id: r.created_by, name: nameOf(r.created_by) },
      eventAt: r.event_at, amount: r.amount, note: r.note, status: r.status, createdAt: r.created_at,
      total,
      paidCount: due.filter((id) => paidIds.has(id)).length,
      expectedCount: due.length,
      unpaidCount: unpaid.length,
      // Montant conseillé : ce qu'il reste à collecter si tout le monde donne ce montant.
      expectedTotal: r.amount ? r.amount * due.length : null,
      remaining: r.amount ? unpaid.length * r.amount : null,
      me: { due: due.includes(viewer), paid: !!mine, amount: mine?.amount ?? null },
      canManage: canManage(r, viewer),
    };
  }

  function detail(r: Row, viewer: string) {
    const pays = new Map(payments(r.id).map((p) => [p.user_id, p]));
    const due = expected(r);
    const ids = [...new Set([...due, ...pays.keys()])];
    const people = ids.map((id) => {
      const p = pays.get(id);
      return { id, name: nameOf(id), due: due.includes(id), paid: !!p, amount: p?.amount ?? null, at: p?.at ?? null, markedBy: p ? nameOf(p.marked_by) : null };
    });
    // Ceux qui n'ont pas payé d'abord, puis par nom.
    people.sort((a, b) => Number(a.paid) - Number(b.paid) || String(a.name).localeCompare(String(b.name), 'fr'));
    return { ...summary(r, viewer), people };
  }

  /** Ce que reçoit l'appli pour afficher une notification (aucune donnée de paiement des autres). */
  const event = (r: Row, action: string, uid: string, extra: object = {}) => {
    const paid = !!db.prepare('SELECT 1 FROM cotisation_payments WHERE cotisation_id = ? AND user_id = ?').get(r.id, uid);
    const group = db.prepare('SELECT name FROM conversations WHERE id = ?').get(r.conv_id) as { name: string | null } | undefined;
    return {
      kind: 'cotisation', action, id: r.id, convId: r.conv_id, groupName: group?.name ?? null, type: r.kind, title: r.title,
      eventAt: r.event_at, amount: r.amount, collector: nameOf(r.collector_id),
      beneficiary: r.beneficiary_id ? nameOf(r.beneficiary_id) : r.beneficiary_name,
      due: r.beneficiary_id !== uid, paid, ...extra,
    };
  };
  /** Tout le groupe recharge ses listes ; `wakeIds` reçoivent aussi une notification. */
  function broadcast(r: Row, action: string, wakeIds: Iterable<string> = [], extra: object = {}) {
    const w = new Set(wakeIds);
    for (const m of members(r.conv_id)) deps.notify(m.id, event(r, w.has(m.id) ? action : 'changed', m.id, extra), w.has(m.id));
  }

  /** Rappels automatiques arrivés à l'heure. Appelé régulièrement par le serveur. */
  function remindDue() {
    const t = now();
    const rows = db.prepare("SELECT * FROM cotisations WHERE status = 'open' AND event_at > ? AND event_at <= ?").all(t, t + 3 * DAY + HOUR) as unknown as Row[];
    let sent = 0;
    for (const r of rows) {
      const done = new Set(JSON.parse(r.reminders) as string[]);
      for (const s of STEPS) {
        if (done.has(s.key) || t < r.event_at - s.before) continue;
        done.add(s.key);
        db.prepare('UPDATE cotisations SET reminders = ? WHERE id = ?').run(JSON.stringify([...done]), r.id);
        // Annoncé après ce moment-là : pas de rappel en retard (l'annonce vient d'être faite).
        if (r.created_at > r.event_at - s.before) continue;
        const paid = new Set(payments(r.id).map((p) => p.user_id));
        const targets = s.unpaidOnly ? expected(r).filter((id) => !paid.has(id)) : members(r.conv_id).map((m) => m.id);
        for (const id of targets) { deps.notify(id, event(r, 'reminder', id, { step: s.key }), true); sent++; }
      }
    }
    return sent;
  }

  const parseAmount = (v: unknown, required = false): number | null => {
    if (v === undefined || v === null || v === '') { if (required) fail(400, 'indique le montant'); return null; }
    const n = Number(v);
    if (!Number.isInteger(n) || n <= 0 || n > MAX_AMOUNT) fail(400, 'montant invalide (nombre entier de FCFA)');
    return n;
  };
  const text = (v: unknown, max: number, label: string) => {
    if (v === undefined || v === null) return null;
    const s = String(v).replace(/[\u0000-\u0008\u000b-\u001f]/g, '').trim();
    if (s.length > max) fail(400, `${label} trop long (${max} caractères au plus)`);
    return s || null;
  };
  const parseEventAt = (v: unknown) => {
    const t = Number(v);
    if (!Number.isFinite(t)) fail(400, 'date invalide');
    if (t < now() - DAY) fail(400, 'cette date est déjà passée');
    if (t > now() + MAX_AHEAD) fail(400, 'date trop lointaine (un an au plus)');
    return Math.round(t);
  };

  function routes(api: FastifyInstance) {
    // Cotisations d'un groupe : à venir d'abord (la plus proche en premier), puis les passées.
    api.get('/api/conversations/:id/cotisations', async (req) => {
      const me = req.userId!;
      const c = requireGroup((req.params as any).id, me);
      const rows = db.prepare(`SELECT * FROM cotisations WHERE conv_id = ? AND status <> 'cancelled'
        ORDER BY CASE WHEN status = 'open' AND event_at >= ? THEN 0 ELSE 1 END,
                 CASE WHEN status = 'open' AND event_at >= ? THEN event_at ELSE -event_at END LIMIT 100`).all(c.id, now() - DAY, now() - DAY) as unknown as Row[];
      return rows.map((r) => summary(r, me));
    });

    // Toutes mes cotisations en cours (tous mes groupes) : événements à venir ou passés depuis moins de 30 jours.
    api.get('/api/cotisations', async (req) => {
      const me = req.userId!;
      const rows = db.prepare(`SELECT c.* FROM cotisations c JOIN members m ON m.conv_id = c.conv_id AND m.user_id = ?
        WHERE c.status = 'open' AND c.event_at >= ? ORDER BY c.event_at LIMIT 200`).all(me, now() - 30 * DAY) as unknown as Row[];
      return rows.map((r) => summary(r, me));
    });

    // Annoncer un événement : tout le groupe est prévenu.
    api.post('/api/conversations/:id/cotisations', async (req) => {
      const me = req.userId!;
      const c = requireGroup((req.params as any).id, me);
      const b = (req.body ?? {}) as Record<string, unknown>;
      const kind = KINDS.includes(b.kind as any) ? String(b.kind) : fail(400, 'type d’événement inconnu');
      const title = text(b.title, 80, 'titre') ?? fail(400, 'donne un titre (par exemple « Baptême chez Moussa »)');
      const eventAt = parseEventAt(b.eventAt);
      const amount = parseAmount(b.amount);
      const note = text(b.note, 500, 'note');
      let beneficiaryId: string | null = null;
      let beneficiaryName: string | null = null;
      if (b.beneficiaryId) {
        beneficiaryId = String(b.beneficiaryId);
        if (!isMember(c.id, beneficiaryId)) fail(400, 'le bénéficiaire doit être membre du groupe');
      } else beneficiaryName = text(b.beneficiaryName, 60, 'nom du bénéficiaire') ?? fail(400, 'choisis pour qui est la cotisation');
      const collectorId = b.collectorId ? String(b.collectorId) : me;
      if (!isMember(c.id, collectorId)) fail(400, 'le collecteur doit être membre du groupe');
      const open = (db.prepare("SELECT COUNT(*) AS n FROM cotisations WHERE conv_id = ? AND status = 'open'").get(c.id) as { n: number }).n;
      if (open >= MAX_OPEN_PER_GROUP) fail(429, `${MAX_OPEN_PER_GROUP} cotisations en cours au maximum dans un groupe : clôture les anciennes`);
      const id = randomUUID();
      db.prepare(`INSERT INTO cotisations (id, conv_id, created_by, kind, title, beneficiary_id, beneficiary_name, collector_id, event_at, amount, note, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`).run(id, c.id, me, kind, title, beneficiaryId, beneficiaryName, collectorId, eventAt, amount, note, now());
      const r = db.prepare('SELECT * FROM cotisations WHERE id = ?').get(id) as unknown as Row;
      broadcast(r, 'created', members(c.id).map((m) => m.id).filter((x) => x !== me), { by: nameOf(me) });
      return detail(r, me);
    });

    api.get('/api/cotisations/:id', async (req) => detail(get((req.params as any).id, req.userId!), req.userId!));

    // Modifier (date, montant, titre, note, collecteur) : le groupe est prévenu si la date change.
    api.put('/api/cotisations/:id', async (req) => {
      const me = req.userId!;
      const r = get((req.params as any).id, me);
      requireManager(r, me);
      if (r.status !== 'open') fail(409, 'cette cotisation est terminée');
      const b = (req.body ?? {}) as Record<string, unknown>;
      const eventAt = b.eventAt !== undefined ? parseEventAt(b.eventAt) : r.event_at;
      const amount = b.amount !== undefined ? parseAmount(b.amount) : r.amount;
      const title = b.title !== undefined ? (text(b.title, 80, 'titre') ?? fail(400, 'donne un titre')) : r.title;
      const note = b.note !== undefined ? text(b.note, 500, 'note') : r.note;
      const collector = b.collectorId !== undefined ? String(b.collectorId) : r.collector_id;
      if (!isMember(r.conv_id, collector)) fail(400, 'le collecteur doit être membre du groupe');
      const moved = eventAt !== r.event_at;
      db.prepare('UPDATE cotisations SET event_at = ?, amount = ?, title = ?, note = ?, collector_id = ?, reminders = ? WHERE id = ?')
        .run(eventAt, amount, title, note, collector, moved ? '[]' : r.reminders, r.id);
      const n = db.prepare('SELECT * FROM cotisations WHERE id = ?').get(r.id) as unknown as Row;
      broadcast(n, moved ? 'moved' : 'changed', moved ? members(n.conv_id).map((m) => m.id).filter((x) => x !== me) : [], { by: nameOf(me) });
      return detail(n, me);
    });

    // Le collecteur note qu'un membre a cotisé (montant conseillé par défaut). La personne est prévenue.
    api.put('/api/cotisations/:id/payments/:userId', async (req) => {
      const me = req.userId!;
      const r = get((req.params as any).id, me);
      requireManager(r, me);
      if (r.status === 'cancelled') fail(409, 'cotisation annulée');
      const uid = String((req.params as any).userId);
      const known = isMember(r.conv_id, uid) || !!db.prepare('SELECT 1 FROM cotisation_payments WHERE cotisation_id = ? AND user_id = ?').get(r.id, uid);
      if (!known) fail(404, 'membre introuvable');
      const amount = parseAmount((req.body as any)?.amount ?? r.amount, true)!;
      db.prepare(`INSERT INTO cotisation_payments (cotisation_id, user_id, amount, marked_by, at) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(cotisation_id, user_id) DO UPDATE SET amount = excluded.amount, marked_by = excluded.marked_by, at = excluded.at`)
        .run(r.id, uid, amount, me, now());
      broadcast(r, 'paid', uid === me ? [] : [uid], { by: nameOf(me), paidAmount: amount });
      return detail(r, me);
    });

    // Annuler une cotisation notée par erreur.
    api.delete('/api/cotisations/:id/payments/:userId', async (req) => {
      const me = req.userId!;
      const r = get((req.params as any).id, me);
      requireManager(r, me);
      db.prepare('DELETE FROM cotisation_payments WHERE cotisation_id = ? AND user_id = ?').run(r.id, String((req.params as any).userId));
      broadcast(r, 'changed');
      return detail(r, me);
    });

    // Relancer ceux qui n'ont pas encore cotisé (une fois par heure au plus).
    api.post('/api/cotisations/:id/remind', async (req) => {
      const me = req.userId!;
      const r = get((req.params as any).id, me);
      requireManager(r, me);
      if (r.status !== 'open') fail(409, 'cette cotisation est terminée');
      if (r.last_manual_remind && r.last_manual_remind > now() - REMIND_EVERY) {
        fail(429, `rappel déjà envoyé il y a moins d’une heure : réessaie dans ${Math.ceil((r.last_manual_remind + REMIND_EVERY - now()) / 60_000)} min`);
      }
      const paid = new Set(payments(r.id).map((p) => p.user_id));
      const targets = expected(r).filter((id) => !paid.has(id) && id !== me);
      for (const id of targets) deps.notify(id, event(r, 'reminder', id, { step: 'relance', by: nameOf(me) }), true);
      db.prepare('UPDATE cotisations SET last_manual_remind = ? WHERE id = ?').run(now(), r.id);
      return { reminded: targets.length };
    });

    // Clôturer (l'argent a été remis) ou rouvrir.
    api.post('/api/cotisations/:id/close', async (req) => {
      const me = req.userId!;
      const r = get((req.params as any).id, me);
      requireManager(r, me);
      if (r.status === 'cancelled') fail(409, 'cotisation annulée');
      const reopen = (req.body as any)?.reopen === true;
      db.prepare('UPDATE cotisations SET status = ? WHERE id = ?').run(reopen ? 'open' : 'closed', r.id);
      const n = db.prepare('SELECT * FROM cotisations WHERE id = ?').get(r.id) as unknown as Row;
      broadcast(n, 'changed');
      return detail(n, me);
    });

    // Annuler l'événement : le groupe est prévenu.
    api.delete('/api/cotisations/:id', async (req) => {
      const me = req.userId!;
      const r = get((req.params as any).id, me);
      requireManager(r, me);
      db.prepare("UPDATE cotisations SET status = 'cancelled' WHERE id = ?").run(r.id);
      const n = db.prepare('SELECT * FROM cotisations WHERE id = ?').get(r.id) as unknown as Row;
      broadcast(n, 'cancelled', r.status === 'open' ? members(r.conv_id).map((m) => m.id).filter((x) => x !== me) : [], { by: nameOf(me) });
      return { ok: true };
    });
  }

  return { routes, remindDue };
}
