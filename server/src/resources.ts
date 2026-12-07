// Ressources du serveur (VPS) pour l'Espace propriétaire : processeur, mémoire, disque, trafic réseau
// et utilisateurs actifs, avec un repère simple pour savoir quand passer à l'offre Hostinger suivante.
//
// Dans le conteneur Docker (Coolify), /proc/stat et /proc/meminfo décrivent tout le VPS, le disque est celui
// du volume /data (donc du VPS), et /proc/net/dev compte le trafic du conteneur Axis Free (messages, photos,
// vidéos, version web) : c'est l'essentiel du trafic, sans LiveKit ni le relais d'appel s'ils sont installés.
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { readFileSync, statfsSync, statSync } from 'node:fs';
import { cpus, freemem, totalmem } from 'node:os';
import type { Db } from './db.ts';

/** Offres VPS KVM de Hostinger (hostinger.com/vps-hosting) et nombre d'utilisateurs actifs indicatif. */
export const VPS_PLANS = [
  { name: 'KVM 1', cpus: 1, ramGb: 4, diskGb: 50, trafficTb: 4, users: 5_000 },
  { name: 'KVM 2', cpus: 2, ramGb: 8, diskGb: 100, trafficTb: 8, users: 15_000 },
  { name: 'KVM 4', cpus: 4, ramGb: 16, diskGb: 200, trafficTb: 16, users: 40_000 },
  { name: 'KVM 8', cpus: 8, ramGb: 32, diskGb: 400, trafficTb: 32, users: 100_000 },
] as const;
export type VpsPlan = (typeof VPS_PLANS)[number];

const GB = 1024 ** 3;
const DAY = 86_400_000;
const SAMPLE_MS = 60_000;
const HISTORY_MS = DAY;

/** Seuils : en dessous de 70 % tout va bien, de 70 à 85 % on prévoit, au-delà on change d'offre. */
export const WARN = 70;
export const CHANGE = 85;

/** Offre actuelle : AXIS_VPS_PLAN (« KVM 2 ») si défini, sinon devinée d'après la mémoire du VPS. */
const planNamed = (name?: string) => {
  const c = name?.trim().toUpperCase().replace(/\s+/g, ' ').replace(/^KVM(\d)/, 'KVM $1');
  return VPS_PLANS.find((p) => p.name === c);
};

export function detectPlan(memTotalBytes: number, configured?: string): VpsPlan {
  const named = planNamed(configured);
  if (named) return named;
  const gb = memTotalBytes / GB;
  return VPS_PLANS.find((p) => gb <= p.ramGb * 1.1) ?? VPS_PLANS[VPS_PLANS.length - 1];
}

export function level(percent: number | null, warn = WARN, change = CHANGE): 'ok' | 'bientot' | 'changer' {
  if (percent == null) return 'ok';
  return percent >= change ? 'changer' : percent >= warn ? 'bientot' : 'ok';
}

function readProc(path: string): string | null {
  try { return readFileSync(path, 'utf8'); } catch { return null; }
}

/** Temps processeur cumulé (toutes les cœurs) : [occupé, total]. */
function cpuTimes(): [number, number] | null {
  const line = readProc('/proc/stat')?.split('\n').find((l) => l.startsWith('cpu '));
  if (!line) return null;
  const v = line.trim().split(/\s+/).slice(1).map(Number);
  const idle = (v[3] ?? 0) + (v[4] ?? 0); // idle + iowait
  const total = v.slice(0, 8).reduce((a, b) => a + (b || 0), 0);
  return [total - idle, total];
}

function memory(): { total: number; used: number } {
  const txt = readProc('/proc/meminfo');
  const kb = (k: string) => Number(txt?.match(new RegExp(`^${k}:\\s+(\\d+)`, 'm'))?.[1] ?? NaN) * 1024;
  const total = kb('MemTotal'), avail = kb('MemAvailable');
  if (Number.isFinite(total) && Number.isFinite(avail)) return { total, used: total - avail };
  return { total: totalmem(), used: totalmem() - freemem() };
}

/** Octets reçus et envoyés par le conteneur (toutes les interfaces sauf « lo »). */
function netCounters(): { rx: number; tx: number } | null {
  const txt = readProc('/proc/net/dev');
  if (!txt) return null;
  let rx = 0, tx = 0;
  for (const l of txt.split('\n').slice(2)) {
    const [name, rest] = l.split(':');
    if (!rest || name.trim() === 'lo') continue;
    const f = rest.trim().split(/\s+/).map(Number);
    rx += f[0] || 0;
    tx += f[8] || 0;
  }
  return { rx, tx };
}

const monthOf = (t: number) => new Date(t).toISOString().slice(0, 7); // 2026-12 (UTC)
const dayOf = (t: number) => Math.floor(t / DAY);

interface Traffic { month: string; rx: number; tx: number; lastRx: number | null; lastTx: number | null; since: number }

