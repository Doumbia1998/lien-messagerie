// Axis Store (bêta) : boutique intégrée à Axis Free.
//  - Un vendeur demande à ouvrir sa boutique ; le propriétaire du serveur valide la demande.
//  - Chaque produit (photo, prix en CFA, catégorie) est vérifié par le propriétaire avant d'être publié.
//  - Chaque boutique a des avis (1 à 5 étoiles) et un bouton « Signaler ».
//  - Paiement (Orange Money, Moov Money, Wave) encaissé par le propriétaire : l'argent reste bloqué jusqu'à ce que
//    l'acheteur confirme la réception, puis il est reversé au vendeur moins la commission.
//    Bêta : paiement FERMÉ tant que le propriétaire ne coche pas « Paiement d'Axis Store » (storePaymentsOpen).
// Les discussions entre acheteur et vendeur restent chiffrées de bout en bout : rien ici ne touche aux messages.
import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import type { Db } from './db.ts';

export interface StoreDeps {
  db: Db;
  dataDir: string;
  isAdmin: (req: FastifyRequest) => boolean;
  fail: (status: number, message: string) => never;
  /** Prévient le propriétaire (demande de boutique, produit à vérifier, signalement, commande). */
  alertOwners?: (payload: Record<string, unknown>) => void;
  /** Prévient un utilisateur qu'une information d'Axis Store le concernant a changé. */
  notify?: (userId: string, payload: Record<string, unknown>) => void;
}

/** Message montré tant que le paiement d'Axis Store n'est pas ouvert par le propriétaire. */
export const STORE_PAYMENTS_CLOSED = 'Pas disponible pour le moment : Axis Store est en version bêta. '
  + 'Le paiement par Orange Money, Moov Money ou Wave sera ouvert une fois les démarches officielles terminées. '
  + 'En attendant, contacte le vendeur par message.';

/** Catégories et sous-catégories proposées aux vendeurs. */
export const STORE_CATEGORIES: { id: string; name: string; icon: string; subs: string[] }[] = [
  { id: 'mode', name: 'Mode & Beauté', icon: 'checkroom', subs: ['Vêtements', 'Chaussures', 'Sacs & Accessoires', 'Beauté & Parfums', 'Bijoux'] },
  { id: 'tech', name: 'High Tech', icon: 'smartphone', subs: ['Téléphones', 'Ordinateurs', 'Accessoires', 'TV & Audio', 'Jeux vidéo'] },
  { id: 'electromenager', name: 'Électroménager', icon: 'kitchen', subs: ['Cuisine', 'Froid & Climatisation', 'Lavage & Entretien', 'Petit électroménager'] },
  { id: 'energie', name: 'Énergie & Électricité', icon: 'solar_power', subs: ['Kit solaire & Installation', 'Génération d’énergie', 'Batteries & Onduleurs', 'Éclairage'] },
  { id: 'evenements', name: 'Événements', icon: 'celebration', subs: ['Concert Live', 'Cinéma', 'Rencontre', 'Festival', 'Billetterie'] },
  { id: 'restauration', name: 'Restauration', icon: 'restaurant', subs: ['Plats', 'Pâtisserie', 'Boissons', 'Traiteur'] },
  { id: 'alimentation', name: 'Alimentation', icon: 'shopping_basket', subs: ['Épicerie', 'Produits locaux', 'Fruits & Légumes'] },
  { id: 'maison', name: 'Maison', icon: 'chair', subs: ['Meubles', 'Décoration', 'Literie', 'Bricolage'] },
  { id: 'auto', name: 'Auto & Moto', icon: 'two_wheeler', subs: ['Véhicules', 'Pièces', 'Accessoires'] },
  { id: 'services', name: 'Services', icon: 'handyman', subs: ['Réparation', 'Livraison', 'Cours & Formation', 'Autres services'] },
];

export const PAY_METHODS = { orange: 'Orange Money', moov: 'Moov Money', wave: 'Wave' } as const;
type PayMethod = keyof typeof PAY_METHODS;

const ID_RE = /^[A-Za-z0-9-]{8,64}$/;
const PHONE_RE = /^\+?[0-9][0-9 ().-]{5,24}$/;
const MAX_PRODUCTS = 300;
const MAX_IMAGE = 512 * 1024;
const MAX_PRICE = 1_000_000_000;
/** Un produit publié depuis moins de 14 jours porte l'étiquette « Nouveauté ! ». */
export const NEW_FOR_MS = 14 * 86_400_000;
const SHOP_STATUSES = ['pending', 'active', 'rejected', 'suspended'] as const;
const PRODUCT_STATUSES = ['pending', 'active', 'rejected'] as const;
// Commande : en attente du paiement → payée (argent bloqué chez le propriétaire) → reçue par l'acheteur → reversée au vendeur.
// Annulée (avant paiement) ou remboursée (après paiement, avant reversement).
const ORDER_FLOW: Record<string, string[]> = {
  awaiting_payment: ['paid', 'cancelled'],
  paid: ['received', 'refunded'],
  received: ['released'],
};

