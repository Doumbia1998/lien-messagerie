// Stories (statuts) : texte, photo ou vidéo visibles 24 h par les contacts, avec réactions (❤️ 👍 …),
// commentaires chiffrés pour l'auteur et liste des vues.
// Le contenu est chiffré de bout en bout sur l'appareil (même enveloppe que les messages, conv = « status ») :
// le serveur ne garde que l'enveloppe chiffrée, l'identifiant de la pièce jointe chiffrée et la liste des vues.
// Au bout de 24 h, le statut, sa pièce jointe et ses vues sont effacés du serveur.
import type { FastifyInstance } from 'fastify';
import { rmSync } from 'node:fs';
import { join } from 'node:path';
import type { Db } from './db.ts';

export const STATUS_TTL = 24 * 3600 * 1000;
const MAX_ACTIVE = 30; // statuts en ligne en même temps par personne

/** Réactions possibles sur une story. */
export const STORY_REACTIONS = ['❤️', '👍', '😂', '😮', '😢', '🔥', '👏', '🙏'];
const MAX_COMMENTS = 50; // commentaires par personne et par story

const B64_RE = /^[A-Za-z0-9+/]+={0,2}$/;
const ID_RE = /^[A-Za-z0-9-]{8,64}$/;

export interface StatusDeps {
  db: Db;
  blobDir: string;
  fail: (status: number, message: string) => never;
  verify: (userId: string, message: Buffer, signature: string) => boolean;
  /** Prévient quelqu'un (sans réveiller son téléphone). */
  deliver: (userId: string, payload: object) => void;
  /** Refuse l'envoi si l'espace de stockage est plein. */
  ensureRoom: (userId: string, bytes: number) => void;
  /** Un « J'aime » de plus (1) ou de moins (-1) sur une story de cet auteur (compteur du profil). */
  onLike?: (ownerId: string, delta: 1 | -1) => void;
  now?: () => number;
}

interface StatusRow { id: string; owner_id: string; envelope: string; blob_id: string | null; created_at: number; expires_at: number }