export interface ResourcesDeps {
  db: Db;
  dataDir: string;
  dbPath: string;
  isAdmin: (req: FastifyRequest) => boolean;
  /** Nombre de personnes connectées en ce moment. */
  onlineCount: () => number;
  plan?: string; // AXIS_VPS_PLAN
  now?: () => number;
}

export function resourcesModule(deps: ResourcesDeps) {
  const { db } = deps;
  const now = deps.now ?? Date.now;

  // Jour de la dernière activité de chaque compte (le jour seulement, pas l'heure) : une écriture par jour au plus.
  const cols = (db.prepare('PRAGMA table_info(users)').all() as { name: string }[]).map((c) => c.name);
  if (!cols.includes('active_day')) db.exec('ALTER TABLE users ADD COLUMN active_day INTEGER');
  const touched = new Map<string, number>();
  const touchStmt = db.prepare('UPDATE users SET active_day = ? WHERE id = ? AND (active_day IS NULL OR active_day < ?)');
  function touch(userId: string) {
    const d = dayOf(now());
    if (touched.get(userId) === d) return;
    touched.set(userId, d);
    if (touched.size > 200_000) touched.clear();
    try { touchStmt.run(d, userId, d); } catch { /* base fermée */ }
  }

  // Trafic du mois, gardé dans la base (les compteurs du système repartent de zéro à chaque redémarrage).
  const loadTraffic = (): Traffic => {
    try {
      const v = (db.prepare("SELECT value FROM settings WHERE key = 'resources.traffic'").get() as { value: string } | undefined)?.value;
      if (v) return JSON.parse(v);
    } catch { /* valeur illisible : on repart de zéro */ }
    return { month: monthOf(now()), rx: 0, tx: 0, lastRx: null, lastTx: null, since: now() };
  };
  const traffic = loadTraffic();
  // Après un redémarrage, les compteurs du conteneur sont neufs : on ne soustrait rien.
  traffic.lastRx = null;
  traffic.lastTx = null;
  const saveTraffic = () => {
    try {
      db.prepare("INSERT INTO settings (key, value) VALUES ('resources.traffic', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value")
        .run(JSON.stringify(traffic));
    } catch { /* base fermée */ }
  };
  function sampleTraffic() {
    const c = netCounters();
    if (!c) return;
    const t = now();
    if (monthOf(t) !== traffic.month) Object.assign(traffic, { month: monthOf(t), rx: 0, tx: 0, since: t });
    if (traffic.lastRx != null && traffic.lastTx != null) {
      traffic.rx += c.rx >= traffic.lastRx ? c.rx - traffic.lastRx : c.rx;
      traffic.tx += c.tx >= traffic.lastTx ? c.tx - traffic.lastTx : c.tx;
    }
    traffic.lastRx = c.rx;
    traffic.lastTx = c.tx;
  }

  // Processeur et mémoire : un relevé par minute, gardé 24 h en mémoire.
  const history: { t: number; cpu: number | null; mem: number }[] = [];
  let lastCpu = cpuTimes();
  const startedAt = now();
  let ticks = 0;
  function sample() {
    const t = now();
    const c = cpuTimes();
    let cpu: number | null = null;
    if (c && lastCpu && c[1] > lastCpu[1]) cpu = Math.min(100, Math.max(0, ((c[0] - lastCpu[0]) / (c[1] - lastCpu[1])) * 100));
    lastCpu = c;
    const m = memory();
    history.push({ t, cpu, mem: m.total ? (m.used / m.total) * 100 : 0 });
    while (history.length && history[0].t < t - HISTORY_MS) history.shift();
    sampleTraffic();
    if (++ticks % 10 === 0) saveTraffic();
  }
  sampleTraffic();
  const timer = setInterval(sample, SAMPLE_MS);
  timer.unref();

  /** Taille des données d'Axis Free : base, pièces jointes, photos, sauvegardes… */
  function axisDataBytes(): number {
    let n = 0;
    try { n += (db.prepare('SELECT COALESCE(SUM(size), 0) AS s FROM blobs').get() as { s: number }).s; } catch { /* */ }
    for (const f of [deps.dbPath, deps.dbPath + '-wal']) {
      try { n += statSync(f).size; } catch { /* */ }
    }
    return n;
  }

  function report() {
    const t = now();
    const mem = memory();
    const plan = detectPlan(mem.total, deps.plan);
    const next = VPS_PLANS[VPS_PLANS.indexOf(plan) + 1] ?? null;

    // Processeur : depuis le dernier relevé (moins d'une minute), puis moyenne et pointe des 24 dernières heures.
    const c = cpuTimes();
    const cpuNow = c && lastCpu && c[1] > lastCpu[1] ? Math.min(100, Math.max(0, ((c[0] - lastCpu[0]) / (c[1] - lastCpu[1])) * 100)) : null;
    const cpuVals = history.map((h) => h.cpu).filter((v): v is number => v != null);
    const cpuAvg = cpuVals.length ? cpuVals.reduce((a, b) => a + b, 0) / cpuVals.length : cpuNow;
    const cpuPeak = cpuVals.length ? Math.max(...cpuVals, cpuNow ?? 0) : cpuNow;
    const memPct = mem.total ? (mem.used / mem.total) * 100 : null;
    const memAvg = history.length ? history.reduce((a, h) => a + h.mem, 0) / history.length : memPct;

    let disk: { total: number; used: number; percent: number } | null = null;
    try {
      const s = statfsSync(deps.dataDir);
      const total = s.blocks * s.bsize, free = s.bavail * s.bsize;
      disk = { total, used: total - free, percent: total ? ((total - free) / total) * 100 : 0 };
    } catch { /* système sans statfs */ }

    // Trafic : total du mois et projection sur le mois entier, comparés au trafic inclus dans l'offre.
    sampleTraffic();
    const d = new Date(t);
    const monthStart = Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), 1);
    const monthEnd = Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 1);
    const from = Math.max(monthStart, traffic.since);
    const total = traffic.rx + traffic.tx;
    const elapsed = Math.max(t - from, 3600_000); // au moins une heure, pour ne pas extrapoler quelques minutes
    const projected = total * ((monthEnd - from) / elapsed);
    const limit = plan.trafficTb * 1024 ** 4;

    const today = dayOf(t);
    const count = (sql: string, ...a: number[]) => { try { return (db.prepare(sql).get(...a) as { n: number }).n; } catch { return 0; } };
    const users = {
      total: count('SELECT COUNT(*) AS n FROM users'),
      active30d: count('SELECT COUNT(*) AS n FROM users WHERE active_day >= ?', today - 29),
      activeToday: count('SELECT COUNT(*) AS n FROM users WHERE active_day >= ?', today),
      online: deps.onlineCount(),
      planLimit: plan.users,
    };

    const checks = [
      { key: 'cpu', label: 'processeur', percent: cpuAvg, level: level(cpuAvg) },
      { key: 'memory', label: 'mémoire', percent: memAvg, level: level(memAvg) },
      { key: 'disk', label: 'disque', percent: disk?.percent ?? null, level: level(disk?.percent ?? null) },
      { key: 'traffic', label: 'trafic du mois', percent: (projected / limit) * 100, level: level((projected / limit) * 100) },
      { key: 'users', label: 'utilisateurs actifs', percent: (users.active30d / plan.users) * 100, level: level((users.active30d / plan.users) * 100, 80, 100) },
    ];
    const status = checks.some((c) => c.level === 'changer') ? 'changer' : checks.some((c) => c.level === 'bientot') ? 'bientot' : 'ok';
    const reasons = checks.filter((c) => c.level !== 'ok').map((c) => `${c.label} à ${Math.round(c.percent ?? 0)} %`);
    const advice = status === 'ok'
      ? `Tout va bien : ${plan.name} suffit pour le moment.`
      : !next
        ? `Tu es déjà sur ${plan.name}, la plus grande offre : ${reasons.join(', ')}. Il faudra un deuxième serveur.`
        : status === 'changer'
          ? `Passe à ${next.name} (${next.cpus} cœurs, ${next.ramGb} Go de mémoire) : ${reasons.join(', ')}.`
          : `Prévois de passer à ${next.name} bientôt : ${reasons.join(', ')}.`;

    return {
      at: t,
      plan, next,
      planDetected: !planNamed(deps.plan),
      sampledSince: startedAt,
      cpu: { now: cpuNow, avg24h: cpuAvg, peak24h: cpuPeak, cores: cpus().length || null },
      memory: { total: mem.total, used: mem.used, percent: memPct, avg24h: memAvg },
      disk: disk ? { ...disk, axisData: axisDataBytes() } : null,
      traffic: { month: traffic.month, received: traffic.rx, sent: traffic.tx, total, projected, limit, percent: (projected / limit) * 100, since: from },
      users,
      checks: checks.map(({ key, percent, level }) => ({ key, percent, level })),
      status, advice,
      // Courbe des 24 dernières heures : moyenne par demi-heure.
      history: buckets(history, 30 * 60_000),
    };
  }

  function admin(app: FastifyInstance) {
    app.get('/api/admin/resources', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      return report();
    });
  }

  function close() {
    clearInterval(timer);
    saveTraffic();
  }

  return { touch, admin, close, report, sample };
}

function buckets(h: { t: number; cpu: number | null; mem: number }[], size: number) {
  const out: { t: number; cpu: number | null; mem: number }[] = [];
  const map = new Map<number, { cpu: number[]; mem: number[] }>();
  for (const p of h) {
    const k = Math.floor(p.t / size) * size;
    if (!map.has(k)) map.set(k, { cpu: [], mem: [] });
    const b = map.get(k)!;
    if (p.cpu != null) b.cpu.push(p.cpu);
    b.mem.push(p.mem);
  }
  const avg = (a: number[]) => (a.length ? a.reduce((x, y) => x + y, 0) / a.length : null);
  for (const [t, b] of map) out.push({ t, cpu: avg(b.cpu), mem: avg(b.mem) ?? 0 });
  return out;
}