interface ShopRow {
  user_id: string; name: string; description: string | null; city: string | null; phone: string | null; status: string;
  note: string | null; created_at: number; updated_at: number; decided_at: number | null;
}
interface ProductRow {
  id: string; shop_id: string; name: string; description: string | null; price: number; category: string; subcategory: string | null;
  image_ver: number | null; status: string; note: string | null; created_at: number; updated_at: number; published_at: number | null;
}
interface OrderRow {
  id: string; shop_id: string; buyer_id: string; items: string; total: number; commission: number; method: string;
  payer_name: string | null; payer_phone: string | null; address: string | null; status: string; created_at: number; updated_at: number;
}

const text = (v: unknown, max: number): string | null => {
  if (v === undefined || v === null) return null;
  const s = String(v).replace(/[<>\u0000-\u0009\u000b-\u001f]/g, '').trim();
  return s ? s.slice(0, max) : null;
};

/** Prix en francs CFA : nombre entier (accepte « 15 000 », « 15000 FCFA »). */
export function parsePrice(v: unknown): number | null {
  if (typeof v === 'number') return Number.isInteger(v) && v >= 0 && v <= MAX_PRICE ? v : null;
  const digits = String(v ?? '').replace(/[\s.  ]|f?cfa|f$/gi, '');
  if (!/^\d{1,10}$/.test(digits)) return null;
  const n = Number(digits);
  return n <= MAX_PRICE ? n : null;
}

