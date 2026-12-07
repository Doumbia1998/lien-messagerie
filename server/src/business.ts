// Comptes Business : profil professionnel public, catalogue, badge ✓.
// Le paiement se fait hors de l'appli (Orange Money, Moov, Wave…) ; le propriétaire active ensuite le compte.
// Les discussions restent chiffrées de bout en bout : rien ici ne touche aux messages.
import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import type { Db } from './db.ts';
import { BETA_PAYMENTS_MESSAGE } from './storage.ts';

export interface BusinessDeps {
  db: Db;
  dataDir: string;
  isAdmin: (req: FastifyRequest) => boolean;
  fail: (status: number, message: string) => never;
  /** Prévient l'utilisateur et ses contacts qu'un profil a changé (badge, nom). */
  notifyProfile: (userId: string) => void;
}

const ID_RE = /^[A-Za-z0-9-]{8,64}$/;
const STATUSES = ['pending', 'active', 'suspended'] as const;
const MAX_ITEMS = 200;
const MAX_IMAGE = 512 * 1024;

interface BizRow {
  user_id: string; name: string; category: string | null; description: string | null; address: string | null;
  hours: string | null; phone: string | null; website: string | null; status: string;
  created_at: number; updated_at: number; activated_at: number | null;
}
interface ItemRow { id: string; user_id: string; name: string; description: string | null; price: string | null; image_ver: number | null; position: number; created_at: number }

const text = (v: unknown, max: number): string | null => {
  if (v === undefined || v === null) return null;
  const s = String(v).trim();
  return s ? s.slice(0, max) : null;
};

