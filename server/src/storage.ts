// Espace de stockage par utilisateur : tout ce qu'il envoie (messages, photos, vidéos, vocaux, documents),
// la sauvegarde chiffrée des discussions et les médias importés de WhatsApp.
// 1 Go gratuit (réglable par le propriétaire). Au-delà, l'envoi est bloqué jusqu'à l'achat d'une offre,
// validée par le propriétaire après paiement Mobile Money. Les anciennes discussions restent lisibles.
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { randomUUID } from 'node:crypto';
import { existsSync, statSync } from 'node:fs';
import { join } from 'node:path';
import type { Db } from './db.ts';

export const GB = 1024 * 1024 * 1024;

export interface StoragePlan { id: string; gb: number; price: string; yearDiscount?: number }

/** Remise pour un an payé d'avance : 5 % dès 5 Go, 8 % dès 10 Go, 10 % dès 50 Go, 15 % dès 1 To. */
export function defaultYearDiscount(gb: number): number {
  return gb >= 1024 ? 15 : gb >= 50 ? 10 : gb >= 10 ? 8 : gb >= 5 ? 5 : 0;
}

const fcfa = (n: number) => `${String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ' ')} FCFA`;

/** Offre complétée des prix calculés : par mois et par an (12 mois moins la remise). */
export function planView(p: StoragePlan) {
  const yearDiscount = Number.isFinite(p.yearDiscount) ? p.yearDiscount! : defaultYearDiscount(p.gb);
  const monthAmount = priceAmount(p.price);
  const yearAmount = monthAmount === null ? null : Math.round(monthAmount * 12 * (1 - yearDiscount / 100));
  return {
    ...p, yearDiscount, monthAmount, yearAmount,
    yearFull: monthAmount === null ? null : monthAmount * 12, // prix sans remise, pour montrer l'économie
    yearPrice: yearAmount === null ? null : `${fcfa(yearAmount)} / an`,
  };
}
export const DEFAULT_PLANS: StoragePlan[] = [
  { id: 'p5', gb: 5, price: '500 FCFA / mois' },
  { id: 'p10', gb: 10, price: '1 000 FCFA / mois' },
  { id: 'p50', gb: 50, price: '2 500 FCFA / mois' },
  { id: 'p100', gb: 100, price: '4 000 FCFA / mois' },
  { id: 'p1024', gb: 1024, price: '15 000 FCFA / mois' }, // 1 To
];

export interface StorageDeps {
  db: Db;
  historyDir: string;
  isAdmin: (req: FastifyRequest) => boolean;
  fail: (status: number, message: string) => never;
  /** Prévient l'utilisateur que son espace a changé (offre activée, retirée). */
  notify: (userId: string) => void;
  /** Comptes jamais bloqués (appareils du propriétaire). */
  exempt?: (userId: string) => boolean;
  /** Prévient le propriétaire (notification avec sonnerie) d'une nouvelle demande d'achat. */
  alertOwners?: (payload: Record<string, unknown>) => void;
  /** Offre Live (produit « live » des demandes de paiement) : activation et retrait de la demande. */
  live?: { grant: (userId: string, days: number | null) => number; clearRequest: (userId: string) => void };
  /** Salles de classe (produit « classroom », plan_id = salle) : validation et refus de la demande. */
  classroom?: { approve: (roomId: string) => number; reject: (roomId: string) => void };
}

/** Montant en FCFA lu dans le prix affiché (« 1 000 FCFA / mois » → 1000), null si illisible. */
export function priceAmount(price: string): number | null {
  const m = /(\d[\d\s.\u00a0\u202f]*)/.exec(price);
  if (!m) return null;
  const n = Number(m[1].replace(/[\s.\u00a0\u202f]/g, ''));
  return Number.isFinite(n) && n > 0 ? n : null;
}

const PHONE_RE = /^\+?[0-9][0-9 ().-]{5,24}$/;
const tidy = (v: unknown, max: number) => String(v ?? '').replace(/[<>\u0000-\u001f]/g, '').replace(/\s+/g, ' ').trim().slice(0, max);

interface PaymentRow {
  id: string; user_id: string; username: string | null; plan_id: string; gb: number; price: string; amount: number | null;
  payer_name: string | null; payer_phone: string | null; reference: string | null; status: string;
  requested_at: number; decided_at: number | null; expires_at: number | null; period: string | null; days: number | null;
  product?: string | null;
}

