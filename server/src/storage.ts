// Espace de stockage par utilisateur : sauvegarde chiffrée des discussions + médias importés de WhatsApp.
// 1 Go gratuit (réglable par le propriétaire). Au-delà, offres payantes activées à la main par le propriétaire
// après paiement hors de l'appli (Orange Money, Moov, Wave…), en attendant un paiement Mobile Money intégré.
// Les photos et vocaux envoyés normalement dans les discussions ne sont pas comptés.
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { existsSync, statSync } from 'node:fs';
import { join } from 'node:path';
import type { Db } from './db.ts';

export const GB = 1024 * 1024 * 1024;

export interface StoragePlan { id: string; gb: number; price: string }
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
}

interface QuotaRow { quota_bytes: number | null; quota_until: number | null; storage_request: string | null }

const sizeText = (b: number) => b >= 1024 * GB ? `${+(b / 1024 / GB).toFixed(1)} To` : b >= GB ? `${+(b / GB).toFixed(1)} Go` : `${Math.ceil(b / 1024 / 1024)} Mo`;

export function storageModule(deps: StorageDeps) {
  const { db, fail } = deps;
  const q = {
    setting: db.prepare('SELECT value FROM settings WHERE key = ?'),
    putSetting: db.prepare('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value'),
    quota: db.prepare('SELECT quota_bytes, quota_until, storage_request FROM users WHERE id = ?'),
    imports: db.prepare("SELECT COALESCE(SUM(size), 0) AS n FROM blobs WHERE owner_id = ? AND kind = 'import'"),
  };
  const setting = (k: string) => (q.setting.get(k) as { value: string } | undefined)?.value ?? null;

  const freeBytes = () => {
    const gb = Number(setting('storageFreeGb') ?? 1);
    return Math.round((Number.isFinite(gb) && gb > 0 ? gb : 1) * GB);
  };
  const plans = (): StoragePlan[] => {
    try {
      const p = JSON.parse(setting('storagePlans') ?? '');
      if (Array.isArray(p) && p.length) return p;
    } catch { /* valeurs par défaut */ }
    return DEFAULT_PLANS;
  };

  const backupBytes = (uid: string) => {
    const p = join(deps.historyDir, uid);
    return existsSync(p) ? statSync(p).size : 0;
  };

  function info(uid: string) {
    const row = q.quota.get(uid) as QuotaRow | undefined;
    const backup = backupBytes(uid);
    const imports = (q.imports.get(uid) as { n: number }).n;
    const free = freeBytes();
    const extraActive = !!row?.quota_bytes && (!row.quota_until || row.quota_until > Date.now());
    let request: { plan: string; at: number } | null = null;
    try { request = row?.storage_request ? JSON.parse(row.storage_request) : null; } catch { /* ignoré */ }
    return {
      used: backup + imports,
      backup,
      imports,
      quota: extraActive ? Math.max(row!.quota_bytes!, free) : free,
      free,
      extra: extraActive ? { bytes: row!.quota_bytes!, until: row!.quota_until } : null,
      expired: !!row?.quota_bytes && !extraActive,
      request,
    };
  }

  /** Refuse un dépôt qui dépasserait l'espace : `add` octets ajoutés, `replaced` octets remplacés. */
  function ensureRoom(uid: string, add: number, replaced = 0) {
    const s = info(uid);
    if (s.used - replaced + add > s.quota) {
      fail(402, `Espace de sauvegarde plein (${sizeText(s.used)} utilisés sur ${sizeText(s.quota)}). ` +
        'Pour continuer, choisis une offre dans Outils > Espace de stockage.');
    }
  }

  function user(api: FastifyInstance) {
    api.get('/api/me/storage', async (req) => ({ ...info(req.userId!), plans: plans(), payment: setting('storagePayment') || null }));

    // Demande d'une offre : le propriétaire la voit et l'active après avoir reçu le paiement.
    api.post('/api/me/storage/request', async (req) => {
      const plan = String((req.body as any)?.plan ?? '');
      if (!plans().some((p) => p.id === plan)) fail(400, 'offre inconnue');
      db.prepare('UPDATE users SET storage_request = ? WHERE id = ?').run(JSON.stringify({ plan, at: Date.now() }), req.userId!);
      return { ...info(req.userId!), plans: plans(), payment: setting('storagePayment') || null };
    });

    api.delete('/api/me/storage/request', async (req) => {
      db.prepare('UPDATE users SET storage_request = NULL WHERE id = ?').run(req.userId!);
      return { ok: true };
    });
  }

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
        }));
        if (!clean.length || clean.some((p) => !Number.isFinite(p.gb) || p.gb <= 0 || p.gb > 10_000 || !p.price)) fail(400, 'offres invalides');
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
      db.prepare('UPDATE users SET quota_bytes = ?, quota_until = ?, storage_request = NULL WHERE id = ?')
        .run(gb === null ? null : Math.round(gb * GB), gb === null || days === null ? null : Date.now() + Math.round(days * 86_400_000), id);
      deps.notify(id);
      return info(id);
    });
  }

  return { info, ensureRoom, user, admin, plans };
}