export function businessRoutes(deps: BusinessDeps) {
  const { db, fail } = deps;
  const imgDir = join(deps.dataDir, 'catalog');
  mkdirSync(imgDir, { recursive: true });

  const q = {
    biz: db.prepare('SELECT * FROM businesses WHERE user_id = ?'),
    items: db.prepare('SELECT * FROM catalog_items WHERE user_id = ? ORDER BY position, created_at'),
    item: db.prepare('SELECT * FROM catalog_items WHERE id = ?'),
    setting: db.prepare('SELECT value FROM settings WHERE key = ?'),
    putSetting: db.prepare('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value'),
  };

  const profileView = (b: BizRow) => ({
    userId: b.user_id, name: b.name, category: b.category, description: b.description, address: b.address,
    hours: b.hours, phone: b.phone, website: b.website, status: b.status, verified: b.status === 'active',
    createdAt: b.created_at, activatedAt: b.activated_at,
  });
  const itemView = (i: ItemRow) => ({ id: i.id, name: i.name, description: i.description, price: i.price, imageVer: i.image_ver, position: i.position });
  const catalogOf = (uid: string) => (q.items.all(uid) as unknown as ItemRow[]).map(itemView);
  const setting = (k: string) => (q.setting.get(k) as { value: string } | undefined)?.value ?? null;
  const paymentsOpen = () => setting('paymentsOpen') === '1';
  const adminSettings = () => ({
    businessPayment: setting('businessPayment'), openRegistration: setting('openRegistration') === '1', paymentsOpen: paymentsOpen(),
    storagePaymentsOpen: setting('storagePaymentsOpen') === '1', livePaymentsOpen: setting('livePaymentsOpen') === '1',
    storePaymentsOpen: setting('storePaymentsOpen') === '1',
  });

  const ownItem = (req: FastifyRequest) => {
    const { id } = req.params as { id: string };
    const it = ID_RE.test(id) ? (q.item.get(id) as unknown as ItemRow | undefined) : undefined;
    if (!it || it.user_id !== req.userId) fail(404, 'article introuvable');
    return it!;
  };

  /** Routes du propriétaire du serveur (secret AXIS_ADMIN_TOKEN). */
  function admin(app: FastifyInstance) {
    app.get('/api/admin/businesses', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      const rows = db.prepare(`SELECT b.*, u.username, (SELECT COUNT(*) FROM catalog_items c WHERE c.user_id = b.user_id) AS items
        FROM businesses b JOIN users u ON u.id = b.user_id
        ORDER BY CASE b.status WHEN 'pending' THEN 0 WHEN 'active' THEN 1 ELSE 2 END, b.updated_at DESC`).all() as any[];
      return rows.map((r) => ({ ...profileView(r), username: r.username, items: r.items }));
    });

    app.post('/api/admin/businesses/:userId/status', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      const { userId } = req.params as { userId: string };
      const status = String((req.body as any)?.status ?? '');
      if (!(STATUSES as readonly string[]).includes(status)) fail(400, 'statut invalide');
      const b = q.biz.get(userId) as unknown as BizRow | undefined;
      if (!b) fail(404, 'compte Business introuvable');
      const at = Date.now();
      db.prepare('UPDATE businesses SET status = ?, updated_at = ?, activated_at = CASE WHEN ? = \'active\' THEN ? ELSE activated_at END WHERE user_id = ?')
        .run(status, at, status, at, userId);
      deps.notifyProfile(userId);
      return profileView(q.biz.get(userId) as unknown as BizRow);
    });

    app.get('/api/admin/settings', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      return adminSettings();
    });

    app.put('/api/admin/settings', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      const body = (req.body ?? {}) as Record<string, unknown>;
      if ('businessPayment' in body) q.putSetting.run('businessPayment', text(body.businessPayment, 1000) ?? '');
      if ('openRegistration' in body) q.putSetting.run('openRegistration', body.openRegistration === true ? '1' : '0');
      // Bêta : chaque paiement reste fermé tant que le propriétaire ne coche pas sa case.
      // paymentsOpen : activation Business ; storagePaymentsOpen : offres de stockage ; livePaymentsOpen : offre Live ;
      // storePaymentsOpen : paiement des achats d'Axis Store.
      for (const k of ['paymentsOpen', 'storagePaymentsOpen', 'livePaymentsOpen', 'storePaymentsOpen']) {
        if (k in body) q.putSetting.run(k, body[k] === true ? '1' : '0');
      }
      return adminSettings();
    });
  }

  /** Routes des utilisateurs connectés. */
  function user(api: FastifyInstance) {
    // Comment payer l'activation (texte écrit par le propriétaire).
    api.get('/api/business/info', async () => ({
      paymentsOpen: paymentsOpen(),
      payment: paymentsOpen() ? setting('businessPayment') || null : null,
      notice: paymentsOpen() ? null : BETA_PAYMENTS_MESSAGE,
    }));

    api.get('/api/business/me', async (req) => {
      const b = q.biz.get(req.userId!) as unknown as BizRow | undefined;
      return { profile: b ? profileView(b) : null, catalog: b ? catalogOf(req.userId!) : [] };
    });

    api.put('/api/business/me', async (req) => {
      const body = (req.body ?? {}) as Record<string, unknown>;
      const name = text(body.name, 80);
      if (!name || name.length < 2) fail(400, 'nom de l’entreprise requis');
      const f = {
        category: text(body.category, 60), description: text(body.description, 1000), address: text(body.address, 200),
        hours: text(body.hours, 300), phone: text(body.phone, 40), website: text(body.website, 200),
      };
      const at = Date.now();
      const existing = q.biz.get(req.userId!) as unknown as BizRow | undefined;
      if (existing) {
        db.prepare('UPDATE businesses SET name = ?, category = ?, description = ?, address = ?, hours = ?, phone = ?, website = ?, updated_at = ? WHERE user_id = ?')
          .run(name, f.category, f.description, f.address, f.hours, f.phone, f.website, at, req.userId!);
      } else {
        db.prepare(`INSERT INTO businesses (user_id, name, category, description, address, hours, phone, website, status, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?)`)
          .run(req.userId!, name, f.category, f.description, f.address, f.hours, f.phone, f.website, at, at);
      }
      if (existing?.status === 'active') deps.notifyProfile(req.userId!);
      return profileView(q.biz.get(req.userId!) as unknown as BizRow);
    });

    // Repasser en compte personnel : profil et catalogue supprimés.
    api.delete('/api/business/me', async (req) => {
      const items = q.items.all(req.userId!) as unknown as ItemRow[];
      for (const i of items) rmSync(join(imgDir, i.id), { force: true });
      db.prepare('DELETE FROM catalog_items WHERE user_id = ?').run(req.userId!);
      const was = q.biz.get(req.userId!) as unknown as BizRow | undefined;
      db.prepare('DELETE FROM businesses WHERE user_id = ?').run(req.userId!);
      if (was?.status === 'active') deps.notifyProfile(req.userId!);
      return { ok: true };
    });

    api.post('/api/business/me/catalog', async (req) => {
      if (!q.biz.get(req.userId!)) fail(400, 'crée d’abord ton profil Business');
      const count = (db.prepare('SELECT COUNT(*) AS n FROM catalog_items WHERE user_id = ?').get(req.userId!) as { n: number }).n;
      if (count >= MAX_ITEMS) fail(400, `catalogue limité à ${MAX_ITEMS} articles`);
      const body = (req.body ?? {}) as Record<string, unknown>;
      const name = text(body.name, 100);
      if (!name) fail(400, 'nom de l’article requis');
      const id = randomUUID();
      db.prepare('INSERT INTO catalog_items (id, user_id, name, description, price, position, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)')
        .run(id, req.userId!, name, text(body.description, 1000), text(body.price, 40), count, Date.now());
      return itemView(q.item.get(id) as unknown as ItemRow);
    });

    api.put('/api/business/me/catalog/:id', async (req) => {
      const it = ownItem(req);
      const body = (req.body ?? {}) as Record<string, unknown>;
      const name = text(body.name, 100);
      if (!name) fail(400, 'nom de l’article requis');
      db.prepare('UPDATE catalog_items SET name = ?, description = ?, price = ? WHERE id = ?')
        .run(name, text(body.description, 1000), text(body.price, 40), it.id);
      return itemView(q.item.get(it.id) as unknown as ItemRow);
    });

    api.delete('/api/business/me/catalog/:id', async (req) => {
      const it = ownItem(req);
      rmSync(join(imgDir, it.id), { force: true });
      rmSync(join(imgDir, it.id + '.type'), { force: true });
      db.prepare('DELETE FROM catalog_items WHERE id = ?').run(it.id);
      return { ok: true };
    });

    api.put('/api/business/me/catalog/:id/image', async (req) => {
      const it = ownItem(req);
      const body = req.body as Buffer;
      const type = String(req.headers['content-type'] ?? '');
      const ok = Buffer.isBuffer(body) && body.length <= MAX_IMAGE && (
        (type === 'image/png' && body.subarray(0, 4).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47]))) ||
        (type === 'image/jpeg' && body[0] === 0xff && body[1] === 0xd8) ||
        (type === 'image/webp' && body.subarray(8, 12).toString('latin1') === 'WEBP'));
      if (!ok) fail(400, 'image PNG, JPEG ou WebP attendue (512 Ko maximum)');
      writeFileSync(join(imgDir, it.id), body);
      writeFileSync(join(imgDir, it.id + '.type'), type);
      const ver = Date.now();
      db.prepare('UPDATE catalog_items SET image_ver = ? WHERE id = ?').run(ver, it.id);
      return itemView(q.item.get(it.id) as unknown as ItemRow);
    });

    api.get('/api/business/catalog/:id/image', async (req, reply: FastifyReply) => {
      const { id } = req.params as { id: string };
      const it = ID_RE.test(id) ? (q.item.get(id) as unknown as ItemRow | undefined) : undefined;
      const b = it && (q.biz.get(it.user_id) as unknown as BizRow | undefined);
      const path = join(imgDir, id);
      if (!it || !b || (b.status !== 'active' && it.user_id !== req.userId) || !existsSync(path)) fail(404, 'pas d’image');
      const typePath = path + '.type';
      reply.header('content-type', existsSync(typePath) ? readFileSync(typePath, 'utf8') : 'image/jpeg')
        .header('cache-control', 'private, max-age=86400');
      return reply.send(readFileSync(path));
    });

    // Annuaire des entreprises vérifiées.
    api.get('/api/businesses', async (req) => {
      const term = text((req.query as any)?.q, 60);
      const like = term ? `%${term.replace(/[%_]/g, '')}%` : '%';
      const rows = db.prepare(`SELECT b.*, u.username, u.avatar_ver FROM businesses b JOIN users u ON u.id = b.user_id
        WHERE b.status = 'active' AND (b.name LIKE ? OR IFNULL(b.category, '') LIKE ? OR u.username LIKE ?)
        ORDER BY b.name COLLATE NOCASE LIMIT 200`).all(like, like, like) as any[];
      return rows.map((r) => ({ ...profileView(r), username: r.username, avatarVer: r.avatar_ver ?? null }));
    });

    // Profil public d'une entreprise (vérifiée), ou le sien même en attente.
    api.get('/api/business/:userId', async (req) => {
      const { userId } = req.params as { userId: string };
      const b = q.biz.get(userId) as unknown as BizRow | undefined;
      if (!b || (b.status !== 'active' && userId !== req.userId)) fail(404, 'pas de compte Business');
      return { profile: profileView(b!), catalog: catalogOf(userId) };
    });
  }

  return { admin, user };
}