export function storeModule(deps: StoreDeps) {
  const { db, fail } = deps;
  const imgDir = join(deps.dataDir, 'store');
  mkdirSync(imgDir, { recursive: true });

  db.exec(`CREATE TABLE IF NOT EXISTS store_shops (
    user_id     TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    name        TEXT NOT NULL,
    description TEXT,
    city        TEXT,
    phone       TEXT,
    status      TEXT NOT NULL DEFAULT 'pending',
    note        TEXT,
    created_at  INTEGER NOT NULL,
    updated_at  INTEGER NOT NULL,
    decided_at  INTEGER
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS store_products (
    id           TEXT PRIMARY KEY,
    shop_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name         TEXT NOT NULL,
    description  TEXT,
    price        INTEGER NOT NULL,
    category     TEXT NOT NULL,
    subcategory  TEXT,
    image_ver    INTEGER,
    status       TEXT NOT NULL DEFAULT 'pending',
    note         TEXT,
    created_at   INTEGER NOT NULL,
    updated_at   INTEGER NOT NULL,
    published_at INTEGER
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS store_products_shop ON store_products(shop_id, created_at)');
  db.exec('CREATE INDEX IF NOT EXISTS store_products_cat ON store_products(status, category, published_at)');
  db.exec(`CREATE TABLE IF NOT EXISTS store_reviews (
    shop_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    user_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    rating     INTEGER NOT NULL,
    comment    TEXT,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (shop_id, user_id)
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS store_reports (
    id         TEXT PRIMARY KEY,
    shop_id    TEXT NOT NULL,
    product_id TEXT,
    user_id    TEXT NOT NULL,
    reason     TEXT NOT NULL,
    status     TEXT NOT NULL DEFAULT 'open',
    created_at INTEGER NOT NULL
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS store_orders (
    id          TEXT PRIMARY KEY,
    shop_id     TEXT NOT NULL,
    buyer_id    TEXT NOT NULL,
    items       TEXT NOT NULL, -- JSON : [{ id, name, price, qty }] figé au moment de la commande
    total       INTEGER NOT NULL,
    commission  INTEGER NOT NULL,
    method      TEXT NOT NULL,
    payer_name  TEXT,
    payer_phone TEXT,
    address     TEXT,
    status      TEXT NOT NULL,
    created_at  INTEGER NOT NULL,
    updated_at  INTEGER NOT NULL
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS store_orders_buyer ON store_orders(buyer_id, created_at)');
  db.exec('CREATE INDEX IF NOT EXISTS store_orders_shop ON store_orders(shop_id, created_at)');

  const q = {
    shop: db.prepare('SELECT * FROM store_shops WHERE user_id = ?'),
    product: db.prepare('SELECT * FROM store_products WHERE id = ?'),
    order: db.prepare('SELECT * FROM store_orders WHERE id = ?'),
    setting: db.prepare('SELECT value FROM settings WHERE key = ?'),
    putSetting: db.prepare('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value'),
    rating: db.prepare('SELECT COUNT(*) AS n, AVG(rating) AS avg FROM store_reviews WHERE shop_id = ?'),
  };
  const setting = (k: string) => (q.setting.get(k) as { value: string } | undefined)?.value ?? null;
  const paymentsOpen = () => setting('storePaymentsOpen') === '1';
  const commissionPct = () => {
    const n = Number(setting('storeCommission') ?? 8);
    return Number.isFinite(n) && n >= 0 && n <= 50 ? n : 8;
  };
  const catById = (id: string) => STORE_CATEGORIES.find((c) => c.id === id);

  const rating = (shopId: string) => {
    const r = q.rating.get(shopId) as { n: number; avg: number | null };
    return { reviews: r.n, rating: r.avg === null ? null : Math.round(r.avg * 10) / 10 };
  };
  const shopView = (s: ShopRow) => ({
    userId: s.user_id, name: s.name, description: s.description, city: s.city, phone: s.phone, status: s.status, note: s.note,
    createdAt: s.created_at, decidedAt: s.decided_at, ...rating(s.user_id),
  });
  const productView = (p: ProductRow, shopName?: string) => ({
    id: p.id, shopId: p.shop_id, shopName: shopName ?? null, name: p.name, description: p.description, price: p.price,
    category: p.category, subcategory: p.subcategory, imageVer: p.image_ver, status: p.status, note: p.note,
    createdAt: p.created_at, publishedAt: p.published_at,
    isNew: p.status === 'active' && p.published_at !== null && Date.now() - p.published_at < NEW_FOR_MS,
  });
  const orderView = (o: OrderRow & { shop_name?: string | null; buyer_name?: string | null; buyer_username?: string | null }) => ({
    id: o.id, shopId: o.shop_id, shopName: o.shop_name ?? null, buyerId: o.buyer_id, buyerName: o.buyer_name ?? o.buyer_username ?? null,
    items: JSON.parse(o.items), total: o.total, commission: o.commission, payout: o.total - o.commission,
    method: o.method, methodName: PAY_METHODS[o.method as PayMethod] ?? o.method,
    payerName: o.payer_name, payerPhone: o.payer_phone, address: o.address, status: o.status, createdAt: o.created_at, updatedAt: o.updated_at,
  });
  const ORDER_SELECT = `SELECT o.*, s.name AS shop_name, u.display_name AS buyer_name, u.username AS buyer_username
    FROM store_orders o LEFT JOIN store_shops s ON s.user_id = o.shop_id LEFT JOIN users u ON u.id = o.buyer_id`;

  const info = () => ({
    categories: STORE_CATEGORIES,
    paymentsOpen: paymentsOpen(),
    methods: Object.entries(PAY_METHODS).map(([id, name]) => ({ id, name })),
    payment: paymentsOpen() ? setting('storePayment') || null : null,
    commission: commissionPct(),
    notice: paymentsOpen() ? null : STORE_PAYMENTS_CLOSED,
  });

  const activeShop = (id: string) => {
    const s = ID_RE.test(id) ? (q.shop.get(id) as unknown as ShopRow | undefined) : undefined;
    return s && s.status === 'active' ? s : undefined;
  };
  const ownProduct = (req: FastifyRequest) => {
    const { id } = req.params as { id: string };
    const p = ID_RE.test(id) ? (q.product.get(id) as unknown as ProductRow | undefined) : undefined;
    if (!p || p.shop_id !== req.userId) fail(404, 'produit introuvable');
    return p!;
  };
  const productFields = (body: Record<string, unknown>) => {
    const name = text(body.name, 100);
    if (!name || name.length < 2) fail(400, 'nom du produit requis');
    const price = parsePrice(body.price);
    if (price === null) fail(400, 'prix invalide : indique un montant en CFA, par exemple 15000');
    const cat = catById(String(body.category ?? ''));
    if (!cat) fail(400, 'catégorie inconnue');
    const sub = text(body.subcategory, 60);
    if (sub && !cat!.subs.includes(sub)) fail(400, 'sous-catégorie inconnue');
    return { name: name!, price: price!, category: cat!.id, subcategory: sub, description: text(body.description, 1500) };
  };
  const sendImage = (reply: FastifyReply, id: string) => {
    const path = join(imgDir, id);
    if (!existsSync(path)) fail(404, 'pas d’image');
    const typePath = path + '.type';
    reply.header('content-type', existsSync(typePath) ? readFileSync(typePath, 'utf8') : 'image/jpeg')
      .header('cache-control', 'private, max-age=86400');
    return reply.send(readFileSync(path));
  };
  const removeImage = (id: string) => {
    rmSync(join(imgDir, id), { force: true });
    rmSync(join(imgDir, id + '.type'), { force: true });
  };
  const ownerOnly = (req: FastifyRequest, reply: FastifyReply) => {
    if (deps.isAdmin(req)) return false;
    reply.code(403).send({ error: 'réservé au propriétaire' });
    return true;
  };

  /** Routes du propriétaire du serveur (secret AXIS_ADMIN_TOKEN). */
  function admin(app: FastifyInstance) {
    app.get('/api/admin/store', async (req, reply) => {
      if (ownerOnly(req, reply)) return;
      const shops = db.prepare(`SELECT s.*, u.username, (SELECT COUNT(*) FROM store_products p WHERE p.shop_id = s.user_id) AS products
        FROM store_shops s JOIN users u ON u.id = s.user_id
        ORDER BY CASE s.status WHEN 'pending' THEN 0 WHEN 'active' THEN 1 ELSE 2 END, s.updated_at DESC`).all() as any[];
      const pending = db.prepare(`SELECT p.*, s.name AS shop_name FROM store_products p JOIN store_shops s ON s.user_id = p.shop_id
        WHERE p.status = 'pending' ORDER BY p.updated_at`).all() as any[];
      const reports = db.prepare(`SELECT r.*, s.name AS shop_name, p.name AS product_name, u.username
        FROM store_reports r LEFT JOIN store_shops s ON s.user_id = r.shop_id LEFT JOIN store_products p ON p.id = r.product_id
        LEFT JOIN users u ON u.id = r.user_id WHERE r.status = 'open' ORDER BY r.created_at DESC LIMIT 200`).all() as any[];
      const orders = db.prepare(`${ORDER_SELECT} ORDER BY CASE o.status WHEN 'awaiting_payment' THEN 0 WHEN 'received' THEN 1 WHEN 'paid' THEN 2 ELSE 3 END,
        o.updated_at DESC LIMIT 300`).all() as any[];
      return {
        settings: { paymentsOpen: paymentsOpen(), payment: setting('storePayment'), commission: commissionPct() },
        shops: shops.map((s) => ({ ...shopView(s), username: s.username, products: s.products })),
        pendingProducts: pending.map((p) => productView(p, p.shop_name)),
        reports: reports.map((r) => ({
          id: r.id, shopId: r.shop_id, shopName: r.shop_name, productId: r.product_id, productName: r.product_name,
          username: r.username, reason: r.reason, createdAt: r.created_at,
        })),
        orders: orders.map(orderView),
      };
    });

    app.put('/api/admin/store/settings', async (req, reply) => {
      if (ownerOnly(req, reply)) return;
      const b = (req.body ?? {}) as Record<string, unknown>;
      if ('payment' in b) q.putSetting.run('storePayment', text(b.payment, 1000) ?? '');
      if ('commission' in b) {
        const n = Number(b.commission);
        if (!Number.isFinite(n) || n < 0 || n > 50) fail(400, 'commission invalide (0 à 50 %)');
        q.putSetting.run('storeCommission', String(n));
      }
      return { paymentsOpen: paymentsOpen(), payment: setting('storePayment'), commission: commissionPct() };
    });

    app.post('/api/admin/store/shops/:userId/status', async (req, reply) => {
      if (ownerOnly(req, reply)) return;
      const { userId } = req.params as { userId: string };
      const b = (req.body ?? {}) as Record<string, unknown>;
      const status = String(b.status ?? '');
      if (!(SHOP_STATUSES as readonly string[]).includes(status) || status === 'pending') fail(400, 'statut invalide');
      if (!q.shop.get(userId)) fail(404, 'boutique introuvable');
      const at = Date.now();
      db.prepare('UPDATE store_shops SET status = ?, note = ?, decided_at = ?, updated_at = ? WHERE user_id = ?')
        .run(status, text(b.note, 300), at, at, userId);
      deps.notify?.(userId, { kind: 'store', what: 'shop', status });
      return shopView(q.shop.get(userId) as unknown as ShopRow);
    });

    app.post('/api/admin/store/products/:id/status', async (req, reply) => {
      if (ownerOnly(req, reply)) return;
      const { id } = req.params as { id: string };
      const b = (req.body ?? {}) as Record<string, unknown>;
      const status = String(b.status ?? '');
      if (!(PRODUCT_STATUSES as readonly string[]).includes(status) || status === 'pending') fail(400, 'statut invalide');
      const p = ID_RE.test(id) ? (q.product.get(id) as unknown as ProductRow | undefined) : undefined;
      if (!p) fail(404, 'produit introuvable');
      const at = Date.now();
      db.prepare('UPDATE store_products SET status = ?, note = ?, updated_at = ?, published_at = CASE WHEN ? = \'active\' THEN COALESCE(published_at, ?) ELSE published_at END WHERE id = ?')
        .run(status, status === 'rejected' ? text(b.note, 300) : null, at, status, at, id);
      deps.notify?.(p!.shop_id, { kind: 'store', what: 'product', status, name: p!.name });
      return productView(q.product.get(id) as unknown as ProductRow);
    });

    app.get('/api/admin/store/products/:id/image', async (req, reply) => {
      if (ownerOnly(req, reply)) return;
      const { id } = req.params as { id: string };
      if (!ID_RE.test(id) || !q.product.get(id)) fail(404, 'pas d’image');
      return sendImage(reply, id);
    });

    app.delete('/api/admin/store/products/:id', async (req, reply) => {
      if (ownerOnly(req, reply)) return;
      const { id } = req.params as { id: string };
      const p = ID_RE.test(id) ? (q.product.get(id) as unknown as ProductRow | undefined) : undefined;
      if (!p) fail(404, 'produit introuvable');
      removeImage(p!.id);
      db.prepare('DELETE FROM store_products WHERE id = ?').run(p!.id);
      return { ok: true };
    });

    app.post('/api/admin/store/reports/:id/close', async (req, reply) => {
      if (ownerOnly(req, reply)) return;
      const { id } = req.params as { id: string };
      db.prepare("UPDATE store_reports SET status = 'closed' WHERE id = ?").run(id);
      return { ok: true };
    });

    // Suivi de l'argent bloqué : paiement reçu, remboursé, ou reversé au vendeur après réception par l'acheteur.
    app.post('/api/admin/store/orders/:id/status', async (req, reply) => {
      if (ownerOnly(req, reply)) return;
      const { id } = req.params as { id: string };
      const status = String((req.body as any)?.status ?? '');
      const o = q.order.get(id) as unknown as OrderRow | undefined;
      if (!o) fail(404, 'commande introuvable');
      if (status === 'received' || !(ORDER_FLOW[o!.status] ?? []).includes(status)) fail(400, 'changement de statut impossible');
      db.prepare('UPDATE store_orders SET status = ?, updated_at = ? WHERE id = ?').run(status, Date.now(), id);
      deps.notify?.(o!.buyer_id, { kind: 'store', what: 'order', status, id });
      deps.notify?.(o!.shop_id, { kind: 'store', what: 'order', status, id });
      return orderView(db.prepare(`${ORDER_SELECT} WHERE o.id = ?`).get(id) as any);
    });
  }

  /** Routes des utilisateurs connectés. */
  function user(api: FastifyInstance) {
    api.get('/api/store/info', async () => info());

    // Vitrine : produits publiés, par catégorie et sous-catégorie, ou recherche.
    api.get('/api/store/products', async (req) => {
      const qs = (req.query ?? {}) as Record<string, string>;
      const where = ["p.status = 'active'", "s.status = 'active'"];
      const args: (string | number)[] = [];
      if (qs.category && catById(qs.category)) { where.push('p.category = ?'); args.push(qs.category); }
      const sub = text(qs.subcategory, 60);
      if (sub) { where.push('p.subcategory = ?'); args.push(sub); }
      if (qs.shop && ID_RE.test(qs.shop)) { where.push('p.shop_id = ?'); args.push(qs.shop); }
      const term = text(qs.q, 60);
      if (term) {
        const like = `%${term.replace(/[%_]/g, '')}%`;
        where.push('(p.name LIKE ? OR IFNULL(p.description, \'\') LIKE ? OR s.name LIKE ?)');
        args.push(like, like, like);
      }
      const rows = db.prepare(`SELECT p.*, s.name AS shop_name FROM store_products p JOIN store_shops s ON s.user_id = p.shop_id
        WHERE ${where.join(' AND ')} ORDER BY p.published_at DESC LIMIT 300`).all(...args) as any[];
      return rows.map((r) => productView(r, r.shop_name));
    });

    api.get('/api/store/products/:id/image', async (req, reply) => {
      const { id } = req.params as { id: string };
      const p = ID_RE.test(id) ? (q.product.get(id) as unknown as ProductRow | undefined) : undefined;
      const visible = p && (p.shop_id === req.userId || (p.status === 'active' && activeShop(p.shop_id)));
      if (!visible) fail(404, 'pas d’image');
      return sendImage(reply, id);
    });

    // Boutique publique : profil, note moyenne, avis et produits publiés.
    api.get('/api/store/shops/:userId', async (req) => {
      const { userId } = req.params as { userId: string };
      const s = q.shop.get(userId) as unknown as ShopRow | undefined;
      if (!s || (s.status !== 'active' && userId !== req.userId)) fail(404, 'boutique introuvable');
      const u = db.prepare('SELECT username FROM users WHERE id = ?').get(userId) as { username: string };
      const products = db.prepare("SELECT * FROM store_products WHERE shop_id = ? AND status = 'active' ORDER BY published_at DESC").all(userId) as any[];
      const reviews = db.prepare(`SELECT r.*, u.username, u.display_name FROM store_reviews r JOIN users u ON u.id = r.user_id
        WHERE r.shop_id = ? ORDER BY r.created_at DESC LIMIT 100`).all(userId) as any[];
      const mine = db.prepare('SELECT rating, comment FROM store_reviews WHERE shop_id = ? AND user_id = ?').get(userId, req.userId!) as any;
      return {
        shop: { ...shopView(s!), username: u.username },
        products: products.map((p) => productView(p, s!.name)),
        reviews: reviews.map((r) => ({ userId: r.user_id, name: r.display_name ?? r.username, rating: r.rating, comment: r.comment, createdAt: r.created_at })),
        myReview: mine ? { rating: mine.rating, comment: mine.comment } : null,
      };
    });

    // Avis : un par personne et par boutique (modifiable), pas sur sa propre boutique.
    api.put('/api/store/shops/:userId/review', async (req) => {
      const { userId } = req.params as { userId: string };
      if (!activeShop(userId)) fail(404, 'boutique introuvable');
      if (userId === req.userId) fail(400, 'tu ne peux pas noter ta propre boutique');
      const b = (req.body ?? {}) as Record<string, unknown>;
      const r = Number(b.rating);
      if (!Number.isInteger(r) || r < 1 || r > 5) fail(400, 'note de 1 à 5 étoiles');
      db.prepare(`INSERT INTO store_reviews (shop_id, user_id, rating, comment, created_at) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(shop_id, user_id) DO UPDATE SET rating = excluded.rating, comment = excluded.comment, created_at = excluded.created_at`)
        .run(userId, req.userId!, r, text(b.comment, 500), Date.now());
      return rating(userId);
    });

    api.delete('/api/store/shops/:userId/review', async (req) => {
      const { userId } = req.params as { userId: string };
      db.prepare('DELETE FROM store_reviews WHERE shop_id = ? AND user_id = ?').run(userId, req.userId!);
      return rating(userId);
    });

    // Signaler une boutique ou un produit : le propriétaire est prévenu.
    api.post('/api/store/reports', async (req) => {
      const b = (req.body ?? {}) as Record<string, unknown>;
      const shopId = String(b.shopId ?? '');
      const s = ID_RE.test(shopId) ? (q.shop.get(shopId) as unknown as ShopRow | undefined) : undefined;
      if (!s) fail(404, 'boutique introuvable');
      const productId = b.productId ? String(b.productId) : null;
      if (productId && (q.product.get(productId) as unknown as ProductRow | undefined)?.shop_id !== shopId) fail(404, 'produit introuvable');
      const reason = text(b.reason, 500);
      if (!reason || reason.length < 3) fail(400, 'explique en quelques mots ce qui ne va pas');
      const open = (db.prepare("SELECT COUNT(*) AS n FROM store_reports WHERE user_id = ? AND status = 'open'").get(req.userId!) as { n: number }).n;
      if (open >= 20) fail(429, 'trop de signalements en attente');
      const id = randomUUID();
      db.prepare('INSERT INTO store_reports (id, shop_id, product_id, user_id, reason, created_at) VALUES (?, ?, ?, ?, ?, ?)')
        .run(id, shopId, productId, req.userId!, reason, Date.now());
      deps.alertOwners?.({ kind: 'store-alert', title: `Signalement : ${s!.name}`, body: reason });
      return { ok: true };
    });

    // ---------- ma boutique (vendeur) ----------
    api.get('/api/store/me', async (req) => {
      const s = q.shop.get(req.userId!) as unknown as ShopRow | undefined;
      const products = s ? (db.prepare('SELECT * FROM store_products WHERE shop_id = ? ORDER BY created_at DESC').all(req.userId!) as any[]) : [];
      const orders = s ? (db.prepare(`${ORDER_SELECT} WHERE o.shop_id = ? ORDER BY o.created_at DESC LIMIT 200`).all(req.userId!) as any[]) : [];
      return { shop: s ? shopView(s) : null, products: products.map((p) => productView(p, s!.name)), orders: orders.map(orderView) };
    });

    // Demande d'ouverture (ou modification) de la boutique. Une boutique refusée repasse en attente.
    api.put('/api/store/me', async (req) => {
      const b = (req.body ?? {}) as Record<string, unknown>;
      const name = text(b.name, 80);
      if (!name || name.length < 2) fail(400, 'nom de la boutique requis');
      const phone = text(b.phone, 25);
      if (phone && !PHONE_RE.test(phone)) fail(400, 'numéro de téléphone invalide');
      const f = { description: text(b.description, 1000), city: text(b.city, 80) };
      const at = Date.now();
      const existing = q.shop.get(req.userId!) as unknown as ShopRow | undefined;
      if (existing?.status === 'suspended') fail(403, 'boutique suspendue : contacte le propriétaire du serveur');
      if (existing) {
        const status = existing.status === 'rejected' ? 'pending' : existing.status;
        db.prepare('UPDATE store_shops SET name = ?, description = ?, city = ?, phone = ?, status = ?, updated_at = ? WHERE user_id = ?')
          .run(name, f.description, f.city, phone, status, at, req.userId!);
        if (status === 'pending' && existing.status !== 'pending') {
          deps.alertOwners?.({ kind: 'store-alert', title: 'Axis Store : nouvelle demande de boutique', body: name });
        }
      } else {
        db.prepare(`INSERT INTO store_shops (user_id, name, description, city, phone, status, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, 'pending', ?, ?)`).run(req.userId!, name, f.description, f.city, phone, at, at);
        deps.alertOwners?.({ kind: 'store-alert', title: 'Axis Store : nouvelle demande de boutique', body: name });
      }
      return shopView(q.shop.get(req.userId!) as unknown as ShopRow);
    });

    // Fermer sa boutique : produits, photos et avis supprimés (l'historique des commandes est gardé).
    api.delete('/api/store/me', async (req) => {
      const open = (db.prepare("SELECT COUNT(*) AS n FROM store_orders WHERE shop_id = ? AND status IN ('paid', 'received')").get(req.userId!) as { n: number }).n;
      if (open > 0) fail(400, 'des commandes payées sont en cours : attends qu’elles soient terminées');
      for (const p of db.prepare('SELECT id FROM store_products WHERE shop_id = ?').all(req.userId!) as { id: string }[]) removeImage(p.id);
      db.prepare('DELETE FROM store_products WHERE shop_id = ?').run(req.userId!);
      db.prepare('DELETE FROM store_reviews WHERE shop_id = ?').run(req.userId!);
      db.prepare('DELETE FROM store_shops WHERE user_id = ?').run(req.userId!);
      return { ok: true };
    });

    const needShop = (uid: string) => {
      const s = q.shop.get(uid) as unknown as ShopRow | undefined;
      if (!s) fail(400, 'ouvre d’abord ta boutique');
      if (s!.status === 'suspended') fail(403, 'boutique suspendue : contacte le propriétaire du serveur');
      return s!;
    };

    // Nouveau produit : en attente de vérification par le propriétaire.
    api.post('/api/store/me/products', async (req) => {
      const s = needShop(req.userId!);
      const count = (db.prepare('SELECT COUNT(*) AS n FROM store_products WHERE shop_id = ?').get(req.userId!) as { n: number }).n;
      if (count >= MAX_PRODUCTS) fail(400, `boutique limitée à ${MAX_PRODUCTS} produits`);
      const f = productFields((req.body ?? {}) as Record<string, unknown>);
      const id = randomUUID();
      const at = Date.now();
      db.prepare(`INSERT INTO store_products (id, shop_id, name, description, price, category, subcategory, status, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?)`).run(id, req.userId!, f.name, f.description, f.price, f.category, f.subcategory, at, at);
      if (s.status === 'active') deps.alertOwners?.({ kind: 'store-alert', title: `Axis Store : produit à vérifier (${s.name})`, body: f.name });
      return productView(q.product.get(id) as unknown as ProductRow, s.name);
    });

    // Produit modifié : il repasse en vérification avant d'être de nouveau visible.
    api.put('/api/store/me/products/:id', async (req) => {
      const s = needShop(req.userId!);
      const p = ownProduct(req);
      const f = productFields((req.body ?? {}) as Record<string, unknown>);
      const changed = f.name !== p.name || f.price !== p.price || f.category !== p.category || f.subcategory !== p.subcategory || f.description !== p.description;
      if (!changed) return productView(p, s.name);
      db.prepare(`UPDATE store_products SET name = ?, description = ?, price = ?, category = ?, subcategory = ?, status = 'pending', note = NULL, updated_at = ?
        WHERE id = ?`).run(f.name, f.description, f.price, f.category, f.subcategory, Date.now(), p.id);
      if (s.status === 'active') deps.alertOwners?.({ kind: 'store-alert', title: `Axis Store : produit modifié à vérifier (${s.name})`, body: f.name });
      return productView(q.product.get(p.id) as unknown as ProductRow, s.name);
    });

    api.delete('/api/store/me/products/:id', async (req) => {
      const p = ownProduct(req);
      removeImage(p.id);
      db.prepare('DELETE FROM store_products WHERE id = ?').run(p.id);
      return { ok: true };
    });

    api.put('/api/store/me/products/:id/image', async (req) => {
      const s = needShop(req.userId!);
      const p = ownProduct(req);
      const body = req.body as Buffer;
      const type = String(req.headers['content-type'] ?? '');
      const ok = Buffer.isBuffer(body) && body.length <= MAX_IMAGE && (
        (type === 'image/png' && body.subarray(0, 4).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47]))) ||
        (type === 'image/jpeg' && body[0] === 0xff && body[1] === 0xd8) ||
        (type === 'image/webp' && body.subarray(8, 12).toString('latin1') === 'WEBP'));
      if (!ok) fail(400, 'image PNG, JPEG ou WebP attendue (512 Ko maximum)');
      writeFileSync(join(imgDir, p.id), body);
      writeFileSync(join(imgDir, p.id + '.type'), type);
      // Nouvelle photo : vérifiée à nouveau par le propriétaire.
      db.prepare("UPDATE store_products SET image_ver = ?, status = 'pending', note = NULL, updated_at = ? WHERE id = ?").run(Date.now(), Date.now(), p.id);
      return productView(q.product.get(p.id) as unknown as ProductRow, s.name);
    });

    // ---------- commandes (paiement via l'Espace propriétaire, fermé pendant la bêta) ----------
    api.post('/api/store/orders', async (req) => {
      if (!paymentsOpen()) fail(403, STORE_PAYMENTS_CLOSED);
      const b = (req.body ?? {}) as Record<string, unknown>;
      const shopId = String(b.shopId ?? '');
      const s = activeShop(shopId);
      if (!s) fail(404, 'boutique introuvable');
      if (shopId === req.userId) fail(400, 'tu ne peux pas commander dans ta propre boutique');
      const method = String(b.method ?? '') as PayMethod;
      if (!(method in PAY_METHODS)) fail(400, 'moyen de paiement : Orange Money, Moov Money ou Wave');
      const payerPhone = text(b.payerPhone, 25);
      if (!payerPhone || !PHONE_RE.test(payerPhone)) fail(400, 'numéro Mobile Money invalide');
      const list = Array.isArray(b.items) ? b.items.slice(0, 50) : [];
      const items: { id: string; name: string; price: number; qty: number }[] = [];
      for (const it of list as any[]) {
        const p = ID_RE.test(String(it?.id ?? '')) ? (q.product.get(String(it.id)) as unknown as ProductRow | undefined) : undefined;
        const qty = Number(it?.qty ?? 1);
        if (!p || p.shop_id !== shopId || p.status !== 'active') fail(400, 'un produit du panier n’est plus disponible');
        if (!Number.isInteger(qty) || qty < 1 || qty > 99) fail(400, 'quantité invalide');
        items.push({ id: p!.id, name: p!.name, price: p!.price, qty });
      }
      if (!items.length) fail(400, 'panier vide');
      const total = items.reduce((a, i) => a + i.price * i.qty, 0);
      const commission = Math.round(total * commissionPct() / 100);
      const id = randomUUID();
      const at = Date.now();
      db.prepare(`INSERT INTO store_orders (id, shop_id, buyer_id, items, total, commission, method, payer_name, payer_phone, address, status, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'awaiting_payment', ?, ?)`)
        .run(id, shopId, req.userId!, JSON.stringify(items), total, commission, method, text(b.payerName, 60), payerPhone, text(b.address, 300), at, at);
      deps.alertOwners?.({ kind: 'store-alert', title: `Axis Store : commande de ${total.toLocaleString('fr-FR')} CFA`, body: `${s!.name} · ${PAY_METHODS[method]} ${payerPhone}` });
      deps.notify?.(shopId, { kind: 'store', what: 'order', status: 'awaiting_payment', id });
      return { order: orderView(db.prepare(`${ORDER_SELECT} WHERE o.id = ?`).get(id) as any), payment: setting('storePayment') || null };
    });

    api.get('/api/store/orders', async (req) => {
      const rows = db.prepare(`${ORDER_SELECT} WHERE o.buyer_id = ? ORDER BY o.created_at DESC LIMIT 200`).all(req.userId!) as any[];
      return rows.map(orderView);
    });

    // L'acheteur confirme la réception : le propriétaire peut alors reverser l'argent au vendeur.
    api.post('/api/store/orders/:id/received', async (req) => {
      const { id } = req.params as { id: string };
      const o = q.order.get(id) as unknown as OrderRow | undefined;
      if (!o || o.buyer_id !== req.userId) fail(404, 'commande introuvable');
      if (o!.status !== 'paid') fail(400, 'cette commande n’attend pas de confirmation');
      db.prepare("UPDATE store_orders SET status = 'received', updated_at = ? WHERE id = ?").run(Date.now(), id);
      deps.alertOwners?.({ kind: 'store-alert', title: 'Axis Store : produit reçu, à reverser au vendeur', body: `${(o!.total - o!.commission).toLocaleString('fr-FR')} CFA` });
      deps.notify?.(o!.shop_id, { kind: 'store', what: 'order', status: 'received', id });
      return orderView(db.prepare(`${ORDER_SELECT} WHERE o.id = ?`).get(id) as any);
    });

    // L'acheteur annule une commande pas encore payée.
    api.delete('/api/store/orders/:id', async (req) => {
      const { id } = req.params as { id: string };
      const o = q.order.get(id) as unknown as OrderRow | undefined;
      if (!o || o.buyer_id !== req.userId) fail(404, 'commande introuvable');
      if (o!.status !== 'awaiting_payment') fail(400, 'commande déjà payée : demande un remboursement au propriétaire');
      db.prepare("UPDATE store_orders SET status = 'cancelled', updated_at = ? WHERE id = ?").run(Date.now(), id);
      return { ok: true };
    });
  }

  return { admin, user, paymentsOpen };
}
