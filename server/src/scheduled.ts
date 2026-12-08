// Publication programmée : messages et annonces envoyés automatiquement à la date et l'heure choisies.
//
// Tout est chiffré sur l'appareil AU MOMENT où l'on programme (messages, statuts, photos) : le serveur garde
// seulement les enveloppes chiffrées et les libère à l'heure prévue, même si le téléphone est éteint.
// Il ne peut toujours rien lire.
//
// Deux sortes :
//  - « message » : un message dans une discussion (contact ou groupe) ;
//  - « announce » (annonce d'un commerçant) : photos publiées en Story + envoyées en message privé
//    à chaque contact coché.
//
// Anti-spam des annonces : nombre de personnes et d'annonces limité par jour, et chaque destinataire
// peut couper les annonces d'un commerçant (il ne les reçoit plus en message privé).
import type { FastifyInstance } from 'fastify';
import { randomUUID } from 'node:crypto';
import type { Db } from './db.ts';

export const ANNOUNCE_RECIPIENTS_PER_DAY = 200; // personnes touchées en message privé par jour
export const ANNOUNCES_PER_DAY = 5; // annonces par jour
export const MAX_PENDING = 100; // envois programmés en attente par personne
export const MAX_PHOTOS = 6; // photos par annonce
export const MAX_AHEAD = 60 * 86_400_000; // programmable jusqu'à 60 jours à l'avance
const DAY = 86_400_000;
const ID_RE = /^[A-Za-z0-9-]{8,64}$/;

export interface ScheduledDeps {
  db: Db;
  fail: (status: number, message: string) => never;
  /** Vérifie une enveloppe de message (forme et signature), sans l'envoyer. */
  checkMessage: (userId: string, env: any) => void;
  /** Envoie un message comme s'il venait d'être écrit. */
  sendMessage: (userId: string, env: any, opts: { echo?: boolean; skip?: Set<string> }) => { delivered: number };
  /** Vérifie un statut (forme, signature, pièce jointe), sans le publier. */
  checkStatus: (userId: string, env: any, blob?: unknown) => void;
  publishStatus: (userId: string, env: any, blob?: unknown) => { audience: number };
  removeBlob: (id: string) => void;
  /** Prévient quelqu'un (sans réveiller son téléphone). */
  deliver: (userId: string, payload: object) => void;
  now?: () => number;
}

interface Row {
  id: string; owner_id: string; kind: string; send_at: number; created_at: number; status: string;
  payload: string; blobs: string; recipients: number; note: string | null; sent_at: number | null; result: string | null;
}