interface QuotaRow { quota_bytes: number | null; quota_until: number | null; storage_request: string | null; msg_bytes: number }

/** Message affiché pendant la bêta, tant que les paiements ne sont pas ouverts par le propriétaire. */
export const BETA_PAYMENTS_MESSAGE = 'Axis Free est en version bêta : les offres payantes seront proposées une fois les démarches officielles terminées '
  + '(enregistrement de la société, déclaration auprès de l’APDP, dépôt de la marque). Aucun paiement n’est demandé pour l’instant.';

const sizeText = (b: number) => b >= 1024 * GB ? `${+(b / 1024 / GB).toFixed(1)} To` : b >= GB ? `${+(b / GB).toFixed(1)} Go` : `${Math.ceil(b / 1024 / 1024)} Mo`;

export function storageModule(deps: StorageDeps) {
  const { db, fail } = deps;
  const q = {
    setting: db.prepare('SELECT value FROM settings WHERE key = ?'),
    putSetting: db.prepare('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value'),
    quota: db.prepare('SELECT quota_bytes, quota_until, storage_request, msg_bytes FROM users WHERE id = ?'),
    imports: db.prepare("SELECT COALESCE(SUM(size), 0) AS n FROM blobs WHERE owner_id = ? AND kind = 'import'"),
    media: db.prepare("SELECT COALESCE(SUM(size), 0) AS n FROM blobs WHERE owner_id = ? AND kind <> 'import'"),
    addMsg: db.prepare('UPDATE users SET msg_bytes = msg_bytes + ? WHERE id = ?'),
    cancelPending: db.prepare("UPDATE storage_payments SET status = 'cancelled', decided_at = ? WHERE user_id = ? AND status = 'pending' AND product = 'storage'"),
    payment: db.prepare('SELECT * FROM storage_payments WHERE id = ?'),
  };
  const setting = (k: string) => (q.setting.get(k) as { value: string } | undefined)?.value ?? null;
  // Bêta : paiement du stockage fermé tant que le propriétaire ne coche pas « Paiement du stockage »
  // (Espace propriétaire > Paiements). Réglage séparé de l'offre Live et de l'activation Business.
  const paymentsOpen = () => setting('storagePaymentsOpen') === '1';

  const freeBytes = () => {
    const gb = Number(setting('storageFreeGb') ?? 1);
    return Math.round((Number.isFinite(gb) && gb > 0 ? gb : 1) * GB);
  };
  const plans = () => {
    try {
      const p = JSON.parse(setting('storagePlans') ?? '');
      if (Array.isArray(p) && p.length) return p.map(planView);
    } catch { /* valeurs par défaut */ }
    return DEFAULT_PLANS.map(planView);
  };

  const backupBytes = (uid: string) => {
    const p = join(deps.historyDir, uid);
    return existsSync(p) ? statSync(p).size : 0;
  };

  function info(uid: string) {
    const row = q.quota.get(uid) as QuotaRow | undefined;
    const backup = backupBytes(uid);
    const imports = (q.imports.get(uid) as { n: number }).n;
    const media = (q.media.get(uid) as { n: number }).n;
    const messages = row?.msg_bytes ?? 0;
    const free = freeBytes();
    const extraActive = !!row?.quota_bytes && (!row.quota_until || row.quota_until > Date.now());
    let request: { plan: string; at: number; id?: string; period?: string } | null = null;
    try { request = row?.storage_request ? JSON.parse(row.storage_request) : null; } catch { /* ignoré */ }
    const used = backup + imports + media + messages;
    const quota = extraActive ? Math.max(row!.quota_bytes!, free) : free;
    const exempt = deps.exempt?.(uid) ?? false;
    const ratio = quota > 0 ? used / quota : 1;
    return {
      used,
      backup,
      imports,
      media,
      messages,
      quota,
      // Niveau d'alerte : ok, warn (80 %), critical (95 %), full (envoi bloqué).
      level: exempt ? 'ok' : ratio >= 1 ? 'full' : ratio >= 0.95 ? 'critical' : ratio >= 0.8 ? 'warn' : 'ok',
      exempt,
      free,
      extra: extraActive ? { bytes: row!.quota_bytes!, until: row!.quota_until } : null,
      expired: !!row?.quota_bytes && !extraActive,
      request,
    };
  }

  /** Refuse un dépôt qui dépasserait l'espace : `add` octets ajoutés, `replaced` octets remplacés. */
  function ensureRoom(uid: string, add: number, replaced = 0) {
    const s = info(uid);
    if (s.exempt) return;
    if (s.used - replaced + add > s.quota) {
      fail(402, `Espace de stockage plein (${sizeText(s.used)} utilisés sur ${sizeText(s.quota)}). ` +
        (paymentsOpen()
          ? 'Pour continuer à envoyer, choisis une offre dans Outils > Espace de stockage. Tes discussions restent lisibles.'
          : 'Pendant la bêta, contacte le propriétaire du serveur pour obtenir plus de place. Tes discussions restent lisibles.'));
    }
  }

  /** Message texte envoyé : refusé si l'espace est plein, sinon compté. */
  function chargeMessage(uid: string, bytes: number) {
    ensureRoom(uid, bytes);
    q.addMsg.run(bytes, uid);
  }

  function user(api: FastifyInstance) {
    const view = (uid: string) => ({
      ...info(uid), plans: plans(),
      paymentsOpen: paymentsOpen(),
      payment: paymentsOpen() ? setting('storagePayment') || null : null,
      notice: paymentsOpen() ? null : BETA_PAYMENTS_MESSAGE,
    });
    api.get('/api/me/storage', async (req) => view(req.userId!));

    // Demande d'une offre : le propriétaire reçoit une notification avec sonnerie,
    // puis l'active d'un geste après avoir reçu le paiement Mobile Money.
    api.post('/api/me/storage/request', async (req) => {
      if (!paymentsOpen()) fail(403, BETA_PAYMENTS_MESSAGE);
      const b = (req.body ?? {}) as Record<string, unknown>;
      const plan = plans().find((p) => p.id === String(b.plan ?? ''));
      if (!plan) fail(400, 'offre inconnue');
      const user = db.prepare('SELECT username, display_name FROM users WHERE id = ?').get(req.userId!) as { username: string; display_name: string | null };
      const payerName = tidy(b.payerName, 60) || user.display_name || user.username;
      const payerPhone = tidy(b.payerPhone, 25) || null;
      if (payerPhone && !PHONE_RE.test(payerPhone)) fail(400, 'numéro de téléphone invalide');
      const reference = tidy(b.reference, 60) || null;
      // Durée : un mois, ou un an payé d'avance avec la remise de l'offre.
      const year = b.period === 'year';
      if (year && plan!.yearAmount === null) fail(400, 'prix annuel indisponible pour cette offre');
      const price = year ? `${plan!.yearPrice} (remise ${plan!.yearDiscount} %)` : plan!.price;
      const amount = year ? plan!.yearAmount : plan!.monthAmount;
      const days = year ? 365 : 30;
      const id = randomUUID();
      const at = Date.now();
      db.exec('BEGIN');
      try {
        q.cancelPending.run(at, req.userId!); // une seule demande en cours par personne
        db.prepare(`INSERT INTO storage_payments (id, user_id, username, plan_id, gb, price, amount, payer_name, payer_phone, reference, status, requested_at, period, days)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?, ?)`)
          .run(id, req.userId!, user.username, plan!.id, plan!.gb, price, amount, payerName, payerPhone, reference, at, year ? 'year' : 'month', days);
        db.prepare('UPDATE users SET storage_request = ? WHERE id = ?').run(JSON.stringify({ plan: plan!.id, at, id, period: year ? 'year' : 'month' }), req.userId!);
        db.exec('COMMIT');
      } catch (e) { db.exec('ROLLBACK'); throw e; }
      deps.alertOwners?.({ kind: 'storage-request', id, name: payerName, phone: payerPhone, gb: plan!.gb, price, period: year ? 'year' : 'month', at });
      return view(req.userId!);
    });

    api.delete('/api/me/storage/request', async (req) => {
      q.cancelPending.run(Date.now(), req.userId!);
      db.prepare('UPDATE users SET storage_request = NULL WHERE id = ?').run(req.userId!);
      return { ok: true };
    });
  }

  /** Donne `gb` Go à l'utilisateur pour `days` jours (null : sans fin). Un renouvellement de la même taille s'ajoute à la date de fin. */
  function grant(uid: string, gb: number | null, days: number | null, extend = false) {
    const row = q.quota.get(uid) as unknown as QuotaRow;
    let until: number | null = null;
    if (gb !== null && days !== null) {
      const sameActive = extend && row.quota_bytes === Math.round(gb * GB) && row.quota_until && row.quota_until > Date.now();
      until = (sameActive ? row.quota_until! : Date.now()) + Math.round(days * 86_400_000);
    }
    db.prepare('UPDATE users SET quota_bytes = ?, quota_until = ?, storage_request = NULL WHERE id = ?')
      .run(gb === null ? null : Math.round(gb * GB), until, uid);
    return until;
  }

  const paymentView = (p: PaymentRow & { display_name?: string | null; current_username?: string | null }) => ({
    id: p.id, userId: p.user_id, username: p.current_username ?? p.username, displayName: p.display_name ?? null,
    accountDeleted: p.current_username === null,
    product: p.product ?? 'storage', plan: p.plan_id, gb: p.gb, price: p.price, amount: p.amount, period: p.period ?? 'month', days: p.days ?? 30,
    payerName: p.payer_name, payerPhone: p.payer_phone, reference: p.reference,
    status: p.status, requestedAt: p.requested_at, decidedAt: p.decided_at, expiresAt: p.expires_at,
  });

  function admin(app: FastifyInstance) {
    app.get('/api/admin/storage', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      return { freeGb: freeBytes() / GB, plans: plans(), payment: setting('storagePayment') };
    });

    app.put('/api/admin/storage', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      const b = (req.body ?? {}) as Record<string, unknown>;
      if ('freeGb' in b) {
        const gb = Number(b.freeGb);
        if (!Number.isFinite(gb) || gb <= 0 || gb > 10_000) fail(400, 'espace gratuit invalide');
        q.putSetting.run('storageFreeGb', String(gb));
      }
      if ('payment' in b) q.putSetting.run('storagePayment', String(b.payment ?? '').trim().slice(0, 1000));
      if ('plans' in b) {
        const list = Array.isArray(b.plans) ? b.plans : [];
        const clean = list.slice(0, 8).map((p: any, i: number) => ({
          id: String(p?.id ?? '').replace(/[^a-z0-9]/gi, '').slice(0, 16) || `p${i + 1}`,
          gb: Number(p?.gb),
          price: String(p?.price ?? '').trim().slice(0, 60),
          yearDiscount: p?.yearDiscount === undefined || p?.yearDiscount === null || p?.yearDiscount === '' ? defaultYearDiscount(Number(p?.gb)) : Number(p.yearDiscount),
        }));
        if (!clean.length || clean.some((p) => !Number.isFinite(p.gb) || p.gb <= 0 || p.gb > 10_000 || !p.price)) fail(400, 'offres invalides');
        if (clean.some((p) => !Number.isFinite(p.yearDiscount) || p.yearDiscount < 0 || p.yearDiscount > 90)) fail(400, 'remise invalide (0 à 90 %)');
        q.putSetting.run('storagePlans', JSON.stringify(clean));
      }
      return { freeGb: freeBytes() / GB, plans: plans(), payment: setting('storagePayment') };
    });

    // Donner plus d'espace à un utilisateur : `gb` (null = retour au gratuit), `days` (null = sans fin).
    app.put('/api/admin/users/:id/storage', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      const { id } = req.params as { id: string };
      if (!db.prepare('SELECT 1 FROM users WHERE id = ?').get(id)) fail(404, 'utilisateur inconnu');
      const b = (req.body ?? {}) as { gb?: unknown; days?: unknown };
      const gb = b.gb === null || b.gb === undefined || b.gb === '' ? null : Number(b.gb);
      const days = b.days === null || b.days === undefined || b.days === '' ? null : Number(b.days);
      if (gb !== null && (!Number.isFinite(gb) || gb <= 0 || gb > 10_000)) fail(400, 'taille invalide');
      if (days !== null && (!Number.isFinite(days) || days <= 0 || days > 3660)) fail(400, 'durée invalide');
      const until = grant(id, gb, days);
      // Activation à la main d'une demande en cours : elle compte comme payée dans le rapport.
      if (gb !== null) {
        db.prepare("UPDATE storage_payments SET status = 'validated', decided_at = ?, expires_at = ? WHERE user_id = ? AND status = 'pending' AND product = 'storage'")
          .run(Date.now(), until, id);
      }
      deps.notify(id);
      return info(id);
    });

    // ----- rapport des paiements -----
    app.get('/api/admin/payments', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      const status = String((req.query as any)?.status ?? '');
      const rows = db.prepare(`SELECT p.*, u.display_name, u.username AS current_username FROM storage_payments p LEFT JOIN users u ON u.id = p.user_id
        ${['pending', 'validated', 'rejected', 'cancelled'].includes(status) ? 'WHERE p.status = ?' : ''} ORDER BY p.requested_at DESC LIMIT 1000`)
        .all(...(status && ['pending', 'validated', 'rejected', 'cancelled'].includes(status) ? [status] : [])) as any[];
      const list = rows.map(paymentView);
      const all = db.prepare(`SELECT status, COUNT(*) AS n, COALESCE(SUM(amount), 0) AS total FROM storage_payments GROUP BY status`).all() as { status: string; n: number; total: number }[];
      const monthStart = new Date(); monthStart.setDate(1); monthStart.setHours(0, 0, 0, 0);
      const month = db.prepare(`SELECT COUNT(*) AS n, COALESCE(SUM(amount), 0) AS total FROM storage_payments WHERE status = 'validated' AND decided_at >= ?`).get(monthStart.getTime()) as { n: number; total: number };
      const by = (st: string) => all.find((r) => r.status === st) ?? { n: 0, total: 0 };
      return {
        payments: list,
        summary: {
          pending: by('pending').n, pendingAmount: by('pending').total,
          validated: by('validated').n, validatedAmount: by('validated').total,
          rejected: by('rejected').n,
          monthValidated: month.n, monthAmount: month.total,
        },
      };
    });

    // Valider : l'espace choisi est activé aussitôt (30 jours par défaut) et la personne est prévenue.
    app.post('/api/admin/payments/:pid/validate', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      const p = q.payment.get((req.params as any).pid) as PaymentRow | undefined;
      if (!p) fail(404, 'demande introuvable');
      if (p!.status !== 'pending') fail(409, p!.status === 'validated' ? 'demande déjà validée' : 'demande annulée ou refusée');
      if (!db.prepare('SELECT 1 FROM users WHERE id = ?').get(p!.user_id)) fail(404, 'ce compte a été supprimé');
      const raw = (req.body as any)?.days;
      const days = raw === null ? null : raw === undefined || raw === '' ? (p!.days ?? 30) : Number(raw);
      if (days !== null && (!Number.isFinite(days) || days <= 0 || days > 3660)) fail(400, 'durée invalide');
      if (p!.product === 'classroom') {
        if (!deps.classroom) fail(503, 'salles de classe indisponibles sur ce serveur');
        deps.classroom!.approve(p!.plan_id); // valide aussi cette ligne de paiement
        return paymentView(q.payment.get(p!.id) as unknown as PaymentRow);
      }
      if (p!.product === 'live' && !deps.live) fail(503, 'offre Live indisponible sur ce serveur');
      const until = p!.product === 'live' ? deps.live!.grant(p!.user_id, days) : grant(p!.user_id, p!.gb, days, true);
      db.prepare("UPDATE storage_payments SET status = 'validated', decided_at = ?, expires_at = ? WHERE id = ?").run(Date.now(), until, p!.id);
      if (p!.product !== 'live') deps.notify(p!.user_id);
      return paymentView(q.payment.get(p!.id) as unknown as PaymentRow);
    });

    // Refuser (paiement non reçu) : la demande disparaît chez la personne.
    app.post('/api/admin/payments/:pid/reject', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      const p = q.payment.get((req.params as any).pid) as PaymentRow | undefined;
      if (!p) fail(404, 'demande introuvable');
      if (p!.status !== 'pending') fail(409, 'cette demande n’est plus en attente');
      if (p!.product === 'classroom') {
        deps.classroom?.reject(p!.plan_id);
        db.prepare("UPDATE storage_payments SET status = 'rejected', decided_at = ? WHERE id = ?").run(Date.now(), p!.id);
        return paymentView(q.payment.get(p!.id) as unknown as PaymentRow);
      }
      db.prepare("UPDATE storage_payments SET status = 'rejected', decided_at = ? WHERE id = ?").run(Date.now(), p!.id);
      if (p!.product === 'live') deps.live?.clearRequest(p!.user_id);
      else {
        db.prepare('UPDATE users SET storage_request = NULL WHERE id = ?').run(p!.user_id);
        deps.notify(p!.user_id);
      }
      return paymentView(q.payment.get(p!.id) as unknown as PaymentRow);
    });
  }

  return { info, ensureRoom, chargeMessage, user, admin, plans };
}
