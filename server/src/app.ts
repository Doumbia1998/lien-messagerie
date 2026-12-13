import Fastify, { type FastifyInstance, type FastifyReply, type FastifyRequest } from 'fastify';
import websocket from '@fastify/websocket';
import fastifyStatic from '@fastify/static';
import type { WebSocket } from 'ws';
import { createHash, createHmac, createPublicKey, randomBytes, randomUUID, timingSafeEqual, verify } from 'node:crypto';
import { mkdirSync, createReadStream, existsSync, writeFileSync, statSync, rmSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { openDb, type Db } from './db.ts';
import type { PushSender } from './push.ts';
import { generateVapidKeys, parseSubscription, WebPushSender, type VapidKeys } from './webpush.ts';
import { businessRoutes } from './business.ts';
import { storeModule } from './store.ts';
import { storageModule } from './storage.ts';
import { statusModule } from './status.ts';
import { livesModule, type LiveKitConfig } from './lives.ts';
import { classroomsModule } from './classrooms.ts';
import { resourcesModule } from './resources.ts';
import { scheduledModule } from './scheduled.ts';
import { followsModule } from './follows.ts';
import { cotisationsModule } from './cotisations.ts';

export interface AppOptions {
  dbPath: string;
  dataDir: string;
  adminToken: string;
  maxBlobBytes?: number;
  logger?: boolean;
  logLevel?: string;
  webDir?: string; // version web (PWA) de l'app, pour iPhone et navigateurs
  turnSecret?: string; // secret partagé avec coturn (static-auth-secret)
  turnUrls?: string[]; // ex. turn:chat.mondomaine.com:3478?transport=udp
  stunUrls?: string[];
  push?: PushSender; // réveil des appareils dont l'appli est fermée (Firebase)
  webPush?: PushSender; // notifications de la version web (remplaçable dans les tests)
  pushConfigError?: string; // pourquoi Firebase est désactivé (montré au propriétaire)
  memberInvitesPerDay?: number; // invitations qu'un membre peut créer par jour (0 : réservé au propriétaire)
  livekit?: LiveKitConfig; // serveur LiveKit pour les Lives (facultatif)
  fetch?: typeof fetch; // appels vers LiveKit (remplaçable dans les tests)
  heartbeatMs?: number; // vérification des connexions WebSocket « mortes » (téléphone gelé, réseau coupé)
  probeMs?: number; // délai de réponse d'un téléphone avant de le considérer comme endormi
  vpsPlan?: string; // offre Hostinger du VPS (« KVM 1 ») ; sinon devinée d'après la mémoire
  schedulerMs?: number; // fréquence de vérification des envois programmés
}

// Préfixes de domaine : identiques côté client (voir docs/PROTOCOLE.md).
const ENC_KEY_CONTEXT = 'axis-enc-key-v1:';
const LOGIN_CONTEXT = 'axis-login-v1:';

const USERNAME_RE = /^[a-zA-Z0-9_.-]{3,32}$/;
const B64_RE = /^[A-Za-z0-9+/]+={0,2}$/;
const ID_RE = /^[A-Za-z0-9-]{8,64}$/;

const now = () => Date.now();
const sha256 = (s: string) => createHash('sha256').update(s).digest('hex');
const token = (bytes = 32) => randomBytes(bytes).toString('base64url');
// Codes d'invitation lisibles : XXXX-XXXX-XXXX, sans caractères ambigus (0/O, 1/I/L).
const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const inviteCode = () => {
  const b = randomBytes(12);
  const c = Array.from(b, (x) => CODE_ALPHABET[x % CODE_ALPHABET.length]).join('');
  return `${c.slice(0, 4)}-${c.slice(4, 8)}-${c.slice(8, 12)}`;
};
const normalizeCode = (c: string) => {
  const s = c.toUpperCase().replace(/[^A-Z0-9]/g, '');
  return s.length === 12 ? `${s.slice(0, 4)}-${s.slice(4, 8)}-${s.slice(8, 12)}` : c.trim();
};
const HASH_RE = /^[0-9a-f]{64}$/;

/// Masque les secrets passés dans l'adresse (?token=…) avant de l'écrire dans les journaux.
export function redactUrl(url: string | undefined): string | undefined {
  return url?.replace(/([?&](?:token|access_token|key|secret)=)[^&#]*/gi, '$1***');
}

function b64Raw(s: unknown, len: number): Buffer | null {
  if (typeof s !== 'string' || !B64_RE.test(s)) return null;
  const b = Buffer.from(s, 'base64');
  return b.length === len ? b : null;
}

const ED25519_SPKI_PREFIX = Buffer.from('302a300506032b6570032100', 'hex');
export function verifyEd25519(publicKeyB64: string, message: Buffer, signatureB64: string): boolean {
  const pub = b64Raw(publicKeyB64, 32);
  const sig = b64Raw(signatureB64, 64);
  if (!pub || !sig) return false;
  try {
    const key = createPublicKey({ key: Buffer.concat([ED25519_SPKI_PREFIX, pub]), format: 'der', type: 'spki' });
    return verify(null, message, key, sig);
  } catch {
    return false;
  }
}

interface UserRow { id: string; username: string; display_name: string | null; identity_key: string; enc_key: string; enc_sig: string; avatar_ver: number | null; phone_hash: string | null; backup: string | null; }
interface ConvRow { id: string; type: 'direct' | 'group'; name: string | null; invite_code: string | null; created_by: string; created_at: number; }

declare module 'fastify' {
  interface FastifyRequest { userId?: string }
}

class HttpError extends Error {
  status: number;
  constructor(status: number, message: string) { super(message); this.status = status; }
}
const fail = (status: number, message: string): never => { throw new HttpError(status, message); };

export async function buildApp(opts: AppOptions): Promise<FastifyInstance> {
  const db: Db = openDb(opts.dbPath);
  const blobDir = join(opts.dataDir, 'blobs');
  mkdirSync(blobDir, { recursive: true });
  const avatarDir = join(opts.dataDir, 'avatars');
  mkdirSync(avatarDir, { recursive: true });
  const MAX_AVATAR = 512 * 1024;
  const maxBlob = opts.maxBlobBytes ?? 50 * 1024 * 1024;

  // Journaux du serveur : jamais de jeton de connexion (le WebSocket le passe dans l'adresse),
  // ni d'adresse IP. Par défaut seulement les avertissements et erreurs (AXIS_LOG_LEVEL=info pour tout voir).
  const logger = opts.logger
    ? {
        level: opts.logLevel ?? 'warn',
        serializers: {
          req: (req: { method?: string; url?: string }) => ({ method: req.method, url: redactUrl(req.url) }),
        },
      }
    : false;
  const app = Fastify({ logger, bodyLimit: 1024 * 1024 });
  await app.register(websocket);

  app.addContentTypeParser(['image/jpeg', 'image/png', 'image/webp'], { parseAs: 'buffer', bodyLimit: MAX_AVATAR }, (_req, body, done) => done(null, body));
  // Documents des salles de classe (PDF, 20 Mo au plus).
  app.addContentTypeParser('application/pdf', { parseAs: 'buffer', bodyLimit: 20 * 1024 * 1024 + 1 }, (_req, body, done) => done(null, body));
  app.addContentTypeParser('application/octet-stream', { parseAs: 'buffer', bodyLimit: maxBlob }, (_req, body, done) => done(null, body));

  app.setErrorHandler((err: any, _req, reply) => {
    if (err instanceof HttpError) return reply.code(err.status).send({ error: err.message });
    if (err.statusCode && err.statusCode < 500) return reply.code(err.statusCode).send({ error: err.message });
    app.log.error(err);
    return reply.code(500).send({ error: 'erreur interne' });
  });

  // ---------- helpers SQL ----------
  const q = {
    userByName: db.prepare('SELECT * FROM users WHERE username = ?'),
    userById: db.prepare('SELECT * FROM users WHERE id = ?'),
    conv: db.prepare('SELECT * FROM conversations WHERE id = ?'),
    member: db.prepare('SELECT role FROM members WHERE conv_id = ? AND user_id = ?'),
    members: db.prepare(`SELECT m.user_id AS id, u.username, u.display_name, u.avatar_ver, m.role, m.joined_at, b.name AS biz_name FROM members m JOIN users u ON u.id = m.user_id
      LEFT JOIN businesses b ON b.user_id = u.id AND b.status = 'active' WHERE m.conv_id = ? ORDER BY m.joined_at`),
    activeBiz: db.prepare("SELECT name FROM businesses WHERE user_id = ? AND status = 'active'"),
    addMember: db.prepare('INSERT OR IGNORE INTO members (conv_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)'),
    removeMember: db.prepare('DELETE FROM members WHERE conv_id = ? AND user_id = ?'),
    enqueue: db.prepare('INSERT INTO queue (recipient_id, payload, created_at) VALUES (?, ?, ?)'),
  };

  const publicUser = (u: UserRow) => {
    const biz = q.activeBiz.get(u.id) as { name: string } | undefined;
    return { id: u.id, username: u.username, identityKey: u.identity_key, encKey: u.enc_key, encSig: u.enc_sig, avatarVer: u.avatar_ver ?? null, business: biz?.name ?? null, displayName: u.display_name ?? null };
  };

  function convView(c: ConvRow, viewerId: string) {
    const members = q.members.all(c.id) as any[];
    const me = members.find((m) => m.id === viewerId);
    return {
      id: c.id, type: c.type, name: c.name, createdBy: c.created_by, createdAt: c.created_at,
      members: members.map((m) => ({ id: m.id, username: m.username, role: m.role, avatarVer: m.avatar_ver ?? null, business: m.biz_name ?? null, displayName: m.display_name ?? null })),
      inviteCode: me?.role === 'admin' ? c.invite_code : undefined,
    };
  }

  function requireMember(convId: string, userId: string): { conv: ConvRow; role: string } {
    const conv = q.conv.get(convId) as ConvRow | undefined;
    const m = conv && (q.member.get(convId, userId) as { role: string } | undefined);
    if (!conv || !m) fail(404, 'conversation introuvable');
    return { conv: conv!, role: m!.role };
  }

  // ---------- temps réel ----------
  const sockets = new Map<string, Set<WebSocket>>();

  // ---------- réveil des appareils hors ligne (aucun contenu n'est transmis à Google) ----------
  // Résultat : 'sent' (Google a accepté), 'no-push' (Firebase non configuré sur le serveur),
  // 'no-device' (aucun téléphone inscrit pour ce compte), 'error' (Google a refusé ou est injoignable).
  type WakeResult = 'sent' | 'no-push' | 'no-device' | 'error';
  const lastWake = new Map<string, number>();
  const pushHealth: { lastOkAt: number | null; lastError: string | null; lastErrorAt: number | null } = { lastOkAt: null, lastError: null, lastErrorAt: null };
  // Version web (iPhone sur l'écran d'accueil, navigateurs) : notifications Web Push signées par ce serveur.
  const vapid = (() => {
    const row = db.prepare("SELECT value FROM settings WHERE key = 'vapid'").get() as { value: string } | undefined;
    if (row) { try { return JSON.parse(row.value) as VapidKeys; } catch { /* clés illisibles : on en refait */ } }
    const k = generateVapidKeys();
    db.prepare("INSERT INTO settings (key, value) VALUES ('vapid', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value").run(JSON.stringify(k));
    return k;
  })();
  // « sub » du jeton VAPID : l'adresse du serveur, retenue quand un navigateur s'abonne (Apple l'exige valide).
  const publicOrigin = () => (db.prepare("SELECT value FROM settings WHERE key = 'publicOrigin'").get() as { value: string } | undefined)?.value ?? 'mailto:admin@axis-free.app';
  const webPush = opts.webPush ?? new WebPushSender(vapid, publicOrigin);

  async function wake(userId: string, type: 'message' | 'call' | 'owner' | 'missed' | 'cotisation', ttlSeconds = 3600): Promise<WakeResult> {
    if (type === 'message') {
      if ((lastWake.get(userId) ?? 0) > now() - 5000) return 'sent'; // un réveil suffit pour une rafale
      lastWake.set(userId, now());
    }
    const all = db.prepare('SELECT token, platform FROM push_tokens WHERE user_id = ?').all(userId) as { token: string; platform: string | null }[];
    // Android passe par Firebase (si configuré) ; la version web par Web Push, toujours disponible.
    const tokens = all.filter((t) => t.platform === 'web' || opts.push);
    if (!tokens.length) return all.length ? 'no-push' : 'no-device';
    let sent = false;
    for (const { token: t, platform } of tokens) {
      const sender = platform === 'web' ? webPush : opts.push!;
      const r = await sender.send(t, { type }, { ttlSeconds });
      if (r === 'invalid') db.prepare('DELETE FROM push_tokens WHERE token = ?').run(t);
      if (r === 'ok') sent = true;
      if (r === 'error') { pushHealth.lastError = sender.lastError ?? 'erreur inconnue'; pushHealth.lastErrorAt = now(); }
    }
    if (sent) { pushHealth.lastOkAt = now(); return 'sent'; }
    return db.prepare('SELECT 1 FROM push_tokens WHERE user_id = ? LIMIT 1').get(userId) ? 'error' : 'no-device';
  }

  // Un téléphone dont l'appli est en arrière-plan peut être « gelé » par Android (ou avoir perdu le réseau)
  // tout en gardant sa connexion ouverte côté serveur : ce qu'on lui envoie se perd sans erreur.
  // On vérifie qu'il répond (ping). S'il ne répond pas, on le réveille aussi par Firebase. On ne coupe pas
  // sa connexion pour autant : un téléphone simplement lent la garde (le battement de cœur coupe les vraies mortes).
  // Heure de la dernière réponse de chaque connexion (pong ou n'importe quel message reçu).
  const lastSeen = new WeakMap<WebSocket, number>();
  // Connexions questionnées par probe() qui n'ont encore rien répondu.
  const unanswered = new WeakSet<WebSocket>();
  const seen = (ws: WebSocket) => { lastSeen.set(ws, Date.now()); unanswered.delete(ws); };
  const probing = new Set<string>();
  const probeMs = opts.probeMs ?? 3000;
  function probe(userId: string, onAsleep: () => void) {
    if (probing.has(userId)) return;
    probing.add(userId);
    const targets = [...(sockets.get(userId) ?? [])];
    for (const ws of targets) {
      unanswered.add(ws);
      try { ws.ping(); } catch { /* déjà fermée */ }
    }
    setTimeout(() => {
      probing.delete(userId);
      if (targets.some((ws) => !unanswered.has(ws) && ws.readyState === ws.OPEN)) return; // il répond : tout est arrivé
      onAsleep();
    }, probeMs).unref?.();
  }

  function deliver(recipientId: string, payload: object, wakeUp = true) {
    const info = q.enqueue.run(recipientId, JSON.stringify(payload), now());
    const frame = JSON.stringify({ type: 'event', qid: Number(info.lastInsertRowid), payload });
    const live = sockets.get(recipientId);
    for (const ws of live ?? []) ws.send(frame);
    if (!wakeUp || (payload as any).kind !== 'message') return;
    // Le message reste en file d'attente jusqu'à l'accusé de réception : rien ne se perd.
    if (!live?.size) void wake(recipientId, 'message');
    else probe(recipientId, () => void wake(recipientId, 'message'));
  }

  // Comptes Business : un changement de badge ou de nom est signalé à l'utilisateur et à ses contacts.
  // Profil modifié (nom affiché, badge Business) : l'utilisateur et ses contacts rechargent leurs discussions.
  const notifyProfileChange = (userId: string) => {
    const ids = (db.prepare('SELECT DISTINCT m2.user_id AS id FROM members m1 JOIN members m2 ON m2.conv_id = m1.conv_id WHERE m1.user_id = ?').all(userId) as { id: string }[]).map((r) => r.id);
    for (const id of new Set([userId, ...ids])) deliver(id, { kind: 'profile', userId, business: true, refresh: true });
  };
  const historyDir = join(opts.dataDir, 'history');
  mkdirSync(historyDir, { recursive: true });
  // Appareils du propriétaire (Espace propriétaire déverrouillé) : prévenus des demandes d'achat, avec sonnerie.
  const ownerAlertUsers = (): string[] => {
    try { return JSON.parse((db.prepare("SELECT value FROM settings WHERE key = 'ownerAlertUsers'").get() as any)?.value ?? '[]'); } catch { return []; }
  };
  const alertOwners = (payload: Record<string, unknown>) => {
    for (const id of ownerAlertUsers()) {
      if (!q.userById.get(id)) continue;
      deliver(id, payload, false);
      if (!sockets.get(id)?.size) void wake(id, 'owner');
    }
  };
  const contactIds = (uid: string) =>
    (db.prepare('SELECT DISTINCT m2.user_id AS id FROM members m1 JOIN members m2 ON m2.conv_id = m1.conv_id WHERE m1.user_id = ? AND m2.user_id <> ?').all(uid, uid) as { id: string }[]).map((r) => r.id);
  const lives = livesModule({
    db, livekit: opts.livekit, isAdmin: (req) => isAdmin(req), fail, alertOwners, fetch: opts.fetch,
    deliver: (id, payload) => deliver(id, payload, false),
    contactsOf: contactIds,
    allUsers: () => (db.prepare('SELECT id FROM users').all() as { id: string }[]).map((r) => r.id),
    displayName: (id) => { const u = q.userById.get(id) as UserRow | undefined; return u?.display_name ?? u?.username ?? ''; },
    exempt: (id) => ownerAlertUsers().includes(id),
  });
  // Salles de classe / conférences louées : un Live réservé aux participants inscrits avec un code d'accès.
  const classrooms = classroomsModule({
    db, dataDir: opts.dataDir, isAdmin: (req) => isAdmin(req), fail, alertOwners, lives,
    deliver: (id, payload) => deliver(id, payload, false),
    displayName: (id) => { const u = q.userById.get(id) as UserRow | undefined; return u?.display_name ?? u?.username ?? ''; },
  });
  const storage = storageModule({ db, historyDir, isAdmin: (req) => isAdmin(req), fail, notify: (id) => deliver(id, { kind: 'storage' }, false), alertOwners,
    exempt: (id) => ownerAlertUsers().includes(id), live: lives, classroom: classrooms });
  // Abonnements entre profils (Suivis, Abonnés, J'aime).
  const follows = followsModule({ db, fail, deliver: (id, payload) => deliver(id, payload, false) });
  const statuses = statusModule({
    db, blobDir, fail,
    verify: (uid, msg, sig) => { const u = q.userById.get(uid) as UserRow | undefined; return !!u && verifyEd25519(u.identity_key, msg, sig); },
    deliver: (id, payload) => deliver(id, payload, false),
    ensureRoom: (id, bytes) => storage.ensureRoom(id, bytes),
    onLike: (owner, delta) => follows.addLike(owner, delta),
  });
  // Statuts expirés (24 h) effacés du serveur, avec leurs photos et vidéos.
  // Ressources du VPS et utilisateurs actifs (Espace propriétaire).
  const resources = resourcesModule({
    db, dataDir: opts.dataDir, dbPath: opts.dbPath, isAdmin: (req) => isAdmin(req), plan: opts.vpsPlan,
    onlineCount: () => [...sockets.values()].filter((s) => s.size > 0).length,
  });
  const purgeTimer = setInterval(() => { try { statuses.purge(); } catch { /* base fermée */ } }, 10 * 60_000);
  purgeTimer.unref();
  const business = businessRoutes({ db, dataDir: opts.dataDir, isAdmin: (req) => isAdmin(req), fail, notifyProfile: notifyProfileChange });
  const store = storeModule({ db, dataDir: opts.dataDir, isAdmin: (req) => isAdmin(req), fail, alertOwners,
    notify: (id, payload) => deliver(id, payload, false) });

  // ---------- envoi d'un message chiffré (direct ou programmé) ----------
  // « silent » : modification ou suppression d'un message, livrée sans réveiller le téléphone.
  // « echo » : l'expéditeur reçoit aussi sa copie (message programmé : il apparaît dans sa discussion à l'heure d'envoi).
  // « skip » : destinataires à ignorer (annonces coupées par le destinataire).
  function sendMessage(userId: string, env: any, opts: { silent?: boolean; echo?: boolean; skip?: Set<string> } = {}) {
    checkEnvelope(userId, env);
    const { conv } = requireMember(env.conv, userId);
    // Espace plein : plus d'envoi (sauf modifications et suppressions) tant qu'une offre n'est pas achetée.
    if (!opts.silent) storage.chargeMessage(userId, env.ct.length);
    const serverTs = now();
    const members = (q.members.all(conv.id) as any[]).map((m) => m.id as string);
    const delivered: string[] = [];
    const base = { v: 1, id: env.id, conv: env.conv, sender: env.sender, eph: env.eph, nonce: env.nonce, ct: env.ct, sig: env.sig };
    for (const rid of members) {
      if (rid === userId) continue;
      const k = env.keys[rid];
      if (!k) continue; // l'expéditeur n'a pas chiffré pour ce membre (liste de membres obsolète)
      if (opts.skip?.has(rid)) continue;
      delivered.push(rid);
      deliver(rid, { kind: 'message', serverTs, envelope: { ...base, keys: { [rid]: k } } }, !opts.silent);
    }
    if (opts.echo && env.keys[userId]) deliver(userId, { kind: 'message', serverTs, envelope: { ...base, keys: { [userId]: env.keys[userId] } } }, false);
    const missing = members.filter((m) => m !== userId && !env.keys[m]);
    return { id: env.id as string, serverTs, delivered: delivered.length, missing };
  }

  /** Enveloppe chiffrée bien formée et signée par son expéditeur (le serveur ne peut pas lire le contenu). */
  function checkEnvelope(userId: string, env: any) {
    if (!env || typeof env !== 'object') fail(400, 'enveloppe manquante');
    if (env.v !== 1 || !ID_RE.test(env.id ?? '') || env.sender !== userId || typeof env.conv !== 'string') fail(400, 'enveloppe invalide');
    for (const f of ['eph', 'nonce', 'ct', 'sig']) if (typeof env[f] !== 'string' || !B64_RE.test(env[f])) fail(400, `champ ${f} invalide`);
    if (!env.keys || typeof env.keys !== 'object') fail(400, 'clés manquantes');
    const sender = q.userById.get(userId) as unknown as UserRow;
    const signed = Buffer.from(`axis-sig-v1|${env.id}|${env.conv}|${env.sender}|${env.eph}|${env.nonce}|${env.ct}`);
    if (!sender || !verifyEd25519(sender.identity_key, signed, env.sig)) fail(400, 'signature du message invalide');
  }

  // Envois programmés (messages et annonces des commerçants), libérés à l'heure prévue.
  const scheduled = scheduledModule({
    db, fail,
    checkMessage: (uid, env) => checkEnvelope(uid, env),
    sendMessage: (uid, env, o) => sendMessage(uid, env, o),
    checkStatus: (uid, env, blob) => { statuses.checkStatus(uid, env, blob); },
    publishStatus: (uid, env, blob) => statuses.publish(uid, env, blob),
    removeBlob: (id) => statuses.removeBlob(id),
    deliver: (id, payload) => deliver(id, payload, false),
  });
  const scheduleTimer = setInterval(() => { try { scheduled.releaseDue(); } catch { /* base fermée */ } }, opts.schedulerMs ?? 15_000);
  scheduleTimer.unref();

  // Cotisations du grin (baptêmes, mariages…) : annonce au groupe, suivi de qui a cotisé, rappels avant le jour J.
  const cotisations = cotisationsModule({
    db, fail,
    notify: (id, payload, wakeUp) => {
      deliver(id, payload, false);
      if (!wakeUp) return;
      if (!sockets.get(id)?.size) void wake(id, 'cotisation');
      else probe(id, () => void wake(id, 'cotisation'));
    },
  });
  const cotisationTimer = setInterval(() => { try { cotisations.remindDue(); } catch { /* base fermée */ } }, opts.schedulerMs ?? 60_000);
  cotisationTimer.unref();

  // Nom affiché : 1 à 40 caractères (lettres de toutes langues, espaces) ; vide = revenir au nom d'utilisateur.
  const setDisplayName = (userId: string, raw: unknown) => {
    const name = String(raw ?? '').replace(/\s+/g, ' ').trim();
    if (name.length > 40) fail(400, 'nom trop long (40 caractères maximum)');
    if (/[<>\u0000-\u001f]/.test(name)) fail(400, 'nom invalide');
    db.prepare('UPDATE users SET display_name = ? WHERE id = ?').run(name || null, userId);
    notifyProfileChange(userId);
    return { displayName: name || null };
  };

  // Appels en cours de sonnerie, par appelé : les signaux de l'appelant sont gardés tant que l'appelé n'a pas
  // confirmé avoir reçu l'invitation (« ringing »). Ils lui sont renvoyés à chaque reconnexion : un appel
  // n'est jamais perdu parce que sa connexion a changé au mauvais moment (l'appli ignore les doublons).
  const CALL_HOLD_MS = 60_000;
  type HeldCall = { from: string; frames: string[]; expires: number; caller: WebSocket; woken: boolean };
  const heldSignals = new Map<string, HeldCall>();
  const notifyCaller = (entry: HeldCall, to: string, type: string, reason?: string) => {
    if (entry.caller.readyState === entry.caller.OPEN) entry.caller.send(JSON.stringify({ type, to, ...(reason ? { reason } : {}) }));
  };
  // Réveil de l'appelé par Firebase : on prévient l'appelant, et on réessaie si Google a échoué.
  function wakeCallee(to: string, entry: HeldCall) {
    if (entry.woken) return;
    entry.woken = true;
    const attempt = async (n: number) => {
      if (heldSignals.get(to) !== entry || entry.expires <= now()) return; // reçu, raccroché ou expiré
      const r = await wake(to, 'call', Math.ceil((entry.expires - now()) / 1000));
      if (heldSignals.get(to) !== entry) return;
      if (r === 'sent') return notifyCaller(entry, to, 'signal-pushed');
      notifyCaller(entry, to, 'signal-offline', r);
      // Google injoignable ou refus passager : nouvel essai dans 10 s (3 fois au plus).
      if (r === 'error' && n < 3) setTimeout(() => void attempt(n + 1), 10_000).unref?.();
    };
    void attempt(0);
  }
  // L'appelant raccroche avant que l'appelé ait vu l'appel : « Appel manqué » chez l'appelé,
  // gardé en file d'attente (il le verra en ouvrant l'appli) et notifié par Firebase si son appli est fermée.
  function missedCall(to: string, from: string) {
    deliver(to, { kind: 'missed-call', from, ts: now() }, false);
    if (!sockets.get(to)?.size) void wake(to, 'missed');
    else probe(to, () => void wake(to, 'missed'));
  }

  // Changement d'une discussion : chaque membre recharge sa liste. Pour un groupe, « targets » et « names »
  // permettent à l'appli d'afficher une ligne comme WhatsApp (« Awa a ajouté Moussa », « Ali a quitté le groupe »).
  function notifyConvChange(convId: string, extraRecipients: string[] = [], action = 'updated', actor?: string, targets: string[] = []) {
    const ids = new Set<string>([...(q.members.all(convId) as any[]).map((m) => m.id), ...extraRecipients]);
    const names: Record<string, string> = {};
    for (const uid of new Set([actor, ...targets].filter(Boolean) as string[])) {
      const u = q.userById.get(uid) as UserRow | undefined;
      if (u) names[uid] = u.display_name || u.username;
    }
    const conv = q.conv.get(convId) as ConvRow | undefined;
    const payload = { kind: 'conv', action, convId, actor, targets, names, groupName: conv?.name ?? null, ts: now(), eid: randomUUID() };
    for (const id of ids) deliver(id, payload);
  }

  /** Retrouve un compte par nom d'utilisateur (majuscules indifférentes), sinon par nom affiché s'il est unique. */
  function findUser(raw: unknown): UserRow | undefined {
    const name = String(raw ?? '').trim().replace(/^@/, '');
    if (!name) return undefined;
    const byName = q.userByName.get(name) as UserRow | undefined;
    if (byName) return byName;
    const rows = db.prepare('SELECT * FROM users WHERE display_name = ? COLLATE NOCASE LIMIT 2').all(name) as unknown as UserRow[];
    return rows.length === 1 ? rows[0] : undefined;
  }

  // ---------- authentification ----------
  async function auth(req: FastifyRequest) {
    const h = req.headers.authorization;
    const t = h?.startsWith('Bearer ') ? h.slice(7) : (req.query as any)?.token;
    if (!t) fail(401, 'non authentifié');
    const row = db.prepare('SELECT user_id FROM sessions WHERE token_hash = ?').get(sha256(t)) as { user_id: string } | undefined;
    if (!row) fail(401, 'session invalide');
    req.userId = row!.user_id;
    resources.touch(row!.user_id);
  }

  function isAdmin(req: FastifyRequest) {
    const h = req.headers.authorization ?? '';
    const given = Buffer.from(h.startsWith('Bearer ') ? h.slice(7) : '');
    const expected = Buffer.from(opts.adminToken);
    return opts.adminToken.length >= 16 && given.length === expected.length && timingSafeEqual(given, expected);
  }

  // En-têtes de sécurité sur toutes les réponses (l'appli web ne peut pas être affichée dans le cadre
  // d'un autre site, et le navigateur ne devine pas le type d'un fichier).
  app.addHook('onSend', async (_req, reply, payload) => {
    reply.header('x-content-type-options', 'nosniff');
    reply.header('x-frame-options', 'DENY');
    reply.header('content-security-policy', "frame-ancestors 'none'");
    reply.header('referrer-policy', 'no-referrer');
    return payload;
  });

  app.get('/health', async () => ({ ok: true }));

  if (opts.webDir && existsSync(join(opts.webDir, 'index.html'))) {
    await app.register(fastifyStatic, {
      root: opts.webDir, prefix: '/', index: ['index.html'], cacheControl: false,
      // Page, code et version.json toujours revalidés : l'iPhone (Safari) reçoit les mises à jour.
      setHeaders: (res, path) => {
        res.header('cache-control', /\.(html|js|json|mjs)$/.test(path) ? 'no-cache' : 'public, max-age=86400');
      },
    });
  }

  // ---------- administration (propriétaire du serveur uniquement) ----------
  app.get('/api/admin/check', async (req, reply) => {
    if (!isAdmin(req)) return reply.code(403).send({ error: 'secret du propriétaire incorrect' });
    return { ok: true };
  });

  app.post('/api/admin/invites', async (req, reply) => {
    if (!isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
    const b = (req.body ?? {}) as { username?: string; note?: string };
    const username = String(b.username ?? '').trim() || null;
    if (username && !USERNAME_RE.test(username)) fail(400, 'nom d’utilisateur invalide (3 à 32 caractères : lettres, chiffres, . _ -)');
    if (username && q.userByName.get(username)) fail(409, 'nom d’utilisateur déjà pris');
    if (username && db.prepare('SELECT 1 FROM invites WHERE used_by IS NULL AND username = ? COLLATE NOCASE').get(username)) fail(409, 'une invitation attend déjà ce nom');
    const note = String(b.note ?? '').trim().slice(0, 80) || null;
    const code = inviteCode();
    db.prepare('INSERT INTO invites (code, created_at, username, note) VALUES (?, ?, ?, ?)').run(code, now(), username, note);
    return { code, username, note };
  });

  app.get('/api/admin/invites', async (req, reply) => {
    if (!isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
    return db.prepare('SELECT i.code, i.username, i.note, i.created_at AS createdAt, u.username AS createdBy FROM invites i LEFT JOIN users u ON u.id = i.created_by WHERE i.used_by IS NULL ORDER BY i.created_at DESC').all();
  });

  app.delete('/api/admin/invites/:code', async (req, reply) => {
    if (!isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
    db.prepare('DELETE FROM invites WHERE code = ? AND used_by IS NULL').run((req.params as any).code);
    return { ok: true };
  });

  // Infos publiques d'une invitation (pour pré-remplir l'inscription depuis un lien).
  app.get('/api/invites/:code', async (req) => {
    const inv = db.prepare('SELECT username, used_by FROM invites WHERE code = ?').get(normalizeCode((req.params as any).code)) as any;
    if (!inv || inv.used_by) fail(404, 'code d’invitation invalide ou déjà utilisé');
    return { valid: true, username: inv.username ?? null };
  });

  app.get('/api/admin/users', async (req, reply) => {
    if (!isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
    const rows = db.prepare('SELECT u.id, u.username, u.display_name AS displayName, u.created_at AS createdAt, (SELECT COUNT(*) FROM push_tokens p WHERE p.user_id = u.id) AS pushDevices FROM users u ORDER BY u.created_at').all() as any[];
    return rows.map((r) => ({ ...r, online: (sockets.get(r.id)?.size ?? 0) > 0, storage: storage.info(r.id) }));
  });

  business.admin(app);
  store.admin(app);
  storage.admin(app);
  lives.admin(app);
  classrooms.admin(app);
  resources.admin(app);

  // État du serveur pour le propriétaire : Firebase, relais d'appel.
  app.get('/api/admin/status', async (req, reply) => {
    if (!isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
    return { push: !!opts.push, pushConfigError: opts.pushConfigError ?? null, pushHealth, live: !!opts.livekit, turn: !!opts.turnSecret && (opts.turnUrls ?? []).length + (opts.stunUrls ?? []).filter((u) => /^turns?:/i.test(u)).length > 0 };
  });

  app.put('/api/admin/users/:id/name', async (req, reply) => {
    if (!isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
    const { id } = req.params as { id: string };
    if (!q.userById.get(id)) fail(404, 'utilisateur inconnu');
    return setDisplayName(id, (req.body as any)?.name);
  });

  // Suppression définitive d'un compte (par le propriétaire, ou par l'utilisateur lui-même : exigé par Google Play).
  // Les discussions qu'il a créées passent à un autre membre ; celles où il était seul disparaissent.
  const deleteUser = (id: string) => {
    const blobs = db.prepare('SELECT id FROM blobs WHERE owner_id = ?').all(id) as { id: string }[];
    db.exec('BEGIN');
    try {
      db.prepare('UPDATE invites SET used_by = NULL WHERE used_by = ?').run(id);
      const convs = db.prepare('SELECT id FROM conversations WHERE created_by = ?').all(id) as { id: string }[];
      for (const c of convs) {
        const heir = db.prepare('SELECT user_id FROM members WHERE conv_id = ? AND user_id != ? ORDER BY joined_at LIMIT 1').get(c.id, id) as { user_id: string } | undefined;
        if (heir) db.prepare('UPDATE conversations SET created_by = ? WHERE id = ?').run(heir.user_id, c.id);
        else db.prepare('DELETE FROM conversations WHERE id = ?').run(c.id);
      }
      db.prepare('DELETE FROM users WHERE id = ?').run(id);
      db.exec('COMMIT');
    } catch (e) {
      db.exec('ROLLBACK');
      throw e;
    }
    if (ID_RE.test(id)) {
      rmSync(join(avatarDir, id), { force: true });
      rmSync(join(avatarDir, id + '.type'), { force: true });
      rmSync(join(historyDir, id), { force: true });
    }
    for (const b of blobs) if (ID_RE.test(b.id)) rmSync(join(blobDir, b.id), { force: true });
    for (const ws of sockets.get(id) ?? []) ws.close();
    sockets.delete(id);
  };

  app.delete('/api/admin/users/:id', async (req, reply) => {
    if (!isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
    const { id } = req.params as { id: string };
    deleteUser(id);
    return { ok: true };
  });

  // ---------- inscription et connexion ----------
  const registrationOpen = () => (db.prepare("SELECT value FROM settings WHERE key = 'openRegistration'").get() as { value: string } | undefined)?.value === '1';
  app.get('/api/registration', async () => ({ open: registrationOpen() }));

  app.post('/api/register', async (req) => {
    const b = (req.body ?? {}) as Record<string, string>;
    if (!USERNAME_RE.test(b.username ?? '')) fail(400, 'nom d’utilisateur invalide (3 à 32 caractères : lettres, chiffres, . _ -)');
    if (!b64Raw(b.identityKey, 32) || !b64Raw(b.encKey, 32)) fail(400, 'clés publiques invalides');
    const encKey = b64Raw(b.encKey, 32)!;
    if (!verifyEd25519(b.identityKey, Buffer.concat([Buffer.from(ENC_KEY_CONTEXT), encKey]), b.encSig)) fail(400, 'signature de la clé de chiffrement invalide');

    let code = String(b.invite ?? '').trim();
    // Inscriptions libres (interrupteur du propriétaire) : le code devient facultatif.
    const open = !code && registrationOpen();
    let invite = open ? { used_by: null, username: null, created_by: null }
      : db.prepare('SELECT used_by, username, created_by FROM invites WHERE code = ?').get(code) as { used_by: string | null; username: string | null; created_by: string | null } | undefined;
    if (!invite) { code = normalizeCode(code); invite = db.prepare('SELECT used_by, username, created_by FROM invites WHERE code = ?').get(code) as any; }
    if (!invite || invite.used_by) fail(403, 'code d’invitation invalide ou déjà utilisé');
    if (invite!.username && invite!.username.toLowerCase() !== b.username.toLowerCase()) fail(403, `cette invitation est réservée au nom « ${invite!.username} »`);
    if (q.userByName.get(b.username)) fail(409, 'nom d’utilisateur déjà pris');
    const phoneHash = b.phoneHash ? String(b.phoneHash) : null;
    if (phoneHash && !HASH_RE.test(phoneHash)) fail(400, 'numéro de téléphone invalide');
    if (phoneHash && db.prepare('SELECT 1 FROM users WHERE phone_hash = ?').get(phoneHash)) fail(409, 'ce numéro est déjà utilisé par un autre compte');

    const id = randomUUID();
    db.exec('BEGIN');
    try {
      db.prepare('INSERT INTO users (id, username, identity_key, enc_key, enc_sig, created_at, phone_hash) VALUES (?, ?, ?, ?, ?, ?, ?)')
        .run(id, b.username, b.identityKey, b.encKey, b.encSig, now(), phoneHash);
      if (!open) db.prepare('UPDATE invites SET used_by = ?, used_at = ? WHERE code = ?').run(id, now(), code);
      // Invité par un membre : la discussion avec lui est créée d'office.
      const inviter = invite!.created_by ? q.userById.get(invite!.created_by) as UserRow | undefined : undefined;
      if (inviter) {
        const cid = randomUUID();
        db.prepare('INSERT INTO conversations (id, type, direct_key, created_by, created_at) VALUES (?, ?, ?, ?, ?)').run(cid, 'direct', [id, inviter.id].sort().join(':'), id, now());
        q.addMember.run(cid, id, 'member', now());
        q.addMember.run(cid, inviter.id, 'member', now());
        db.exec('COMMIT');
        notifyConvChange(cid, [], 'created', id);
        return { id, username: b.username };
      }
      db.exec('COMMIT');
    } catch (e) { db.exec('ROLLBACK'); throw e; }
    return { id, username: b.username };
  });

  // ---------- reconnexion avec la sauvegarde chiffrée des clés ----------
  // La sauvegarde est chiffrée sur l'appareil avec une clé tirée du mot de passe (PBKDF2).
  // Une seconde clé tirée du même mot de passe (« auth ») prouve qu'on le connaît : le serveur
  // n'en garde que l'empreinte et bloque après 10 essais ratés, pour empêcher de deviner en ligne.
  const backupFailures = new Map<string, { count: number; until: number }>();
  // Recherche de contacts par numéro : numéros différents cherchés aujourd'hui, par compte.
  const LOOKUP_PER_DAY = 10_000;
  const lookupQuota = new Map<string, { day: number; seen: Set<string> }>();
  // Connexion avec le nom d'utilisateur ou le numéro de téléphone (son empreinte, comme à l'inscription).
  const accountFor = (b: { username?: unknown; phoneHash?: unknown }) => {
    const h = String(b.phoneHash ?? '');
    if (h) {
      if (!HASH_RE.test(h)) fail(400, 'numéro de téléphone invalide');
      return db.prepare('SELECT * FROM users WHERE phone_hash = ?').get(h) as UserRow | undefined;
    }
    return q.userByName.get(String(b.username ?? '')) as UserRow | undefined;
  };
  app.post('/api/backup/params', async (req) => {
    const b = (req.body ?? {}) as { username?: string; phoneHash?: string };
    const u = accountFor(b);
    if (!u) fail(404, b.phoneHash ? 'aucun compte avec ce numéro : vérifie-le, ou crée un compte' : 'aucun compte avec ce nom');
    if (!u!.backup) fail(404, 'aucune sauvegarde pour ce compte : il ne peut être récupéré que sur l’appareil où il a été créé');
    const bk = JSON.parse(u!.backup!);
    // Pas de nom d'utilisateur ici : sinon n'importe qui retrouverait le compte d'un numéro de téléphone
    // sans connaître le mot de passe. Le nom est donné par /api/backup/fetch, après le bon mot de passe.
    return { salt: bk.salt, iter: bk.iter, kdf: bk.kdf };
  });

  app.post('/api/backup/fetch', async (req) => {
    const b = (req.body ?? {}) as { username?: string; phoneHash?: string; auth?: string };
    const u = accountFor(b);
    if (!u || !u.backup) fail(404, 'aucune sauvegarde pour ce compte');
    const key = u!.id;
    const f = backupFailures.get(key);
    if (f && f.count >= 10 && f.until > now()) fail(429, 'trop d’essais : réessaie dans 15 minutes');
    const bk = JSON.parse(u!.backup!);
    const given = Buffer.from(sha256(String(b.auth ?? '')));
    const expected = Buffer.from(bk.authHash);
    if (given.length !== expected.length || !timingSafeEqual(given, expected)) {
      const c = f && f.until > now() ? f.count + 1 : 1;
      backupFailures.set(key, { count: c, until: now() + 15 * 60_000 });
      fail(401, 'mot de passe incorrect');
    }
    backupFailures.delete(key);
    return { userId: u!.id, username: u!.username, kdf: bk.kdf, salt: bk.salt, iter: bk.iter, nonce: bk.nonce, ct: bk.ct };
  });

  app.post('/api/auth/challenge', async (req) => {
    const { username } = (req.body ?? {}) as { username?: string };
    if (!username || !q.userByName.get(username)) fail(404, 'utilisateur inconnu');
    db.prepare('DELETE FROM challenges WHERE expires_at < ?').run(now());
    // Pas plus de 20 défis en attente par compte (sinon on pourrait remplir la base en boucle).
    if ((db.prepare('SELECT COUNT(*) AS n FROM challenges WHERE username = ?').get(username!) as { n: number }).n >= 20) fail(429, 'trop d’essais : réessaie dans 2 minutes');
    const nonce = token(24);
    db.prepare('INSERT INTO challenges (nonce, username, expires_at) VALUES (?, ?, ?)').run(nonce, username!, now() + 120_000);
    return { nonce };
  });

  app.post('/api/auth/login', async (req) => {
    const { username, nonce, signature } = (req.body ?? {}) as Record<string, string>;
    const ch = db.prepare('SELECT * FROM challenges WHERE nonce = ?').get(nonce ?? '') as any;
    if (!ch || ch.expires_at < now() || ch.username.toLowerCase() !== String(username).toLowerCase()) fail(401, 'défi expiré ou invalide');
    db.prepare('DELETE FROM challenges WHERE nonce = ?').run(nonce);
    const user = q.userByName.get(username) as UserRow | undefined;
    if (!user || !verifyEd25519(user.identity_key, Buffer.from(LOGIN_CONTEXT + nonce), signature)) fail(401, 'signature invalide');
    const t = token();
    db.prepare('INSERT INTO sessions (token_hash, user_id, created_at) VALUES (?, ?, ?)').run(sha256(t), user!.id, now());
    return { token: t, user: publicUser(user!) };
  });

  // ---------- routes authentifiées ----------
  app.register(async (api) => {
    api.addHook('preHandler', auth);
    business.user(api);
    store.user(api);
    storage.user(api);
    lives.user(api);
    classrooms.user(api);
    statuses.routes(api);
    scheduled.routes(api);
    cotisations.routes(api);
    follows.routes(api);

    api.get('/api/me', async (req) => {
      const u = q.userById.get(req.userId!) as unknown as UserRow;
      return { ...publicUser(u), hasBackup: !!u.backup, hasPhone: !!u.phone_hash };
    });

    api.put('/api/me/name', async (req) => setDisplayName(req.userId!, (req.body as any)?.name));

    // Cet appareil a déverrouillé l'Espace propriétaire : il reçoit les demandes d'achat (notification + sonnerie).
    api.put('/api/me/owner-alerts', async (req) => {
      const b = (req.body ?? {}) as { secret?: string; on?: boolean };
      const given = Buffer.from(String(b.secret ?? ''));
      const expected = Buffer.from(opts.adminToken);
      const ok = opts.adminToken.length >= 16 && given.length === expected.length && timingSafeEqual(given, expected);
      if (!ok) fail(403, 'secret du propriétaire incorrect');
      const set = new Set(ownerAlertUsers().filter((id) => q.userById.get(id)));
      if (b.on === false) set.delete(req.userId!); else set.add(req.userId!);
      db.prepare("INSERT INTO settings (key, value) VALUES ('ownerAlertUsers', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value").run(JSON.stringify([...set]));
      return { ok: true, on: set.has(req.userId!) };
    });

    api.put('/api/me/backup', async (req) => {
      const b = (req.body ?? {}) as Record<string, unknown>;
      const ok = b.kdf === 'pbkdf2-sha256' && Number.isInteger(b.iter) && (b.iter as number) >= 100_000 && (b.iter as number) <= 5_000_000
        && typeof b.salt === 'string' && typeof b.nonce === 'string' && typeof b.ct === 'string' && typeof b.auth === 'string'
        && (b.ct as string).length < 4096 && (b.auth as string).length >= 32;
      if (!ok) fail(400, 'sauvegarde invalide');
      const backup = { kdf: b.kdf, iter: b.iter, salt: b.salt, nonce: b.nonce, ct: b.ct, authHash: sha256(b.auth as string) };
      db.prepare('UPDATE users SET backup = ? WHERE id = ?').run(JSON.stringify(backup), req.userId!);
      return { ok: true };
    });

    api.delete('/api/me/backup', async (req) => {
      db.prepare('UPDATE users SET backup = NULL WHERE id = ?').run(req.userId!);
      return { ok: true };
    });

    // ----- numéro de téléphone (empreinte seulement) et recherche de contacts -----
    // Un membre invite un proche (ex. depuis son répertoire). Limité pour éviter les abus ;
    // le propriétaire peut désactiver avec AXIS_MEMBER_INVITES=0.
    api.post('/api/invites', async (req) => {
      const perDay = opts.memberInvitesPerDay ?? 20;
      if (perDay <= 0) fail(403, 'seul le propriétaire du serveur peut inviter de nouvelles personnes');
      const n = (db.prepare('SELECT COUNT(*) AS n FROM invites WHERE created_by = ? AND created_at > ?').get(req.userId!, now() - 86_400_000) as any).n;
      if (n >= perDay) fail(429, `limite atteinte : ${perDay} invitations par jour`);
      const note = String((req.body as any)?.note ?? '').trim().slice(0, 80) || null;
      const code = inviteCode();
      db.prepare('INSERT INTO invites (code, created_at, note, created_by) VALUES (?, ?, ?, ?)').run(code, now(), note, req.userId!);
      return { code };
    });

    api.put('/api/me/phone', async (req) => {
      const h = (req.body as any)?.phoneHash ?? null;
      if (h !== null && !HASH_RE.test(String(h))) fail(400, 'numéro de téléphone invalide');
      if (h && db.prepare('SELECT 1 FROM users WHERE phone_hash = ? AND id <> ?').get(h, req.userId!)) fail(409, 'ce numéro est déjà utilisé par un autre compte');
      db.prepare('UPDATE users SET phone_hash = ? WHERE id = ?').run(h, req.userId!);
      return { ok: true };
    });

    api.post('/api/users/lookup', async (req) => {
      const hashes = ((req.body as any)?.hashes ?? []) as unknown[];
      if (!Array.isArray(hashes) || hashes.length > 5000) fail(400, 'liste invalide (5000 numéros maximum)');
      const wanted = new Set(hashes.filter((x) => typeof x === 'string' && HASH_RE.test(x)) as string[]);
      // Les numéros n'ont que quelques millions de valeurs possibles : sans limite, quelqu'un pourrait les essayer
      // tous et retrouver le numéro de chaque compte. Limite : LOOKUP_PER_DAY numéros différents par jour et par compte
      // (un répertoire normal en a beaucoup moins ; les recherches répétées des mêmes numéros ne comptent pas).
      const day = Math.floor(now() / 86_400_000);
      let quota = lookupQuota.get(req.userId!);
      if (!quota || quota.day !== day) { quota = { day, seen: new Set() }; lookupQuota.set(req.userId!, quota); }
      const fresh = [...wanted].filter((h) => !quota!.seen.has(h));
      if (quota.seen.size + fresh.length > LOOKUP_PER_DAY) fail(429, 'trop de numéros recherchés aujourd’hui : réessaie demain');
      for (const h of fresh) quota.seen.add(h);
      const stmt = db.prepare('SELECT id, username, display_name, avatar_ver FROM users WHERE phone_hash = ?');
      const out: object[] = [];
      for (const h of wanted) {
        const u = stmt.get(h) as any;
        if (u && u.id !== req.userId) out.push({ hash: h, id: u.id, username: u.username, displayName: u.display_name ?? null, avatarVer: u.avatar_ver ?? null });
      }
      return out;
    });

    // Serveurs ICE pour les appels : identifiants TURN temporaires (24 h), format REST de coturn.
    api.get('/api/turn', async (req) => {
      const iceServers: object[] = [];
      // Tolère une configuration mélangée : seules les URL stun: vont sans identifiants,
      // toute URL turn: reçoit des identifiants (sinon les navigateurs refusent l'appel).
      const all = [...(opts.stunUrls ?? []), ...(opts.turnUrls ?? [])];
      const stun = [...new Set(all.filter((u) => /^stuns?:/i.test(u)))];
      const turn = [...new Set(all.filter((u) => /^turns?:/i.test(u)))];
      if (stun.length) iceServers.push({ urls: stun });
      if (opts.turnSecret && turn.length) {
        const username = `${Math.floor(Date.now() / 1000) + 24 * 3600}:${req.userId}`;
        const credential = createHmac('sha1', opts.turnSecret).update(username).digest('base64');
        iceServers.push({ urls: turn, username, credential });
      }
      return { iceServers };
    });

    api.put('/api/me/push', async (req) => {
      const b = (req.body ?? {}) as { token?: string; platform?: string };
      const t = String(b.token ?? '');
      if (t.length < 20 || t.length > 4096) fail(400, 'jeton de notification invalide');
      if (b.platform === 'web') {
        if (!parseSubscription(t)) fail(400, 'abonnement de notification invalide');
        const origin = String(req.headers.origin ?? '');
        if (/^https:\/\/[^/\s]+$/.test(origin)) {
          db.prepare("INSERT INTO settings (key, value) VALUES ('publicOrigin', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value").run(origin);
        }
      }
      const session = sha256(req.headers.authorization!.slice(7));
      db.prepare('INSERT INTO push_tokens (token, user_id, session_hash, platform, updated_at) VALUES (?, ?, ?, ?, ?) ON CONFLICT(token) DO UPDATE SET user_id = excluded.user_id, session_hash = excluded.session_hash, platform = excluded.platform, updated_at = excluded.updated_at')
        .run(t, req.userId!, session, String(b.platform ?? '').slice(0, 16), now());
      return { ok: true, enabled: b.platform === 'web' || !!opts.push };
    });

    // Clé publique pour l'abonnement aux notifications de la version web.
    api.get('/api/push/web-key', async () => ({ publicKey: vapid.publicKey }));

    api.post('/api/auth/logout', async (req) => {
      const t = req.headers.authorization!.slice(7);
      db.prepare('DELETE FROM push_tokens WHERE session_hash = ?').run(sha256(t));
      db.prepare('DELETE FROM sessions WHERE token_hash = ?').run(sha256(t));
      return { ok: true };
    });

    api.get('/api/users/:username', async (req) => {
      const u = q.userByName.get((req.params as any).username) as UserRow | undefined;
      if (!u) fail(404, 'utilisateur inconnu');
      return publicUser(u!);
    });

    api.get('/api/users/id/:id', async (req) => {
      const u = q.userById.get((req.params as any).id) as UserRow | undefined;
      if (!u) fail(404, 'utilisateur inconnu');
      return publicUser(u!);
    });

    // ----- conversations et groupes -----
    api.get('/api/conversations', async (req) => {
      const rows = db.prepare('SELECT c.* FROM conversations c JOIN members m ON m.conv_id = c.id WHERE m.user_id = ? ORDER BY c.created_at').all(req.userId!) as unknown as ConvRow[];
      return rows.map((c) => convView(c, req.userId!));
    });

    api.get('/api/conversations/:id', async (req) => convView(requireMember((req.params as any).id, req.userId!).conv, req.userId!));

    api.post('/api/conversations', async (req) => {
      const me = req.userId!;
      const b = (req.body ?? {}) as { type?: string; peer?: string; name?: string; members?: string[] };
      if (b.type === 'direct') {
        const peer = q.userByName.get(b.peer ?? '') as UserRow | undefined;
        if (!peer || peer.id === me) fail(400, 'destinataire invalide');
        const key = [me, peer!.id].sort().join(':');
        const existing = db.prepare('SELECT * FROM conversations WHERE direct_key = ?').get(key) as ConvRow | undefined;
        if (existing) return convView(existing, me);
        const id = randomUUID();
        db.prepare('INSERT INTO conversations (id, type, direct_key, created_by, created_at) VALUES (?, ?, ?, ?, ?)').run(id, 'direct', key, me, now());
        q.addMember.run(id, me, 'member', now());
        q.addMember.run(id, peer!.id, 'member', now());
        notifyConvChange(id, [], 'created', me);
        return convView(q.conv.get(id) as unknown as ConvRow, me);
      }
      if (b.type === 'group') {
        const name = String(b.name ?? '').trim();
        if (!name || name.length > 64) fail(400, 'nom de groupe requis (64 caractères max)');
        const others = (b.members ?? []).map((n) => findUser(n));
        if (others.some((u) => !u)) fail(400, 'un des membres est inconnu');
        const id = randomUUID();
        db.prepare('INSERT INTO conversations (id, type, name, invite_code, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?)').run(id, 'group', name, token(9), me, now());
        q.addMember.run(id, me, 'admin', now());
        for (const u of others) if (u!.id !== me) q.addMember.run(id, u!.id, 'member', now());
        notifyConvChange(id, [], 'created', me, others.map((u) => u!.id).filter((x) => x !== me));
        return convView(q.conv.get(id) as unknown as ConvRow, me);
      }
      return fail(400, 'type de conversation invalide');
    });

    // Ajout d'un ou plusieurs membres (nom d'utilisateur ou nom affiché) par un administrateur du groupe.
    api.post('/api/conversations/:id/members', async (req) => {
      const { conv, role } = requireMember((req.params as any).id, req.userId!);
      if (conv.type !== 'group' || role !== 'admin') fail(403, 'seul un administrateur du groupe peut ajouter des membres');
      const b = (req.body ?? {}) as { username?: string; usernames?: string[]; userIds?: string[] };
      const wanted: UserRow[] = [];
      for (const n of [...(b.username ? [b.username] : []), ...(Array.isArray(b.usernames) ? b.usernames : [])]) {
        const u = findUser(n);
        if (!u) fail(404, `utilisateur inconnu : « ${String(n).trim()} ». Vérifie son nom d’utilisateur (Outils > Mon profil).`);
        wanted.push(u!);
      }
      for (const id of Array.isArray(b.userIds) ? b.userIds : []) {
        const u = q.userById.get(String(id)) as UserRow | undefined;
        if (!u) fail(404, 'utilisateur inconnu');
        wanted.push(u!);
      }
      if (!wanted.length) fail(400, 'choisis au moins une personne à ajouter');
      const added: string[] = [];
      for (const u of wanted) {
        if (added.includes(u.id) || q.member.get(conv.id, u.id)) continue;
        q.addMember.run(conv.id, u.id, 'member', now());
        added.push(u.id);
      }
      if (!added.length) fail(409, wanted.length === 1 ? `${wanted[0].display_name || wanted[0].username} est déjà dans le groupe` : 'ces personnes sont déjà dans le groupe');
      notifyConvChange(conv.id, [], 'member_added', req.userId, added);
      return convView(conv, req.userId!);
    });

    api.delete('/api/conversations/:id/members/:userId', async (req) => {
      const { id, userId } = req.params as { id: string; userId: string };
      const { conv, role } = requireMember(id, req.userId!);
      if (conv.type !== 'group' || role !== 'admin') fail(403, 'seul un administrateur du groupe peut retirer des membres');
      if (!q.member.get(id, userId)) fail(404, 'cette personne n’est plus dans le groupe');
      q.removeMember.run(id, userId);
      notifyConvChange(id, [userId], 'member_removed', req.userId, [userId]);
      return convView(conv, req.userId!);
    });

    api.post('/api/conversations/:id/invite/reset', async (req) => {
      const { conv, role } = requireMember((req.params as any).id, req.userId!);
      if (conv.type !== 'group' || role !== 'admin') fail(403, 'réservé aux administrateurs du groupe');
      db.prepare('UPDATE conversations SET invite_code = ? WHERE id = ?').run(token(9), conv.id);
      return convView(q.conv.get(conv.id) as unknown as ConvRow, req.userId!);
    });

    api.post('/api/conversations/join', async (req) => {
      // Code seul ou message d'invitation collé en entier : on garde le code.
      const raw = String((req.body as any)?.code ?? '').trim();
      const code = /(?:code[^:]*:|group=)\s*([A-Za-z0-9_-]{6,32})/i.exec(raw)?.[1] ?? raw;
      const conv = db.prepare("SELECT * FROM conversations WHERE invite_code = ? AND type = 'group'").get(code) as ConvRow | undefined;
      if (!code || !conv) fail(404, 'code d’invitation invalide ou remplacé par un nouveau code');
      if (!q.member.get(conv!.id, req.userId!)) {
        q.addMember.run(conv!.id, req.userId!, 'member', now());
        notifyConvChange(conv!.id, [], 'member_joined', req.userId, [req.userId!]);
      }
      return convView(conv!, req.userId!);
    });

    api.post('/api/conversations/:id/leave', async (req) => {
      const { conv, role } = requireMember((req.params as any).id, req.userId!);
      if (conv.type !== 'group') fail(400, 'on ne peut pas quitter une discussion privée');
      q.removeMember.run(conv.id, req.userId!);
      const rest = q.members.all(conv.id) as any[];
      if (rest.length === 0) {
        db.prepare('DELETE FROM conversations WHERE id = ?').run(conv.id);
      } else if (role === 'admin' && !rest.some((m) => m.role === 'admin')) {
        db.prepare("UPDATE members SET role = 'admin' WHERE conv_id = ? AND user_id = ?").run(conv.id, rest[0].id);
      }
      if (rest.length) notifyConvChange(conv.id, [req.userId!], 'member_left', req.userId, [req.userId!]);
      return { ok: true };
    });

    // ----- messages chiffrés -----
    api.post('/api/messages', async (req) => sendMessage(req.userId!, (req.body as any)?.envelope, { silent: (req.body as any)?.silent === true }));

    api.get('/api/events', async (req) => {
      const rows = db.prepare('SELECT id, payload FROM queue WHERE recipient_id = ? ORDER BY id LIMIT 500').all(req.userId!) as any[];
      return rows.map((r) => ({ qid: r.id, payload: JSON.parse(r.payload) }));
    });

    api.post('/api/events/ack', async (req) => {
      const ids = ((req.body as any)?.ids ?? []).filter((n: unknown) => Number.isInteger(n));
      const del = db.prepare('DELETE FROM queue WHERE id = ? AND recipient_id = ?');
      for (const id of ids) del.run(id, req.userId!);
      return { ok: true };
    });

    // ----- photo de profil (visible par les utilisateurs connectés de ce serveur) -----
    const contactsOf = (uid: string) =>
      (db.prepare('SELECT DISTINCT m2.user_id AS id FROM members m1 JOIN members m2 ON m2.conv_id = m1.conv_id WHERE m1.user_id = ?').all(uid) as { id: string }[]).map((r) => r.id);
    const setAvatar = (uid: string, ver: number | null) => {
      db.prepare('UPDATE users SET avatar_ver = ? WHERE id = ?').run(ver, uid);
      for (const id of new Set([uid, ...contactsOf(uid)])) deliver(id, { kind: 'profile', userId: uid, avatarVer: ver });
    };

    api.put('/api/me/avatar', async (req) => {
      const body = req.body as Buffer;
      const type = String(req.headers['content-type'] ?? '');
      const magicOk = Buffer.isBuffer(body) && (
        (type === 'image/png' && body.subarray(0, 4).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47]))) ||
        (type === 'image/jpeg' && body[0] === 0xff && body[1] === 0xd8) ||
        (type === 'image/webp' && body.subarray(8, 12).toString('latin1') === 'WEBP'));
      if (!magicOk) fail(400, 'image PNG, JPEG ou WebP attendue');
      writeFileSync(join(avatarDir, req.userId!), body);
      writeFileSync(join(avatarDir, req.userId! + '.type'), type);
      const ver = now();
      setAvatar(req.userId!, ver);
      return { avatarVer: ver };
    });

    api.delete('/api/me/avatar', async (req) => {
      rmSync(join(avatarDir, req.userId!), { force: true });
      rmSync(join(avatarDir, req.userId! + '.type'), { force: true });
      setAvatar(req.userId!, null);
      return { ok: true };
    });

    api.get('/api/users/id/:id/avatar', async (req, reply: FastifyReply) => {
      const { id } = req.params as { id: string };
      const path = join(avatarDir, id);
      if (!ID_RE.test(id) || !existsSync(path)) fail(404, 'pas de photo');
      const typePath = path + '.type';
      reply.header('content-type', existsSync(typePath) ? readFileSync(typePath, 'utf8') : 'image/png')
        .header('cache-control', 'private, max-age=86400');
      return reply.send(readFileSync(path));
    });

    // ----- sauvegarde des discussions, chiffrée sur l'appareil (le serveur ne peut pas la lire) -----
    api.put('/api/me/history', async (req) => {
      const body = req.body as Buffer;
      if (!Buffer.isBuffer(body) || body.length < 32 || body.subarray(0, 4).toString('latin1') !== 'AXH1') fail(400, 'sauvegarde chiffrée attendue');
      const path = join(historyDir, req.userId!);
      storage.ensureRoom(req.userId!, body.length, existsSync(path) ? statSync(path).size : 0);
      writeFileSync(join(historyDir, req.userId!), body);
      return { size: body.length, updatedAt: now() };
    });
    api.get('/api/me/history/info', async (req) => {
      const path = join(historyDir, req.userId!);
      if (!existsSync(path)) return { exists: false };
      const st = statSync(path);
      return { exists: true, size: st.size, updatedAt: Math.round(st.mtimeMs) };
    });
    api.get('/api/me/history', async (req, reply: FastifyReply) => {
      const path = join(historyDir, req.userId!);
      if (!existsSync(path)) fail(404, 'aucune sauvegarde');
      reply.header('content-type', 'application/octet-stream');
      return reply.send(readFileSync(path));
    });
    api.delete('/api/me', async (req) => {
      deleteUser(req.userId!);
      return { ok: true };
    });
    api.delete('/api/me/history', async (req) => {
      rmSync(join(historyDir, req.userId!), { force: true });
      return { ok: true };
    });

    // ----- pièces jointes chiffrées (photos, vidéos, documents, vocaux) -----
    api.post('/api/blobs', async (req) => {
      const body = req.body as Buffer;
      if (!Buffer.isBuffer(body) || body.length === 0) fail(400, 'contenu binaire attendu (application/octet-stream)');
      // Tout fichier envoyé (photo, vidéo, vocal, document, import WhatsApp) compte dans l'espace de stockage.
      const kind = req.headers['x-axis-purpose'] === 'import' ? 'import' : 'msg';
      storage.ensureRoom(req.userId!, body.length);
      const id = randomUUID();
      writeFileSync(join(blobDir, id), body);
      db.prepare('INSERT INTO blobs (id, owner_id, size, created_at, kind) VALUES (?, ?, ?, ?, ?)').run(id, req.userId!, body.length, now(), kind);
      return { id, size: body.length };
    });

    api.get('/api/blobs/:id', async (req, reply: FastifyReply) => {
      const { id } = req.params as { id: string };
      const path = join(blobDir, id);
      if (!ID_RE.test(id) || !existsSync(path)) fail(404, 'fichier introuvable');
      reply.header('content-type', 'application/octet-stream').header('content-length', statSync(path).size);
      return reply.send(createReadStream(path));
    });

    // ----- WebSocket : livraison instantanée + signalisation des appels -----
    api.get('/api/ws', { websocket: true }, (socket: WebSocket, req) => {
      const uid = req.userId!;
      if (!sockets.has(uid)) sockets.set(uid, new Set());
      sockets.get(uid)!.add(socket);
      lastSeen.set(socket, Date.now());
      socket.on('pong', () => seen(socket));

      const pending = db.prepare('SELECT id, payload FROM queue WHERE recipient_id = ? ORDER BY id').all(uid) as any[];
      for (const r of pending) socket.send(JSON.stringify({ type: 'event', qid: r.id, payload: JSON.parse(r.payload) }));
      const held = heldSignals.get(uid);
      if (held) {
        if (held.expires > now()) for (const f of held.frames) socket.send(f);
        else heldSignals.delete(uid);
      }

      socket.on('message', (raw) => {
        seen(socket);
        let msg: any;
        try { msg = JSON.parse(String(raw)); } catch { return; }
        if (msg.type === 'ack' && Array.isArray(msg.ids)) {
          const del = db.prepare('DELETE FROM queue WHERE id = ? AND recipient_id = ?');
          for (const id of msg.ids) if (Number.isInteger(id)) del.run(id, uid);
        } else if (msg.type === 'signal' && typeof msg.to === 'string') {
          // Relais de signalisation WebRTC (phase 3). Le contenu SDP est chiffré par les clients.
          const shared = db.prepare('SELECT 1 FROM members a JOIN members b ON a.conv_id = b.conv_id WHERE a.user_id = ? AND b.user_id = ? LIMIT 1').get(uid, msg.to);
          if (!shared) return;
          // L'appelé répond (décroche, refuse, occupé) : il a bien reçu l'appel.
          if (heldSignals.get(uid)?.from === msg.to) heldSignals.delete(uid);
          const targets = sockets.get(msg.to) ?? new Set();
          const frame = JSON.stringify({ type: 'signal', from: uid, data: msg.data });
          for (const ws of targets) ws.send(frame);
          let held = heldSignals.get(msg.to);
          const holding = !!held && held.from === uid && held.expires > now();
          // Les anciennes versions de l'appli n'indiquent pas « ring » : leur premier signal est l'invitation.
          if (msg.ring === true || (msg.ring === undefined && targets.size === 0 && !holding)) {
            // Nouvel appel : gardé jusqu'à ce que son téléphone confirme l'avoir reçu.
            held = { from: uid, frames: [frame], expires: now() + CALL_HOLD_MS, caller: socket, woken: false };
            heldSignals.set(msg.to, held);
            const entry = held;
            if (targets.size > 0) probe(msg.to, () => wakeCallee(msg.to, entry));
            else wakeCallee(msg.to, entry);
            return;
          }
          if (held && holding) {
            if (msg.end === true) {
              // Raccroché avant que son téléphone ait confirmé l'appel : appel manqué.
              heldSignals.delete(msg.to);
              missedCall(msg.to, uid);
            } else if (held.frames.length < 200) {
              held.frames.push(frame);
            }
            return;
          }
          if (targets.size === 0 && msg.ring === false) socket.send(JSON.stringify({ type: 'signal-offline', to: msg.to }));
        } else if (msg.type === 'ringing' && typeof msg.to === 'string') {
          // L'appelé a reçu l'invitation et son téléphone sonne : on arrête de la garder, l'appelant le sait.
          const held = heldSignals.get(uid);
          if (held && held.from === msg.to) {
            heldSignals.delete(uid);
            notifyCaller(held, uid, 'signal-ringing');
          } else if (db.prepare('SELECT 1 FROM members a JOIN members b ON a.conv_id = b.conv_id WHERE a.user_id = ? AND b.user_id = ? LIMIT 1').get(uid, msg.to)) {
            for (const ws of sockets.get(msg.to) ?? []) ws.send(JSON.stringify({ type: 'signal-ringing', to: uid }));
          }
        } else if (msg.type === 'typing' && typeof msg.conv === 'string') {
          // « écrit… » / « enregistre un vocal… » : relayé tout de suite aux autres membres connectés,
          // jamais gardé ni envoyé par Firebase (ça ne vaut que sur le moment).
          const state = msg.state === 'typing' || msg.state === 'recording' ? msg.state : 'idle';
          if (!q.member.get(msg.conv, uid)) return;
          const frame = JSON.stringify({ type: 'typing', conv: msg.conv, from: uid, state });
          for (const m of q.members.all(msg.conv) as { id: string }[]) {
            if (m.id === uid) continue;
            for (const ws of sockets.get(m.id) ?? []) ws.send(frame);
          }
        } else if (msg.type === 'ping') {
          socket.send(JSON.stringify({ type: 'pong' }));
        }
      });
      socket.on('close', () => sockets.get(uid)?.delete(socket));
    });
  });

  // Toutes les 20 s : ping de chaque connexion. Une connexion muette depuis plus de 3 battements (~1 min)
  // est coupée (téléphone gelé, réseau perdu) : sinon le serveur la croit ouverte et ne réveille jamais
  // le téléphone par Firebase. On laisse ce délai à un téléphone en 4G lente, qui répond parfois avec
  // plusieurs secondes de retard : le couper trop tôt le fait passer sans arrêt en « Connexion… ».
  const heartbeatMs = opts.heartbeatMs ?? 20_000;
  const heartbeat = setInterval(() => {
    const t = Date.now();
    for (const [, set] of sockets) {
      for (const ws of set) {
        if (t - (lastSeen.get(ws) ?? 0) > heartbeatMs * 3.25) { ws.terminate(); set.delete(ws); continue; }
        try { ws.ping(); } catch { /* déjà fermée */ }
      }
    }
  }, heartbeatMs);
  heartbeat.unref();

  app.addHook('onClose', async () => { clearInterval(purgeTimer); clearInterval(scheduleTimer); clearInterval(cotisationTimer); clearInterval(heartbeat); lives.close(); resources.close(); db.close(); });
  return app;
}