export function scheduledModule(deps: ScheduledDeps) {
  const { db, fail } = deps;
  const now = deps.now ?? Date.now;
  db.exec(`CREATE TABLE IF NOT EXISTS scheduled (
    id          TEXT PRIMARY KEY,
    owner_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind        TEXT NOT NULL,            -- message | announce
    send_at     INTEGER NOT NULL,
    created_at  INTEGER NOT NULL,
    status      TEXT NOT NULL DEFAULT 'pending', -- pending | sending | sent | failed | cancelled
    payload     TEXT NOT NULL,            -- JSON : enveloppes chiffrées (messages, statuts)
    blobs       TEXT NOT NULL DEFAULT '[]', -- pièces jointes chiffrées (effacées si on annule)
    recipients  INTEGER NOT NULL DEFAULT 0,
    note        TEXT,                     -- aperçu chiffré pour l'auteur seulement
    sent_at     INTEGER,
    result      TEXT
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS scheduled_due ON scheduled(status, send_at)');
  db.exec('CREATE INDEX IF NOT EXISTS scheduled_owner ON scheduled(owner_id, send_at)');
  db.exec(`CREATE TABLE IF NOT EXISTS announce_mutes (
    user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    merchant_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    at          INTEGER NOT NULL,
    PRIMARY KEY (user_id, merchant_id)
  )`);

  const dayStart = (t: number) => Math.floor(t / DAY) * DAY;
  /** Annonces déjà programmées ou envoyées le même jour que `at`. */
  const usage = (uid: string, at: number) => {
    const d = dayStart(at);
    const r = db.prepare(`SELECT COUNT(*) AS n, COALESCE(SUM(recipients), 0) AS people FROM scheduled
      WHERE owner_id = ? AND kind = 'announce' AND status IN ('pending','sending','sent') AND send_at >= ? AND send_at < ?`).get(uid, d, d + DAY) as { n: number; people: number };
    return { announces: r.n, recipients: r.people };
  };
  const mutedBy = (merchant: string) =>
    new Set((db.prepare('SELECT user_id FROM announce_mutes WHERE merchant_id = ?').all(merchant) as { user_id: string }[]).map((r) => r.user_id));

  const view = (r: Row) => ({
    id: r.id, kind: r.kind, sendAt: r.send_at, createdAt: r.created_at, status: r.status, recipients: r.recipients,
    sentAt: r.sent_at, result: r.result ? JSON.parse(r.result) : null, note: r.note ? JSON.parse(r.note) : null,
  });

  /** Envoie ce qui est arrivé à l'heure. Appelé régulièrement par le serveur. */
  function releaseDue() {
    const due = db.prepare("SELECT * FROM scheduled WHERE status = 'pending' AND send_at <= ? ORDER BY send_at LIMIT 50").all(now()) as unknown as Row[];
    for (const r of due) {
      // Marqué avant l'envoi : jamais envoyé deux fois.
      if (!db.prepare("UPDATE scheduled SET status = 'sending' WHERE id = ? AND status = 'pending'").run(r.id).changes) continue;
      const p = JSON.parse(r.payload) as { messages?: any[]; statuses?: { envelope: any; blob?: string }[] };
      const skip = r.kind === 'announce' ? mutedBy(r.owner_id) : undefined;
      let delivered = 0, stories = 0, failed = 0;
      for (const s of p.statuses ?? []) {
        try { deps.publishStatus(r.owner_id, s.envelope, s.blob); stories++; } catch { failed++; }
      }
      for (const env of p.messages ?? []) {
        try { delivered += deps.sendMessage(r.owner_id, env, { echo: true, skip }).delivered; } catch { failed++; }
      }
      const ok = delivered + stories > 0 || failed === 0;
      const result = { delivered, stories, failed };
      db.prepare('UPDATE scheduled SET status = ?, sent_at = ?, result = ?, payload = ? WHERE id = ?')
        .run(ok ? 'sent' : 'failed', now(), JSON.stringify(result), '{}', r.id);
      deps.deliver(r.owner_id, { kind: 'scheduled', action: ok ? 'sent' : 'failed', id: r.id, ...result });
    }
    // Historique gardé 30 jours.
    db.prepare("DELETE FROM scheduled WHERE status IN ('sent','failed','cancelled') AND COALESCE(sent_at, send_at) < ?").run(now() - 30 * DAY);
    return due.length;
  }

  function routes(api: FastifyInstance) {
    // Programmer : enveloppes déjà chiffrées sur l'appareil. Les photos peuvent être nombreuses (une par contact).
    api.post('/api/scheduled', { bodyLimit: 16 * 1024 * 1024 }, async (req) => {
      const me = req.userId!;
      const b = (req.body ?? {}) as { kind?: string; sendAt?: unknown; messages?: unknown; statuses?: unknown; blobs?: unknown; note?: unknown };
      const kind = b.kind === 'announce' ? 'announce' : b.kind === 'message' ? 'message' : fail(400, 'type d’envoi inconnu');
      const sendAt = Number(b.sendAt);
      if (!Number.isFinite(sendAt)) fail(400, 'date d’envoi invalide');
      if (sendAt < now() - 60_000) fail(400, 'cette heure est déjà passée');
      if (sendAt > now() + MAX_AHEAD) fail(400, 'programmable jusqu’à 60 jours à l’avance');
      const pending = (db.prepare("SELECT COUNT(*) AS n FROM scheduled WHERE owner_id = ? AND status = 'pending'").get(me) as { n: number }).n;
      if (pending >= MAX_PENDING) fail(429, `${MAX_PENDING} envois programmés au maximum : attends qu’ils partent ou annule-en`);

      const messages = Array.isArray(b.messages) ? b.messages : [];
      const statuses = Array.isArray(b.statuses) ? (b.statuses as any[]) : [];
      for (const env of messages) deps.checkMessage(me, env);
      for (const s of statuses) deps.checkStatus(me, s?.envelope, s?.blob);
      const ids = [...messages.map((e: any) => e.id), ...statuses.map((s) => s.envelope.id)];
      if (new Set(ids).size !== ids.length) fail(400, 'enveloppes en double');

      // Les discussions concernées : j'en fais partie (vérifié de nouveau à l'envoi).
      const convs = new Map<string, number>(); // discussion -> nombre de messages (une annonce = jusqu'à 6 photos)
      for (const env of messages as any[]) {
        const c = db.prepare('SELECT c.type FROM conversations c JOIN members m ON m.conv_id = c.id AND m.user_id = ? WHERE c.id = ?').get(me, env.conv) as { type: string } | undefined;
        if (!c) fail(404, 'conversation introuvable');
        if (kind === 'announce' && c!.type !== 'direct') fail(400, 'une annonce s’envoie en message privé, pas dans un groupe');
        const n = (convs.get(env.conv) ?? 0) + 1;
        if (kind === 'announce' && n > MAX_PHOTOS) fail(400, `${MAX_PHOTOS} photos au maximum par annonce`);
        convs.set(env.conv, n);
      }
      if (kind === 'message') {
        if (messages.length !== 1 || statuses.length) fail(400, 'un message programmé contient un seul message');
      } else {
        if (!messages.length && !statuses.length) fail(400, 'annonce vide');
        if (statuses.length > MAX_PHOTOS) fail(400, `${MAX_PHOTOS} photos au maximum par annonce`);
        const u = usage(me, sendAt);
        if (u.announces >= ANNOUNCES_PER_DAY) fail(429, `${ANNOUNCES_PER_DAY} annonces par jour au maximum, pour ne pas déranger tes contacts`);
        if (u.recipients + convs.size > ANNOUNCE_RECIPIENTS_PER_DAY) {
          fail(429, `Tu peux envoyer une annonce à ${ANNOUNCE_RECIPIENTS_PER_DAY} personnes par jour. `
            + `Il te reste ${Math.max(0, ANNOUNCE_RECIPIENTS_PER_DAY - u.recipients)} personnes pour ce jour-là.`);
        }
      }

      const blobs = (Array.isArray(b.blobs) ? b.blobs : []).map(String);
      for (const id of blobs) if (!ID_RE.test(id) || !db.prepare('SELECT 1 FROM blobs WHERE id = ? AND owner_id = ?').get(id, me)) fail(400, 'pièce jointe inconnue');
      let note: string | null = null;
      if (b.note !== undefined && b.note !== null) {
        const n = b.note as any;
        if (typeof n !== 'object' || n.sender !== me || typeof n.ct !== 'string' || n.ct.length > 20_000) fail(400, 'aperçu invalide');
        note = JSON.stringify({ v: 1, id: n.id, conv: n.conv, sender: me, eph: n.eph, nonce: n.nonce, ct: n.ct, sig: n.sig, keys: { [me]: n.keys?.[me] } });
      }

      const id = randomUUID();
      db.prepare(`INSERT INTO scheduled (id, owner_id, kind, send_at, created_at, payload, blobs, recipients, note)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`).run(id, me, kind, sendAt, now(), JSON.stringify({ messages, statuses }), JSON.stringify(blobs),
        kind === 'announce' ? convs.size : 0, note);
      if (sendAt <= now()) releaseDue();
      return view(db.prepare('SELECT * FROM scheduled WHERE id = ?').get(id) as unknown as Row);
    });

    // Mes envois programmés (en attente, puis l'historique des 30 derniers jours).
    api.get('/api/scheduled', async (req) => {
      const rows = db.prepare(`SELECT * FROM scheduled WHERE owner_id = ?
        ORDER BY CASE status WHEN 'pending' THEN 0 ELSE 1 END, CASE status WHEN 'pending' THEN send_at ELSE -send_at END LIMIT 200`).all(req.userId!) as unknown as Row[];
      return rows.map(view);
    });

    // Annuler un envoi pas encore parti : ses photos chiffrées sont effacées du serveur.
    api.delete('/api/scheduled/:id', async (req) => {
      const r = db.prepare('SELECT * FROM scheduled WHERE id = ? AND owner_id = ?').get((req.params as any).id, req.userId!) as unknown as Row | undefined;
      if (!r) fail(404, 'envoi programmé introuvable');
      if (r!.status !== 'pending') fail(409, 'déjà envoyé');
      db.prepare("UPDATE scheduled SET status = 'cancelled', payload = '{}' WHERE id = ?").run(r!.id);
      for (const id of JSON.parse(r!.blobs) as string[]) deps.removeBlob(id);
      return { ok: true };
    });

    // Limites des annonces pour un jour donné (par défaut aujourd'hui).
    api.get('/api/announce/limits', async (req) => {
      const at = Number((req.query as any)?.at) || now();
      const u = usage(req.userId!, at);
      return {
        recipientsPerDay: ANNOUNCE_RECIPIENTS_PER_DAY, announcesPerDay: ANNOUNCES_PER_DAY, maxPhotos: MAX_PHOTOS,
        usedRecipients: u.recipients, usedAnnounces: u.announces,
      };
    });

    // Couper (ou réactiver) les annonces d'un commerçant : on ne les reçoit plus en message privé.
    api.put('/api/announce/mutes/:merchantId', async (req) => {
      const me = req.userId!;
      const merchant = String((req.params as any).merchantId);
      if (merchant === me || !db.prepare('SELECT 1 FROM users WHERE id = ?').get(merchant)) fail(404, 'compte introuvable');
      if ((req.body as any)?.muted === false) {
        db.prepare('DELETE FROM announce_mutes WHERE user_id = ? AND merchant_id = ?').run(me, merchant);
        return { muted: false };
      }
      db.prepare('INSERT OR IGNORE INTO announce_mutes (user_id, merchant_id, at) VALUES (?, ?, ?)').run(me, merchant, now());
      return { muted: true };
    });

    api.get('/api/announce/mutes', async (req) =>
      (db.prepare('SELECT merchant_id AS id FROM announce_mutes WHERE user_id = ?').all(req.userId!) as { id: string }[]).map((r) => r.id));
  }

  return { routes, releaseDue };
}