export function statusModule(deps: StatusDeps) {
  const { db, fail } = deps;
  const now = deps.now ?? Date.now;
  db.exec(`CREATE TABLE IF NOT EXISTS statuses (
    id          TEXT PRIMARY KEY,
    owner_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    envelope    TEXT NOT NULL,   -- enveloppe chiffrée (une clé enveloppée par contact)
    blob_id     TEXT,            -- photo ou vidéo chiffrée, effacée avec le statut
    created_at  INTEGER NOT NULL,
    expires_at  INTEGER NOT NULL
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS statuses_owner ON statuses(owner_id, created_at)');
  db.exec('CREATE INDEX IF NOT EXISTS statuses_expiry ON statuses(expires_at)');
  db.exec(`CREATE TABLE IF NOT EXISTS status_views (
    status_id  TEXT NOT NULL REFERENCES statuses(id) ON DELETE CASCADE,
    viewer_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    viewed_at  INTEGER NOT NULL,
    PRIMARY KEY (status_id, viewer_id)
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS status_reactions (
    status_id  TEXT NOT NULL REFERENCES statuses(id) ON DELETE CASCADE,
    user_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    emoji      TEXT NOT NULL,
    at         INTEGER NOT NULL,
    PRIMARY KEY (status_id, user_id)
  )`);
  // Commentaires : enveloppe chiffrée pour l'auteur de la story et le commentateur (illisible pour le serveur).
  db.exec(`CREATE TABLE IF NOT EXISTS status_comments (
    id         TEXT PRIMARY KEY,
    status_id  TEXT NOT NULL REFERENCES statuses(id) ON DELETE CASCADE,
    author_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    envelope   TEXT NOT NULL,
    at         INTEGER NOT NULL
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS status_comments_status ON status_comments(status_id, at)');
  // Enregistrements et partages d'une story (un par personne et par action) : seuls les nombres sont montrés.
  db.exec(`CREATE TABLE IF NOT EXISTS status_actions (
    status_id  TEXT NOT NULL REFERENCES statuses(id) ON DELETE CASCADE,
    user_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind       TEXT NOT NULL,   -- 'save' ou 'share'
    at         INTEGER NOT NULL,
    PRIMARY KEY (status_id, user_id, kind)
  )`);

  /** Contacts : personnes avec qui on a une discussion privée. Ce sont elles qui voient nos statuts. */
  const contactsOf = (uid: string) =>
    (db.prepare(`SELECT DISTINCT m2.user_id AS id FROM members m1 JOIN conversations c ON c.id = m1.conv_id AND c.type = 'direct'
      JOIN members m2 ON m2.conv_id = m1.conv_id AND m2.user_id <> m1.user_id WHERE m1.user_id = ?`).all(uid) as { id: string }[]).map((r) => r.id);

  function removeBlob(id: string | null) {
    if (!id || !ID_RE.test(id)) return;
    rmSync(join(deps.blobDir, id), { force: true });
    db.prepare('DELETE FROM blobs WHERE id = ?').run(id);
  }

  /** Efface les statuts expirés (et leurs pièces jointes). */
  function purge() {
    const old = db.prepare('SELECT id, blob_id FROM statuses WHERE expires_at <= ?').all(now()) as { id: string; blob_id: string | null }[];
    for (const s of old) {
      db.prepare('DELETE FROM statuses WHERE id = ?').run(s.id);
      removeBlob(s.blob_id);
    }
    return old.length;
  }

  const viewFor = (s: StatusRow, viewer: string) => {
    const env = JSON.parse(s.envelope);
    const key = env.keys?.[viewer];
    if (!key) return null;
    const mine = s.owner_id === viewer;
    const count = (table: string) => (db.prepare(`SELECT COUNT(*) AS n FROM ${table} WHERE status_id = ?`).get(s.id) as { n: number }).n;
    const views = mine ? count('status_views') : undefined;
    const reactions = mine ? count('status_reactions') : undefined;
    const comments = mine ? count('status_comments') : undefined;
    const seen = mine ? true : !!db.prepare('SELECT 1 FROM status_views WHERE status_id = ? AND viewer_id = ?').get(s.id, viewer);
    // Pour tout le monde : nombre de « j'aime », d'enregistrements et de partages (jamais qui).
    const likes = count('status_reactions');
    const action = (kind: string) =>
      (db.prepare('SELECT COUNT(*) AS n FROM status_actions WHERE status_id = ? AND kind = ?').get(s.id, kind) as { n: number }).n;
    const saves = action('save');
    const shares = action('share');
    const saved = !!db.prepare("SELECT 1 FROM status_actions WHERE status_id = ? AND user_id = ? AND kind = 'save'").get(s.id, viewer);
    const myReaction = mine ? undefined
      : (db.prepare('SELECT emoji FROM status_reactions WHERE status_id = ? AND user_id = ?').get(s.id, viewer) as { emoji: string } | undefined)?.emoji ?? null;
    return {
      id: s.id, owner: s.owner_id, createdAt: s.created_at, expiresAt: s.expires_at, seen, views, reactions, comments, myReaction, likes, saves, shares, saved,
      envelope: { ...env, keys: { [viewer]: key } },
    };
  };

  /** Publie un statut chiffré pour soi et ses contacts (+ identifiant de la photo ou vidéo chiffrée). */
  function checkStatus(me: string, env: any, blobArg?: unknown) {
    if (!env || typeof env !== 'object') fail(400, 'enveloppe manquante');
    if (env.v !== 1 || !ID_RE.test(env.id ?? '') || env.sender !== me || env.conv !== 'status') fail(400, 'enveloppe invalide');
    for (const f of ['eph', 'nonce', 'ct', 'sig']) if (typeof env[f] !== 'string' || !B64_RE.test(env[f])) fail(400, `champ ${f} invalide`);
    if (!env.keys || typeof env.keys !== 'object' || !env.keys[me]) fail(400, 'clés manquantes');
    const signed = Buffer.from(`axis-sig-v1|${env.id}|${env.conv}|${env.sender}|${env.eph}|${env.nonce}|${env.ct}`);
    if (!deps.verify(me, signed, env.sig)) fail(400, 'signature du statut invalide');
    if (db.prepare('SELECT 1 FROM statuses WHERE id = ?').get(env.id)) fail(409, 'statut déjà publié');
    let blob: string | null = null;
    if (blobArg !== undefined && blobArg !== null) {
      blob = String(blobArg);
      if (!ID_RE.test(blob) || !db.prepare('SELECT 1 FROM blobs WHERE id = ? AND owner_id = ?').get(blob, me)) fail(400, 'pièce jointe inconnue');
    }
    return blob;
  }

  function publish(me: string, env: any, blobArg?: unknown) {
    const blob = checkStatus(me, env, blobArg);
    purge();
    const active = (db.prepare('SELECT COUNT(*) AS n FROM statuses WHERE owner_id = ?').get(me) as { n: number }).n;
    if (active >= MAX_ACTIVE) fail(429, `${MAX_ACTIVE} statuts en ligne au maximum : supprime-en un ou attends qu’ils expirent`);
    // Seuls les contacts gardent une clé : le serveur n'envoie le statut à personne d'autre.
    const contacts = new Set(contactsOf(me));
    const keys: Record<string, unknown> = {};
    for (const [id, k] of Object.entries(env.keys as Record<string, unknown>)) if (id === me || contacts.has(id)) keys[id] = k;
    deps.ensureRoom(me, env.ct.length);
    const at = now();
    const stored = { v: 1, id: env.id, conv: 'status', sender: me, eph: env.eph, nonce: env.nonce, ct: env.ct, sig: env.sig, keys };
    db.prepare('INSERT INTO statuses (id, owner_id, envelope, blob_id, created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?)')
      .run(env.id, me, JSON.stringify(stored), blob, at, at + STATUS_TTL);
    if (blob) db.prepare("UPDATE blobs SET kind = 'status' WHERE id = ?").run(blob);
    for (const id of Object.keys(keys)) if (id !== me) deps.deliver(id, { kind: 'status', action: 'new', owner: me });
    return { id: env.id as string, createdAt: at, expiresAt: at + STATUS_TTL, audience: Object.keys(keys).length - 1 };
  }

  function routes(api: FastifyInstance) {
    // Publier : enveloppe chiffrée pour soi et ses contacts, + identifiant de la photo ou vidéo chiffrée.
    api.post('/api/statuses', async (req) => {
      const b = (req.body ?? {}) as { envelope?: any; blob?: unknown };
      return publish(req.userId!, b.envelope, b.blob);
    });

    // Statuts en ligne : les miens et ceux de mes contacts (chaque enveloppe ne contient que ma clé).
    api.get('/api/statuses', async (req) => {
      const me = req.userId!;
      purge();
      const rows = db.prepare('SELECT * FROM statuses ORDER BY created_at').all() as unknown as StatusRow[];
      const owners = new Set([me, ...contactsOf(me)]);
      return rows.filter((s) => owners.has(s.owner_id)).map((s) => viewFor(s, me)).filter((s) => s !== null);
    });

    // Vu : l'auteur voit qui a regardé son statut.
    api.post('/api/statuses/:id/view', async (req) => {
      const me = req.userId!;
      const s = db.prepare('SELECT * FROM statuses WHERE id = ? AND expires_at > ?').get((req.params as any).id, now()) as StatusRow | undefined;
      if (!s || !viewFor(s, me)) fail(404, 'statut introuvable ou expiré');
      if (s!.owner_id === me) return { ok: true };
      const r = db.prepare('INSERT OR IGNORE INTO status_views (status_id, viewer_id, viewed_at) VALUES (?, ?, ?)').run(s!.id, me, now());
      if (r.changes) deps.deliver(s!.owner_id, { kind: 'status', action: 'view', id: s!.id });
      return { ok: true };
    });

    api.get('/api/statuses/:id/views', async (req) => {
      const s = db.prepare('SELECT owner_id FROM statuses WHERE id = ?').get((req.params as any).id) as { owner_id: string } | undefined;
      if (!s || s.owner_id !== req.userId) fail(404, 'statut introuvable');
      return db.prepare(`SELECT v.viewer_id AS id, u.username, u.display_name AS displayName, u.avatar_ver AS avatarVer, v.viewed_at AS at, r.emoji AS reaction
        FROM status_views v JOIN users u ON u.id = v.viewer_id
        LEFT JOIN status_reactions r ON r.status_id = v.status_id AND r.user_id = v.viewer_id
        WHERE v.status_id = ? ORDER BY v.viewed_at DESC`).all((req.params as any).id);
    });

    /** Story en ligne que je peux voir (sinon 404). */
    const visible = (id: string, me: string) => {
      const s = db.prepare('SELECT * FROM statuses WHERE id = ? AND expires_at > ?').get(id, now()) as StatusRow | undefined;
      if (!s || !viewFor(s, me)) fail(404, 'story introuvable ou expirée');
      return s!;
    };

    // Enregistrer ou partager une story : compté une fois par personne.
    api.post('/api/statuses/:id/actions', async (req) => {
      const me = req.userId!;
      const s = visible((req.params as any).id, me);
      const kind = String((req.body as any)?.kind ?? '');
      if (kind !== 'save' && kind !== 'share') fail(400, 'action inconnue');
      db.prepare('INSERT INTO status_actions (status_id, user_id, kind, at) VALUES (?, ?, ?, ?) ON CONFLICT DO NOTHING').run(s.id, me, kind, now());
      if (s.owner_id !== me) deps.deliver(s.owner_id, { kind: 'status', action: kind, id: s.id });
      return { ok: true };
    });

    // Réaction (❤️, 👍…) : une par personne, remplaçable ; vide pour la retirer. L'auteur est prévenu.
    api.put('/api/statuses/:id/reaction', async (req) => {
      const me = req.userId!;
      const s = visible((req.params as any).id, me);
      if (s.owner_id === me) fail(400, 'impossible de réagir à sa propre story');
      const emoji = String((req.body as any)?.emoji ?? '');
      if (!emoji) {
        const r = db.prepare('DELETE FROM status_reactions WHERE status_id = ? AND user_id = ?').run(s.id, me);
        if (r.changes) deps.onLike?.(s.owner_id, -1);
        return { reaction: null };
      }
      if (!STORY_REACTIONS.includes(emoji)) fail(400, 'réaction inconnue');
      db.prepare('INSERT INTO status_views (status_id, viewer_id, viewed_at) VALUES (?, ?, ?) ON CONFLICT DO NOTHING').run(s.id, me, now());
      if (!db.prepare('SELECT 1 FROM status_reactions WHERE status_id = ? AND user_id = ?').get(s.id, me)) deps.onLike?.(s.owner_id, 1);
      db.prepare(`INSERT INTO status_reactions (status_id, user_id, emoji, at) VALUES (?, ?, ?, ?)
        ON CONFLICT(status_id, user_id) DO UPDATE SET emoji = excluded.emoji, at = excluded.at`).run(s.id, me, emoji, now());
      deps.deliver(s.owner_id, { kind: 'status', action: 'reaction', id: s.id });
      return { reaction: emoji };
    });

    // Commentaire chiffré pour l'auteur de la story (et le commentateur) : le serveur ne peut pas le lire.
    api.post('/api/statuses/:id/comments', async (req) => {
      const me = req.userId!;
      const s = visible((req.params as any).id, me);
      const env = (req.body as any)?.envelope;
      if (!env || typeof env !== 'object') fail(400, 'enveloppe manquante');
      if (env.v !== 1 || !ID_RE.test(env.id ?? '') || env.sender !== me || env.conv !== `story-comment:${s.id}`) fail(400, 'enveloppe invalide');
      for (const f of ['eph', 'nonce', 'ct', 'sig']) if (typeof env[f] !== 'string' || !B64_RE.test(env[f])) fail(400, `champ ${f} invalide`);
      if (env.ct.length > 8000) fail(400, 'commentaire trop long');
      if (!env.keys || typeof env.keys !== 'object' || !env.keys[s.owner_id]) fail(400, 'commentaire non chiffré pour l’auteur');
      const signed = Buffer.from(`axis-sig-v1|${env.id}|${env.conv}|${env.sender}|${env.eph}|${env.nonce}|${env.ct}`);
      if (!deps.verify(me, signed, env.sig)) fail(400, 'signature du commentaire invalide');
      const n = (db.prepare('SELECT COUNT(*) AS n FROM status_comments WHERE status_id = ? AND author_id = ?').get(s.id, me) as { n: number }).n;
      if (n >= MAX_COMMENTS) fail(429, 'trop de commentaires sur cette story');
      if (db.prepare('SELECT 1 FROM status_comments WHERE id = ?').get(env.id)) fail(409, 'commentaire déjà envoyé');
      deps.ensureRoom(me, env.ct.length);
      const keys: Record<string, unknown> = { [s.owner_id]: env.keys[s.owner_id] };
      if (env.keys[me]) keys[me] = env.keys[me];
      const stored = { v: 1, id: env.id, conv: env.conv, sender: me, eph: env.eph, nonce: env.nonce, ct: env.ct, sig: env.sig, keys };
      const at = now();
      db.prepare('INSERT INTO status_comments (id, status_id, author_id, envelope, at) VALUES (?, ?, ?, ?, ?)').run(env.id, s.id, me, JSON.stringify(stored), at);
      db.prepare('INSERT INTO status_views (status_id, viewer_id, viewed_at) VALUES (?, ?, ?) ON CONFLICT DO NOTHING').run(s.id, me, at);
      if (s.owner_id !== me) deps.deliver(s.owner_id, { kind: 'status', action: 'comment', id: s.id });
      return { id: env.id, at };
    });

    // Commentaires : l'auteur de la story les voit tous ; les autres ne voient que les leurs.
    api.get('/api/statuses/:id/comments', async (req) => {
      const me = req.userId!;
      const s = visible((req.params as any).id, me);
      const rows = db.prepare(`SELECT c.id, c.author_id, c.envelope, c.at, u.username, u.display_name FROM status_comments c JOIN users u ON u.id = c.author_id
        WHERE c.status_id = ? ${s.owner_id === me ? '' : 'AND c.author_id = ?'} ORDER BY c.at`).all(...(s.owner_id === me ? [s.id] : [s.id, me])) as any[];
      return rows.map((r) => {
        const env = JSON.parse(r.envelope);
        return { id: r.id, author: r.author_id, username: r.username, displayName: r.display_name, at: r.at, envelope: { ...env, keys: { [me]: env.keys[me] } } };
      }).filter((c) => c.envelope.keys[me]);
    });

    api.delete('/api/statuses/:id', async (req) => {
      const me = req.userId!;
      const s = db.prepare('SELECT * FROM statuses WHERE id = ?').get((req.params as any).id) as StatusRow | undefined;
      if (!s || s.owner_id !== me) fail(404, 'statut introuvable');
      db.prepare('DELETE FROM statuses WHERE id = ?').run(s!.id);
      removeBlob(s!.blob_id);
      for (const id of Object.keys(JSON.parse(s!.envelope).keys ?? {})) if (id !== me) deps.deliver(id, { kind: 'status', action: 'deleted', id: s!.id });
      return { ok: true };
    });
  }

  return { routes, purge, contactsOf, publish, checkStatus, removeBlob };
}
